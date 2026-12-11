import KimeCore
@testable import KimeDisplay
import KimeUITestSupport
import QuartzCore
import Synchronization
import Testing
import UIKit

// Upstream: Tests/ASDisplayLayerTests.mm.
//
// Group: D (display). Upstream's helper classes become fileprivate fakes:
// - `_ASDisplayLayerTestLayer` → `DisplayLayerTestLayer`, a `NodeLayer` subclass counting
//   `display`, `draw(in:)` and synchronous/asynchronous `contents` assignments.
// - `_ASDisplayLayerTestDelegate` (a node that answered `respondsToSelector:` per mode for the
//   delegate methods and, per class mode, for `+displayWithParameters:` / `+drawRect:`) →
//   `DisplayLayerTestDelegate` plus one subclass per display function (`.image` / `.draw`).
//   The instance modes decide which callbacks are counted (a delegate "not implementing" a
//   method upstream never had it counted). `didDisplayAsyncLayer:` / `willDisplayAsyncLayer:`
//   are observed through the node's `displayDidFinish()` / `displayWillStartAsynchronously(_:)`,
//   which Node's `DisplayLayerDelegate` conformance calls.
// - `dispatch_suspend([_ASDisplayLayer displayQueue])` → `NodeLayer.displayQueue.suspend()`.

/// Upstream `bogusImage()`.
private let displayLayerTestBogusImage: UIImage = {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10), format: format).image { _ in }
}()

/// Upstream `_ASDisplayLayerTestLayer`.
private final class DisplayLayerTestLayer: NodeLayer {
    private(set) var displayCount = 0
    private(set) var drawInContextCount = 0
    private(set) var setContentsAsyncCount = 0
    private(set) var setContentsSyncCount = 0
    /// Upstream set this inside its `cancelAsyncDisplay` override; `cancelAsyncDisplay()` is not
    /// overridable here, so the tests set it around their call.
    var isInCancelAsyncDisplay = false
    private var isInDisplay = false

    var setContentsCounts: String {
        "syncCount:\(setContentsSyncCount), asyncCount:\(setContentsAsyncCount)"
    }

    func checkSetContentsCounts(sync syncCount: Int, async asyncCount: Int) -> Bool {
        syncCount == setContentsSyncCount && asyncCount == setContentsAsyncCount
    }

    override var contents: Any? {
        get { super.contents }
        set {
            super.contents = newValue
            if displaysAsynchronously {
                if isInDisplay {
                    Issue.record("There is no placeholder logic in NodeLayer, unknown caller for contents setter")
                } else if !isInCancelAsyncDisplay {
                    setContentsAsyncCount += 1
                }
            } else {
                setContentsSyncCount += 1
            }
        }
    }

    override func display() {
        isInDisplay = true
        super.display()
        isInDisplay = false
        displayCount += 1
    }

    /// This should never get called. This just records if it is.
    override func draw(in ctx: CGContext) {
        super.draw(in: ctx)
        drawInContextCount += 1
    }
}

/// Upstream `_ASDisplayLayerTestDelegateMode`.
private struct DisplayLayerTestDelegateModes: OptionSet, Sendable {
    let rawValue: Int
    static let drawParameters = DisplayLayerTestDelegateModes(rawValue: 1 << 0)
    static let willDisplay = DisplayLayerTestDelegateModes(rawValue: 1 << 1)
    static let didDisplay = DisplayLayerTestDelegateModes(rawValue: 1 << 2)
}

/// The counters upstream kept on the delegate and reached from its class drawing methods by passing
/// the delegate itself as draw parameters.
private final class DisplayLayerTestState: Sendable {
    let displayCount = Counter()
    let drawRectCount = Counter()
    let drawParametersCount = Counter()
    /// Upstream `displayLayerBlock`.
    let displayLayerBlock = Mutex<(@Sendable () -> UIImage?)?>(nil)
}

/// Upstream `_ASDisplayLayerTestDelegate` (instance part).
private class DisplayLayerTestDelegate: Node {
    nonisolated let modes: DisplayLayerTestDelegateModes
    nonisolated let state = DisplayLayerTestState()
    var didDisplayCount = 0
    var willDisplayCount = 0

    /// Upstream `initWithModes:` → `initWithLayerClass:[_ASDisplayLayerTestLayer class]`.
    nonisolated init(modes: DisplayLayerTestDelegateModes) {
        self.modes = modes
        super.init()
        isLayerBacked = true
    }

    override class var layerClass: CALayer.Type {
        DisplayLayerTestLayer.self
    }

    var displayCount: Int {
        state.displayCount.count
    }

    var drawRectCount: Int {
        state.drawRectCount.count
    }

    var drawParametersCount: Int {
        state.drawParametersCount.count
    }

    var testLayer: DisplayLayerTestLayer {
        layer as! DisplayLayerTestLayer
    }

    /// DANGER (upstream): the parameters are the shared counters; only for accounting in tests.
    override func drawParameters() -> (any Sendable)? {
        if modes.contains(.drawParameters) {
            state.drawParametersCount.increment()
        }
        return state
    }

    override func displayWillStart(asynchronously: Bool) {
        super.displayWillStart(asynchronously: asynchronously)
        if modes.contains(.willDisplay) {
            willDisplayCount += 1
        }
    }

    override func displayDidFinish() {
        super.displayDidFinish()
        if modes.contains(.didDisplay) {
            didDisplayCount += 1
        }
    }
}

/// Class mode `_ASDisplayLayerTestDelegateClassModeDisplay` (`+displayWithParameters:isCancelled:`).
private final class DisplayLayerTestImageDelegate: DisplayLayerTestDelegate {
    override class var displayFunction: DisplayFunction? {
        .image { parameters, _ in
            guard let state = parameters as? DisplayLayerTestState else { return nil }
            var contents: UIImage? = displayLayerTestBogusImage
            if let block = state.displayLayerBlock.withLock({ $0 }) {
                contents = block()
            }
            state.displayCount.increment()
            return contents
        }
    }
}

/// Class mode `_ASDisplayLayerTestDelegateClassModeDrawInContext`
/// (`+drawRect:withParameters:isCancelled:isRasterizing:`).
private final class DisplayLayerTestDrawDelegate: DisplayLayerTestDelegate {
    override class var displayFunction: DisplayFunction? {
        .draw { context in
            (context.parameters as? DisplayLayerTestState)?.drawRectCount.increment()
        }
    }
}

/// Upstream `_ASDisplayLayerTestContainerLayer` counted
/// `asyncdisplaykit_asyncTransactionContainerDidCompleteTransaction:`; that hook is not overridable
/// here, so the container's completion is observed through `asyncTransactionContainerState`.
private final class DisplayLayerTestContainerLayer: CALayer {}

@Suite(.serialized) @MainActor struct DisplayLayerTests {
    init() {
        // Upstream setUp: force bogusImage() to create and cache its image.
        _ = displayLayerTestBogusImage
    }

    /// since we're not running in an application, we need to force this display on layer the hierarchy
    private func displayLayerRecursively(_ layer: CALayer) {
        if layer.needsDisplay() {
            layer.displayIfNeeded()
        }
        for sublayer in layer.sublayers ?? [] {
            displayLayerRecursively(sublayer)
        }
    }

    private func waitForDisplayQueue(sourceLocation: SourceLocation = #_sourceLocation) {
        // make sure we don't lock up the tests indefinitely; fail after a timeout by using an async barrier
        let didHitBarrier = Counter()
        NodeLayer.displayQueue.async(flags: .barrier) {
            didHitBarrier.increment()
        }
        #expect(runRunLoop(until: { didHitBarrier.count > 0 }), sourceLocation: sourceLocation)
    }

    private func waitForLayer(
        _ layer: DisplayLayerTestLayer,
        asyncDisplayCount count: Int,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        // NOTE: the layer sets its contents async back on the main queue, so we need to wait for main
        #expect(runRunLoop(until: { layer.setContentsAsyncCount == count }), sourceLocation: sourceLocation)
    }

    private func waitForAsyncDelegate(
        _ asyncDelegate: DisplayLayerTestDelegate,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(runRunLoop(until: { asyncDelegate.didDisplayCount == 1 }), sourceLocation: sourceLocation)
    }

    // MARK: - Delegate display

    private func checkDelegateDisplay(_ displaysAsynchronously: Bool) {
        let asyncDelegate = DisplayLayerTestImageDelegate(modes: [.didDisplay, .drawParameters])
        let layer = asyncDelegate.testLayer
        layer.displaysAsynchronously = displaysAsynchronously

        if displaysAsynchronously {
            NodeLayer.displayQueue.suspend()
        }
        layer.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        layer.setNeedsDisplay()
        layer.displayIfNeeded()

        if displaysAsynchronously {
            #expect(layer.checkSetContentsCounts(sync: 0, async: 0), "\(layer.setContentsCounts)")
            #expect(layer.displayCount == 1)
            #expect(layer.drawInContextCount == 0)
            NodeLayer.displayQueue.resume()
            waitForDisplayQueue()
            waitForAsyncDelegate(asyncDelegate)
            #expect(layer.checkSetContentsCounts(sync: 0, async: 1), "\(layer.setContentsCounts)")
        } else {
            #expect(layer.checkSetContentsCounts(sync: 1, async: 0), "\(layer.setContentsCounts)")
        }

        #expect(!layer.needsDisplay())
        #expect(layer.displayCount == 1)
        #expect(layer.drawInContextCount == 0)
        #expect(asyncDelegate.didDisplayCount == 1)
        #expect(asyncDelegate.displayCount == 1)
    }

    // upstream: ASDisplayLayerTests.testDelegateDisplaySync
    @Test func delegateDisplaySync() {
        checkDelegateDisplay(false)
    }

    // upstream: ASDisplayLayerTests.testDelegateDisplayAsync
    @Test func delegateDisplayAsync() {
        checkDelegateDisplay(true)
    }

    // MARK: - Delegate drawing

    private func checkDelegateDrawInContext(_ displaysAsynchronously: Bool) {
        let asyncDelegate = DisplayLayerTestDrawDelegate(modes: [.didDisplay, .drawParameters])
        let layer = asyncDelegate.testLayer
        layer.displaysAsynchronously = displaysAsynchronously

        if displaysAsynchronously {
            NodeLayer.displayQueue.suspend()
        }
        layer.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        layer.setNeedsDisplay()
        layer.displayIfNeeded()

        if displaysAsynchronously {
            #expect(layer.checkSetContentsCounts(sync: 0, async: 0), "\(layer.setContentsCounts)")
            #expect(layer.displayCount == 1)
            #expect(layer.drawInContextCount == 0)
            #expect(asyncDelegate.drawRectCount == 0)
            NodeLayer.displayQueue.resume()
            waitForLayer(layer, asyncDisplayCount: 1)
            waitForAsyncDelegate(asyncDelegate)
            #expect(layer.checkSetContentsCounts(sync: 0, async: 1), "\(layer.setContentsCounts)")
        } else {
            #expect(layer.checkSetContentsCounts(sync: 1, async: 0), "\(layer.setContentsCounts)")
        }

        #expect(!layer.needsDisplay())
        #expect(layer.displayCount == 1)
        #expect(layer.drawInContextCount == 0)
        #expect(asyncDelegate.didDisplayCount == 1)
        #expect(asyncDelegate.displayCount == 0)
        #expect(asyncDelegate.drawParametersCount == 1)
        #expect(asyncDelegate.drawRectCount == 1)
    }

    // upstream: ASDisplayLayerTests.testDelegateDrawInContextSync
    @Test func delegateDrawInContextSync() {
        checkDelegateDrawInContext(false)
    }

    // upstream: ASDisplayLayerTests.testDelegateDrawInContextAsync
    @Test func delegateDrawInContextAsync() {
        checkDelegateDrawInContext(true)
    }

    // MARK: - Delegate display and drawing

    /// Upstream's delegate answered both `+displayWithParameters:` and `+drawRect:`; the image path
    /// won. `DisplayFunction` is a single choice, so the node declares `.image` (the path upstream
    /// took) and the test checks the same counts: the draw function is never used.
    private func checkDelegateDisplayAndDrawInContext(_ displaysAsynchronously: Bool) {
        let asyncDelegate = DisplayLayerTestImageDelegate(modes: [.didDisplay, .drawParameters])
        let layer = asyncDelegate.testLayer
        layer.displaysAsynchronously = displaysAsynchronously

        if displaysAsynchronously {
            NodeLayer.displayQueue.suspend()
        }
        layer.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        layer.setNeedsDisplay()
        layer.displayIfNeeded()

        if displaysAsynchronously {
            #expect(layer.checkSetContentsCounts(sync: 0, async: 0), "\(layer.setContentsCounts)")
            #expect(layer.displayCount == 1)
            #expect(asyncDelegate.drawParametersCount == 1)
            #expect(asyncDelegate.drawRectCount == 0)
            NodeLayer.displayQueue.resume()
            waitForDisplayQueue()
            waitForAsyncDelegate(asyncDelegate)
            #expect(layer.checkSetContentsCounts(sync: 0, async: 1), "\(layer.setContentsCounts)")
        } else {
            #expect(layer.checkSetContentsCounts(sync: 1, async: 0), "\(layer.setContentsCounts)")
        }

        #expect(!layer.needsDisplay())
        #expect(layer.displayCount == 1)
        #expect(layer.drawInContextCount == 0)
        #expect(asyncDelegate.didDisplayCount == 1)
        #expect(asyncDelegate.displayCount == 1)
        #expect(asyncDelegate.drawParametersCount == 1)
        #expect(asyncDelegate.drawRectCount == 0)
    }

    // upstream: ASDisplayLayerTests.testDelegateDisplayAndDrawInContextSync
    @Test func delegateDisplayAndDrawInContextSync() {
        checkDelegateDisplayAndDrawInContext(false)
    }

    // upstream: ASDisplayLayerTests.testDelegateDisplayAndDrawInContextAsync
    @Test func delegateDisplayAndDrawInContextAsync() {
        checkDelegateDisplayAndDrawInContext(true)
    }

    // MARK: - Cancellation

    // upstream: ASDisplayLayerTests.testCancelAsyncDisplay
    @Test func cancelAsyncDisplay() {
        let asyncDelegate = DisplayLayerTestImageDelegate(modes: [.didDisplay])
        let layer = asyncDelegate.testLayer

        NodeLayer.displayQueue.suspend()
        layer.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        layer.setNeedsDisplay()
        #expect(layer.needsDisplay())
        layer.displayIfNeeded()

        #expect(layer.checkSetContentsCounts(sync: 0, async: 0), "\(layer.setContentsCounts)")
        #expect(!layer.needsDisplay())
        #expect(layer.displayCount == 1)
        #expect(layer.drawInContextCount == 0)

        layer.isInCancelAsyncDisplay = true
        layer.cancelAsyncDisplay()
        layer.isInCancelAsyncDisplay = false

        NodeLayer.displayQueue.resume()
        waitForDisplayQueue()
        #expect(layer.checkSetContentsCounts(sync: 0, async: 0), "\(layer.setContentsCounts)")
        #expect(layer.displayCount == 1)
        #expect(layer.drawInContextCount == 0)
        #expect(asyncDelegate.didDisplayCount == 0)
        #expect(asyncDelegate.displayCount == 0)
        #expect(asyncDelegate.drawParametersCount == 0)
    }

    // MARK: - Transactions

    // upstream: ASDisplayLayerTests.DISABLED_testTransaction
    @Test(.disabled("disabled upstream (DISABLED_ prefix)")) func transaction() {
        let delegateModes: DisplayLayerTestDelegateModes = [.didDisplay, .drawParameters]

        // Setup
        let containerLayer = DisplayLayerTestContainerLayer()
        containerLayer.isAsyncTransactionContainer = true
        containerLayer.frame = CGRect(x: 0, y: 0, width: 100, height: 100)

        let layer1Delegate = DisplayLayerTestImageDelegate(modes: delegateModes)
        let layer1 = layer1Delegate.testLayer
        layer1.displaysAsynchronously = true

        let displayAsyncLayer1Sema = DispatchSemaphore(value: 0)
        layer1Delegate.state.displayLayerBlock.withLock {
            $0 = {
                displayAsyncLayer1Sema.wait()
                return displayLayerTestBogusImage
            }
        }
        layer1.backgroundColor = UIColor.black.cgColor
        layer1.frame = CGRect(x: 0, y: 0, width: 333, height: 123)
        containerLayer.addSublayer(layer1)

        let layer2Delegate = DisplayLayerTestImageDelegate(modes: delegateModes)
        let layer2 = layer2Delegate.testLayer
        layer2.displaysAsynchronously = true
        layer2.backgroundColor = UIColor.black.cgColor
        layer2.frame = CGRect(x: 0, y: 50, width: 97, height: 50)
        containerLayer.addSublayer(layer2)

        NodeLayer.displayQueue.suspend()

        // display below if needed
        layer1.setNeedsDisplay()
        layer2.setNeedsDisplay()
        containerLayer.setNeedsDisplay()
        displayLayerRecursively(containerLayer)

        // check state before running displayQueue
        #expect(layer1.checkSetContentsCounts(sync: 0, async: 0), "\(layer1.setContentsCounts)")
        #expect(layer1.displayCount == 1)
        #expect(layer1Delegate.displayCount == 0)
        #expect(layer2.checkSetContentsCounts(sync: 0, async: 0), "\(layer2.setContentsCounts)")
        #expect(layer2.displayCount == 1)
        #expect(layer1Delegate.displayCount == 0)
        #expect(containerLayer.asyncTransactionContainerState == .pendingTransactions)

        // run displayQueue until async display for layer2 has been run
        NodeLayer.displayQueue.resume()
        #expect(runRunLoop(until: { layer2Delegate.displayCount == 1 }))

        // check layer1 has not had async display run
        #expect(layer1.checkSetContentsCounts(sync: 0, async: 0), "\(layer1.setContentsCounts)")
        #expect(layer1.displayCount == 1)
        #expect(layer1Delegate.displayCount == 0)
        // check layer2 has had async display run
        #expect(layer2.checkSetContentsCounts(sync: 0, async: 0), "\(layer2.setContentsCounts)")
        #expect(layer2.displayCount == 1)
        #expect(layer2Delegate.displayCount == 1)
        #expect(containerLayer.asyncTransactionContainerState == .pendingTransactions)

        // allow layer1 to complete display
        displayAsyncLayer1Sema.signal()
        waitForLayer(layer1, asyncDisplayCount: 1)

        // check that both layers have completed display
        #expect(layer1.checkSetContentsCounts(sync: 0, async: 1), "\(layer1.setContentsCounts)")
        #expect(layer1.displayCount == 1)
        #expect(layer1Delegate.displayCount == 1)
        #expect(layer2.checkSetContentsCounts(sync: 0, async: 1), "\(layer2.setContentsCounts)")
        #expect(layer2.displayCount == 1)
        #expect(layer2Delegate.displayCount == 1)

        #expect(runRunLoop(until: { containerLayer.asyncTransactionContainerState == .noTransactions }))
    }

    // MARK: - Suspension

    private func checkSuspendResume(_ displaysAsynchronously: Bool) {
        let asyncDelegate = DisplayLayerTestDrawDelegate(modes: [.didDisplay, .drawParameters])
        let layer = asyncDelegate.testLayer
        layer.displaysAsynchronously = displaysAsynchronously
        layer.frame = CGRect(x: 0, y: 0, width: 100, height: 100)

        if displaysAsynchronously {
            NodeLayer.displayQueue.suspend()
        }

        // Layer shouldn't display because display is suspended
        layer.isDisplaySuspended = true
        layer.setNeedsDisplay()
        layer.displayIfNeeded()
        #expect(
            layer.displayCount == 0,
            "Should not have displayed because display is suspended, thus setNeedsDisplay is a no-op"
        )
        #expect(!layer.needsDisplay(), "Should not need display")
        if displaysAsynchronously {
            #expect(layer.checkSetContentsCounts(sync: 0, async: 0), "\(layer.setContentsCounts)")
            NodeLayer.displayQueue.resume()
            waitForDisplayQueue()
            #expect(layer.checkSetContentsCounts(sync: 0, async: 0), "\(layer.setContentsCounts)")
        } else {
            #expect(layer.checkSetContentsCounts(sync: 0, async: 0), "\(layer.setContentsCounts)")
        }
        #expect(!layer.needsDisplay())
        #expect(layer.drawInContextCount == 0)
        #expect(asyncDelegate.drawRectCount == 0)

        // Layer should display because display is resumed
        if displaysAsynchronously {
            NodeLayer.displayQueue.suspend()
        }
        layer.isDisplaySuspended = false
        #expect(layer.needsDisplay())
        layer.displayIfNeeded()
        #expect(layer.displayCount == 1)
        if displaysAsynchronously {
            #expect(layer.checkSetContentsCounts(sync: 0, async: 0), "\(layer.setContentsCounts)")
            #expect(layer.drawInContextCount == 0)
            #expect(asyncDelegate.drawRectCount == 0)
            NodeLayer.displayQueue.resume()
            waitForLayer(layer, asyncDisplayCount: 1)
            #expect(layer.checkSetContentsCounts(sync: 0, async: 1), "\(layer.setContentsCounts)")
        } else {
            #expect(layer.checkSetContentsCounts(sync: 1, async: 0), "\(layer.setContentsCounts)")
        }
        #expect(layer.drawInContextCount == 0)
        #expect(asyncDelegate.drawParametersCount == 1)
        #expect(asyncDelegate.drawRectCount == 1)
        #expect(!layer.needsDisplay())
    }

    // upstream: ASDisplayLayerTests.testSuspendResumeAsync
    @Test func suspendResumeAsync() {
        checkSuspendResume(true)
    }

    // upstream: ASDisplayLayerTests.testSuspendResumeSync
    @Test func suspendResumeSync() {
        checkSuspendResume(false)
    }

    // MARK: - Invalid geometry

    /// Upstream `XCTAssertThrows` on the non-fatal assertion; here the assertion is observed through
    /// `NonFatalAssertion.handler` (installed only for this test; the handler is process-wide, so
    /// counts are lower bounds).
    private func withNonFatalAssertionsRecorded(_ body: (CallRecorder<NonFatalError>) -> Void) {
        let reported = CallRecorder<NonFatalError>()
        let previous = NonFatalAssertion.handler
        NonFatalAssertion.handler = { reported.append($0) }
        defer { NonFatalAssertion.handler = previous }
        body(reported)
    }

    // upstream: ASDisplayLayerTests.testSetPosition
    @Test func setPosition() {
        withNonFatalAssertionsRecorded { reported in
            let layer = NodeLayer()
            var origin = CGPoint(x: 20, y: 20)
            layer.position = .zero // Make sure CGPointZero doesn't assert
            #expect(reported.count == 0)

            layer.position = origin
            #expect(layer.position == origin)

            layer.position = CGPoint(x: CGFloat.nan, y: 50)
            #expect(reported.count >= 1)
            #expect(layer.position == origin)

            layer.position = CGPoint(x: CGFloat.nan, y: .nan)
            #expect(reported.count >= 2)
            #expect(layer.position == origin)

            layer.position = CGPoint(x: 50, y: CGFloat.nan)
            #expect(reported.count >= 3)
            #expect(layer.position == origin)

            origin = CGPoint(x: 10, y: 10)
            layer.position = origin
            #expect(layer.position == origin)
        }
    }

    // upstream: ASDisplayLayerTests.testSetTransform
    @Test func setTransform() {
        withNonFatalAssertionsRecorded { reported in
            let layer = NodeLayer()
            #expect(CATransform3DEqualToTransform(layer.transform, CATransform3DIdentity))

            let fields: [WritableKeyPath<CATransform3D, CGFloat>] = [
                \.m11, \.m12, \.m13, \.m14,
                \.m21, \.m22, \.m23, \.m24,
                \.m31, \.m32, \.m33, \.m34,
                \.m41, \.m42, \.m43, \.m44,
            ]
            for (index, field) in fields.enumerated() {
                var transform = CATransform3DIdentity
                transform[keyPath: field] = .nan
                layer.transform = transform
                #expect(reported.count >= index + 1, "\(field)")
                #expect(CATransform3DEqualToTransform(layer.transform, CATransform3DIdentity), "\(field)")
            }

            layer.transform = CATransform3DIdentity
        }
    }
}
