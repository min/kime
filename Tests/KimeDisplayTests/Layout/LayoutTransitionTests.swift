import Foundation
@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// New tests for the layout transition API (upstream ASDisplayNode+Layout.mm "Layout Transition",
// _ASTransitionContext, ASLayoutTransition), including the Swift-only async variant.
// Group: L.

/// A node whose layout spec is a horizontal stack of the nodes listed for its current state, and
/// which records the transition hooks.
private final class TransitionTestNode: Node {
    /// The children of the stack for each state.
    nonisolated let childrenByState: [Int: [Node]]
    nonisolated private let stateStorage = Mutex(1)
    /// (LayoutElementContext.transitionID, node.transitionID) observed by each layout spec evaluation.
    nonisolated let observedTransitionIDs = CallRecorder<(context: Int32, node: Int32)>()
    nonisolated let didCompleteCount = Counter()
    nonisolated let animateCount = Counter()

    /// Optional hook called on the layout thread during `layout(sizeRange:)`.
    nonisolated private let layoutHookStorage = Mutex<(@Sendable () -> Void)?>(nil)

    /// When true, `animateLayoutTransition` keeps the context and does not complete it.
    var capturesAnimation = false
    var capturedContext: (any ContextTransitioning)?
    var subnodesDuringAnimation: [Node] = []
    var supernodeOfRemovedNodesDuringAnimation: [Node?] = []

    nonisolated init(childrenByState: [Int: [Node]]) {
        self.childrenByState = childrenByState
        super.init()
        managesSubnodes = true
    }

    nonisolated var state: Int {
        get { stateStorage.withLock { $0 } }
        set { stateStorage.withLock { $0 = newValue } }
    }

    nonisolated var onMeasureLayout: (@Sendable () -> Void)? {
        get { layoutHookStorage.withLock { $0 } }
        set { layoutHookStorage.withLock { $0 = newValue } }
    }

    override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        onMeasureLayout?()
        observedTransitionIDs.append((LayoutElementContext.transitionID, transitionID.load(ordering: .relaxed)))
        return StackLayout(direction: .horizontal, children: childrenByState[state] ?? [])
    }

    override func animateLayoutTransition(context: any ContextTransitioning) {
        animateCount.increment()
        if capturesAnimation {
            capturedContext = context
            subnodesDuringAnimation = subnodes
            supernodeOfRemovedNodesDuringAnimation = context.removedSubnodes.map(\.supernode)
        } else {
            super.animateLayoutTransition(context: context)
        }
    }

    override func didCompleteLayoutTransition(context: any ContextTransitioning) {
        didCompleteCount.increment()
        super.didCompleteLayoutTransition(context: context)
    }
}

private func leaf(_ name: String) -> Node {
    let node = Node()
    node.debugName = name
    node.style.preferredSize = CGSize(width: 10, height: 10)
    return node
}

private func identical(_ lhs: [Node], _ rhs: [Node]) -> Bool {
    lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { $0 === $1 }
}

private let firstRange = SizeRange(min: .zero, max: CGSize(width: 100, height: 100))
private let secondRange = SizeRange(min: .zero, max: CGSize(width: 200, height: 100))

@Suite @MainActor struct LayoutTransitionTests {
    let a = leaf("a")
    let b = leaf("b")
    let c = leaf("c")
    let d = leaf("d")

    /// State 1: [a, b]; state 2: [b, c]; state 3: [d].
    private func makeNode() -> TransitionTestNode {
        let node = TransitionTestNode(childrenByState: [1: [a, b], 2: [b, c], 3: [d]])
        sizeToFit(node, firstRange)
        node.view.layoutIfNeeded()
        return node
    }

    // new: a non-animated transition inserts and removes subnodes to match the new spec, applies
    // the new layout and calls didCompleteLayoutTransition once
    @Test func nonAnimatedTransitionUpdatesSubnodes() async {
        let node = makeNode()
        #expect(identical(node.subnodes, [a, b]))

        node.state = 2
        node.transitionLayout(sizeRange: secondRange, animated: false, measureAsynchronously: false)
        await waitUntil { node.didCompleteCount.count == 1 }

        #expect(identical(node.subnodes, [b, c]))
        #expect(a.supernode == nil)
        #expect(c.supernode === node)
        #expect(node.didCompleteCount.count == 1)
        #expect(node.animateCount.count == 1)
        #expect(node.measuredSizeRange == secondRange)
        #expect(node.measuredLayout?.sublayouts.map(\.elementID) == [b, c].map(ObjectIdentifier.init))
        #expect(!node.isTransitioningLayout)
    }

    // new: an animated transition hands animateLayoutTransition a context describing both sides;
    // new subnodes are inserted before it runs, and removals wait for completeTransition
    @Test func animatedTransitionContext() async throws {
        let node = makeNode()
        node.capturesAnimation = true
        let fromLayout = try #require(node.measuredLayout)

        node.state = 2
        node.transitionLayout(sizeRange: secondRange, animated: true, measureAsynchronously: false)
        await waitUntil { node.capturedContext != nil }
        let context = try #require(node.capturedContext)

        #expect(context.isAnimated)
        #expect(identical(context.insertedSubnodes, [c]))
        #expect(identical(context.removedSubnodes, [a]))
        #expect(identical(context.subnodes(key: .from), [a, b]))
        #expect(identical(context.subnodes(key: .to), [b, c]))

        // Inserted nodes are in the hierarchy during the animation; removed ones are still there too.
        #expect(node.subnodesDuringAnimation.contains { $0 === c })
        #expect(node.supernodeOfRemovedNodesDuringAnimation.count == 1)
        #expect(node.supernodeOfRemovedNodesDuringAnimation.first.flatMap(\.self) === node)
        #expect(a.supernode === node)
        #expect(node.didCompleteCount.count == 0)

        // Frames: a horizontal stack of 10 x 10 leaves.
        #expect(context.initialFrame(node: a) == CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(context.initialFrame(node: b) == CGRect(x: 10, y: 0, width: 10, height: 10))
        #expect(context.initialFrame(node: c).isNull)
        #expect(context.finalFrame(node: b) == CGRect(x: 0, y: 0, width: 10, height: 10))
        #expect(context.finalFrame(node: c) == CGRect(x: 10, y: 0, width: 10, height: 10))
        #expect(context.finalFrame(node: a).isNull)

        #expect(context.layout(key: .from) == fromLayout)
        #expect(context.sizeRange(key: .from) == firstRange)
        #expect(context.sizeRange(key: .to) == secondRange)
        let toLayout = context.layout(key: .to)

        context.complete(didComplete: true)

        #expect(a.supernode == nil)
        #expect(identical(node.subnodes, [b, c]))
        #expect(node.didCompleteCount.count == 1)
        #expect(toLayout == node.measuredLayout)
    }

    // new: a transition started before an earlier one was applied supersedes it: the earlier
    // measurementCompletion never runs and the newer layout wins
    @Test func newerTransitionCancelsEarlierOne() async {
        let node = makeNode()
        let firstCompletions = Counter()
        let secondCompletions = Counter()

        // Both start in the same main-actor turn, so the first cannot be applied before the second
        // starts, whether or not its background measurement has finished.
        node.state = 2
        node.transitionLayout(sizeRange: secondRange, animated: false, measureAsynchronously: true) {
            firstCompletions.increment()
        }
        node.state = 3
        node.transitionLayout(sizeRange: secondRange, animated: false, measureAsynchronously: true) {
            secondCompletions.increment()
        }

        await waitUntil { secondCompletions.count == 1 && node.didCompleteCount.count == 1 }
        #expect(secondCompletions.count == 1)
        #expect(firstCompletions.count == 0)
        #expect(identical(node.subnodes, [d]))
        #expect(node.didCompleteCount.count == 1)
    }

    // new: the async variant of a superseded transition returns false; the newer one returns true
    @Test func asyncTransitionSupersededReturnsFalse() async {
        let node = makeNode()

        // Both tasks are enqueued on the main actor in this turn, so the second starts before the
        // first can come back from its off-main measurement to apply its layout. (The first may
        // measure state 2 or 3; its result is discarded either way.)
        let first = Task {
            node.state = 2
            return await node.transitionLayout(sizeRange: secondRange, animated: false)
        }
        let second = Task {
            node.state = 3
            return await node.transitionLayout(sizeRange: secondRange, animated: false)
        }

        let firstResult = await first.value
        let secondResult = await second.value
        #expect(!firstResult)
        #expect(secondResult)
        #expect(identical(node.subnodes, [d]))
    }

    // new: cancelLayoutTransition discards an in-flight transition's measurement
    @Test func cancelLayoutTransition() {
        let node = makeNode()
        let completions = Counter()

        node.state = 2
        node.transitionLayout(sizeRange: secondRange, animated: false, measureAsynchronously: true) {
            completions.increment()
        }
        #expect(node.isTransitioningLayout)
        node.cancelLayoutTransition()
        #expect(!node.isTransitioningLayout)

        // Absence of an effect: give the background measurement time to finish and post to main.
        runRunLoop(for: 0.5)
        #expect(completions.count == 0)
        #expect(node.didCompleteCount.count == 0)
        #expect(identical(node.subnodes, [a, b]))
    }

    // new: the async transition returns true once the transition completed
    @Test func asyncTransitionReturnsTrueOnCompletion() async {
        let node = makeNode()

        node.state = 2
        let didComplete = await node.transitionLayout(sizeRange: secondRange, animated: false)

        #expect(didComplete)
        #expect(identical(node.subnodes, [b, c]))
        #expect(node.didCompleteCount.count == 1)
        #expect(node.measuredSizeRange == secondRange)
    }

    // new: the async transition without a size range re-measures with the current constrained size
    @Test func asyncTransitionWithoutSizeRangeUsesCurrentConstraints() async {
        let node = makeNode()

        node.state = 2
        let didComplete = await node.transitionLayout(animated: false)

        #expect(didComplete)
        #expect(identical(node.subnodes, [b, c]))
        #expect(node.measuredSizeRange == firstRange)
    }

    // new: cancelling the task of an async transition cancels the transition and returns false
    @Test func cancellingAsyncTransitionTaskReturnsFalse() async {
        let node = makeNode()
        let taskBox = Mutex<Task<Bool, Never>?>(nil)
        node.onMeasureLayout = {
            taskBox.withLock { $0 }?.cancel()
        }

        node.state = 2
        let task = Task { await node.transitionLayout(sizeRange: secondRange, animated: false) }
        taskBox.withLock { $0 = task }

        let didComplete = await task.value
        node.onMeasureLayout = nil
        #expect(!didComplete)
        #expect(!node.isTransitioningLayout)
        #expect(node.didCompleteCount.count == 0)
        #expect(identical(node.subnodes, [a, b]))
    }

    // new: LayoutElementContext.transitionID is the transition's id while its measurement runs
    // (task-local), and is not set outside it
    @Test func transitionIDIsSetDuringTransitionMeasurement() async throws {
        let node = makeNode()
        node.observedTransitionIDs.removeAll()

        // Outside a transition, on a fresh task: no transition id.
        await Task.detached {
            _ = node.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: 50, height: 50)))
        }.value
        let outside = try #require(node.observedTransitionIDs.values.last)
        #expect(outside.context == LayoutElementContext.invalidTransitionID)

        node.observedTransitionIDs.removeAll()
        node.state = 2
        let didComplete = await node.transitionLayout(sizeRange: secondRange, animated: false)
        #expect(didComplete)

        let observed = node.observedTransitionIDs.values
        #expect(!observed.isEmpty)
        for ids in observed {
            #expect(ids.context != LayoutElementContext.invalidTransitionID)
            #expect(ids.context == ids.node, "the context carries the node's current transition id")
        }
        // The task-local does not leak out of the transition.
        #expect(LayoutElementContext.transitionID == LayoutElementContext.invalidTransitionID)
    }

    // new: the synchronous transition API also measures under the transition's id
    @Test func transitionIDIsSetDuringSynchronousTransitionMeasurement() {
        let node = makeNode()
        node.observedTransitionIDs.removeAll()

        node.state = 2
        node.transitionLayout(sizeRange: secondRange, animated: false, measureAsynchronously: false)

        let observed = node.observedTransitionIDs.values
        #expect(!observed.isEmpty)
        for ids in observed {
            #expect(ids.context != LayoutElementContext.invalidTransitionID)
            #expect(ids.context == ids.node)
        }
    }
}
