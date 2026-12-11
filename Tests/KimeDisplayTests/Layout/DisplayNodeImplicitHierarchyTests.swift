import Foundation
@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// Upstream: Tests/ASDisplayNodeImplicitHierarchyTests.mm (managesSubnodes).
// Group: L.

/// Upstream `ASSpecTestDisplayNode`: a node with a state number its layout spec block switches on.
private final class SpecTestDisplayNode: Node {
    nonisolated private let state = Mutex(1)

    /// Simple state identifier to allow control of the current spec inside the layoutProvider. Starts at 1.
    nonisolated var layoutState: Int {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }
}

private let maxRange = SizeRange(
    min: .zero, max: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
)
private let infiniteRange = SizeRange(min: .zero, max: CGSize(width: CGFloat.infinity, height: CGFloat.infinity))

@Suite @MainActor struct DisplayNodeImplicitHierarchyTests {
    // upstream: ASDisplayNodeImplicitHierarchyTests.testFeatureFlag
    @Test func featureFlag() {
        let node = Node()
        #expect(!node.managesSubnodes)

        node.managesSubnodes = true
        #expect(node.managesSubnodes)
    }

    // upstream: ASDisplayNodeImplicitHierarchyTests.testInitialNodeInsertionWithOrdering
    @Test func initialNodeInsertionWithOrdering() {
        let size = CGSize(width: 100, height: 100)

        let node1 = Node()
        let node2 = Node()
        let node3 = Node()
        let node4 = Node()
        let node5 = Node()

        // As we will involve a stack spec we have to give the nodes an intrinsic content size
        for subnode in [node1, node2, node3, node4, node5] {
            subnode.style.preferredSize = size
        }

        let node = SpecTestDisplayNode()
        node.managesSubnodes = true
        node.layoutProvider = { _, _ in
            let absoluteLayout = AbsoluteLayout(children: [node4])

            let stack1 = StackLayout()
            stack1.children = [node1, node2]

            let stack2 = StackLayout()
            stack2.children = [node3, absoluteLayout]

            return AbsoluteLayout(children: [stack1, stack2, node5])
        }

        sizeToFit(node, maxRange)
        node.view.layoutIfNeeded()

        #expect(node.subnodes.count == 5)
        guard node.subnodes.count == 5 else { return }
        #expect(node.subnodes[0] === node1)
        #expect(node.subnodes[1] === node2)
        #expect(node.subnodes[2] === node3)
        #expect(node.subnodes[3] === node4)
        #expect(node.subnodes[4] === node5)
    }

    // upstream: ASDisplayNodeImplicitHierarchyTests.testInitialNodeInsertionWhenEnterPreloadState
    @Test func initialNodeInsertionWhenEnterPreloadState() {
        let size = CGSize(width: 100, height: 100)

        let subnodeCount = 5
        var subnodes: [Node] = []
        for _ in 0..<subnodeCount {
            let subnode = Node()
            // As we will involve a stack spec we have to give the nodes an intrinsic content size
            subnode.style.preferredSize = size
            subnodes.append(subnode)
        }
        let specSubnodes = subnodes

        let node = SpecTestDisplayNode()
        node.hierarchyState = .rangeManaged
        node.managesSubnodes = true
        node.layoutProvider = { _, _ in
            let absoluteLayout = AbsoluteLayout(children: [specSubnodes[3]])

            let stack1 = StackLayout()
            stack1.children = [specSubnodes[0], specSubnodes[1]]

            let stack2 = StackLayout()
            stack2.children = [specSubnodes[2], absoluteLayout]

            return AbsoluteLayout(children: [stack1, stack2, specSubnodes[4]])
        }

        sizeToFit(node, maxRange)
        node.recursivelySetInterfaceState(.preload)

        waitForCATransactionQueue()
        // No premature view allocation
        #expect(!node.isLoaded)
        // Subnodes should be inserted, laid out and entered preload state
        #expect(node.subnodes.count == subnodes.count && zip(node.subnodes, subnodes).allSatisfy { $0 === $1 })
        for subnode in subnodes {
            #expect(subnode.bounds.size == size)
            #expect(subnode.interfaceState.contains(.preload))
        }
    }

    // upstream: ASDisplayNodeImplicitHierarchyTests.testCalculatedLayoutHierarchyTransitions
    @Test func calculatedLayoutHierarchyTransitions() {
        let size = CGSize(width: 100, height: 100)

        let node1 = Node()
        let node2 = Node()
        let node3 = Node()

        node1.debugName = "a"
        node2.debugName = "b"
        node3.debugName = "c"

        // As we will involve a stack spec we have to give the nodes an intrinsic content size
        node1.style.preferredSize = size
        node2.style.preferredSize = size
        node3.style.preferredSize = size

        let node = SpecTestDisplayNode()
        node.managesSubnodes = true
        node.layoutProvider = { weakNode, _ in
            let strongNode = weakNode as! SpecTestDisplayNode
            if strongNode.layoutState == 1 {
                return AbsoluteLayout(children: [node1, node2])
            } else {
                let stackLayout = StackLayout()
                stackLayout.children = [node3, node2]
                return AbsoluteLayout(children: [node1, stackLayout])
            }
        }

        sizeToFit(node, maxRange)
        node.view.layoutIfNeeded()
        #expect(node.subnodes.count == 2)
        guard node.subnodes.count == 2 else { return }
        #expect(node.subnodes[0] === node1)
        #expect(node.subnodes[1] === node2)

        node.layoutState = 2
        node.setNeedsLayout() // After a state change the layout needs to be invalidated
        node.view.layoutIfNeeded() // A new layout pass will trigger the hierarchy transition

        #expect(node.subnodes.count == 3)
        guard node.subnodes.count == 3 else { return }
        #expect(node.subnodes[0] === node1)
        #expect(node.subnodes[1] === node3)
        #expect(node.subnodes[2] === node2)
    }

    // upstream: ASDisplayNodeImplicitHierarchyTests.testLayoutTransitionMeasurementCompletionBlockIsCalledOnMainThread
    @Test func layoutTransitionMeasurementCompletionBlockIsCalledOnMainThread() async {
        let size = CGSize(width: 100, height: 100)

        let displayNode = Node()
        displayNode.style.preferredSize = size

        // Trigger explicit view creation to be able to use the Transition API
        _ = displayNode.view

        // Upstream waited up to 2 s on an XCTestExpectation.
        let calledOnMain = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            displayNode.transitionLayout(sizeRange: infiniteRange, animated: true, measureAsynchronously: true) {
                continuation.resume(returning: Thread.isMainThread)
            }
        }
        #expect(calledOnMain, "Measurement completion block should be called on main thread")
    }

    // upstream: ASDisplayNodeImplicitHierarchyTests.testMeasurementInBackgroundThreadWithLoadedNode
    @Test func measurementInBackgroundThreadWithLoadedNode() async {
        let nodeSize = CGSize(width: 100, height: 100)
        let node1 = Node()
        let node2 = Node()

        let node = SpecTestDisplayNode()
        node.style.preferredSize = nodeSize
        node.managesSubnodes = true
        node.layoutProvider = { weakNode, _ in
            let strongNode = weakNode as! SpecTestDisplayNode
            if strongNode.layoutState == 1 {
                return AbsoluteLayout(children: [node1])
            } else {
                return AbsoluteLayout(children: [node2])
            }
        }

        // Intentionally trigger view creation
        _ = node.view
        _ = node2.view

        // Measurement happens in the background
        await Task.detached {
            sizeToFitAtOrigin(node, infiniteRange)
        }.value

        // Back on the main thread to let the insertion / deletion of subnodes happen: layout on main
        node.setNeedsLayout()
        node.view.layoutIfNeeded()
        #expect(node.subnodes.first === node1)

        // Change state and measure in the background
        await Task.detached {
            node.layoutState = 2
            node.setNeedsLayout()
            sizeToFitAtOrigin(node, infiniteRange)
        }.value

        // Layout on main again
        node.view.layoutIfNeeded()
        #expect(node.subnodes.first === node2)
    }

    // upstream: ASDisplayNodeImplicitHierarchyTests.testTransitionLayoutWithAnimationWithLoadedNodes
    @Test func transitionLayoutWithAnimationWithLoadedNodes() async {
        let nodeSize = CGSize(width: 100, height: 100)
        let node1 = Node()
        let node2 = Node()

        let node = SpecTestDisplayNode()
        node.managesSubnodes = true
        node.style.preferredSize = nodeSize
        node.layoutProvider = { weakNode, _ in
            let strongNode = weakNode as! SpecTestDisplayNode
            if strongNode.layoutState == 1 {
                return AbsoluteLayout(children: [node1])
            } else {
                return AbsoluteLayout(children: [node2])
            }
        }

        // Intentionally trigger view creation
        _ = node1.view
        _ = node2.view

        sizeToFit(node, infiniteRange)
        node.view.layoutIfNeeded()
        #expect(node.subnodes.first === node1)

        node.layoutState = 2
        node.invalidateLayout()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            node.transitionLayout(animated: true, measureAsynchronously: true) {
                // Push this to the next run loop turn to let async insertion / removal of nodes
                // finish before checking.
                DispatchQueue.main.async {
                    continuation.resume()
                }
            }
        }
        #expect(node.subnodes.first === node2)
    }
}
