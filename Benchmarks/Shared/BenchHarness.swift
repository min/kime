import Darwin
import QuartzCore
import Synchronization
import UIKit
import XCTest

// Shared by KimeBench and TextureBench: measurement options and metrics, thread helpers, the host
// window, and the display-link scroll driver with its hitch metric.

enum Bench {
    /// Every scenario: `BenchConfig.iterations` measured iterations, with setup excluded by
    /// starting and stopping the measurement manually inside the block.
    static func options() -> XCTMeasureOptions {
        let options = XCTMeasureOptions()
        options.iterationCount = BenchConfig.iterations
        options.invocationOptions = [.manuallyStart, .manuallyStop]
        return options
    }

    /// Clock, process CPU, process memory, per-iteration peak memory growth and main-thread CPU.
    static var metrics: [XCTMetric] {
        _ = MainThreadCPUMetric.mainThreadPort
        return [
            XCTClockMetric(),
            XCTCPUMetric(),
            XCTMemoryMetric(),
            PeakMemoryMetric(),
            HeapGrowthMetric(),
            MainThreadCPUMetric(),
        ]
    }

    static var scrollMetrics: [XCTMetric] {
        metrics + [ScrollHitchMetric()]
    }

    /// For scenarios driven by a `FrameDriver` that are not scrolls (Markdown streaming).
    static var frameMetrics: [XCTMetric] {
        metrics + [FrameHitchMetric()]
    }

    /// For the content-readiness scenario: what is on screen, not how long it took.
    static var scrollContentMetrics: [XCTMetric] {
        [ScrollContentMetric()]
    }

    private static let worker = DispatchQueue(label: "dev.kime.bench.worker", qos: .userInitiated)

    /// Runs `body` on a background serial queue and blocks the main thread until it returns.
    static func offMain(_ body: @escaping () -> Void) {
        precondition(Thread.isMainThread)
        let done = DispatchSemaphore(value: 0)
        worker.async {
            body()
            done.signal()
        }
        done.wait()
    }

    /// Measures `body` on the background serial queue (`Bench.begin` … `Bench.end` around it), after
    /// warming the worker thread up.
    ///
    /// A short burst after an idle pause (`settle`) is placed by the scheduler on an efficiency core
    /// or a slow performance core, and which one it gets changes from iteration to iteration: on the
    /// iPhone Air the same node-creation work took 3.5 ms on a ramped-up performance core and 9-10 ms
    /// on an efficiency core, and the shorter a framework's burst, the more often it was demoted.
    /// Spinning the worker for `warmUp` seconds first gets it onto a performance core at full
    /// frequency; the spin then continues (outside the measurement) until the main thread has started
    /// measuring, and `body` runs right after.
    static func measureOffMain(_ test: XCTestCase, warmUp: TimeInterval = 0.02, _ body: @escaping () -> Void) {
        precondition(Thread.isMainThread)
        let warmed = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        let go = StartFlag()
        worker.async {
            let end = Date(timeIntervalSinceNow: warmUp)
            while Date() < end {}
            warmed.signal()
            while !go.value.load(ordering: .acquiring) {}
            body()
            done.signal()
        }
        warmed.wait()
        begin(test)
        go.value.store(true, ordering: .releasing)
        done.wait()
        end(test)
    }

    private final class StartFlag: Sendable {
        let value = Atomic<Bool>(false)
    }

    /// Runs `body(0..<count)` concurrently (GCD `concurrentPerform` from a background thread) and
    /// blocks the main thread until all of them return.
    static func concurrently(_ count: Int, _ body: @escaping (Int) -> Void) {
        offMain {
            DispatchQueue.concurrentPerform(iterations: count, execute: body)
        }
    }

    /// Splits `0..<total` into `parts` contiguous ranges.
    static func slices(_ total: Int, parts: Int) -> [Range<Int>] {
        (0..<parts).map { part in (total * part / parts)..<(total * (part + 1) / parts) }
    }

    /// Spins the main run loop (so the main queue, timers and display links run) until `condition`.
    static func spin(timeout: TimeInterval = 120, until condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("timed out after \(timeout) s")
                return
            }
            RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.05))
        }
    }

    /// Lets pending main-queue work, transactions and deallocations settle between iterations.
    static func settle(_ seconds: TimeInterval = 0.2) {
        let end = Date(timeIntervalSinceNow: seconds)
        while Date() < end {
            RunLoop.main.run(mode: .default, before: end)
        }
    }

    /// The host app's root view (full screen, in a visible key window).
    static var hostView: UIView {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        guard let view = window?.rootViewController?.view else {
            fatalError("BenchHost has no key window")
        }
        return view
    }

    static func flowLayout() -> UICollectionViewFlowLayout {
        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = 0
        layout.minimumInteritemSpacing = 0
        return layout
    }

    /// Constrained size of every list cell: full width, any height.
    static let cellSizeRange = (
        min: CGSize(width: BenchConfig.layoutWidth, height: 0),
        max: CGSize(width: BenchConfig.layoutWidth, height: CGFloat.greatestFiniteMagnitude)
    )
}

// MARK: - Main-thread CPU time

/// CPU time (user + system) consumed by the main thread during the measured interval.
final class MainThreadCPUMetric: NSObject, XCTMetric {
    private var start: Double = 0
    private var end: Double = 0

    /// The main thread's Mach port, captured on first use (always from the main thread).
    static let mainThreadPort: thread_act_t = {
        precondition(Thread.isMainThread)
        return mach_thread_self()
    }()

    static func mainThreadCPUTime() -> Double {
        let port = mainThreadPort
        var info = thread_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<thread_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                thread_info(port, thread_flavor_t(THREAD_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        func seconds(_ value: time_value_t) -> Double {
            Double(value.seconds) + Double(value.microseconds) / 1e6
        }
        return seconds(info.user_time) + seconds(info.system_time)
    }

    func copy(with zone: NSZone? = nil) -> Any {
        MainThreadCPUMetric()
    }

    func willBeginMeasuring() {
        start = Self.mainThreadCPUTime()
    }

    func didStopMeasuring() {
        end = Self.mainThreadCPUTime()
    }

    func reportMeasurements(
        from startTime: XCTPerformanceMeasurementTimestamp,
        to endTime: XCTPerformanceMeasurementTimestamp
    ) throws -> [XCTPerformanceMeasurement] {
        [XCTPerformanceMeasurement(
            identifier: "dev.kime.bench.mainThreadCPU",
            displayName: "Main Thread CPU Time",
            doubleValue: (end - start) * 1000,
            unitSymbol: "ms",
            polarity: .prefersSmaller
        )]
    }
}

// MARK: - Memory per iteration

/// Peak growth of the process's physical footprint (`phys_footprint`) during the measured interval,
/// sampled every 2 ms by a background thread (`task_info`, a cheap syscall), reported as
/// max − value at start. It covers non-heap memory such as layer backing stores, but only grows past
/// pages already resident. (`XCTMemoryMetric`'s "Memory Peak Physical" is the process-lifetime
/// high-water mark, so after one memory-hungry scenario it reports the same value for every later one.)
final class PeakMemoryMetric: NSObject, XCTMetric {
    private let lock = NSLock()
    private var running = false
    private var start: UInt64 = 0
    private var peak: UInt64 = 0
    private var sampler: Thread?
    private let stopped = DispatchSemaphore(value: 0)

    static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    private func sample() {
        let value = Self.footprint()
        lock.lock()
        peak = max(peak, value)
        lock.unlock()
    }

    func copy(with zone: NSZone? = nil) -> Any {
        PeakMemoryMetric()
    }

    func willBeginMeasuring() {
        start = Self.footprint()
        peak = start
        running = true
        let thread = Thread { [self] in
            while true {
                lock.lock()
                let keepGoing = running
                lock.unlock()
                guard keepGoing else { break }
                sample()
                usleep(2000)
            }
            stopped.signal()
        }
        thread.qualityOfService = .userInteractive
        thread.name = "dev.kime.bench.memorySampler"
        sampler = thread
        thread.start()
    }

    func didStopMeasuring() {
        sample()
        lock.lock()
        running = false
        lock.unlock()
        if sampler != nil {
            stopped.wait()
        }
        sampler = nil
    }

    func reportMeasurements(
        from startTime: XCTPerformanceMeasurementTimestamp,
        to endTime: XCTPerformanceMeasurementTimestamp
    ) throws -> [XCTPerformanceMeasurement] {
        let footprint = Double(peak > start ? peak - start : 0) / 1024
        return [XCTPerformanceMeasurement(
            identifier: "dev.kime.bench.peakMemoryDelta",
            displayName: "Peak Footprint Delta",
            doubleValue: footprint,
            unitSymbol: "kB",
            polarity: .prefersSmaller
        )]
    }
}

/// Live heap bytes (`malloc_zone_statistics`, `size_in_use`) at `Bench.end` minus at `Bench.begin`:
/// what the measured work allocated and still holds when the measurement stops (the scenarios keep
/// their results alive until then), independent of pages the allocator keeps resident. Read just
/// outside the timed interval because walking the malloc zones is slow on a large heap.
final class HeapGrowthMetric: NSObject, XCTMetric {
    nonisolated(unsafe) static var lastDelta = 0

    static func heapInUse() -> Int {
        var stats = malloc_statistics_t()
        malloc_zone_statistics(nil, &stats)
        return stats.size_in_use
    }

    func copy(with zone: NSZone? = nil) -> Any {
        HeapGrowthMetric()
    }

    func reportMeasurements(
        from startTime: XCTPerformanceMeasurementTimestamp,
        to endTime: XCTPerformanceMeasurementTimestamp
    ) throws -> [XCTPerformanceMeasurement] {
        [XCTPerformanceMeasurement(
            identifier: "dev.kime.bench.heapGrowth",
            displayName: "Heap Growth",
            doubleValue: Double(Self.lastDelta) / 1024,
            unitSymbol: "kB",
            polarity: .prefersSmaller
        )]
    }
}

extension Bench {
    nonisolated(unsafe) private static var heapAtBegin = 0

    /// `startMeasuring()`, after reading the live heap for `HeapGrowthMetric`.
    static func begin(_ test: XCTestCase) {
        heapAtBegin = HeapGrowthMetric.heapInUse()
        test.startMeasuring()
    }

    /// `stopMeasuring()`, then reads the live heap for `HeapGrowthMetric`.
    static func end(_ test: XCTestCase) {
        test.stopMeasuring()
        HeapGrowthMetric.lastDelta = HeapGrowthMetric.heapInUse() - heapAtBegin
    }
}

// MARK: - Scrolling

/// What one scroll pass recorded.
struct ScrollResult {
    var frames = 0
    var duration: Double = 0
    var nominalFrameDuration: Double = 0
    var hitchesOver60Hz = 0
    var missedFrames = 0
    var hitchTime: Double = 0
    /// Content readiness (only when the driver samples it; see `ScrollDriver.samplesContent`).
    /// Share of the visible area covered by leaf layers without contents, averaged over the frames.
    var blankAreaShare: Double = 0
    /// The largest such share in any one frame.
    var peakBlankAreaShare: Double = 0
    /// Frames in which some visible leaf layer had no contents (beyond the stationary baseline).
    var framesWithBlankContent = 0
    /// Sum over the frames of the number of visible leaf layers without contents (beyond the baseline).
    var blankLayerFrames = 0
    /// Visible leaf layers without contents before the scroll starts (expected: none).
    var blankLayersAtRest = 0
}

/// Steps a scroll view's content offset by a fixed amount on every display-link callback of a
/// `FrameDriver`, which records the frames and counts the hitches (see there for the definitions).
final class ScrollDriver: NSObject {
    /// The result of the last finished pass; read by `ScrollHitchMetric`.
    nonisolated(unsafe) static var lastResult = ScrollResult()

    private let scrollView: UIScrollView
    private let distance: CGFloat
    private let step: CGFloat
    private var startOffset: CGFloat = 0

    /// When set, every callback also looks at what is on screen: the leaf layers under the scroll
    /// view that intersect its visible bounds and have no contents yet (a text or image node whose
    /// asynchronous display has not finished, or a cell whose subtree is not mounted). This costs
    /// main-thread time, so it is used by the content-readiness scenario only, never by the timed one.
    var samplesContent = false
    private var blankAtRest = (count: 0, area: CGFloat(0))
    private var blankAreaShares: [Double] = []
    private var blankCounts: [Int] = []
    /// Called on every callback before the step (what the previous step put on screen), untimed
    /// scenarios only: the Markdown content scenarios sample text content with it.
    var sample: ((UIScrollView) -> Void)?

    /// Leaf layers under `layer` that intersect `visible` (in the scroll view's coordinates) and have
    /// no contents: how many, and the area of their visible parts.
    private func blankContent(under layer: CALayer, visible: CGRect, into result: inout (count: Int, area: CGFloat)) {
        guard !layer.isHidden else { return }
        if let sublayers = layer.sublayers, !sublayers.isEmpty {
            for sublayer in sublayers {
                blankContent(under: sublayer, visible: visible, into: &result)
            }
            return
        }
        guard layer.contents == nil, !layer.bounds.isEmpty else { return }
        let frame = layer.convert(layer.bounds, to: scrollView.layer).intersection(visible)
        guard !frame.isNull, !frame.isEmpty else { return }
        result.count += 1
        result.area += frame.width * frame.height
    }

    private func sampleBlankContent() -> (count: Int, area: CGFloat) {
        var result = (count: 0, area: CGFloat(0))
        blankContent(under: scrollView.layer, visible: scrollView.bounds, into: &result)
        return result
    }

    init(
        scrollView: UIScrollView,
        distance: CGFloat = BenchConfig.scrollDistance,
        step: CGFloat = BenchConfig.scrollStepPerFrame
    ) {
        self.scrollView = scrollView
        self.distance = distance
        self.step = step
    }

    /// Scrolls `distance` points down, one step per frame; returns when done.
    @discardableResult func run() -> ScrollResult {
        startOffset = scrollView.contentOffset.y
        if samplesContent {
            blankAtRest = sampleBlankContent()
        }
        let frames = FrameDriver(expectedFrames: Int(distance / step)) { [self] _ in
            advance()
        }.run()

        var result = ScrollResult()
        result.frames = frames.frames
        guard frames.frames > 1 else { return result }
        result.nominalFrameDuration = frames.nominalFrameDuration
        result.duration = frames.duration
        result.hitchesOver60Hz = frames.hitchesOver60Hz
        result.missedFrames = frames.missedFrames
        result.hitchTime = frames.hitchTime
        if samplesContent, !blankAreaShares.isEmpty {
            result.blankAreaShare = blankAreaShares.reduce(0, +) / Double(blankAreaShares.count)
            result.peakBlankAreaShare = blankAreaShares.max() ?? 0
            result.framesWithBlankContent = blankCounts.count(where: { $0 > 0 })
            result.blankLayerFrames = blankCounts.reduce(0, +)
            result.blankLayersAtRest = blankAtRest.count
        }
        Self.lastResult = result
        return result
    }

    /// One frame: returns `false` once `distance` is covered.
    private func advance() -> Bool {
        sample?(scrollView)
        if samplesContent {
            // What the previous step put on screen, less whatever is blank even at rest.
            let blank = sampleBlankContent()
            let visibleArea = max(scrollView.bounds.width * scrollView.bounds.height, 1)
            blankCounts.append(max(0, blank.count - blankAtRest.count))
            blankAreaShares.append(Double(max(0, blank.area - blankAtRest.area) / visibleArea))
        }
        let traveled = scrollView.contentOffset.y - startOffset
        if traveled >= distance {
            return false
        }
        scrollView.contentOffset.y = startOffset + min(distance, traveled + step)
        return true
    }
}

/// Reports `ScrollDriver.lastResult` (the pass run inside the measured interval).
final class ScrollHitchMetric: NSObject, XCTMetric {
    func copy(with zone: NSZone? = nil) -> Any {
        ScrollHitchMetric()
    }

    func reportMeasurements(
        from startTime: XCTPerformanceMeasurementTimestamp,
        to endTime: XCTPerformanceMeasurementTimestamp
    ) throws -> [XCTPerformanceMeasurement] {
        let result = ScrollDriver.lastResult
        let seconds = max(result.duration, 1e-9)
        func measurement(_ id: String, _ name: String, _ value: Double, _ unit: String) -> XCTPerformanceMeasurement {
            XCTPerformanceMeasurement(
                identifier: "dev.kime.bench.scroll.\(id)",
                displayName: name,
                doubleValue: value,
                unitSymbol: unit,
                polarity: .prefersSmaller
            )
        }
        return [
            measurement("duration", "Scroll Duration", result.duration * 1000, "ms"),
            measurement("frames", "Scroll Frames", Double(result.frames), "frames"),
            measurement("frameDuration", "Display Frame Duration", result.nominalFrameDuration * 1000, "ms"),
            measurement("hitches60", "Hitches Over 16.7 ms", Double(result.hitchesOver60Hz), "hitches"),
            measurement("missedFrames", "Missed Frames", Double(result.missedFrames), "frames"),
            measurement("hitchTime", "Hitch Time", result.hitchTime * 1000, "ms"),
            measurement("hitchRatio", "Hitch Time Ratio", result.hitchTime * 1000 / seconds, "ms per s"),
        ]
    }
}

/// Reports the content-readiness part of `ScrollDriver.lastResult` (a pass run with `samplesContent`).
final class ScrollContentMetric: NSObject, XCTMetric {
    func copy(with zone: NSZone? = nil) -> Any {
        ScrollContentMetric()
    }

    func reportMeasurements(
        from startTime: XCTPerformanceMeasurementTimestamp,
        to endTime: XCTPerformanceMeasurementTimestamp
    ) throws -> [XCTPerformanceMeasurement] {
        let result = ScrollDriver.lastResult
        func measurement(_ id: String, _ name: String, _ value: Double, _ unit: String) -> XCTPerformanceMeasurement {
            XCTPerformanceMeasurement(
                identifier: "dev.kime.bench.scroll.\(id)",
                displayName: name,
                doubleValue: value,
                unitSymbol: unit,
                polarity: .prefersSmaller
            )
        }
        return [
            measurement("blankArea", "Blank Visible Area", result.blankAreaShare * 100, "%"),
            measurement("blankAreaPeak", "Blank Visible Area Peak", result.peakBlankAreaShare * 100, "%"),
            measurement("blankFrames", "Frames With Blank Content", Double(result.framesWithBlankContent), "frames"),
            measurement("blankLayerFrames", "Blank Layer Frames", Double(result.blankLayerFrames), "layer-frames"),
            measurement("blankAtRest", "Blank Layers At Rest", Double(result.blankLayersAtRest), "layers"),
            measurement("frames", "Scroll Frames", Double(result.frames), "frames"),
            measurement("missedFrames", "Missed Frames", Double(result.missedFrames), "frames"),
        ]
    }
}
