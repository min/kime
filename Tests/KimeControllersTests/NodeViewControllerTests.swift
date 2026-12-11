@testable import KimeControllers
import KimeCore
import KimeDisplay
import KimeLayout
import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

// Upstream: Tests/ASDKViewControllerTests.mm. The suite is named after the Kime type
// (`ASDKViewController` → `NodeViewController`). OCMock mocks become the hand-written fakes in
// Support/ControllerTestSupport.swift.

@Suite("NodeViewControllerTests")
@MainActor struct NodeViewControllerTests {
    // upstream: ASDKViewControllerTests.testThatAutomaticSubnodeManagementScrollViewInsetsAreApplied
    @Test func automaticSubnodeManagementScrollViewInsetsAreApplied() {
        let node = Node()
        node.managesSubnodes = true
        let scrollNode = ScrollNode()
        node.layoutProvider = { _, _ in
            InsetLayout(insets: LayoutInsets(), child: scrollNode)
        }
        let controller = NodeViewController(node: node)
        let window = host(UINavigationController(rootViewController: controller))
        defer { tearDown(window) }
        window.layoutIfNeeded()

        #expect(node.frame == window.bounds)
        #expect(scrollNode.scrollView.contentInset.top == 0)
    }

    // upstream: ASDKViewControllerTests.testThatViewControllerFrameIsRightAfterCustomTransitionWithNonextendedEdges
    @Test func viewControllerFrameIsRightAfterCustomTransitionWithNonextendedEdges() async {
        let node = Node()
        let controller = NodeViewController(node: node)
        controller.node.backgroundColor = .green
        controller.edgesForExtendedLayout = []

        let oldController = UIViewController()
        let navigationController = UINavigationController(rootViewController: oldController)
        let animator = CrossFadePushAnimator()
        let navigationDelegate = PushAnimatingNavigationDelegate(animator: animator)
        navigationController.delegate = navigationDelegate
        let window = host(navigationController)
        defer { tearDown(window) }

        runRunLoop(for: 2)
        navigationController.pushViewController(controller, animated: true)
        #expect(await waitUntil(timeout: 4) { animator.didComplete })

        let navigationBar = navigationController.navigationBar
        let navigationHeight = navigationBar.convert(navigationBar.bounds, to: window).maxY
        let expectedRect = window.bounds.divided(atDistance: navigationHeight, from: .minYEdge).remainder
        #expect(node.frame == expectedRect)
        // [navDelegate verify] / [animator verify]
        #expect(navigationDelegate.animationControllerRequests >= 1)
        #expect(animator.transitionDurationRequests >= 1)
        #expect(animator.animateTransitionCalls == 1)
    }

    // MARK: New tests: loading

    // new: the node's view is the controller's view and the node is marked as a view-controller root
    @Test func nodeViewBecomesControllerView() {
        let node = Node()
        let controller = NodeViewController(node: node)
        #expect(node.isViewControllerRoot)
        #expect(controller.view === node.view)
        #expect(controller.rootNode === node)
    }

    // new: loading the node first loads the controller's view through whenLoaded (upstream _initializeInstance)
    @Test func loadingNodeFirstLoadsControllerView() {
        let node = Node()
        let controller = NodeViewController(node: node)
        #expect(!controller.isViewLoaded)
        _ = node.view
        #expect(controller.isViewLoaded)
        #expect(controller.view === node.view)
    }

    // new: a controller created with an already loaded node loads its view at once
    @Test func controllerWithLoadedNodeLoadsViewImmediately() {
        let node = Node()
        _ = node.view
        let controller = NodeViewController(node: node)
        #expect(controller.isViewLoaded)
        #expect(controller.view === node.view)
    }

    // new: loadView keeps UIKit's frame and autoresizing mask on the node's view
    @Test func loadViewKeepsUIKitFrameAndAutoresizingMask() {
        let plain = UIViewController()
        let expectedMask = plain.view.autoresizingMask
        let controller = NodeViewController(node: Node())
        controller.loadViewIfNeeded()
        #expect(controller.node.autoresizingMask == expectedMask)
        #expect(controller.view.frame == plain.view.frame)
    }

    // new: the node is measured with exactly the view's bounds and fills the window
    @Test func nodeIsMeasuredWithViewBounds() {
        let node = SolidColorNode()
        let controller = NodeViewController(node: node)
        let window = host(controller)
        defer { tearDown(window) }

        #expect(controller.nodeConstrainedSize == SizeRange(size: controller.view.bounds.size))
        #expect(node.measuredSize == window.bounds.size)
        #expect(node.frame == window.bounds)
    }

    // new: interfaceState passes through to the node
    @Test func interfaceStatePassesThrough() async {
        let controller = NodeViewController(node: Node())
        #expect(controller.interfaceState == controller.node.interfaceState)
        let window = host(controller)
        defer { tearDown(window) }
        await waitForCATransactionQueue()
        #expect(controller.interfaceState == controller.node.interfaceState)
        #expect(controller.interfaceState.contains(.visible))
    }

    // new: hidesPlaceholders makes the first layout after appearing display the tree synchronously
    @Test func hidesPlaceholdersDisplaysSynchronouslyOnAppear() {
        let root = Node()
        let child = SolidColorNode()
        root.add(subnode: child)
        child.frame = CGRect(x: 0, y: 0, width: 50, height: 50)
        let controller = NodeViewController(node: root)
        controller.hidesPlaceholders = true
        let window = makeTestWindow()
        defer { tearDown(window) }
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        // No run-loop turn: the contents must already be there.
        #expect(child.layer.contents != nil)
    }

    // MARK: New tests: async

    // new: prepareForPresentation measures off main, loads, lays out and waits for display
    @Test func prepareForPresentationMeasuresLoadsAndDisplays() async throws {
        let root = Node()
        root.managesSubnodes = true
        let child = SolidColorNode()
        root.layoutProvider = { _, _ in InsetLayout(
            insets: LayoutInsets(top: 10, left: 10, bottom: 10, right: 10),
            child: child
        ) }
        let controller = NodeViewController(node: root)
        let size = CGSize(width: 200, height: 300)

        try await controller.prepareForPresentation(size: size)

        #expect(controller.isViewLoaded)
        #expect(root.measuredSize == size)
        #expect(child.frame == CGRect(x: 10, y: 10, width: 180, height: 280))
        #expect(child.layer.contents != nil)
    }

    // new: prepareForPresentation throws CancellationError when its task is cancelled
    @Test func prepareForPresentationThrowsWhenCancelled() async {
        let controller = NodeViewController(node: SolidColorNode())
        // The task cannot start before this main-actor test suspends, so it is cancelled first.
        let task = Task { @MainActor in
            try await controller.prepareForPresentation(size: CGSize(width: 100, height: 100))
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
