@testable import KimeControllers
import KimeDisplay
import KimeUITestSupport
import Testing
import UIKit

// New suite: the node's interface state as its controller appears and disappears, alone and inside
// navigation and tab bar controllers (untested upstream; the behaviour follows from the node's view
// entering and leaving the window, which ASDKViewController relied on). Interface-state changes
// are coalesced through the CA transaction queue, so each check first drains it.

@Suite("ControllerInterfaceStateTests")
@MainActor struct ControllerInterfaceStateTests {
    // new: a hosted controller's node becomes visible; removing it makes the node leave the visible state
    @Test func appearAndDisappear() async {
        let controller = RecordingNodeViewController()
        let node = controller.node
        #expect(!node.isVisible)

        let window = host(controller)
        await waitForCATransactionQueue()
        #expect(node.interfaceState.contains(.visible))
        #expect(node.didEnterVisibleCount == 1)

        tearDown(window)
        await waitForCATransactionQueue()
        #expect(!node.isVisible)
        #expect(node.didExitVisibleCount == 1)
    }

    // new: subnodes follow the root node's interface state
    @Test func subnodesFollowController() async {
        let controller = RecordingNodeViewController()
        let subnode = RecordingNode()
        controller.node.add(subnode: subnode)
        let window = host(controller)
        await waitForCATransactionQueue()
        #expect(subnode.isVisible)
        tearDown(window)
        await waitForCATransactionQueue()
        #expect(!subnode.isVisible)
    }

    // new: pushing over a controller takes its node out of the visible state; popping brings it back
    @Test func navigationPushAndPop() async {
        let bottom = RecordingNodeViewController()
        let top = RecordingNodeViewController()
        let navigationController = NodeNavigationController(rootViewController: bottom)
        let window = host(navigationController)
        defer { tearDown(window) }
        await waitForCATransactionQueue()
        #expect(bottom.node.isVisible)

        navigationController.pushViewController(top, animated: false)
        window.layoutIfNeeded()
        await waitForCATransactionQueue()
        #expect(top.node.isVisible)
        #expect(!bottom.node.isVisible)

        _ = navigationController.popViewController(animated: false)
        window.layoutIfNeeded()
        await waitForCATransactionQueue()
        #expect(bottom.node.isVisible)
        #expect(!top.node.isVisible)
    }

    // new: only the selected tab's node is visible; switching tabs swaps visibility
    @Test func tabSelection() async {
        let first = RecordingNodeViewController()
        let second = RecordingNodeViewController()
        let tabBarController = NodeTabBarController()
        tabBarController.setViewControllers([first, second], animated: false)
        let window = host(tabBarController)
        defer { tearDown(window) }
        await waitForCATransactionQueue()
        #expect(first.node.isVisible)
        #expect(!second.node.isVisible)

        tabBarController.selectedIndex = 1
        window.layoutIfNeeded()
        await waitForCATransactionQueue()
        #expect(!first.node.isVisible)
        #expect(second.node.isVisible)
    }

    // new: a node controller inside tab → navigation containment is visible when its tab is selected
    @Test func nestedContainment() async {
        let controller = RecordingNodeViewController()
        let navigationController = NodeNavigationController(rootViewController: controller)
        let tabBarController = NodeTabBarController()
        tabBarController.setViewControllers([navigationController, VisibilityViewController()], animated: false)
        let window = host(tabBarController)
        defer { tearDown(window) }
        await waitForCATransactionQueue()
        #expect(controller.node.isVisible)

        tabBarController.selectedIndex = 1
        window.layoutIfNeeded()
        await waitForCATransactionQueue()
        #expect(!controller.node.isVisible)
    }
}
