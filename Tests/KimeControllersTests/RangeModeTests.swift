@testable import KimeControllers
import KimeData
import KimeDisplay
import KimeLists
import KimeUITestSupport
import Testing
import UIKit

// New suite: automatic range-mode adjustment (upstream ASDKViewController's
// updateCurrentRangeModeWithModeIfPossible: and ASRangeControllerUpdateRangeProtocol, untested
// upstream). A `RangeModeRecordingNode` stands in for a collection/table node through KimeLists'
// `RangeModeUpdating`. Expected modes come from ASLayoutRangeModeForVisibilityDepth.

@Suite("RangeModeTests")
@MainActor struct RangeModeTests {
    // new: automatic adjustment defaults to on when the node adopts RangeModeUpdating, off otherwise
    @Test func automaticAdjustmentDefault() {
        let listController = NodeViewController(node: RangeModeRecordingNode())
        #expect(listController.adjustsRangeModeOnViewEvents)
        #expect(listController.rangeModeUpdaters.count == 1)
        #expect(listController.rangeModeUpdaters.first === listController.node)

        let plainController = NodeViewController(node: Node())
        #expect(!plainController.adjustsRangeModeOnViewEvents)
        #expect(plainController.rangeModeUpdaters.isEmpty)
    }

    // new: collection and table nodes are range-mode updaters of their controllers
    @Test func listNodesAreUpdaters() {
        let collectionController = NodeViewController(node: CollectionNode())
        #expect(collectionController.rangeModeUpdaters.first === collectionController.node)
        let tableController = NodeViewController(node: TableNode(style: .plain))
        #expect(tableController.rangeModeUpdaters.first === tableController.node)
    }

    // new: appearing gives depth 0 → .full; disappearing gives depth 1 → .minimum
    @Test func appearAndDisappearUpdateRangeMode() {
        let node = RangeModeRecordingNode()
        let controller = NodeViewController(node: node)
        let window = host(controller)
        #expect(node.rangeModes.last == .full)
        tearDown(window)
        #expect(node.rangeModes.last == .minimum)
    }

    // new: pushing over a list controller drops it to .minimum; popping back restores .full
    @Test func pushAndPopUpdateRangeMode() {
        let node = RangeModeRecordingNode()
        let listController = NodeViewController(node: node)
        let navigationController = NodeNavigationController(rootViewController: listController)
        let window = host(navigationController)
        defer { tearDown(window) }
        #expect(node.rangeModes.last == .full)

        navigationController.pushViewController(VisibilityViewController(), animated: false)
        #expect(node.rangeModes.last == .minimum)

        _ = navigationController.popViewController(animated: false)
        #expect(node.rangeModes.last == .full)
    }

    // new: depth 2 and deeper map to .visibleOnly and .lowMemory
    @Test func deeperStacksUseSmallerRanges() {
        let node = RangeModeRecordingNode()
        let listController = NodeViewController(node: node)
        let navigationController = NodeNavigationController()
        navigationController.setViewControllers(
            [VisibilityViewController(), listController, VisibilityViewController()], animated: false
        )
        // Index 1 of 3: depth 0 + 3 - 1 - 1 = 1.
        #expect(node.rangeModes.last == .minimum)

        navigationController.pushViewController(VisibilityViewController(), animated: false)
        #expect(node.rangeModes.last == .visibleOnly)

        navigationController.pushViewController(VisibilityViewController(), animated: false)
        #expect(node.rangeModes.last == .lowMemory)
    }

    // new: switching tabs updates the range mode of lists in tab → navigation containment
    @Test func tabSwitchUpdatesNestedList() {
        let node = RangeModeRecordingNode()
        let listController = NodeViewController(node: node)
        let navigationController = NodeNavigationController(rootViewController: listController)
        let tabBarController = NodeTabBarController()
        tabBarController.setViewControllers([navigationController, VisibilityViewController()], animated: false)
        let window = host(tabBarController)
        defer { tearDown(window) }
        #expect(node.rangeModes.last == .full)

        tabBarController.selectedIndex = 1
        #expect(node.rangeModes.last == .minimum)

        tabBarController.selectedIndex = 0
        #expect(node.rangeModes.last == .full)
    }

    // new: turning automatic adjustment off stops updates
    @Test func disabledAutomaticAdjustmentSendsNothing() {
        let node = RangeModeRecordingNode()
        let controller = NodeViewController(node: node)
        controller.adjustsRangeModeOnViewEvents = false
        let window = host(controller)
        tearDown(window)
        #expect(node.rangeModes.isEmpty)
    }

    // new: a controller adopting RangeModeUpdating is updated too (upstream checked self and node)
    @Test func controllerAdoptingRangeModeUpdatingIsUpdated() {
        let controller = RangeModeRecordingViewController()
        #expect(controller.adjustsRangeModeOnViewEvents)
        let window = host(controller)
        #expect(controller.rangeModes.last == .full)
        tearDown(window)
        #expect(controller.rangeModes.last == .minimum)
    }

    // new: overriding rangeModeUpdaters reaches a list that is a subnode of the root node
    @Test func overriddenUpdatersReachSubnodeLists() {
        let controller = SubnodeListViewController()
        let window = host(controller)
        #expect(controller.list.rangeModes.last == .full)
        tearDown(window)
        #expect(controller.list.rangeModes.last == .minimum)
    }
}

/// A controller whose root node contains the list as a subnode.
private final class SubnodeListViewController: NodeViewController<Node> {
    let list = RangeModeRecordingNode()

    init() {
        let root = Node()
        root.add(subnode: list)
        super.init(node: root)
    }

    override var rangeModeUpdaters: [any RangeModeUpdating] {
        [list]
    }
}
