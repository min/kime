@testable import KimeControllers
import KimeData
import KimeDisplay
import KimeUITestSupport
import Testing
import UIKit

// New suite: visibility depth (upstream ASVisibilityProtocols had no tests). Expected values follow
// upstream's documented rules: ASLayoutRangeModeForVisibilityDepth, ASDKNavigationController's and
// ASTabBarController's visibilityDepthOfChildViewController:, and the ASVisibility… macros.

@Suite("VisibilityDepthTests")
@MainActor struct VisibilityDepthTests {
    // new: ASLayoutRangeModeForVisibilityDepth mapping
    @Test(arguments: [
        (0, LayoutRangeMode.full),
        (1, .minimum),
        (2, .visibleOnly),
        (3, .lowMemory),
        (10, .lowMemory),
        (Int.max, .lowMemory),
        (-1, .lowMemory),
    ]) func rangeModeForVisibilityDepth(depth: Int, expected: LayoutRangeMode) {
        #expect(LayoutRangeMode(visibilityDepth: depth) == expected)
    }

    // new: a standalone controller has depth 0 when it appears and 1 after it disappears
    @Test func standaloneControllerDepthFollowsAppearance() {
        let controller = DepthRecordingViewController()
        #expect(controller.visibilityDepth == 0)
        #expect(!controller.parentManagesVisibilityDepth)
        let window = host(controller)
        #expect(controller.visibilityDepth == 0)
        tearDown(window)
        #expect(controller.visibilityDepth == 1)
        #expect(controller.observedDepths.last == 1)
    }

    // new: set(ownVisibilityDepth:) calls visibilityDepthDidChange only when the depth changes
    @Test func setOwnVisibilityDepthNotifiesOnlyOnChange() {
        let controller = DepthRecordingViewController()
        controller.set(ownVisibilityDepth: 0)
        #expect(controller.observedDepths.isEmpty)
        controller.set(ownVisibilityDepth: 2)
        controller.set(ownVisibilityDepth: 2)
        #expect(controller.observedDepths == [2])
    }

    // new: navigation depths: top = own depth, root = +1, others = distance from the top
    @Test func navigationControllerChildDepths() {
        let controllers = (0..<4).map { _ in DepthRecordingViewController() }
        let navigationController = NodeNavigationController()
        navigationController.setViewControllers(controllers, animated: false)

        #expect(navigationController.visibilityDepth(child: controllers[3]) == 0)
        #expect(navigationController.visibilityDepth(child: controllers[2]) == 1)
        #expect(navigationController.visibilityDepth(child: controllers[1]) == 2)
        #expect(navigationController.visibilityDepth(child: controllers[0]) == 1)
        let depths = controllers.map(\.visibilityDepth)
        #expect(depths == [1, 2, 1, 0])
        let allManaged = controllers.allSatisfy(\.parentManagesVisibilityDepth)
        #expect(allManaged)
    }

    // new: a controller that is not on the stack has no depth in the navigation controller
    @Test func navigationControllerDepthOfStranger() {
        let navigationController = NodeNavigationController(rootViewController: VisibilityViewController())
        #expect(navigationController.visibilityDepth(child: UIViewController()) == nil)
    }

    // new: push and pop notify every controller on the stack with the new depths
    @Test func pushAndPopNotifyStack() {
        let first = DepthRecordingViewController()
        let second = DepthRecordingViewController()
        let navigationController = NodeNavigationController(rootViewController: first)
        first.observedDepths.removeAll()

        navigationController.pushViewController(second, animated: false)
        #expect(first.observedDepths.last == 1)
        #expect(second.observedDepths.last == 0)

        _ = navigationController.popViewController(animated: false)
        #expect(first.observedDepths.last == 0)
    }

    // new: tab depths: the selected tab has the container's depth, the others one more
    @Test func tabBarControllerChildDepths() {
        let first = DepthRecordingViewController()
        let second = DepthRecordingViewController()
        let tabBarController = NodeTabBarController()
        tabBarController.setViewControllers([first, second], animated: false)

        #expect(first.visibilityDepth == 0)
        #expect(second.visibilityDepth == 1)
        #expect(tabBarController.visibilityDepth(child: UIViewController()) == nil)

        tabBarController.selectedIndex = 1
        #expect(first.visibilityDepth == 1)
        #expect(second.visibilityDepth == 0)
        #expect(first.observedDepths.last == 1)
        #expect(second.observedDepths.last == 0)

        tabBarController.selectedViewController = first
        #expect(first.observedDepths.last == 0)
        #expect(second.observedDepths.last == 1)
    }

    // new: nested containers add up: tab → navigation → stack
    @Test func nestedContainersAddUp() {
        let root = DepthRecordingViewController()
        let top = DepthRecordingViewController()
        let navigationController = NodeNavigationController()
        navigationController.setViewControllers([root, top], animated: false)
        let otherTab = DepthRecordingViewController()
        let tabBarController = NodeTabBarController()
        tabBarController.setViewControllers([navigationController, otherTab], animated: false)

        #expect(navigationController.visibilityDepth == 0)
        #expect(top.visibilityDepth == 0)
        #expect(root.visibilityDepth == 1)

        tabBarController.selectedIndex = 1
        #expect(navigationController.visibilityDepth == 1)
        #expect(top.visibilityDepth == 1)
        #expect(root.visibilityDepth == 2)
        // The change reached the grandchildren.
        #expect(top.observedDepths.last == 1)
        #expect(root.observedDepths.last == 2)
    }

    // new: a hosted container's own depth follows appearance and reaches its children
    @Test func hostedContainerDepthFollowsAppearance() {
        let root = DepthRecordingViewController()
        let top = DepthRecordingViewController()
        let navigationController = NodeNavigationController()
        navigationController.setViewControllers([root, top], animated: false)
        let window = host(navigationController)
        #expect(navigationController.visibilityDepth == 0)
        #expect(top.visibilityDepth == 0)

        tearDown(window)
        #expect(navigationController.visibilityDepth == 1)
        #expect(top.observedDepths.last == 1)
        #expect(root.observedDepths.last == 2)
    }

    // new: a container using only the protocol defaults gives every child its own depth and forwards changes
    @Test func defaultContainerUsesProtocolDefaults() {
        let container = DefaultContainerViewController()
        let child = DepthRecordingViewController()
        container.embed(child)

        #expect(child.parentManagesVisibilityDepth)
        #expect(container.visibilityDepth(child: child) == 0)
        #expect(container.visibilityDepth(child: UIViewController()) == nil)

        container.set(ownVisibilityDepth: 3)
        #expect(child.visibilityDepth == 3)
        #expect(child.observedDepths.last == 3)
    }

    // new: moving into a managing parent notifies the child (upstream ASVisibilityDidMoveToParentViewController)
    @Test func didMoveToParentNotifies() {
        let container = DefaultContainerViewController()
        container.set(ownVisibilityDepth: 2)
        let child = DepthRecordingViewController()
        container.embed(child)
        #expect(child.observedDepths.last == 2)
    }

    // new: a child whose managing parent does not list it reports Int.max (upstream NSNotFound)
    @Test func unlistedChildOfManagingParentReportsMax() {
        let container = NeverListingContainerViewController()
        let child = DepthRecordingViewController()
        container.addChild(child)
        child.didMove(toParent: container)
        #expect(child.parentManagesVisibilityDepth)
        #expect(child.visibilityDepth == Int.max)
        #expect(LayoutRangeMode(visibilityDepth: child.visibilityDepth) == .lowMemory)
    }
}

/// A managing container that claims none of its children (upstream returned NSNotFound for those).
private final class NeverListingContainerViewController: UIViewController, ManagesChildVisibilityDepth {
    var visibilityDepthState = VisibilityDepthState()

    func visibilityDepth(child: UIViewController) -> Int? {
        nil
    }
}
