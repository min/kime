import Foundation
@testable import KimeDisplay
import KimeUITestSupport
import Testing
import UIKit

// Upstream: Tests/ASBridgedPropertiesTests.mm.
//
// Upstream `ASDispatchSyncOnOtherThread` becomes `runOnBackgroundThread` (KimeUITestSupport), which
// blocks the main thread until the background work is done, so the pending-state flush scheduled
// by that work cannot run before the test checks that nothing was applied yet.
//
// Translation notes:
// - Upstream `-waitForMainDispatchQueueToFlush` spun the run loop. A Swift Testing `@MainActor` test
//   body runs as a job on the main dispatch queue, and a run loop spun inside a main-queue job never
//   drains that queue, so the controller's `DispatchQueue.main.async` flush (as upstream's
//   `dispatch_async(dispatch_get_main_queue())`) would never run. The tests that wait are `async`
//   and suspend until a block enqueued on the main queue now has run (FIFO: the flush runs first).
// - Upstream checked the shared controller's global state (`test_isFlushScheduled`). Other suites
//   running in parallel register their own nodes with `PendingStateController.shared`, so the
//   checks are scoped to the test's node (`isRegistered(_:)`), and the suite is serialised.

/// Upstream `ASBridgedPropertiesTestView`: records `setNeedsLayout` / `setNeedsDisplay`.
private final class BridgedPropertiesTestView: UIView {
    private(set) var receivedSetNeedsLayout = false
    private(set) var setNeedsDisplayCount = 0

    override func setNeedsLayout() {
        receivedSetNeedsLayout = true
        super.setNeedsLayout()
    }

    override func setNeedsDisplay() {
        setNeedsDisplayCount += 1
        super.setNeedsDisplay()
    }
}

/// Stands in for upstream's `ASCellNode` (KimeLists, not available here): cell nodes override the
/// root size-invalidation hook, which is what `setNeedsLayout` from the background reaches.
private final class BridgedPropertiesRootInvalidatingNode: Node {
    let invalidations = Counter()

    override func rootNodeDidInvalidateSize() {
        invalidations.increment()
        super.rootNodeDidInvalidateSize()
    }
}

/// Upstream `-waitForMainDispatchQueueToFlush`: suspends until a block enqueued on the main queue
/// now has run (see the translation notes for why this does not spin the run loop).
@MainActor private func waitForMainDispatchQueueToFlush() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        DispatchQueue.main.async { continuation.resume() }
    }
}

/// Upstream `ASDisplayNodeGetPendingState(node).hasChanges`.
private func pendingStateHasChanges(_ node: Node) -> Bool {
    node.withLock { node.storage._pendingViewState.hasChanges }
}

@Suite(.serialized) @MainActor struct BridgedPropertiesTests {
    // upstream: ASBridgedPropertiesTests.testTheresASharedInstance
    @Test func theresASharedInstance() {
        let shared: PendingStateController? = PendingStateController.shared
        #expect(shared != nil)
        #expect(PendingStateController.shared === PendingStateController.shared)
    }

    // upstream: ASBridgedPropertiesTests.DISABLED_testThatDirtyNodesAreNotRetained
    // Dropped: disabled upstream (flaky); Kime's PendingStateController documents that it holds
    // registered nodes strongly until flushed.

    // upstream: ASBridgedPropertiesTests.testThatSettingABridgedViewPropertyInBackgroundGetsFlushedOnNextRunLoop
    @Test func settingABridgedViewPropertyInBackgroundGetsFlushedOnNextRunLoop() async {
        let node = Node()
        _ = node.view
        #expect(node.alpha == 1)
        runOnBackgroundThread {
            node.alpha = 0
        }
        #expect(node.alpha == 1)
        await waitForMainDispatchQueueToFlush()
        #expect(node.alpha == 0)
    }

    // upstream: ASBridgedPropertiesTests.testThatSettingABridgedLayerPropertyInBackgroundGetsFlushedOnNextRunLoop
    @Test func settingABridgedLayerPropertyInBackgroundGetsFlushedOnNextRunLoop() async {
        let node = Node()
        _ = node.view
        #expect(node.shadowOpacity == 0)
        runOnBackgroundThread {
            node.shadowOpacity = 1
        }
        #expect(node.shadowOpacity == 0)
        await waitForMainDispatchQueueToFlush()
        #expect(node.shadowOpacity == 1)
    }

    // upstream: ASBridgedPropertiesTests.testThatReadingABridgedViewPropertyInBackgroundThrowsAnException
    // Dropped: reading a bridged property of a loaded node off main fails the thread-affinity
    // assertion, which traps; untestable without exit tests.

    // upstream: ASBridgedPropertiesTests.testThatReadingABridgedLayerPropertyInBackgroundThrowsAnException
    // Dropped: traps (thread-affinity assertion); untestable without exit tests.

    // upstream: ASBridgedPropertiesTests.testThatSettingTintColorSetNeedsDisplayOnView
    @Test func settingTintColorSetNeedsDisplayOnView() throws {
        let controller = PendingStateController.shared

        let node = Node(viewClass: BridgedPropertiesTestView.self)
        let view = try #require(node.view as? BridgedPropertiesTestView)
        let initialSetNeedsDisplayCount = view.setNeedsDisplayCount

        #expect(initialSetNeedsDisplayCount == 1)

        runOnBackgroundThread {
            node.tintColor = .orange
        }
        #expect(view.tintColor != UIColor.orange)
        #expect(view.setNeedsDisplayCount == initialSetNeedsDisplayCount)
        controller.flush()
        #expect(view.tintColor == UIColor.orange)
        #expect(view.setNeedsDisplayCount == initialSetNeedsDisplayCount + 1)
    }

    // upstream: ASBridgedPropertiesTests.testThatManuallyFlushingTheSyncControllerImmediatelyAppliesChanges
    // (`test_isFlushScheduled` → `hasChanges`.)
    @Test func manuallyFlushingTheSyncControllerImmediatelyAppliesChanges() {
        let controller = PendingStateController.shared
        let node = Node()
        _ = node.view
        #expect(node.alpha == 1)
        runOnBackgroundThread {
            node.alpha = 0
        }
        #expect(node.alpha == 1)
        controller.flush()
        #expect(node.alpha == 0)
        #expect(!controller.isRegistered(node))
    }

    // upstream: ASBridgedPropertiesTests.testThatFlushingTheControllerInBackgroundThrows
    // Dropped: `PendingStateController.flush()` is `@MainActor`, so flushing off main does not compile.

    // upstream: ASBridgedPropertiesTests.testThatSettingABridgedPropertyOnMainThreadPassesDirectlyToView
    @Test func settingABridgedPropertyOnMainThreadPassesDirectlyToView() {
        let controller = PendingStateController.shared
        let node = Node()
        #expect(!pendingStateHasChanges(node))
        _ = node.view
        #expect(node.alpha == 1)
        node.alpha = 0
        #expect(node.view.alpha == 0)
        #expect(node.alpha == 0)
        #expect(!pendingStateHasChanges(node))
        #expect(!controller.isRegistered(node))
    }

    // upstream: ASBridgedPropertiesTests.testThatCallingSetNeedsLayoutFromBackgroundCausesItToHappenLater
    @Test func callingSetNeedsLayoutFromBackgroundCausesItToHappenLater() async throws {
        let node = Node(viewClass: BridgedPropertiesTestView.self)
        let view = try #require(node.view as? BridgedPropertiesTestView)
        #expect(!view.receivedSetNeedsLayout)
        runOnBackgroundThread {
            node.setNeedsLayout()
        }
        #expect(!view.receivedSetNeedsLayout)
        await waitForMainDispatchQueueToFlush()
        #expect(view.receivedSetNeedsLayout)
    }

    // upstream: ASBridgedPropertiesTests.testThatCallingSetNeedsLayoutOnACellNodeFromBackgroundIsSafe
    // Adapted: ASCellNode (KimeLists) is replaced by a node overriding `rootNodeDidInvalidateSize()`,
    // the hook cell nodes override; the call must complete without trapping.
    @Test func callingSetNeedsLayoutOnACellNodeFromBackgroundIsSafe() async {
        let node = BridgedPropertiesRootInvalidatingNode()
        _ = node.view
        runOnBackgroundThread {
            node.setNeedsLayout()
        }
        await waitForMainDispatchQueueToFlush()
    }

    // upstream: ASBridgedPropertiesTests.testThatCallingSetNeedsDisplayFromBackgroundCausesItToHappenLater
    @Test func callingSetNeedsDisplayFromBackgroundCausesItToHappenLater() async {
        let node = Node()
        node.layer.displayIfNeeded()
        #expect(!node.layer.needsDisplay())
        runOnBackgroundThread {
            node.setNeedsDisplay()
        }
        #expect(!node.layer.needsDisplay())
        await waitForMainDispatchQueueToFlush()
        #expect(node.layer.needsDisplay())
    }
}
