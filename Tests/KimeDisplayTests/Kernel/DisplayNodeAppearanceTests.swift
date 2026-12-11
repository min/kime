@testable import KimeDisplay
import KimeUITestSupport
import Testing
import UIKit

// Upstream: Tests/ASDisplayNodeAppearanceTests.mm.
//
// Upstream swizzled `-[ASDisplayNode willEnterHierarchy]` / `didExitHierarchy` to count calls per
// node. Swizzling becomes injection: the nodes under test are `AppearanceCountingNode`s whose
// overrides count the calls before calling super (the same prologue the swizzle added).

/// Counts `willEnterHierarchy` / `didExitHierarchy` calls (replaces upstream's swizzled prologue).
private final class AppearanceCountingNode: Node {
    var willEnterHierarchyCount = 0
    var didExitHierarchyCount = 0

    override func willEnterHierarchy() {
        willEnterHierarchyCount += 1
        super.willEnterHierarchy()
    }

    override func didExitHierarchy() {
        didExitHierarchyCount += 1
        super.didExitHierarchy()
    }
}

/// Upstream `DeclareNodeNamed`.
private func countingNode(_ name: String) -> AppearanceCountingNode {
    let node = AppearanceCountingNode()
    node.debugName = name
    return node
}

/// A key, visible window (upstream `[[UIWindow alloc] initWithFrame:CGRectZero]` + `makeKeyAndVisible`).
@MainActor private func makeVisibleWindow() -> UIWindow {
    let window = makeTestWindow(frame: .zero)
    window.makeKeyAndVisible()
    return window
}

@Suite @MainActor struct DisplayNodeAppearanceTests {
    // upstream: ASDisplayNodeAppearanceTests.testAppearanceMethodsCalledWithRootNodeInWindowLayer
    @Test func appearanceMethodsCalledWithRootNodeInWindowLayer() {
        checkAppearanceMethodsCalledWithRootNodeInWindow(layerBacked: true)
    }

    // upstream: ASDisplayNodeAppearanceTests.testAppearanceMethodsCalledWithRootNodeInWindowView
    @Test func appearanceMethodsCalledWithRootNodeInWindowView() {
        checkAppearanceMethodsCalledWithRootNodeInWindow(layerBacked: false)
    }

    private func checkAppearanceMethodsCalledWithRootNodeInWindow(layerBacked: Bool) {
        // Node visibility does not change when modifying a hierarchy that is not in a window, so
        // create one and add the superview to it.
        let window = makeVisibleWindow()

        let n = countingNode("n")
        let superviewNode = Node()
        superviewNode.debugName = "superview"
        let superview = superviewNode.view

        n.isLayerBacked = layerBacked

        if layerBacked {
            superview.layer.addSublayer(n.layer)
        } else {
            superview.addSubview(n.view)
        }

        #expect(n.willEnterHierarchyCount == 0, "willEnterHierarchy erroneously called")
        #expect(n.didExitHierarchyCount == 0, "didExitHierarchy erroneously called")

        window.addSubview(superview)
        #expect(n.willEnterHierarchyCount == 1, "willEnterHierarchy not called when node's view added to hierarchy")
        #expect(n.didExitHierarchyCount == 0, "didExitHierarchy erroneously called")

        #expect(n.isInHierarchy, "Node should be visible")

        if layerBacked {
            n.layer.removeFromSuperlayer()
        } else {
            n.view.removeFromSuperview()
        }

        #expect(!n.isInHierarchy, "Node should be not visible")

        #expect(n.willEnterHierarchyCount == 1, "willEnterHierarchy not called when node's view added to hierarchy")
        #expect(n.didExitHierarchyCount == 1, "didExitHierarchy erroneously called")
    }

    private func checkManualAppearance(viewLoaded: Bool, layerBacked: Bool) {
        let window = makeVisibleWindow()

        let parent = countingNode("parent")
        let a = countingNode("a")
        let b = countingNode("b")
        let aa = countingNode("aa")
        let ab = countingNode("ab")

        for n in [parent, a, b, aa, ab] {
            n.isLayerBacked = layerBacked
            if viewLoaded {
                _ = n.layer
            }
        }

        parent.add(subnode: a)

        #expect(!parent.isInHierarchy, "Nothing should be visible")
        #expect(!a.isInHierarchy, "Nothing should be visible")
        #expect(!b.isInHierarchy, "Nothing should be visible")
        #expect(!aa.isInHierarchy, "Nothing should be visible")
        #expect(!ab.isInHierarchy, "Nothing should be visible")

        if layerBacked {
            window.layer.addSublayer(parent.layer)
        } else {
            window.addSubview(parent.view)
        }

        #expect(parent.willEnterHierarchyCount == 1, "Should have -willEnterHierarchy called once")
        #expect(a.willEnterHierarchyCount == 1, "Should have -willEnterHierarchy called once")
        #expect(b.willEnterHierarchyCount == 0, "Should not have appeared yet")
        #expect(aa.willEnterHierarchyCount == 0, "Should not have appeared yet")
        #expect(ab.willEnterHierarchyCount == 0, "Should not have appeared yet")

        #expect(parent.isInHierarchy, "Should be visible")
        #expect(a.isInHierarchy, "Should be visible")
        #expect(!b.isInHierarchy, "Nothing should be visible")
        #expect(!aa.isInHierarchy, "Nothing should be visible")
        #expect(!ab.isInHierarchy, "Nothing should be visible")

        // Adding to an already-visible node should make the node visible
        parent.add(subnode: b)
        a.insert(subnode: aa, index: 0)
        a.insert(subnode: ab, above: aa)

        #expect(parent.isInHierarchy, "Should be visible")
        #expect(a.isInHierarchy, "Should be visible")
        #expect(b.isInHierarchy, "Should be visible after adding to visible parent")
        #expect(aa.isInHierarchy, "Should be visible after adding to visible parent")
        #expect(ab.isInHierarchy, "Should be visible after adding to visible parent")

        #expect(parent.willEnterHierarchyCount == 1, "Should have -willEnterHierarchy called once")
        #expect(a.willEnterHierarchyCount == 1, "Should have -willEnterHierarchy called once")
        #expect(b.willEnterHierarchyCount == 1, "Should have -willEnterHierarchy called once")
        #expect(aa.willEnterHierarchyCount == 1, "Should have -willEnterHierarchy called once")
        #expect(ab.willEnterHierarchyCount == 1, "Should have -willEnterHierarchy called once")

        if layerBacked {
            parent.layer.removeFromSuperlayer()
        } else {
            parent.view.removeFromSuperview()
        }

        #expect(!parent.isInHierarchy, "Nothing should be visible")
        #expect(!a.isInHierarchy, "Nothing should be visible")
        #expect(!b.isInHierarchy, "Nothing should be visible")
        #expect(!aa.isInHierarchy, "Nothing should be visible")
        #expect(!ab.isInHierarchy, "Nothing should be visible")
    }

    // upstream: ASDisplayNodeAppearanceTests.testAppearanceMethodsNoLayer
    @Test func appearanceMethodsNoLayer() {
        checkManualAppearance(viewLoaded: false, layerBacked: true)
    }

    // upstream: ASDisplayNodeAppearanceTests.testAppearanceMethodsNoView
    @Test func appearanceMethodsNoView() {
        checkManualAppearance(viewLoaded: false, layerBacked: false)
    }

    // upstream: ASDisplayNodeAppearanceTests.testAppearanceMethodsLayer
    @Test func appearanceMethodsLayer() {
        checkManualAppearance(viewLoaded: true, layerBacked: true)
    }

    // upstream: ASDisplayNodeAppearanceTests.testAppearanceMethodsView
    @Test func appearanceMethodsView() {
        checkManualAppearance(viewLoaded: true, layerBacked: false)
    }

    // upstream: ASDisplayNodeAppearanceTests.testSynchronousIntermediaryView
    @Test func synchronousIntermediaryView() {
        // Parent is a wrapper node for a scroll view
        let parentSynchronousNode = Node(viewClass: UIScrollView.self)
        let layerBackedNode = countingNode("layerBackedNode")
        let viewBackedNode = countingNode("viewBackedNode")

        layerBackedNode.isLayerBacked = true

        let window = makeVisibleWindow()
        parentSynchronousNode.add(subnode: layerBackedNode)
        parentSynchronousNode.add(subnode: viewBackedNode)

        #expect(!parentSynchronousNode.isInHierarchy, "Should not yet be visible")
        #expect(!layerBackedNode.isInHierarchy, "Should not yet be visible")
        #expect(!viewBackedNode.isInHierarchy, "Should not yet be visible")

        window.addSubview(parentSynchronousNode.view)

        // This is a known case that isn't supported
        #expect(!parentSynchronousNode.isInHierarchy, "Synchronous views are not currently marked visible")

        #expect(layerBackedNode.isInHierarchy, "Synchronous views' subviews should get marked visible")
        #expect(viewBackedNode.isInHierarchy, "Synchronous views' subviews should get marked visible")

        // Try moving a node to/from a synchronous node in the window with the node API
        // Setup
        layerBackedNode.removeFromSupernode()
        viewBackedNode.removeFromSupernode()
        #expect(!layerBackedNode.isInHierarchy)
        #expect(!viewBackedNode.isInHierarchy)

        // now move to synchronous node
        parentSynchronousNode.add(subnode: layerBackedNode)
        parentSynchronousNode.insert(subnode: viewBackedNode, above: layerBackedNode)
        #expect(layerBackedNode.isInHierarchy, "Synchronous views' subviews should get marked visible")
        #expect(viewBackedNode.isInHierarchy, "Synchronous views' subviews should get marked visible")

        parentSynchronousNode.view.removeFromSuperview()

        #expect(!parentSynchronousNode.isInHierarchy, "Should not have changed")
        #expect(
            !layerBackedNode.isInHierarchy,
            "Should have been marked invisible when synchronous superview was removed from the window"
        )
        #expect(
            !viewBackedNode.isInHierarchy,
            "Should have been marked invisible when synchronous superview was removed from the window"
        )
    }

    private func checkMoveAcrossHierarchy(layerBacked: Bool, useManualDisable: Bool, useNodeAPI: Bool) {
        let window = makeVisibleWindow()

        let parentA = countingNode("parentA")
        let parentB = countingNode("parentB")
        let child = countingNode("child")
        let childSubnode = countingNode("childSubnode")

        for n in [parentA, parentB, child, childSubnode] {
            n.isLayerBacked = layerBacked
        }

        parentA.add(subnode: child)
        child.add(subnode: childSubnode)

        #expect(!parentA.isInHierarchy, "Should not yet be visible")
        #expect(!parentB.isInHierarchy, "Should not yet be visible")
        #expect(!child.isInHierarchy, "Should not yet be visible")
        #expect(!childSubnode.isInHierarchy, "Should not yet be visible")

        #expect(child.willEnterHierarchyCount == 0, "Should not have -willEnterHierarchy called")
        #expect(childSubnode.willEnterHierarchyCount == 0, "Should not have -willEnterHierarchy called")

        if layerBacked {
            window.layer.addSublayer(parentA.layer)
            window.layer.addSublayer(parentB.layer)
        } else {
            window.addSubview(parentA.view)
            window.addSubview(parentB.view)
        }

        #expect(parentA.isInHierarchy, "Should be visible after added to window")
        #expect(parentB.isInHierarchy, "Should be visible after added to window")
        #expect(child.isInHierarchy, "Should be visible after parent added to window")
        #expect(childSubnode.isInHierarchy, "Should be visible after parent added to window")

        #expect(child.willEnterHierarchyCount == 1, "Should have -willEnterHierarchy called once")
        #expect(childSubnode.willEnterHierarchyCount == 1, "Should have -willEnterHierarchy called once")

        /// Upstream ASDisplayNodeDisableHierarchyNotifications / …Enable become a scoped call.
        func move(_ body: () -> Void) {
            if useManualDisable {
                DisplayNodeExtras.withHierarchyNotificationsDisabled(on: child) {
                    body()
                    #expect(child.visibilityNotificationsDisabled, "Should not have re-enabled yet")
                    #expect(child.selfOrParentHasVisibilityNotificationsDisabled, "Should not have re-enabled yet")
                }
            } else {
                body()
            }
        }

        // Move subnode from A to B
        move {
            if !useNodeAPI {
                child.removeFromSupernode()
                parentB.add(subnode: child)
            } else {
                parentB.add(subnode: child)
            }
        }

        #expect(
            child.willEnterHierarchyCount == 1,
            "Should not have -willEnterHierarchy called when moving child around in hierarchy"
        )

        // Move subnode back to A
        move {
            if !useNodeAPI {
                child.removeFromSupernode()
                parentA.insert(subnode: child, index: 0)
            } else {
                parentA.insert(subnode: child, index: 0)
            }
        }

        #expect(
            child.willEnterHierarchyCount == 1,
            "Should not have -willEnterHierarchy called when moving child around in hierarchy"
        )

        // Finally, remove subnode
        child.removeFromSupernode()

        #expect(child.willEnterHierarchyCount == 1, "Should appear and disappear just once")

        // Make sure that we don't leave these unbalanced
        #expect(!child.visibilityNotificationsDisabled, "Unbalanced visibility notifications calls")
        #expect(!child.selfOrParentHasVisibilityNotificationsDisabled, "Unbalanced visibility notifications calls")
        parentA.removeFromSupernode()
        parentB.removeFromSupernode()
        withExtendedLifetime(window) {}
    }

    // upstream: ASDisplayNodeAppearanceTests.testMoveAcrossHierarchyLayer
    @Test func moveAcrossHierarchyLayer() {
        checkMoveAcrossHierarchy(layerBacked: true, useManualDisable: false, useNodeAPI: true)
    }

    // upstream: ASDisplayNodeAppearanceTests.testMoveAcrossHierarchyView
    @Test func moveAcrossHierarchyView() {
        checkMoveAcrossHierarchy(layerBacked: false, useManualDisable: false, useNodeAPI: true)
    }

    // upstream: ASDisplayNodeAppearanceTests.testMoveAcrossHierarchyManualLayer
    @Test func moveAcrossHierarchyManualLayer() {
        checkMoveAcrossHierarchy(layerBacked: true, useManualDisable: true, useNodeAPI: false)
    }

    // upstream: ASDisplayNodeAppearanceTests.testMoveAcrossHierarchyManualView
    @Test func moveAcrossHierarchyManualView() {
        checkMoveAcrossHierarchy(layerBacked: false, useManualDisable: true, useNodeAPI: false)
    }

    // upstream: ASDisplayNodeAppearanceTests.testDisableWithNodeAPILayer
    @Test func disableWithNodeAPILayer() {
        checkMoveAcrossHierarchy(layerBacked: true, useManualDisable: true, useNodeAPI: true)
    }

    // upstream: ASDisplayNodeAppearanceTests.testDisableWithNodeAPIView
    @Test func disableWithNodeAPIView() {
        checkMoveAcrossHierarchy(layerBacked: false, useManualDisable: true, useNodeAPI: true)
    }

    // upstream: ASDisplayNodeAppearanceTests.testPreventManualAppearanceMethods
    // Dropped: calling willEnterHierarchy/didExitHierarchy manually trips a debug assertion, which
    // traps; untestable without exit tests.
}
