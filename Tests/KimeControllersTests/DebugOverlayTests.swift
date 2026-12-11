@testable import KimeControllers
import KimeData
import KimeDisplay
import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

// New suite: the debug overlays' switches and the range overlay (upstream AsyncDisplayKit+Debug had
// no tests). Geometry expectations are computed by hand from upstream's formulas in
// -[_ASRangeDebugOverlayView updateRangeController:…], -[_ASRangeDebugBarView layoutSubviews],
// layoutToFitAllBarsExcept: and rangeDebugOverlayWasPanned:. The switches are process-wide, so the
// suite is serialized and every test restores them.

@Suite("DebugOverlayTests", .serialized)
@MainActor struct DebugOverlayTests {
    // MARK: Switches

    // new: the image-scaling switch forwards to ImageNode
    @Test func imageScalingSwitchForwardsToImageNode() {
        defer { DebugOverlays.showsImageScalingOverlay = false }
        #expect(!DebugOverlays.showsImageScalingOverlay)
        DebugOverlays.showsImageScalingOverlay = true
        #expect(ImageNode.showsImageScalingOverlay)
        ImageNode.showsImageScalingOverlay = false
        #expect(!DebugOverlays.showsImageScalingOverlay)
    }

    // new: the hit-test switch forwards to ControlNode
    @Test func hitTestSwitchForwardsToControlNode() {
        defer { DebugOverlays.showsHitTestOverlay = false }
        #expect(!DebugOverlays.showsHitTestOverlay)
        DebugOverlays.showsHitTestOverlay = true
        #expect(ControlNode.showsHitTestOverlay)
        ControlNode.showsHitTestOverlay = false
        #expect(!DebugOverlays.showsHitTestOverlay)
    }

    // new: the range overlay exists only while its switch is on, in the given window
    @Test func rangeOverlaySwitchCreatesAndRemovesOverlay() {
        defer { DebugOverlays.showsRangeOverlay = false }
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        #expect(!DebugOverlays.showsRangeOverlay)
        #expect(RangeDebugOverlayView.sharedIfEnabled(in: window) == nil)

        DebugOverlays.showsRangeOverlay = true
        let overlay = RangeDebugOverlayView.sharedIfEnabled(in: window)
        #expect(overlay != nil)
        #expect(overlay?.superview === window)
        #expect(RangeDebugOverlayView.sharedIfEnabled(in: window) === overlay)
        #expect(overlay?.frame == RangeDebugOverlayLayout.initialFrame(windowSize: window.bounds.size))

        DebugOverlays.showsRangeOverlay = false
        #expect(RangeDebugOverlayView.shared == nil)
        #expect(overlay?.superview == nil)
    }

    // new: the tips switch starts and stops the shared tips controller
    @Test func tipsSwitchStartsAndStopsController() {
        defer { DebugOverlays.showsTips = false }
        #expect(!DebugOverlays.showsTips)
        DebugOverlays.showsTips = true
        #expect(DebugTipsController.shared.isRunning)
        DebugOverlays.showsTips = false
        #expect(!DebugTipsController.shared.isRunning)
        #expect(DebugTipsController.shared.tipWindow == nil)
    }

    // MARK: Range bar metrics

    // new: vertical scrolling with the default full-mode tuning: preload is the largest range
    @Test func barMetricsVerticalPreloadLarger() {
        let update = RangeDebugUpdate(
            scrollableDirections: .vertical,
            scrollDirection: .down,
            rangeMode: .full,
            displayTuningParameters: RangeTuningParameters(leadingBufferScreenfuls: 1, trailingBufferScreenfuls: 0.5),
            preloadTuningParameters: RangeTuningParameters(leadingBufferScreenfuls: 2.5, trailingBufferScreenfuls: 1.5),
            interfaceState: .inHierarchy
        )
        let metrics = RangeDebugBarMetrics(update: update, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        // visible 100, display 100 + 100 + 50 = 250, preload 100 + 250 + 150 = 500.
        #expect(metrics.visibleRatio == 0.2)
        #expect(metrics.displayRatio == 0.5)
        #expect(metrics.preloadRatio == 1)
        #expect(abs(metrics.leadingDisplayRatio - 2.0 / 3.0) < 1e-9)
        #expect(metrics.leadingPreloadRatio == 0.625)
        #expect(metrics.scrollDirection == .down)
    }

    // new: horizontal scrolling where the display range is larger than the preload range
    @Test func barMetricsHorizontalDisplayLarger() {
        let update = RangeDebugUpdate(
            scrollableDirections: .horizontal,
            scrollDirection: .right,
            rangeMode: .full,
            displayTuningParameters: RangeTuningParameters(leadingBufferScreenfuls: 2, trailingBufferScreenfuls: 2),
            preloadTuningParameters: RangeTuningParameters(leadingBufferScreenfuls: 1, trailingBufferScreenfuls: 0),
            interfaceState: .inHierarchy
        )
        let metrics = RangeDebugBarMetrics(update: update, bounds: CGRect(x: 0, y: 0, width: 200, height: 50))
        // visible 200, display 200 + 400 + 400 = 1000, preload 200 + 200 = 400.
        #expect(metrics.visibleRatio == 0.2)
        #expect(metrics.displayRatio == 1)
        #expect(metrics.preloadRatio == 0.4)
        #expect(metrics.leadingDisplayRatio == 0.5)
        #expect(metrics.leadingPreloadRatio == 1)
    }

    // new: zero tuning gives equal ranges (display counts as the larger) and zero leading ratios
    @Test func barMetricsZeroTuning() {
        let update = RangeDebugUpdate(
            scrollableDirections: .vertical,
            scrollDirection: .up,
            rangeMode: .visibleOnly,
            displayTuningParameters: .zero,
            preloadTuningParameters: .zero,
            interfaceState: .inHierarchy
        )
        let metrics = RangeDebugBarMetrics(update: update, bounds: CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(metrics.visibleRatio == 1)
        #expect(metrics.displayRatio == 1)
        #expect(metrics.preloadRatio == 1)
        #expect(metrics.leadingDisplayRatio == 0)
        #expect(metrics.leadingPreloadRatio == 0)
    }

    // new: range rectangles when scrolling down (ranges lead towards the trailing side)
    @Test func rangeFramesScrollingDown() {
        let metrics = RangeDebugBarMetrics(
            visibleRatio: 0.2, displayRatio: 0.5, preloadRatio: 1,
            leadingDisplayRatio: 2.0 / 3.0, leadingPreloadRatio: 0.625, scrollDirection: .down
        )
        let frames = metrics.rangeFrames(barWidth: 320, originY: 12)
        // Usable width 300: visible 60, display 150, preload 300.
        // visiblePoint = (300 - 60) * (1 - 0.625) = 90; displayPoint = 90 - (150 - 60) * (1 - 2/3) = 60.
        #expect(abs(frames.visible.minX - 100) < 1e-9)
        #expect(frames.visible.width == 60)
        #expect(abs(frames.display.minX - 70) < 1e-9)
        #expect(frames.display.width == 150)
        #expect(frames.preload == CGRect(x: 10, y: 12, width: 300, height: 9))
        #expect(frames.visible.minY == 12)
        #expect(frames.visible.height == 9)
    }

    // new: range rectangles when scrolling up (ranges lead towards the leading side)
    @Test func rangeFramesScrollingUp() {
        let metrics = RangeDebugBarMetrics(
            visibleRatio: 0.2, displayRatio: 0.5, preloadRatio: 1,
            leadingDisplayRatio: 2.0 / 3.0, leadingPreloadRatio: 0.625, scrollDirection: .up
        )
        let frames = metrics.rangeFrames(barWidth: 320, originY: 0)
        // visiblePoint = 240 * 0.625 = 150; displayPoint = 150 - 90 * 2/3 = 90.
        #expect(abs(frames.visible.minX - 160) < 1e-9)
        #expect(abs(frames.display.minX - 100) < 1e-9)
        #expect(frames.preload.minX == 10)
    }

    // new: with the display range larger, the preload rectangle is offset instead of the display one
    @Test func rangeFramesDisplayLarger() {
        let metrics = RangeDebugBarMetrics(
            visibleRatio: 0.2, displayRatio: 1, preloadRatio: 0.4,
            leadingDisplayRatio: 0.5, leadingPreloadRatio: 1, scrollDirection: .right
        )
        let frames = metrics.rangeFrames(barWidth: 220, originY: 0)
        // Usable 200: visible 40, display 200, preload 80.
        // visiblePoint = (200 - 40) * (1 - 0.5) = 80; preloadPoint = 80 - (80 - 40) * (1 - 1) = 80.
        #expect(frames.visible.minX == 90)
        #expect(frames.display.minX == 10)
        #expect(frames.preload.minX == 90)
        #expect(frames.preload.width == 80)
    }

    // MARK: Overlay geometry

    // new: initial frame is a third of the window, bottom-trailing, zero height
    @Test func overlayInitialFrame() {
        let frame = RangeDebugOverlayLayout.initialFrame(windowSize: CGSize(width: 300, height: 600))
        #expect(frame == CGRect(x: 190, y: 590, width: 100, height: 0))
    }

    // new: the overlay grows upwards by one bar thickness per visible bar
    @Test func overlayFrameGrowsUpwards() {
        let frame = RangeDebugOverlayLayout.overlayFrame(
            current: CGRect(x: 190, y: 590, width: 100, height: 0), visibleBarCount: 2
        )
        #expect(frame == CGRect(x: 190, y: 542, width: 100, height: 48))
        let shrunk = RangeDebugOverlayLayout.overlayFrame(current: frame, visibleBarCount: 1)
        #expect(shrunk == CGRect(x: 190, y: 566, width: 100, height: 24))
    }

    // new: dragging is clamped so 40 pt of the overlay stay inside the window
    @Test func panIsClamped() {
        let overlaySize = CGSize(width: 100, height: 48)
        let windowSize = CGSize(width: 300, height: 600)
        let right = RangeDebugOverlayLayout.clampedCenter(
            CGPoint(x: 150, y: 300), translation: CGPoint(x: 500, y: 0), overlaySize: overlaySize,
            superviewSize: windowSize
        )
        #expect(right == CGPoint(x: 310, y: 300))
        let up = RangeDebugOverlayLayout.clampedCenter(
            CGPoint(x: 150, y: 300), translation: CGPoint(x: 0, y: -1000), overlaySize: overlaySize,
            superviewSize: windowSize
        )
        #expect(up == CGPoint(x: 150, y: 16))
        let inside = RangeDebugOverlayLayout.clampedCenter(
            CGPoint(x: 150, y: 300), translation: CGPoint(x: 10, y: 20), overlaySize: overlaySize,
            superviewSize: windowSize
        )
        #expect(inside == CGPoint(x: 160, y: 320))
    }

    // MARK: Overlay bars

    // new: one bar per range controller; updates set its metrics
    @Test func barsAreAddedOnceAndUpdated() throws {
        defer { DebugOverlays.showsRangeOverlay = false }
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        DebugOverlays.showsRangeOverlay = true
        let overlay = try #require(RangeDebugOverlayView.sharedIfEnabled(in: window))
        let source = FakeRangeDebugSource(name: "Feed", interfaceState: .inHierarchy)

        overlay.addRangeController(source)
        overlay.addRangeController(source)
        #expect(overlay.bars.count == 1)
        #expect(overlay.bar(for: source)?.source === source)

        let update = RangeDebugUpdate(
            scrollableDirections: .vertical, scrollDirection: .down, rangeMode: .full,
            displayTuningParameters: RangeTuningParameters(leadingBufferScreenfuls: 1, trailingBufferScreenfuls: 0.5),
            preloadTuningParameters: RangeTuningParameters(leadingBufferScreenfuls: 2.5, trailingBufferScreenfuls: 1.5),
            interfaceState: .inHierarchy
        )
        overlay.updateRangeController(source, with: update)
        let expected = RangeDebugBarMetrics(update: update, bounds: overlay.bounds)
        #expect(overlay.bar(for: source)?.metrics == expected)
    }

    // new: bars of invisible lists fade out and do not take space; visible ones stack from the bottom
    @Test func invisibleListsFadeOut() {
        defer { DebugOverlays.showsRangeOverlay = false }
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        DebugOverlays.showsRangeOverlay = true
        guard let overlay = RangeDebugOverlayView.sharedIfEnabled(in: window) else {
            Issue.record("no overlay")
            return
        }
        let visible = FakeRangeDebugSource(name: "Visible", interfaceState: .inHierarchy)
        let hidden = FakeRangeDebugSource(name: "Hidden", interfaceState: [.preload])
        overlay.addRangeController(visible)
        overlay.addRangeController(hidden)

        overlay.layoutToFitAllBars(except: 0)

        #expect(overlay.bar(for: visible)?.alpha == 1)
        #expect(overlay.bar(for: hidden)?.alpha == 0)
        #expect(overlay.frame.height == RangeDebugOverlayLayout.barThickness)
    }

    // new: a bar whose range controller is gone is marked for removal and removed once faded
    @Test func barsOfDeallocatedControllersAreRemoved() {
        defer { DebugOverlays.showsRangeOverlay = false }
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        DebugOverlays.showsRangeOverlay = true
        guard let overlay = RangeDebugOverlayView.sharedIfEnabled(in: window) else {
            Issue.record("no overlay")
            return
        }
        let survivor = FakeRangeDebugSource(name: "Survivor", interfaceState: .inHierarchy)
        overlay.addRangeController(survivor)
        do {
            let doomed = FakeRangeDebugSource(name: "Doomed", interfaceState: .inHierarchy)
            overlay.addRangeController(doomed)
        }
        let update = RangeDebugUpdate(
            scrollableDirections: .vertical, scrollDirection: .down, rangeMode: .full,
            displayTuningParameters: .zero, preloadTuningParameters: .zero, interfaceState: .inHierarchy
        )
        overlay.updateRangeController(survivor, with: update)
        #expect(overlay.bars.contains { $0.source == nil && $0.destroyOnLayout })

        overlay.layoutToFitAllBars(except: 0) // fades out
        overlay.layoutToFitAllBars(except: 0) // removes
        #expect(overlay.bars.count == 1)
        #expect(overlay.bars.first?.source === survivor)
    }

    // new: the bar shows the source's name after layout
    @Test func barShowsSourceName() {
        let source = FakeRangeDebugSource(name: "Photos", interfaceState: .inHierarchy)
        let bar = RangeDebugBarNode()
        bar.source = source
        bar.frame = CGRect(x: 0, y: 0, width: 100, height: 24)
        bar.layout()
        #expect(bar.debugString == "Photos")
        #expect(bar.titleNode.attributedText?.string == "Photos")
    }
}

/// A range controller stand-in for the overlay.
@MainActor final class FakeRangeDebugSource: RangeDebugSource {
    var rangeDebugName: String
    var rangeDebugInterfaceState: InterfaceState

    init(name: String, interfaceState: InterfaceState) {
        rangeDebugName = name
        rangeDebugInterfaceState = interfaceState
    }
}
