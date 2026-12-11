import Foundation
@testable import KimeDisplay
@testable import KimeLayout
@testable import KimeLists
import KimeUITestSupport
import Testing
import UIKit

// Upstream: Tests/ASPagerNodeTests.mm.
//
// Upstream's `pagerNode.dataSource = …` (ASPagerNode overrides `setDataSource:` with the pager data
// source type) is `pagerDataSource` here. `indexOfPageWithNode:` returning `NSNotFound` is `nil`.
// The disabled test hosted the node in an `ASDKViewController` (KimeControllers, not a dependency of
// this target); `ListHostViewController` stands in for it.

/// Upstream `ASPagerNodeTestDataSource`: two pages.
@MainActor private final class PagerNodeTestDataSource: PagerDataSource {
    func pageCount(pager: PagerNode) -> Int {
        2
    }

    func node(pager: PagerNode, index: Int) -> CellNode? {
        CellNode()
    }
}

/// Upstream `ASPagerNodeTestController`: adds the pager to its view at init (zero frame).
@MainActor private final class PagerNodeTestController: UIViewController {
    // Populated immediately so that they're not unexpectedly nil during tests.
    let testDataSource = PagerNodeTestDataSource()
    let pagerNode = PagerNode()

    init() {
        super.init(nibName: nil, bundle: nil)
        pagerNode.pagerDataSource = testDataSource
        view.addSubview(pagerNode.view)
    }

    @available(*, unavailable) required init?(coder: NSCoder) {
        fatalError("unused")
    }
}

@Suite @MainActor struct PagerNodeTests {
    /// Upstream `-testController`. Returns the window too, to keep it alive for the test.
    private func makeTestController() -> (UIWindow, PagerNodeTestController) {
        let testController = PagerNodeTestController()
        let window = makeTestWindow()
        window.makeKeyAndVisible()
        window.rootViewController = testController

        testController.pagerNode.reloadData()
        testController.pagerNode.setNeedsLayout()

        return (window, testController)
    }

    // upstream: ASPagerNodeTests.testPagerReturnsIndexOfPages
    @Test func pagerReturnsIndexOfPages() throws {
        let (window, testController) = makeTestController()

        let cellNode = try #require(testController.pagerNode.node(page: 0))

        #expect(testController.pagerNode.pageIndex(node: cellNode) == 0)
        withExtendedLifetime(window) {}
    }

    // upstream: ASPagerNodeTests.testPagerReturnsNotFoundForCellThatDontExistInPager
    @Test func pagerReturnsNotFoundForCellThatDontExistInPager() {
        let (window, testController) = makeTestController()

        let badNode = CellNode()

        #expect(testController.pagerNode.pageIndex(node: badNode) == nil)
        withExtendedLifetime(window) {}
    }

    // upstream: ASPagerNodeTests.testScrollPageToIndex
    @Test func scrollPageToIndex() {
        let (window, testController) = makeTestController()
        testController.pagerNode.frame = CGRect(x: 0, y: 0, width: 500, height: 500)
        testController.pagerNode.scrollTo(page: 1, animated: false)

        #expect(testController.pagerNode.currentPageIndex == 1)
        withExtendedLifetime(window) {}
    }

    // upstream: ASPagerNodeTests.DISABLED_testThatRootPagerNodeDoesGetTheRightInsetWhilePoppingBack
    @Test(.disabled("upstream DISABLED_: flaky, facebook/AsyncDisplayKit#2818"))
    func rootPagerNodeDoesGetTheRightInsetWhilePoppingBack() async {
        var cell: UICollectionViewCell?

        let window = makeTestWindow()
        let node = Node()
        node.managesSubnodes = true

        let dataSource = PagerNodeTestDataSource()
        let pagerNode = PagerNode()
        pagerNode.pagerDataSource = dataSource
        node.layoutProvider = { _, _ in
            InsetLayout(insets: .zero, child: pagerNode)
        }
        let vc = ListHostViewController(node: node)
        let nav = UINavigationController(rootViewController: vc)
        window.rootViewController = nav
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        // Wait until view controller is visible (upstream: one main-queue turn).
        let turned = Counter()
        DispatchQueue.main.async { turned.increment() }
        #expect(await waitUntil(timeout: 2) { turned.count > 0 })

        // Test initial values
        cell = pagerNode.collectionView.cellForItem(at: IndexPath(item: 0, section: 0))
        #expect(window.bounds == node.frame)
        #expect(window.bounds == cell?.frame)
        #expect(pagerNode.contentOffset.y == 0)
        #expect(pagerNode.contentInset.top == 0)

        // Push another view controller
        let vc2 = UIViewController()
        vc2.view.frame = nav.view.bounds
        vc2.view.backgroundColor = .blue
        nav.pushViewController(vc2, animated: true)
        #expect(await waitUntil(timeout: 2) { nav.topViewController === vc2 && nav.transitionCoordinator == nil })

        // Pop view controller
        vc2.navigationController?.popViewController(animated: true)
        #expect(await waitUntil(timeout: 2) { nav.topViewController === vc && nav.transitionCoordinator == nil })

        // Test values again after popping the view controller
        cell = pagerNode.collectionView.cellForItem(at: IndexPath(item: 0, section: 0))
        #expect(window.bounds == node.frame)
        #expect(window.bounds == cell?.frame)
        #expect(pagerNode.contentOffset.y == 0)
        #expect(pagerNode.contentInset.top == 0)

        withExtendedLifetime(dataSource) {}
    }
}
