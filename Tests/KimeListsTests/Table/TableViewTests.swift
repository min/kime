import Foundation
@testable import KimeCore
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLayout
@testable import KimeLists
import KimeUITestSupport
import Testing
import UIKit

// Upstream: Tests/ASTableViewTests.mm.
//
// Adaptations (see the ledger):
// - Upstream created `ASTestTableView` directly and used the deprecated view-level API
//   (`asyncDataSource`, `beginUpdates` / `endUpdatesAnimated:completion:`, `reloadDataWithCompletion:`).
//   Here every table is a `TableNode(style:)`; its view is `node.tableView`, and edits go through the
//   node (`performBatchUpdates`, `reloadData`).
// - `ASTestDataController.numberOfAllNodesRelayouts` → `DataController.relayoutAllNodesCount`
//   (`tableNode.tableView.dataController`); `ASTestTableView.willDeallocBlock` → `TableNodeView.willDeallocate`.
// - The `ASReplaceMethodWithBlock(UITableView, reloadData)` swizzles → `TableNodeView.superUpdateCallLog`,
//   counting its "reloadData" entries.
// - `ASTestTextCellNode` (an `ASTextCellNode` counting main-thread layouts) → `LayoutCountingTextCellNode`,
//   a `TestTextCellNode` counting main-thread `calculateSizeThatFits(_:)` calls.
// - `ASEditableTextNode` (KimeNodes) → a view-backed node wrapping a `UITextView`;
//   `ASDKViewController` (KimeControllers) → `ListHostViewController`.

/// Upstream `NumberOfSections` / `NumberOfReloadIterations`.
private enum TableViewTestsConstants {
    static let numberOfSections = 10
    static let numberOfReloadIterations = 50
}

/// Upstream `ASTestTextCellNode`: counts measurements on the main thread and preload entries.
private final class LayoutCountingTextCellNode: TestTextCellNode {
    /// Upstream `numberOfLayoutsOnMainThread` (counted in `-layoutSpecThatFits:` there).
    nonisolated let layoutsOnMainThread = Counter()
    /// Upstream `didEnterPreloadStateCount`.
    var didEnterPreloadStateCount = 0

    nonisolated override func size(fitting constrainedSize: CGSize) -> CGSize {
        if Thread.isMainThread {
            layoutsOnMainThread.increment()
        }
        return super.size(fitting: constrainedSize)
    }

    override func didEnterPreload() {
        super.didEnterPreload()
        didEnterPreloadStateCount += 1
    }
}

/// Upstream `ASTableViewFilledDataSource`.
@MainActor private final class TableViewFilledDataSource: TableDataSource {
    var sectionCount = TableViewTestsConstants.numberOfSections
    var rowsPerSection = 20
    var nodeBlockForItem: (@Sendable (IndexPath) -> CellFactory)?

    func sectionCount(table: TableNode) -> Int {
        sectionCount
    }

    func rowCount(table: TableNode, section: Int) -> Int {
        rowsPerSection
    }

    func cellFactory(table: TableNode, indexPath: IndexPath) -> CellFactory? {
        if let nodeBlockForItem {
            return nodeBlockForItem(indexPath)
        }
        let section = indexPath.section
        let row = indexPath.row
        return {
            let textCellNode = LayoutCountingTextCellNode(text: "{\(section), \(row)}")
            textCellNode.backgroundColor = .white
            textCellNode.tintColor = .yellow
            return textCellNode
        }
    }
}

/// `ASTableViewFilledDataSource` with `usesSectionIndex = YES`: also a `UITableViewDataSource` so the
/// table's forwarder can pass the section-index callbacks to it.
@MainActor private final class TableViewSectionIndexDataSource: NSObject, TableDataSource, UITableViewDataSource {
    let rowsPerSection = 20

    func sectionCount(table: TableNode) -> Int {
        TableViewTestsConstants.numberOfSections
    }

    func rowCount(table: TableNode, section: Int) -> Int {
        rowsPerSection
    }

    func cellFactory(table: TableNode, indexPath: IndexPath) -> CellFactory? {
        let section = indexPath.section
        let row = indexPath.row
        return { LayoutCountingTextCellNode(text: "{\(section), \(row)}") }
    }

    /// Required by UITableViewDataSource; the table view intercepts both, so neither is called.
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        Issue.record("intercepted by TableNodeView")
        return 0
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        Issue.record("intercepted by TableNodeView")
        return UITableViewCell()
    }

    func sectionIndexTitles(for tableView: UITableView) -> [String]? {
        ["A", "B", "C"]
    }

    func tableView(_ tableView: UITableView, sectionForSectionIndexTitle title: String, at index: Int) -> Int {
        0
    }
}

/// Upstream `ASTableViewTestDelegate`: an empty data source with header/footer heights.
@MainActor private final class TableViewTestDelegate: NSObject, TableDataSource, UITableViewDelegate {
    var willDeallocate: (@MainActor () -> Void)?
    var headerHeight: CGFloat = 0
    var footerHeight: CGFloat = 0

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        footerHeight
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        headerHeight
    }

    isolated deinit {
        willDeallocate?()
    }
}

/// Upstream `-randomIndexSet`: a range of sections `[min(a, b), max(a, b))`.
private func randomSectionRange(using rng: inout SeededGenerator) -> IndexSet {
    let a = Int.random(in: 0..<(TableViewTestsConstants.numberOfSections - 1), using: &rng)
    let b = Int.random(in: 0..<(TableViewTestsConstants.numberOfSections - 1), using: &rng)
    return IndexSet(integersIn: min(a, b)..<max(a, b))
}

/// Upstream `-randomIndexPathsExisting:rowCount:`.
private func randomIndexPaths(existing: Bool, rowCount: Int, using rng: inout SeededGenerator) -> [IndexPath] {
    var indexPaths: [IndexPath] = []
    for section in randomSectionRange(using: &rng) {
        let rows = existing ? 0..<rowCount : rowCount..<(rowCount * 2)
        for row in rows {
            // Sporadically skip rows, but only when reloading existing rows.
            if existing, Bool.random(using: &rng) {
                continue
            }
            indexPaths.append(IndexPath(row: row, section: section))
        }
    }
    return indexPaths
}

@Suite @MainActor struct TableViewTests {
    private let sections = TableViewTestsConstants.numberOfSections

    // upstream: ASTableViewTests.testDataSourceImplementsNecessaryMethods
    // Upstream asserted that assigning an object lacking the required data-source methods throws. A
    // `TableDataSource` conformance is checked by the compiler, so only the "conforming data source is
    // accepted" half remains.
    @Test func dataSourceImplementsNecessaryMethods() {
        let node = TableNode(style: .plain)
        node.frame = CGRect(x: 0, y: 0, width: 100, height: 400)
        _ = node.tableView

        let dataSource = TableViewFilledDataSource()
        node.dataSource = dataSource
        #expect(node.dataSource === dataSource)
    }

    // upstream: ASTableViewTests.testConstrainedSizeForRowAtIndexPath
    @Test func constrainedSizeForRowAtIndexPath() async {
        let node = TableNode(style: .plain)
        node.frame = CGRect(x: 0, y: 0, width: 100, height: 400)
        let tableView = node.tableView

        let dataSource = TableViewFilledDataSource()
        node.rowSizeRange = { _ in SizeRange(size: CGSize(width: 10, height: 42)) }
        node.dataSource = dataSource

        await node.reloadData()
        node.waitForUpdates()
        tableView.setNeedsLayout()
        tableView.layoutIfNeeded()

        let separatorHeight = 1.0 / ScreenScale.current
        for section in 0..<sections {
            for row in 0..<tableView.numberOfRows(inSection: section) {
                let rect = tableView.rectForRow(at: IndexPath(row: row, section: section))
                #expect(rect.size.width == 100) // specified width should be ignored for table
                #expect(abs(rect.size.height - (42 + separatorHeight)) < 1e-5)
            }
        }

        withExtendedLifetime(dataSource) {}
    }

    // upstream: ASTableViewTests.DISABLED_testTableViewDoesNotRetainItselfAndDelegate
    @Test(.disabled("upstream DISABLED_: written for manual retain/release (\"TODO: Convert this to ARC\")"))
    func tableViewDoesNotRetainItselfAndDelegate() {
        let tableViewDeallocations = Counter()
        let delegateDeallocations = Counter()

        do {
            let node = TableNode(style: .plain)
            node.tableView.willDeallocate = { _ in tableViewDeallocations.increment() }

            do {
                let delegate = TableViewTestDelegate()
                delegate.willDeallocate = { delegateDeallocations.increment() }
                node.dataSource = delegate
                node.uiKitDelegate = delegate
            }
            #expect(delegateDeallocations.count == 1, "unexpected delegate lifetime")
        }
        #expect(tableViewDeallocations.count == 1, "unexpected table view lifetime")
    }

    // upstream: ASTableViewTests.DISABLED_testReloadData
    @Test(.disabled("upstream DISABLED_: randomized reload stress test, disabled upstream")) func reloadData() async {
        // Keep the viewport moderately sized so that new cells are loaded on scrolling.
        let node = TableNode(style: .plain)
        node.frame = CGRect(x: 0, y: 0, width: 100, height: 500)
        let tableView = node.tableView

        let dataSource = TableViewFilledDataSource()
        node.dataSource = dataSource

        await node.reloadData()

        var rng = SeededGenerator(seed: 0x7AB1E)
        for _ in 0..<TableViewTestsConstants.numberOfReloadIterations {
            let rowAnimation: UITableView.RowAnimation = Bool.random(using: &rng) ? .middle : .none
            let animatedScroll = Bool.random(using: &rng)
            let reloadRowsInsteadOfSections = Bool.random(using: &rng)
            let runLoopDelay: TimeInterval = Bool.random(using: &rng) ? 1.0 / Double(1 + Int.random(
                in: 0..<500,
                using: &rng
            )) : 0
            let useBatchUpdates = Int.random(in: 0..<3, using: &rng) == 0

            let iteration = {
                if reloadRowsInsteadOfSections {
                    let indexPaths = randomIndexPaths(existing: true, rowCount: dataSource.rowsPerSection, using: &rng)
                    node.reload(rows: indexPaths, animation: rowAnimation)
                } else {
                    node.reload(sections: randomSectionRange(using: &rng), animation: rowAnimation)
                }
                let maxOffset = max(Int(tableView.contentSize.height - tableView.bounds.size.height), 1)
                node.set(
                    contentOffset: CGPoint(x: 0, y: Int.random(in: 0..<maxOffset, using: &rng)),
                    animated: animatedScroll
                )
                if runLoopDelay > 0 {
                    // Run other stuff on the main queue for between 2ms and 1000ms.
                    runRunLoop(for: runLoopDelay)
                }
            }

            if useBatchUpdates {
                node.performBatchUpdates(animated: true, updates: iteration, completion: nil)
            } else {
                iteration()
            }
        }
    }

    // upstream: ASTableViewTests.testRelayoutAllNodesWithNonZeroSizeInitially
    @Test func relayoutAllNodesWithNonZeroSizeInitially() async throws {
        // Initial width of the table view is non-zero and all nodes are measured with this size.
        // Any subsequent size change must trigger a relayout.
        let finalSize = CGSize(width: 100, height: 500)
        // Width and height are swapped so that a later size change will simulate a rotation.
        let node = TableNode(style: .plain)
        node.frame = CGRect(x: 0, y: 0, width: finalSize.height, height: finalSize.width)
        let tableView = node.tableView

        let dataSource = TableViewFilledDataSource()
        node.dataSource = dataSource

        tableView.layoutIfNeeded()

        #expect(tableView.dataController.relayoutAllNodesCount == 0)
        try await triggerSizeChangeAndAssertRelayoutAllNodes(node, newSize: finalSize)
        withExtendedLifetime(dataSource) {}
    }

    // upstream: ASTableViewTests.testRelayoutVisibleRowsWhenEditingModeIsChanged
    @Test func relayoutVisibleRowsWhenEditingModeIsChanged() async throws {
        let tableViewSize = CGSize(width: 100, height: 500)
        let node = TableNode(style: .plain)
        node.frame = CGRect(origin: .zero, size: tableViewSize)
        let tableView = node.tableView

        let dataSource = TableViewFilledDataSource()
        // Currently this test requires that the text in the cell node fills the visible width, so
        // we use the long description for the index path.
        dataSource.nodeBlockForItem = { indexPath in
            { LayoutCountingTextCellNode(text: "\(indexPath)") }
        }
        node.dataSource = dataSource

        try await triggerFirstLayoutMeasurement(node)

        let visibleNodes = node.visibleNodes
        #expect(visibleNodes.count > 0)

        // Cause table view to enter editing mode. Visible nodes should be re-measured on main
        // thread with the new (smaller) content view width. Other nodes are untouched.
        try await node.performBatchUpdates(animated: true) {
            tableView.setEditing(true, animated: false)
        }
        for section in 0..<sections {
            for row in 0..<dataSource.rowsPerSection {
                let cellNode = try #require(node.node(indexPath: IndexPath(
                    row: row,
                    section: section
                )) as? LayoutCountingTextCellNode)
                if visibleNodes.contains(where: { $0 === cellNode }) {
                    #expect(cellNode.layoutsOnMainThread.count == 1)
                    #expect(cellNode.measuredSizeRange.max.width < tableViewSize.width)
                } else {
                    #expect(cellNode.layoutsOnMainThread.count == 0)
                    #expect(cellNode.measuredSizeRange.max.width == tableViewSize.width)
                }
            }
        }

        // Cause table view to leave editing mode. Visible nodes should be re-measured again. All
        // nodes should have max constrained width equal to the table view width.
        try await node.performBatchUpdates(animated: true) {
            tableView.setEditing(false, animated: false)
        }
        for section in 0..<sections {
            for row in 0..<dataSource.rowsPerSection {
                let cellNode = try #require(node.node(indexPath: IndexPath(
                    row: row,
                    section: section
                )) as? LayoutCountingTextCellNode)
                let visible = visibleNodes.contains(where: { $0 === cellNode })
                #expect(cellNode.layoutsOnMainThread.count == (visible ? 2 : 0))
                #expect(cellNode.measuredSizeRange.max.width == tableViewSize.width)
            }
        }
    }

    // upstream: ASTableViewTests.DISABLED_testRelayoutRowsAfterEditingModeIsChangedAndTheyBecomeVisible
    @Test(
        .disabled("upstream DISABLED_: relayout of rows that become visible after an editing change, disabled upstream")
    ) func relayoutRowsAfterEditingModeIsChangedAndTheyBecomeVisible() async throws {
        let tableViewSize = CGSize(width: 100, height: 500)
        let node = TableNode(style: .plain)
        node.frame = CGRect(origin: .zero, size: tableViewSize)
        let tableView = node.tableView

        let dataSource = TableViewFilledDataSource()
        node.dataSource = dataSource

        try await triggerFirstLayoutMeasurement(node)

        // Cause table view to enter editing mode and then scroll to the bottom. The last node should
        // be re-measured on main thread with the new (smaller) content view width.
        let lastRowIndexPath = IndexPath(row: dataSource.rowsPerSection - 1, section: sections - 1)
        try await node.performBatchUpdates(animated: true) {
            tableView.setEditing(true, animated: false)
            tableView.setContentOffset(CGPoint(x: 0, y: CGFloat.greatestFiniteMagnitude), animated: true)
        }
        let cellNode = try #require(node.node(indexPath: lastRowIndexPath) as? LayoutCountingTextCellNode)
        #expect(cellNode.layoutsOnMainThread.count == 1)
        #expect(cellNode.measuredSizeRange.max.width < tableViewSize.width)
    }

    // upstream: ASTableViewTests.testIndexPathForNode
    @Test func indexPathForNode() async throws {
        let node = TableNode(style: .plain)
        node.frame = CGRect(x: 0, y: 0, width: 100, height: 500)
        let dataSource = TableViewFilledDataSource()
        node.dataSource = dataSource

        await node.reloadData()
        for section in 0..<sections {
            for row in 0..<dataSource.rowsPerSection {
                let indexPath = IndexPath(row: row, section: section)
                let cellNode = try #require(node.node(indexPath: indexPath))
                let reportedIndexPath = node.indexPath(node: cellNode)
                #expect(reportedIndexPath?.row == indexPath.row)
            }
        }
    }

    // upstream: ASTableViewTests.testThatTableNodeConformsToExpectedProtocols
    // Upstream guarded against the ObjC runtime missing category conformances.
    @Test func thatTableNodeConformsToExpectedProtocols() {
        let node: Any = TableNode(style: .plain)
        #expect(node is any RangeModeUpdating)
    }

    // upstream: ASTableViewTests.testThatInitialDataLoadHappensInOneShot
    // The log is enabled as soon as the view exists (upstream swizzled before the first data query,
    // which is also what loaded the view).
    @Test func thatInitialDataLoadHappensInOneShot() {
        let node = TableNode(style: .plain)
        let dataSource = TableViewFilledDataSource()
        node.frame = CGRect(x: 0, y: 0, width: 100, height: 100)

        node.dataSource = dataSource

        let tableView = node.tableView
        tableView.superUpdateCallLog = []

        #expect(node.sectionCount > 0)
        node.waitForUpdates()
        #expect(tableView.numberOfSections > 0)

        // The first reloadData call helps prevent UITableView from calling it multiple times while
        // the data controller is working. The second reloadData call is the real one.
        let reloadCallCount = (tableView.superUpdateCallLog ?? []).count(where: { $0 == "reloadData" })
        #expect(reloadCallCount == 2)
    }

    // upstream: ASTableViewTests.testThatReloadDataHappensInOneShot
    @Test func thatReloadDataHappensInOneShot() {
        let node = TableNode(style: .plain)
        let dataSource = TableViewFilledDataSource()
        node.frame = CGRect(x: 0, y: 0, width: 100, height: 100)

        node.dataSource = dataSource

        // Load initial data.
        #expect(node.sectionCount > 0)
        node.waitForUpdates()
        #expect(node.tableView.numberOfSections > 0)

        // Reload data.
        node.tableView.superUpdateCallLog = []
        node.reloadData()
        node.waitForUpdates()

        // Assert that the beginning of the call pattern is correct. There is currently noise that
        // comes after that we will allow for this test.
        let reloadCallCount = (node.tableView.superUpdateCallLog ?? []).count(where: { $0 == "reloadData" })
        #expect(reloadCallCount == 1)
    }

    // upstream: ASTableViewTests.testThatNodeConstrainedSizesAreCorrectIfReloadIsPreempted
    // Tests an issue where, if the table is loaded before the first layout pass, the nodes are first
    // measured with a constrained width of 0.
    @Test func thatNodeConstrainedSizesAreCorrectIfReloadIsPreempted() throws {
        let node = TableNode(style: .plain)
        let dataSource = TableViewFilledDataSource()
        let cellWidth: CGFloat = 320
        node.frame = CGRect(x: 0, y: 0, width: cellWidth, height: 480)

        node.dataSource = dataSource

        // Trigger data load BEFORE first layout pass, to ensure constrained size is correct.
        #expect(node.sectionCount > 0)
        node.waitForUpdates()

        // Upstream: ASSizeRangeMake({cellWidth, 0}) with max.height = CGFLOAT_MAX.
        let expectedSizeRange = SizeRange(
            min: CGSize(width: cellWidth, height: 0),
            max: CGSize(width: cellWidth, height: CGFloat.greatestFiniteMagnitude)
        )

        for section in 0..<node.sectionCount {
            for row in 0..<node.rowCount(section: section) {
                let cellNode = try #require(node.node(indexPath: IndexPath(
                    row: row,
                    section: section
                )) as? LayoutCountingTextCellNode)
                #expect(cellNode.measuredSizeRange == expectedSizeRange)
                #expect(cellNode.layoutsOnMainThread.count == 0)
            }
        }
    }

    // upstream: ASTableViewTests.testSectionIndexHandling
    @Test func sectionIndexHandling() throws {
        let node = TableNode(style: .plain)
        let dataSource = TableViewSectionIndexDataSource()
        node.frame = CGRect(x: 0, y: 0, width: 320, height: 480)

        node.dataSource = dataSource

        // Trigger data load.
        #expect(node.sectionCount > 0)
        #expect(node.rowCount(section: 0) > 0)

        // UITableView's section index view is added only after some rows were inserted to the
        // table. All nodes loaded and measured during the initial reload used an outdated
        // constrained width (the full width, 320), so force a new layout pass so the table picks
        // up a new constrained size and applies it to its nodes.
        node.setNeedsLayout()
        node.tableView.layoutIfNeeded()
        node.waitForUpdates()

        let cell = try #require(node.tableView.cellForRow(at: IndexPath(row: 0, section: 0)))

        let cellWidth = cell.contentView.frame.size.width
        #expect(cellWidth > 0 && cellWidth < 320, "Expected cell width to be about 305. Width: \(cellWidth)")

        let expectedSizeRange = SizeRange(
            min: CGSize(width: cellWidth, height: 0),
            max: CGSize(width: cellWidth, height: CGFloat.greatestFiniteMagnitude)
        )

        for section in 0..<node.sectionCount {
            for row in 0..<node.rowCount(section: section) {
                let cellNode = try #require(node.node(indexPath: IndexPath(
                    row: row,
                    section: section
                )) as? LayoutCountingTextCellNode)
                #expect(cellNode.measuredSizeRange == expectedSizeRange)
                // We have to accept a relayout on main thread, since the index bar won't show up
                // until some of the cells are inserted.
                #expect(cellNode.layoutsOnMainThread.count <= 1)
            }
        }
    }

    // upstream: ASTableViewTests.testThatNilBatchUpdatesCanBeSubmitted
    @Test func thatNilBatchUpdatesCanBeSubmitted() {
        let node = TableNode(style: .plain)

        // Passing nil blocks should not crash.
        node.performBatchUpdates(updates: nil, completion: nil)
        node.performBatchUpdates(animated: false, updates: nil, completion: nil)
    }

    // upstream: ASTableViewTests.testItemsInsertedIntoThePreloadRangeGetPreloaded
    @Test func itemsInsertedIntoThePreloadRangeGetPreloaded() async throws {
        // Start table node setup (upstream ATableViewTestController).
        let tableNode = TableNode(style: .plain)
        tableNode.frame = CGRect(x: 0, y: 0, width: 100, height: 500)
        let dataSource = TableViewFilledDataSource()
        tableNode.dataSource = dataSource
        let testController = UIViewController()
        testController.view.addSubview(tableNode.view)

        let window = makeTestWindow()
        window.rootViewController = testController
        window.makeKeyAndVisible()

        tableNode.set(
            tuning: RangeTuningParameters(leadingBufferScreenfuls: 1, trailingBufferScreenfuls: 1),
            mode: .minimum,
            type: .preload
        )
        tableNode.update(rangeMode: .minimum)

        tableNode.reloadData(completion: nil)
        tableNode.waitForUpdates()
        tableNode.tableView.layoutIfNeeded()
        // End table node setup.

        let lastVisibleIndex = try #require(tableNode.indexPathsForVisibleRows.max())

        let itemCount = dataSource.rowsPerSection
        let isLastItemInSection = lastVisibleIndex.row == itemCount - 1
        let nextItemSection = isLastItemInSection ? lastVisibleIndex.section + 1 : lastVisibleIndex.section
        let nextItemRow = isLastItemInSection ? 0 : lastVisibleIndex.row + 1

        #expect(
            dataSource.sectionCount > nextItemSection,
            "There is no item after the last visible item. Update the section/row counts so that there is one for this test to work properly."
        )
        #expect(
            dataSource.rowsPerSection > nextItemRow,
            "There is no item after the last visible item. Update the section/row counts so that there is one for this test to work properly."
        )

        let nextItemIndexPath = IndexPath(row: nextItemRow, section: nextItemSection)
        var nodeBeforeUpdate = tableNode.node(indexPath: nextItemIndexPath) as? LayoutCountingTextCellNode

        // Batch update with no changes; tuning params set to 1 screenful.
        try await tableNode.performBatchUpdates {}
        var nodeAfterUpdate = tableNode.node(indexPath: nextItemIndexPath) as? LayoutCountingTextCellNode

        #expect(nodeBeforeUpdate === nodeAfterUpdate, "Node should not have changed since no updates were made.")
        #expect(nodeAfterUpdate?.didEnterPreloadStateCount == 1, "Node should have been preloaded.")

        // Batch update with changes; tuning params set to 1 screenful.
        try await tableNode.performBatchUpdates {
            tableNode.delete(rows: [nextItemIndexPath], animation: .none)
            tableNode.insert(rows: [nextItemIndexPath], animation: .none)
        }
        nodeAfterUpdate = tableNode.node(indexPath: nextItemIndexPath) as? LayoutCountingTextCellNode

        #expect(nodeBeforeUpdate !== nodeAfterUpdate, "Node should have changed after updating.")
        #expect(nodeAfterUpdate?.didEnterPreloadStateCount == 1, "New node should have been preloaded.")

        tableNode.set(
            tuning: RangeTuningParameters(leadingBufferScreenfuls: 0, trailingBufferScreenfuls: 0),
            mode: .minimum,
            type: .preload
        )
        tableNode.update(rangeMode: .minimum)

        // Batch update with changes; tuning params set to 0 screenfuls.
        nodeBeforeUpdate = nodeAfterUpdate
        try await tableNode.performBatchUpdates {
            tableNode.delete(rows: [nextItemIndexPath], animation: .none)
            tableNode.insert(rows: [nextItemIndexPath], animation: .none)
        }
        let nodeAfterUpdateZeroScreenfuls = tableNode.node(indexPath: nextItemIndexPath) as? LayoutCountingTextCellNode

        #expect(nodeBeforeUpdate !== nodeAfterUpdateZeroScreenfuls, "Node should have changed after updating.")
        #expect(
            nodeAfterUpdateZeroScreenfuls?.didEnterPreloadStateCount == 0,
            "New node should NOT have been preloaded."
        )

        withExtendedLifetime(window) {}
    }

    // upstream: ASTableViewTests.testIssue2252
    // https://github.com/facebook/AsyncDisplayKit/issues/2252#issuecomment-263689979
    // Rows are fixed-size cells making 44 pt rows, which the asserted first-row rect depends on
    // (`TestTextCellNode` rows are 20 pt). A row is its node's height plus the 1 / scale separator
    // (`heightForRowAt`, as `constrainedSizeForRowAtIndexPath` asserts), so the node is
    // 44 - 1 / scale.
    @Test func issue2252() async throws {
        // Hard-code an iPhone 7 screen. There's something particular about this geometry that
        // causes the issue to repro.
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 667))

        let node = TableNode(style: .grouped)
        node.frame = window.bounds
        let delegate = TableViewTestDelegate()
        delegate.headerHeight = 32
        delegate.footerHeight = 0.01
        node.uiKitDelegate = delegate
        let dataSource = TableViewFilledDataSource()
        dataSource.rowsPerSection = 1
        dataSource.nodeBlockForItem = { _ in
            { FixedSizeCellNode(size: CGSize(width: 375, height: 44 - 1 / ScreenScale.current)) }
        }
        node.dataSource = dataSource
        let viewController = ListHostViewController(node: node)
        let tabController = UITabBarController()
        tabController.viewControllers = [viewController]
        tabController.tabBar.isTranslucent = false
        window.rootViewController = tabController
        window.makeKeyAndVisible()

        window.layoutIfNeeded()
        node.waitForUpdates()
        #expect(node.tableView.numberOfSections == sections)
        #expect(
            node.rect(row: IndexPath(row: 0, section: 0)) == CGRect(x: 0, y: 32, width: 375, height: 44),
            "This test requires very specific geometry. The rect for the first row should match up."
        )

        // Upstream: a 0.2 s main-queue timer submitting a section reload, 20 times.
        let totalCount = 20
        let completed = Counter()
        for _ in 0..<totalCount {
            node.performBatchUpdates(updates: {
                node.reload(
                    sections: IndexSet(integersIn: 0..<TableViewTestsConstants.numberOfSections),
                    animation: .none
                )
            }, completion: { _ in
                completed.increment()
            })
            try await Task.sleep(for: .milliseconds(200))
        }
        #expect(await waitUntil(timeout: 60) { completed.count == totalCount }, "Did a bunch of rounds of updates.")
        // Upstream kept the run loop going 2 s after the last update to let a crash surface.
        try await Task.sleep(for: .seconds(2))

        withExtendedLifetime((window, delegate, dataSource)) {}
    }

    // upstream: ASTableViewTests.testThatInvalidUpdateExceptionReasonContainsDataSourceClassName
    // `ASCollectionInvalidUpdateException` → `InvalidBatchUpdateError` delivered to `invalidUpdateHandler`.
    @Test func thatInvalidUpdateExceptionReasonContainsDataSourceClassName() {
        let node = TableNode(style: .grouped)
        node.bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        let dataSource = TableViewFilledDataSource()
        node.dataSource = dataSource

        // Force node to load initial data.
        node.view.layoutIfNeeded()

        // Submit an invalid update; ensure the data source type is included in the reason.
        let errors = CallRecorder<InvalidBatchUpdateError>()
        node.invalidUpdateHandler = { errors.append($0) }
        node.delete(sections: IndexSet(integer: 1000), animation: .none)
        runRunLoop(until: { errors.count > 0 })

        #expect(errors.count == 1, "Expected validation to fail.")
        let typeName = String(describing: type(of: dataSource))
        for error in errors.values {
            #expect(
                error.message.contains(typeName),
                "Expected validation reason to contain the data source class name. Got:\n\(error.message)"
            )
        }
    }

    // upstream: ASTableViewTests.testAutomaticallyAdjustingContentOffset
    @Test func automaticallyAdjustingContentOffset() {
        let node = TableNode(style: .plain)
        node.adjustsContentOffset = true
        node.bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        let dataSource = TableViewFilledDataSource()
        node.dataSource = dataSource

        node.view.layoutIfNeeded()
        node.waitForUpdates()
        let rowHeight = node.tableView.rectForRow(at: IndexPath(row: 0, section: 0)).size.height
        // Scroll to row (0,1) + 10pt.
        node.contentOffset = CGPoint(x: 0, y: rowHeight + 10)

        node.performBatchUpdates(animated: false, updates: {
            // Delete row 0 from all sections (a consequence of how the filled data source is built).
            dataSource.rowsPerSection -= 1
            for section in 0..<TableViewTestsConstants.numberOfSections {
                node.delete(rows: [IndexPath(row: 0, section: section)], animation: .automatic)
            }
        }, completion: nil)
        node.waitForUpdates()

        // Now that row (0,0) is deleted, we should have slid up to be at just 10, i.e. we should
        // have subtracted the deleted row height from our content offset.
        #expect(node.contentOffset.y == 10)
    }

    // upstream: ASTableViewTests.testTableViewReloadDoesReloadIfEditableTextNodeIsFirstResponder
    // `ASEditableTextNode` (KimeNodes) → a view-backed node wrapping a `UITextView`.
    @Test func tableViewReloadDoesReloadIfEditableTextNodeIsFirstResponder() {
        let editableTextNode = Node(viewProvider: { UITextView() })

        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 375, height: 667))
        let node = TableNode(style: .grouped)
        node.frame = window.bounds
        window.add(subnode: node)

        let dataSource = TableViewFilledDataSource()
        dataSource.rowsPerSection = 1
        dataSource.sectionCount = 1
        dataSource.nodeBlockForItem = { _ in
            {
                let cellNode = CellNode()
                cellNode.managesSubnodes = true
                cellNode.layoutProvider = { _, _ in
                    InsetLayout(
                        insets: LayoutInsets(top: 10, left: 10, bottom: 10, right: 10),
                        child: editableTextNode
                    )
                }
                return cellNode
            }
        }
        node.dataSource = dataSource

        // Reload the data for the initial load.
        node.reloadData()
        node.waitForUpdates()
        node.setNeedsLayout()
        node.layoutIfNeeded()

        // Set the text view as first responder.
        editableTextNode.view.becomeFirstResponder()

        // Change data source count and try to reload a second time.
        dataSource.rowsPerSection = 2
        node.reloadData()
        node.waitForUpdates()

        // Check that numberOfRows in section 0 is 2.
        #expect(node.rowCount(section: 0) == 2)
        #expect(node.tableView.numberOfRows(inSection: 0) == 2)

        withExtendedLifetime(window) {}
    }

    // upstream: ASTableViewTests.testTintColorIsPropagatedToTableViewCell
    @Test func tintColorIsPropagatedToTableViewCell() async {
        // If a tint color is explicitly defined on a cell node, it is applied to the UIKit cell.
        let node = TableNode(style: .plain)
        node.frame = CGRect(x: 0, y: 0, width: 100, height: 500)
        let dataSource = TableViewFilledDataSource()
        node.dataSource = dataSource

        await node.reloadData()
        node.waitForUpdates()
        let uikitCell = node.tableView.cellForRow(at: IndexPath(row: 0, section: 0))
        #expect(uikitCell?.tintColor.cgColor == UIColor.yellow.cgColor)
    }

    // upstream: ASTableViewTests.testAllPendingStatePropertiesTransferredToView
    // Upstream compared `view.asyncDelegate` / `view.asyncDataSource`; here the view's owning node and
    // the node's delegates are checked after the load.
    @Test func allPendingStatePropertiesTransferredToView() {
        // Create node without loading view.
        let node = TableNode(style: .plain)

        #expect(!node.isLoaded, "View should not be loaded before setting properties")

        // Set pending state properties before view loads.
        node.leadingScreensForBatching = 3.6
        node.inverted = true
        node.allowsSelectionDuringEditing = true
        node.allowsMultipleSelection = true
        node.allowsMultipleSelectionDuringEditing = true
        node.isPagingEnabled = true
        node.adjustsContentOffset = false
        let testInsets = UIEdgeInsets(top: 10, left: 20, bottom: 30, right: 40)
        node.contentInset = testInsets
        let testOffset = CGPoint(x: 50, y: 60)
        node.contentOffset = testOffset
        let delegate = TableViewTestDelegate()
        node.uiKitDelegate = delegate
        let dataSource = TableViewFilledDataSource()
        node.dataSource = dataSource

        // Load the view (triggers pending state transfer).
        let view = node.tableView

        #expect(node.isLoaded, "View should be loaded after accessing node.view")

        // Verify properties were transferred correctly.
        #expect(view.leadingScreensForBatching == 3.6, "leadingScreensForBatching should transfer from pending state")
        #expect(view.inverted == true, "inverted should transfer from pending state")
        #expect(
            view.allowsSelectionDuringEditing == true,
            "allowsSelectionDuringEditing should transfer from pending state"
        )
        #expect(view.allowsMultipleSelection == true, "allowsMultipleSelection should transfer from pending state")
        #expect(
            view.allowsMultipleSelectionDuringEditing == true,
            "allowsMultipleSelectionDuringEditing should transfer from pending state"
        )
        #expect(view.contentInset == testInsets, "contentInset should transfer from pending state")
        #expect(view.contentOffset == testOffset, "contentOffset should transfer from pending state")
        #expect(
            view.adjustsContentOffset == false,
            "adjustsContentOffset should transfer from pending state"
        )
        #expect(view.isPagingEnabled == true, "pagingEnabled should transfer from pending state")
        #expect(view.tableNode === node)
        #expect(node.uiKitDelegate === delegate, "delegate should transfer from pending state")
        #expect(node.dataSource === dataSource, "dataSource should transfer from pending state")
    }

    // MARK: Helpers

    /// Upstream `-triggerFirstLayoutMeasurementForTableView:`.
    private func triggerFirstLayoutMeasurement(_ node: TableNode) async throws {
        let tableView = node.tableView
        await node.reloadData()
        for section in 0..<sections {
            for row in 0..<tableView.numberOfRows(inSection: section) {
                let cellNode = try #require(node.node(indexPath: IndexPath(
                    row: row,
                    section: section
                )) as? LayoutCountingTextCellNode)
                #expect(cellNode.layoutsOnMainThread.count == 0)
                #expect(cellNode.measuredSizeRange.max.width == tableView.frame.size.width)
            }
        }
        tableView.setNeedsLayout()
        tableView.layoutIfNeeded()
        node.waitForUpdates()
    }

    /// Upstream `-triggerSizeChangeAndAssertRelayoutAllNodesForTableView:newSize:`.
    private func triggerSizeChangeAndAssertRelayoutAllNodes(_ node: TableNode, newSize: CGSize) async throws {
        let tableView = node.tableView
        try await node.performBatchUpdates(animated: false) {
            var frame = tableView.frame
            frame.size = newSize
            tableView.frame = frame
            tableView.layoutIfNeeded()
        }

        #expect(tableView.dataController.relayoutAllNodesCount == 1)
        for section in 0..<sections {
            for row in 0..<tableView.numberOfRows(inSection: section) {
                let cellNode = try #require(node.node(indexPath: IndexPath(
                    row: row,
                    section: section
                )) as? LayoutCountingTextCellNode)
                #expect(cellNode.layoutsOnMainThread.count <= 1)
                #expect(cellNode.measuredSizeRange.max.width == newSize.width)
            }
        }
    }
}
