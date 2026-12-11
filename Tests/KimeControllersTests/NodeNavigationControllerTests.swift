@testable import KimeControllers
import Testing
import UIKit

// Upstream: Tests/ASDKNavigationControllerTests.mm. Named after the Kime type
// (`ASDKNavigationController` → `NodeNavigationController`). Upstream's `[ASDKViewController new]`
// (a controller without a node) is `VisibilityViewController()`.

@Suite("NodeNavigationControllerTests")
@MainActor struct NodeNavigationControllerTests {
    // upstream: ASDKNavigationControllerTests.testSetViewControllers
    @Test func setViewControllers() {
        let firstController = VisibilityViewController()
        let secondController = VisibilityViewController()
        let expectedStack: [UIViewController] = [firstController, secondController]
        let navigationController = NodeNavigationController()
        navigationController.viewControllers = [firstController, secondController]
        #expect(navigationController.topViewController === secondController)
        #expect(navigationController.visibleViewController === secondController)
        #expect(sameControllers(navigationController.viewControllers, expectedStack))
    }

    // upstream: ASDKNavigationControllerTests.testPopViewController
    @Test func popViewController() {
        let firstController = VisibilityViewController()
        let secondController = VisibilityViewController()
        let expectedStack: [UIViewController] = [firstController]
        let navigationController = NodeNavigationController()
        navigationController.viewControllers = [firstController, secondController]
        _ = navigationController.popViewController(animated: false)
        #expect(navigationController.topViewController === firstController)
        #expect(navigationController.visibleViewController === firstController)
        #expect(sameControllers(navigationController.viewControllers, expectedStack))
    }

    // upstream: ASDKNavigationControllerTests.testPushViewController
    @Test func pushViewController() {
        let firstController = VisibilityViewController()
        let secondController = VisibilityViewController()
        let expectedStack: [UIViewController] = [firstController, secondController]
        let navigationController = NodeNavigationController(rootViewController: firstController)
        navigationController.pushViewController(secondController, animated: false)
        #expect(navigationController.topViewController === secondController)
        #expect(navigationController.visibleViewController === secondController)
        #expect(sameControllers(navigationController.viewControllers, expectedStack))
    }

    // MARK: New tests

    // new: the animated setViewControllers(_:animated:) override also updates the stack
    @Test func setViewControllersAnimated() {
        let first = VisibilityViewController()
        let second = VisibilityViewController()
        let navigationController = NodeNavigationController()
        navigationController.setViewControllers([first, second], animated: false)
        #expect(navigationController.topViewController === second)
        #expect(navigationController.viewControllers.count == 2)
    }

    // new: popToViewController and popToRootViewController return the popped controllers
    @Test func popToViewControllerAndRoot() {
        let controllers = (0..<4).map { _ in VisibilityViewController() }
        let navigationController = NodeNavigationController()
        navigationController.setViewControllers(controllers, animated: false)

        let popped = navigationController.popToViewController(controllers[1], animated: false)
        #expect(sameControllers(popped, controllers[2...]))
        #expect(navigationController.topViewController === controllers[1])

        let poppedToRoot = navigationController.popToRootViewController(animated: false)
        #expect(sameControllers(poppedToRoot, [controllers[1]]))
        #expect(navigationController.topViewController === controllers[0])
    }
}
