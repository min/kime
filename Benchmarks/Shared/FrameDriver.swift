import QuartzCore
import UIKit
import XCTest

/// What one display-link pass recorded.
struct FrameResult {
    var frames = 0
    var duration: Double = 0
    var nominalFrameDuration: Double = 0
    var hitchesOver60Hz = 0
    var missedFrames = 0
    var hitchTime: Double = 0
    /// Main-thread CPU time between consecutive callbacks (one frame's callback, commit and any other
    /// main-thread work), averaged over the frames and the largest, in seconds.
    var mainThreadPerFrame: Double = 0
    var peakMainThreadPerFrame: Double = 0
    /// The longest `onFrame` callback (wall time), in seconds.
    var longestCallback: Double = 0
}

/// Calls `onFrame` on every display-link callback at 120 Hz until it returns `false`, and records the
/// callbacks' `timestamp`s (the vsync each frame was presented for). `ScrollDriver` steps a scroll view
/// with it; the Markdown streaming scenario appends a piece per frame.
///
/// A gap between consecutive timestamps larger than the link's frame duration means the main thread
/// could not service one or more vsyncs, i.e. frames were dropped. For each gap:
/// - `hitchesOver60Hz`: gaps longer than 1/60 s (+0.5 ms tolerance);
/// - `missedFrames`: round(gap / nominal) - 1, summed, at the display's native rate (the nominal
///   duration is the median of `targetTimestamp - timestamp`);
/// - `hitchTime`: gap - nominal, summed over gaps with at least one missed frame.
///
/// It also reads the main thread's CPU time at the start of every callback: the difference between two
/// callbacks is what the main thread spent on that frame (the callback, the Core Animation commit, any
/// other main-queue work such as a node's own display link), reported as the mean and the largest per
/// frame, next to the longest callback.
final class FrameDriver: NSObject {
    /// The result of the last finished pass; read by `FrameHitchMetric`.
    nonisolated(unsafe) static var lastResult = FrameResult()

    private let onFrame: (CADisplayLink) -> Bool
    private var timestamps: [CFTimeInterval] = []
    private var durations: [CFTimeInterval] = []
    private var cpuTimes: [Double] = []
    private var longestCallback: CFTimeInterval = 0
    private var finished = false

    /// `onFrame` returns whether to go on; the callback that returns `false` still counts as a frame.
    init(expectedFrames: Int = 0, onFrame: @escaping (CADisplayLink) -> Bool) {
        self.onFrame = onFrame
        timestamps.reserveCapacity(expectedFrames + 8)
        durations.reserveCapacity(expectedFrames + 8)
        cpuTimes.reserveCapacity(expectedFrames + 8)
    }

    /// Runs until `onFrame` returns `false`.
    @discardableResult func run() -> FrameResult {
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 120, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        Bench.spin(until: { finished })
        link.invalidate()

        var result = FrameResult()
        result.frames = timestamps.count
        result.longestCallback = longestCallback
        if cpuTimes.count > 1 {
            var peak = 0.0
            for index in 1..<cpuTimes.count {
                peak = max(peak, cpuTimes[index] - cpuTimes[index - 1])
            }
            result.peakMainThreadPerFrame = peak
            result.mainThreadPerFrame = ((cpuTimes.last ?? 0) - (cpuTimes.first ?? 0)) / Double(cpuTimes.count - 1)
        }
        guard let first = timestamps.first, let last = timestamps.last, timestamps.count > 1 else {
            Self.lastResult = result
            return result
        }
        let nominal = durations.sorted()[durations.count / 2]
        result.nominalFrameDuration = nominal
        result.duration = last - first
        for index in 1..<timestamps.count {
            let gap = timestamps[index] - timestamps[index - 1]
            if gap > 1.0 / 60 + 0.0005 {
                result.hitchesOver60Hz += 1
            }
            let missed = max(0, Int((gap / nominal).rounded()) - 1)
            if missed > 0 {
                result.missedFrames += missed
                result.hitchTime += gap - nominal
            }
        }
        Self.lastResult = result
        return result
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard !finished else { return }
        cpuTimes.append(MainThreadCPUMetric.mainThreadCPUTime())
        timestamps.append(link.timestamp)
        durations.append(link.targetTimestamp - link.timestamp)
        let start = CACurrentMediaTime()
        let goesOn = onFrame(link)
        longestCallback = max(longestCallback, CACurrentMediaTime() - start)
        if !goesOn {
            finished = true
        }
    }
}

/// Reports `FrameDriver.lastResult` (the pass run inside the measured interval) for scenarios that are
/// not scrolls; the scroll scenarios report the same numbers through `ScrollHitchMetric`.
final class FrameHitchMetric: NSObject, XCTMetric {
    func copy(with zone: NSZone? = nil) -> Any {
        FrameHitchMetric()
    }

    func reportMeasurements(
        from startTime: XCTPerformanceMeasurementTimestamp,
        to endTime: XCTPerformanceMeasurementTimestamp
    ) throws -> [XCTPerformanceMeasurement] {
        let result = FrameDriver.lastResult
        let seconds = max(result.duration, 1e-9)
        func measurement(_ id: String, _ name: String, _ value: Double, _ unit: String) -> XCTPerformanceMeasurement {
            XCTPerformanceMeasurement(
                identifier: "dev.kime.bench.frames.\(id)",
                displayName: name,
                doubleValue: value,
                unitSymbol: unit,
                polarity: .prefersSmaller
            )
        }
        return [
            measurement("duration", "Frames Duration", result.duration * 1000, "ms"),
            measurement("frames", "Frames", Double(result.frames), "frames"),
            measurement("frameDuration", "Display Frame Duration", result.nominalFrameDuration * 1000, "ms"),
            measurement("hitches60", "Hitches Over 16.7 ms", Double(result.hitchesOver60Hz), "hitches"),
            measurement("missedFrames", "Missed Frames", Double(result.missedFrames), "frames"),
            measurement("hitchTime", "Hitch Time", result.hitchTime * 1000, "ms"),
            measurement("hitchRatio", "Hitch Time Ratio", result.hitchTime * 1000 / seconds, "ms per s"),
            measurement("mainPerFrame", "Main Thread per Frame", result.mainThreadPerFrame * 1000, "ms"),
            measurement("mainPeakFrame", "Main Thread Peak Frame", result.peakMainThreadPerFrame * 1000, "ms"),
            measurement("longestCallback", "Longest Callback", result.longestCallback * 1000, "ms"),
        ]
    }
}
