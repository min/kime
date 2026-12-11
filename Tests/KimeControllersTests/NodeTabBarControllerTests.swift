@testable import KimeControllers
import Testing
import UIKit

// Upstream: Tests/ASTabBarControllerTests.mm. Named after the Kime type (`ASTabBarController` →
// `NodeTabBarController`). Upstream's `[ASDKViewController new]` is `VisibilityViewController()`.

@Suite("NodeTabBarControllerTests")
@MainActor struct NodeTabBarControllerTests {
    // upstream: ASTabBarControllerTests.testTabBarControllerSelectIndex
    @Test func tabBarControllerSelectIndex() {
        let firstViewController = VisibilityViewController()
        let secondViewController = VisibilityViewController()
        let viewControllers: [UIViewController] = [firstViewController, secondViewController]
        let tabBarController = NodeTabBarController()
        tabBarController.viewControllers = viewControllers
        tabBarController.selectedIndex = 1
        #expect(sameControllers(tabBarController.viewControllers, viewControllers))
        #expect(tabBarController.selectedViewController === secondViewController)
    }

    // upstream: ASTabBarControllerTests.testTabBarControllerSelectViewController
    @Test func tabBarControllerSelectViewController() {
        let firstViewController = VisibilityViewController()
        let secondViewController = VisibilityViewController()
        let viewControllers: [UIViewController] = [firstViewController, secondViewController]
        let tabBarController = NodeTabBarController()
        tabBarController.viewControllers = viewControllers
        tabBarController.selectedViewController = secondViewController
        #expect(sameControllers(tabBarController.viewControllers, viewControllers))
        #expect(tabBarController.selectedViewController === secondViewController)
    }

    // MARK: New tests

    // new: the animated setViewControllers(_:animated:) override stores the tabs
    @Test func setViewControllersAnimated() {
        let first = VisibilityViewController()
        let second = VisibilityViewController()
        let tabBarController = NodeTabBarController()
        tabBarController.setViewControllers([first, second], animated: false)
        #expect(tabBarController.viewControllers?.count == 2)
        #expect(tabBarController.selectedViewController === first)
    }
}
