import Foundation
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLayout
@testable import KimeLists
import KimeUITestSupport
import Testing
import UIKit

// New suite (no upstream test file): pins the invalid-batch-update rule (see
// Sources/KimeLists/Data/InvalidBatchUpdateError.swift) against upstream
// `-[ASDataController updateWithChangeSet:]`, which re-raised `ASCollectionInvalidUpdateException`
// with the reason prefixed by `[validationErrorSource class]`, and against
// `suppressesInvalidCollectionUpdateExceptions` (here: `invalidUpdateHandler`).

// MARK: - Fakes

@MainActor private final class InvalidBatchUpdateTestsSource: DataControllerSource {
    var itemCounts: [Int] = [2]

    func dataController(
        _ dataController: DataController,
        nodeBlockAt indexPath: IndexPath
    ) -> (block: CellFactory, shouldAsyncLayout: Bool) {
        ({ CellNode() }, true)
    }

    func dataController(_ dataController: DataController, rowsInSection section: Int) -> Int {
        itemCounts[section]
    }

    func numberOfSections(in dataController: DataController) -> Int {
        itemCounts.count
    }

    func dataController(
        _ dataController: DataController,
        presentedSizeFor element: CellElement,
        matches size: CGSize
    ) -> Bool {
        true
    }

    func dataController(
        _ dataController: DataController,
        nodeModelForItemAt indexPath: IndexPath
    ) -> (any Sendable)? {
        nil
    }

    func dataController(
        _ dataController: DataController,
        shouldSynchronouslyProcess changeSet: HierarchyChangeSet
    ) -> Bool {
        false
    }

    var dataControllerShouldEagerlyLayoutNodes: Bool {
        true
    }

    var dataControllerShouldSerializeNodeCreation: Bool {
        false
    }

    func dataController(_ dataController: DataController, constrainedSizeForNodeAt indexPath: IndexPath) -> SizeRange {
        SizeRange(size: CGSize(width: 100, height: 44))
    }
}

@MainActor private final class InvalidBatchUpdateTestsDelegate: DataControllerDelegate {
    var receivedChangeSets = 0

    func dataController(
        _ dataController: DataController,
        update changeSet: HierarchyChangeSet,
        updates: @escaping @MainActor () -> Void
    ) {
        receivedChangeSets += 1
        updates()
        var changeSet = changeSet
        changeSet.executeCompletionHandler(finished: true)
    }
}

private final class InvalidBatchUpdateTestsCollectionDataSource: CollectionDataSource {
    var count = 2

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        count
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        { FixedSizeCellNode(size: CGSize(width: 50, height: 50)) }
    }
}

private final class InvalidBatchUpdateTestsTableDataSource: TableDataSource {
    var count = 2

    func rowCount(table: TableNode, section: Int) -> Int {
        count
    }

    func cellFactory(table: TableNode, indexPath: IndexPath) -> CellFactory? {
        { TestTextCellNode(text: "row") }
    }
}

/// A data controller with two processed items in one section.
@MainActor private func makeLoadedDataController() throws
    -> (DataController, InvalidBatchUpdateTestsSource, InvalidBatchUpdateTestsDelegate) {
    let source = InvalidBatchUpdateTestsSource()
    let delegate = InvalidBatchUpdateTestsDelegate()
    let dataController = DataController(dataSource: source, node: nil)
    dataController.delegate = delegate
    var reload = HierarchyChangeSet(oldItemCounts: [])
    reload.reloadData()
    try dataController.update(with: reload)
    dataController.waitUntilAllUpdatesAreProcessed()
    return (dataController, source, delegate)
}

@Suite @MainActor struct InvalidBatchUpdateTests {
    // MARK: Data controller

    // new: a change set that does not account for the new item count throws, prefixes the message
    // with the data source's type name, and applies nothing (upstream `updateWithChangeSet:`
    // `@catch` → `"%@: %@", [responsibleDataSource class], e.reason`).
    @Test func dataControllerThrowsWithSourcePrefixAndLeavesMapsUnchanged() throws {
        let (dataController, source, delegate) = try makeLoadedDataController()
        dataController.validationErrorSourceName = "MyDataSource"
        let pendingVersion = dataController.pendingMap.version
        let visibleVersion = dataController.visibleMap.version

        source.itemCounts = [3] // one more item, but no insert recorded
        let changeSet = HierarchyChangeSet(oldItemCounts: [2])
        do {
            try dataController.update(with: changeSet)
            Issue.record("expected InvalidBatchUpdateError")
        } catch {
            #expect(error.dataSourceTypeName == "MyDataSource")
            #expect(error.reason == .invalidNumberOfItems(
                section: 0,
                newCount: 3,
                oldCount: 2,
                inserted: 0,
                deleted: 0
            ))
            #expect(error.message == "MyDataSource: \(error.reason.description)")
            #expect(error.description == error.message)
        }

        dataController.waitUntilAllUpdatesAreProcessed()
        #expect(dataController.pendingMap.version == pendingVersion)
        #expect(dataController.visibleMap.version == visibleVersion)
        #expect(dataController.pendingMap.itemCount(section: 0) == 2)
        #expect(delegate.receivedChangeSets == 1)
    }

    // new: without a validation source the message is the validation message alone (upstream re-raised
    // the original exception when `validationErrorSource` was nil).
    @Test func dataControllerErrorWithoutSourceName() throws {
        let (dataController, source, _) = try makeLoadedDataController()
        source.itemCounts = [1]
        var changeSet = HierarchyChangeSet(oldItemCounts: [2])
        changeSet.deleteItems(at: [ip(0, 5)])
        do {
            try dataController.update(with: changeSet)
            Issue.record("expected InvalidBatchUpdateError")
        } catch {
            #expect(error.dataSourceTypeName == nil)
            #expect(error.reason == .deleteItemOutOfBounds(item: 5, section: 0, oldItemCount: 2))
            #expect(error.message == error.reason.description)
        }
        #expect(dataController.pendingMap.itemCount(section: 0) == 2)
    }

    // new: an invalid section count throws the section error first (upstream `_validateUpdate` order).
    @Test func dataControllerInvalidSectionCount() throws {
        let (dataController, source, _) = try makeLoadedDataController()
        source.itemCounts = [2, 1]
        let changeSet = HierarchyChangeSet(oldItemCounts: [2])
        #expect(throws: InvalidBatchUpdateError.self) { try dataController.update(with: changeSet) }
        #expect(dataController.pendingMap.sectionCount == 1)
    }

    // MARK: Nodes

    // new: the async batch-update API rethrows the error to the caller after resynchronising with
    // `reloadData` (rule in InvalidBatchUpdateError.swift; upstream raised the exception).
    @Test func collectionNodeAsyncBatchUpdateRethrows() async throws {
        let dataSource = InvalidBatchUpdateTestsCollectionDataSource()
        let node = CollectionNode(layout: UICollectionViewFlowLayout())
        node.dataSource = dataSource
        let (window, _) = hostInWindow(node)
        defer { window.isHidden = true }
        await node.reloadData()
        #expect(node.itemCount(section: 0) == 2)

        await #expect(throws: InvalidBatchUpdateError.self) {
            try await node.performBatchUpdates {
                dataSource.count = 3 // no insertItems: invalid
            }
        }

        node.waitForUpdates()
        #expect(node.itemCount(section: 0) == 3)
    }

    // new: the error names the node's data source type (upstream `validationErrorSource` is the
    // node's data source).
    @Test func collectionNodeErrorNamesDataSource() async throws {
        let dataSource = InvalidBatchUpdateTestsCollectionDataSource()
        let node = CollectionNode(layout: UICollectionViewFlowLayout())
        node.dataSource = dataSource
        let (window, _) = hostInWindow(node)
        defer { window.isHidden = true }
        await node.reloadData()

        do {
            _ = try await node.performBatchUpdates { dataSource.count = 0 }
            Issue.record("expected InvalidBatchUpdateError")
        } catch let error as InvalidBatchUpdateError {
            #expect(error.dataSourceTypeName?.contains("InvalidBatchUpdateTestsCollectionDataSource") == true)
            #expect(error.message.hasPrefix(error.dataSourceTypeName ?? "<none>"))
        }
    }

    // new: with `invalidUpdateHandler` set, the completion-handler API reports the error to the
    // handler, reloads the data and completes with `false` instead of trapping (replaces upstream
    // `suppressesInvalidCollectionUpdateExceptions`).
    @Test func tableNodeCompletionFormUsesInvalidUpdateHandler() {
        let dataSource = InvalidBatchUpdateTestsTableDataSource()
        let node = TableNode()
        node.dataSource = dataSource
        let (window, _) = hostInWindow(node)
        defer { window.isHidden = true }
        node.reloadData()
        node.waitForUpdates()
        #expect(node.rowCount(section: 0) == 2)

        var reported: [InvalidBatchUpdateError] = []
        node.invalidUpdateHandler = { reported.append($0) }
        var finished: Bool?
        node.performBatchUpdates(animated: false, updates: {
            dataSource.count = 4 // no insertRows: invalid
        }, completion: { finished = $0 })

        #expect(runRunLoop(until: { finished != nil }))
        #expect(finished == false)
        #expect(reported.count == 1)
        #expect(reported.first?.reason == .invalidNumberOfItems(
            section: 0,
            newCount: 4,
            oldCount: 2,
            inserted: 0,
            deleted: 0
        ))
        node.waitForUpdates()
        #expect(node.rowCount(section: 0) == 4)
    }

    // new: the same handler rule applies to a collection node's completion form.
    @Test func collectionNodeCompletionFormUsesInvalidUpdateHandler() {
        let dataSource = InvalidBatchUpdateTestsCollectionDataSource()
        let node = CollectionNode(layout: UICollectionViewFlowLayout())
        node.dataSource = dataSource
        let (window, _) = hostInWindow(node)
        defer { window.isHidden = true }
        node.reloadData()
        node.waitForUpdates()

        var reported = 0
        node.invalidUpdateHandler = { _ in reported += 1 }
        var finished: Bool?
        node.performBatchUpdates(updates: {
            dataSource.count = 1
            node.insert(items: [ip(0, 2)]) // insert into a section that shrank: invalid
        }, completion: { finished = $0 })

        #expect(runRunLoop(until: { finished != nil }))
        #expect(finished == false)
        #expect(reported == 1)
        node.waitForUpdates()
        #expect(node.itemCount(section: 0) == 1)
    }

    // new: the async form on a table node rethrows too.
    @Test func tableNodeAsyncBatchUpdateRethrows() async {
        let dataSource = InvalidBatchUpdateTestsTableDataSource()
        let node = TableNode()
        node.dataSource = dataSource
        let (window, _) = hostInWindow(node)
        defer { window.isHidden = true }
        await node.reloadData()

        await #expect(throws: InvalidBatchUpdateError.self) {
            try await node.performBatchUpdates {
                node.delete(rows: [ip(0, 7)], animation: .none)
                dataSource.count = 1
            }
        }
    }
}
