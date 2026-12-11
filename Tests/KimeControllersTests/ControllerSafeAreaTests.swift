@testable import KimeControllers
import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Testing
import UIKit

// New suite: safe-area and layout-margin propagation into a controller's node (untested upstream).
// On iOS 26 the node's view is the controller's view, so UIKit computes its safe area; the node
// must report it, call its hooks and hand it to layer-backed subnodes (KimeDisplay's fallback
// insets, which upstream's viewControllerRoot flag enables).

@Suite("ControllerSafeAreaTests")
@MainActor struct ControllerSafeAreaTests {
    private static let extra = UIEdgeInsets(top: 20, left: 5, bottom: 30, right: 7)

    // new: additionalSafeAreaInsets reach the node's safeAreaInsets and call safeAreaInsetsDidChange
    @Test func additionalSafeAreaInsetsReachNode() {
        let controller = RecordingNodeViewController()
        let window = host(controller)
        defer { tearDown(window) }
        let before = controller.node.safeAreaInsets
        let callsBefore = controller.node.safeAreaInsetsDidChangeCount

        controller.additionalSafeAreaInsets = Self.extra
        window.layoutIfNeeded()

        let after = controller.node.safeAreaInsets
        #expect(after.top == before.top + Self.extra.top)
        #expect(after.left == before.left + Self.extra.left)
        #expect(after.bottom == before.bottom + Self.extra.bottom)
        #expect(after.right == before.right + Self.extra.right)
        #expect(after == controller.view.safeAreaInsets)
        #expect(controller.node.safeAreaInsetsDidChangeCount > callsBefore)
    }

    // new: layout margins inset from the safe area change with it and call layoutMarginsDidChange
    @Test func layoutMarginsFollowSafeArea() {
        let controller = RecordingNodeViewController()
        controller.viewRespectsSystemMinimumLayoutMargins = false
        let window = host(controller)
        defer { tearDown(window) }
        #expect(controller.node.insetsLayoutMarginsFromSafeArea)
        let marginsBefore = controller.node.layoutMargins
        let callsBefore = controller.node.layoutMarginsDidChangeCount

        controller.additionalSafeAreaInsets = Self.extra
        window.layoutIfNeeded()

        #expect(controller.node.layoutMargins == controller.view.layoutMargins)
        #expect(controller.node.layoutMargins.top > marginsBefore.top)
        #expect(controller.node.layoutMarginsDidChangeCount > callsBefore)
    }

    // new: a layout spec reading safeAreaInsets is redone when they change (relayoutsOnSafeAreaChange)
    @Test func layoutSpecUsingSafeAreaRelayouts() {
        let root = Node()
        root.managesSubnodes = true
        root.relayoutsOnSafeAreaChange = true
        let child = Node()
        root.layoutProvider = { node, _ in
            let insets = node.safeAreaInsets
            return InsetLayout(
                insets: LayoutInsets(top: insets.top, left: insets.left, bottom: insets.bottom, right: insets.right),
                child: child
            )
        }
        let controller = NodeViewController(node: root)
        let window = host(controller)
        defer { tearDown(window) }

        controller.additionalSafeAreaInsets = Self.extra
        window.layoutIfNeeded()

        #expect(child.frame == controller.view.bounds.inset(by: controller.view.safeAreaInsets))
    }

    // new: a layer-backed subnode at the root's origin gets the root's safe area (fallback insets)
    @Test func layerBackedSubnodeGetsSafeArea() {
        let controller = RecordingNodeViewController()
        let subnode = Node()
        subnode.isLayerBacked = true
        controller.node.add(subnode: subnode)
        let window = host(controller)
        defer { tearDown(window) }
        subnode.frame = controller.view.bounds

        controller.additionalSafeAreaInsets = Self.extra
        window.layoutIfNeeded()

        #expect(subnode.safeAreaInsets == controller.view.safeAreaInsets)
    }
}
