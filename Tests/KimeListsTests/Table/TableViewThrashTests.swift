import Foundation
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLayout
@testable import KimeLists
import KimeTestSupport
import KimeUITestSupport
import Testing
import UIKit

// Upstream: Tests/ASTableViewThrashTests.mm, with the table half of Tests/ASThrashUtility.{h,m}
// (`ASThrashDataSource -initTableViewDataSourceWithData:`, `ASThrashTestNode`, the row and header
// heights). The data model, random update generation and the recorded-case decoder are shared in
// Support/ThrashModel.swift.
//
// Upstream drove an `ASTableView` created directly through the deprecated view-level API
// (`asyncDataSource`, `beginUpdates` / `endUpdatesAnimated:completion:`); here the harness owns a
// `TableNode` and submits each update with `performBatchUpdates`. Upstream's failure logging of the
// update's base64 representation becomes the update's description in the expectation messages.

/// Upstream `-[ASThrashTestSection headerHeight]`.
private func thrashHeaderHeight(_ section: ThrashSection) -> CGFloat {
    let height = section.sectionID % 400
    return CGFloat(height != 0 ? height : 44)
}

/// Upstream `ASThrashTestNode`: a 44 pt row showing one item.
private final class ThrashTestNode: CellNode {
    nonisolated let item: ThrashItem

    nonisolated init(item: ThrashItem) {
        self.item = item
        super.init()
    }

    nonisolated override func size(fitting constrainedSize: CGSize) -> CGSize {
        precondition(constrainedSize.width.isFinite)
        return CGSize(width: constrainedSize.width, height: 44)
    }
}

/// Upstream `ASThrashDataSource` (table half). Header heights come through `UITableViewDelegate`,
/// which the table view forwards.
@MainActor private final class ThrashTableDataSource: NSObject, TableDataSource, UITableViewDelegate {
    private final class WeakNode {
        weak var node: ThrashTestNode?
        init(_ node: ThrashTestNode) {
            self.node = node
        }
    }

    let window: UIWindow
    let tableNode: TableNode
    var data: [ThrashSection]
    /// Upstream `allNodes` (an `ASWeakSet`). Main thread only.
    private var allNodes: [WeakNode] = []

    var tableView: TableNodeView {
        tableNode.tableView
    }

    /// Upstream `-initTableViewDataSourceWithData:`.
    init(data: [ThrashSection]) {
        self.data = data
        window = makeTestWindow()
        tableNode = TableNode(style: .plain)
        super.init()
        tableNode.frame = window.bounds
        window.addSubview(tableNode.view)
        tableNode.uiKitDelegate = self
        tableNode.dataSource = self
        tableNode.reloadData()
        tableNode.waitForUpdates()
        tableNode.tableView.layoutIfNeeded()
    }

    /// Whether every node this data source created has been deallocated.
    var allNodesDeallocated: Bool {
        allNodes.allSatisfy { $0.node == nil }
    }

    func sectionCount(table: TableNode) -> Int {
        data.count
    }

    func rowCount(table: TableNode, section: Int) -> Int {
        data[section].items.count
    }

    func node(table: TableNode, indexPath: IndexPath) -> CellNode? {
        let node = ThrashTestNode(item: data[indexPath.section].items[indexPath.row])
        allNodes.append(WeakNode(node))
        return node
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        thrashHeaderHeight(data[section])
    }
}

/// Weak references to a harness's objects, for upstream's `-predicateForDeallocatedHierarchy`.
@MainActor private struct ThrashHierarchyReferences {
    weak var window: UIWindow?
    weak var tableView: TableNodeView?
    weak var dataSource: ThrashTableDataSource?

    init(_ dataSource: ThrashTableDataSource) {
        window = dataSource.window
        tableView = dataSource.tableView
        self.dataSource = dataSource
    }
}

@Suite @MainActor struct TableViewThrashTests {
    // upstream: ASTableViewThrashTests.testInitialDataRead
    @Test func initialDataRead() {
        var ids = ThrashIDs()
        let dataSource = ThrashTableDataSource(data: ids.sections(count: ThrashConstants.initialSectionCount))
        verify(dataSource, update: nil)
    }

    // upstream: ASTableViewThrashTests.testRecordedThrashCase
    // Replays the base64 representation of an update from the "ASThrashTestRecordedCase" file.
    @Test func recordedThrashCase() throws {
        let base64 = try String(contentsOf: Fixtures.resource("ASThrashTestRecordedCase"), encoding: .utf8)
        let update = try decodeRecordedThrashUpdate(base64: base64)

        let dataSource = ThrashTableDataSource(data: update.oldData)
        dataSource.tableView.superUpdateCallLog = []
        apply(update, to: dataSource)
        verify(dataSource, update: update)
    }

    // upstream: ASTableViewThrashTests.testThrashingWildly
    @Test func thrashingWildly() async {
        var rng = SeededGenerator(seed: 0x7AB1_E7A5)
        var ids = ThrashIDs()
        for _ in 0..<ThrashConstants.thrashingIterationCount {
            let references: ThrashHierarchyReferences
            do {
                let sections = ids.sections(count: ThrashConstants.initialSectionCount)
                let update = ThrashUpdate(data: sections, ids: &ids, rng: &rng)
                let dataSource = ThrashTableDataSource(data: sections)

                apply(update, to: dataSource)
                verify(dataSource, update: update)
                references = ThrashHierarchyReferences(dataSource)
            }
            // Upstream `-predicateForDeallocatedHierarchy`: the window, the view and every node are gone.
            let deallocated = await waitUntil(timeout: 3) {
                references.window == nil && references.tableView == nil
                    && (references.dataSource?.allNodesDeallocated ?? true)
            }
            #expect(deallocated, "hierarchy was not deallocated")
        }
    }

    // MARK: Helpers

    /// Upstream `-applyUpdate:toDataSource:`.
    private func apply(_ update: ThrashUpdate, to dataSource: ThrashTableDataSource) {
        let tableNode = dataSource.tableNode
        tableNode.performBatchUpdates(animated: false, updates: {
            dataSource.data = update.data

            tableNode.insert(sections: update.insertedSectionIndexes, animation: .none)
            tableNode.delete(sections: update.deletedSectionIndexes, animation: .none)
            tableNode.reload(sections: update.replacedSectionIndexes, animation: .none)

            for (section, indexes) in update.insertedItemIndexes.enumerated() {
                tableNode.insert(rows: indexes.map { IndexPath(row: $0, section: section) }, animation: .none)
            }
            for (section, indexes) in update.deletedItemIndexes.enumerated() {
                tableNode.delete(rows: indexes.map { IndexPath(row: $0, section: section) }, animation: .none)
            }
            for (section, indexes) in update.replacedItemIndexes.enumerated() {
                tableNode.reload(rows: indexes.map { IndexPath(row: $0, section: section) }, animation: .none)
            }
        }, completion: nil)
        tableNode.waitForUpdates()
    }

    /// Upstream `-verifyDataSource:`.
    private func verify(_ dataSource: ThrashTableDataSource, update: ThrashUpdate?) {
        let tableView = dataSource.tableView
        let data = dataSource.data
        let context = update.map { "\n\($0)" } ?? ""
        #expect(data.count == tableView.numberOfSections, "\(context)")
        for section in 0..<min(tableView.numberOfSections, data.count) {
            #expect(tableView.numberOfRows(inSection: section) == data[section].items.count, "\(context)")
            #expect(
                tableView.rectForHeader(inSection: section).size.height == thrashHeaderHeight(data[section]),
                "\(context)"
            )

            for row in 0..<min(tableView.numberOfRows(inSection: section), data[section].items.count) {
                let indexPath = IndexPath(row: row, section: section)
                let item = data[section].items[row]
                let node = tableView.node(indexPath: indexPath) as? ThrashTestNode
                #expect(node?.item == item, "Wrong node at index path \(indexPath)\(context)")
            }
        }
    }
}
