import Foundation
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLists
import KimeUITestSupport
import Testing
import UIKit

// Upstream: Tests/ASCellVisibilityScrollEventTests.m.
//
// Upstream's `ASCellVisibilityTestNode` overrode `-cellNodeVisibilityEvent:inScrollView:withCellFrame:`
// and `+requestsVisibilityNotifications` detected the override; here the node opts in by conforming
// to `CellNodeVisibilityObserving`. It subclasses `TestTextCellNode` (stand-in for `ASTextCellNode`).
// Upstream's test controllers were also the data sources; here plain data source objects are used
// and the list node is hosted with `hostInWindow` (upstream added the list view to the controller's
// view in a screen-sized window). The `Private_Testing` categories become calls to the views'
// package intercept methods.

/// Upstream `ASCellVisibilityTestNode`: counts each visibility event.
private final class CellVisibilityTestNode: TestTextCellNode, CellNodeVisibilityObserving {
    nonisolated let events = CallRecorder<CellNodeVisibilityEvent>()

    func visibilityDidChange(event: CellNodeVisibilityEvent, scrollView: UIScrollView?, cellFrame: CGRect) {
        events.append(event)
    }

    func count(of event: CellNodeVisibilityEvent) -> Int {
        events.values.count(where: { $0 == event })
    }
}

/// Upstream `ASCellVisibilityTableViewTestController`'s data source half.
private final class CellVisibilityTableDataSource: TableDataSource {
    func rowCount(table: TableNode, section: Int) -> Int {
        1
    }

    func cellFactory(table: TableNode, indexPath: IndexPath) -> CellFactory? {
        { CellVisibilityTestNode() }
    }
}

/// Upstream `ASCellVisibilityCollectionViewTestController`'s data source half.
private final class CellVisibilityCollectionDataSource: CollectionDataSource {
    func itemCount(collection: CollectionNode, section: Int) -> Int {
        1
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        { CellVisibilityTestNode() }
    }
}

@Suite @MainActor struct CellVisibilityScrollEventTests {
    // upstream: ASCellVisibilityScrollEventTests.testTableNodeEvents
    @Test func tableNodeEvents() throws {
        let dataSource = CellVisibilityTableDataSource()
        let tableNode = TableNode()
        tableNode.dataSource = dataSource
        let (window, _) = hostInWindow(tableNode)
        defer { window.isHidden = true }

        tableNode.reloadData()
        tableNode.waitForUpdates()
        tableNode.layoutIfNeeded()

        let tableView = tableNode.tableView
        let indexPath = ip(0, 0)
        let cell = try #require(tableNode.node(indexPath: indexPath) as? CellVisibilityTestNode)
        let uicell = try #require(tableNode.cell(indexPath: indexPath))

        // Pretend the cell is appearing so it is added to cellsForVisibilityUpdates.
        tableView.tableView(tableView, willDisplay: uicell, forRowAt: indexPath)

        // Simulate scrollViewDidScroll so we can see if the cell got the event.
        tableView.scrollViewDidScroll(tableView)
        #expect(cell.count(of: .visibleRectChanged) == 1)

        tableView.scrollViewDidEndDecelerating(tableView)
        #expect(cell.count(of: .didStopScrolling) == 1)

        tableView.scrollViewWillBeginDragging(tableView)
        #expect(cell.count(of: .willBeginDragging) == 1)

        tableView.scrollViewDidEndDragging(tableView, willDecelerate: true)
        #expect(cell.count(of: .didEndDragging) == 1)

        withExtendedLifetime(dataSource) {}
    }

    // upstream: ASCellVisibilityScrollEventTests.testCollectionNodeEvents
    @Test func collectionNodeEvents() throws {
        let dataSource = CellVisibilityCollectionDataSource()
        let collectionNode = CollectionNode(layout: UICollectionViewFlowLayout())
        collectionNode.dataSource = dataSource
        let (window, _) = hostInWindow(collectionNode)
        defer { window.isHidden = true }

        collectionNode.reloadData()
        collectionNode.waitForUpdates()
        collectionNode.layoutIfNeeded()

        let collectionView = collectionNode.collectionView
        let indexPath = ip(0, 0)
        let cell = try #require(collectionNode.node(indexPath: indexPath) as? CellVisibilityTestNode)
        let uicell = try #require(collectionNode.cell(indexPath: indexPath))

        // Pretend the cell is appearing so it is added to cellsForVisibilityUpdates.
        collectionView.collectionView(collectionView, willDisplay: uicell, forItemAt: indexPath)

        // Simulate scrollViewDidScroll so we can see if the cell got the event.
        collectionView.scrollViewDidScroll(collectionView)
        #expect(cell.count(of: .visibleRectChanged) == 1)

        collectionView.scrollViewDidEndDecelerating(collectionView)
        #expect(cell.count(of: .didStopScrolling) == 1)

        collectionView.scrollViewWillBeginDragging(collectionView)
        #expect(cell.count(of: .willBeginDragging) == 1)

        collectionView.scrollViewDidEndDragging(collectionView, willDecelerate: true)
        #expect(cell.count(of: .didEndDragging) == 1)

        withExtendedLifetime(dataSource) {}
    }
}
