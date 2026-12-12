import Foundation
import KimeCore
import KimeData
import UIKit

/// A `TableNode` data source driven by `ListSnapshot` diffs with coalesced applies, off-main diffing
/// for large snapshots, and node reuse for moved/reconfigured rows.
@MainActor
open class TableDiffableDataSource<SectionID: Hashable & Sendable, ItemID: Hashable & Sendable>: TableDataSource {
    public typealias CellProvider = @MainActor (TableNode, IndexPath, ItemID) -> CellFactory

    public private(set) weak var tableNode: TableNode?
    public let cellProvider: CellProvider
    public var nodeModelProvider: (@MainActor (ItemID) -> (any Sendable)?)?
    public var defaultRowAnimation: UITableView.RowAnimation = .automatic

    let queue = DiffableApplyQueue<SectionID, ItemID>()
    private var target: DiffableNodeTarget<TableNode>?

    public init(tableNode: TableNode, cellProvider: @escaping CellProvider) {
        self.tableNode = tableNode
        self.cellProvider = cellProvider
        let target = DiffableNodeTarget(node: tableNode) { [weak self] view, update, animated in
            let animation: UITableView.RowAnimation = animated ? (self?.defaultRowAnimation ?? .automatic) : .none
            try? view.deleteSectionsInChangeSet(update.sectionDeletes, animation: animation)
            try? view.insertSectionsInChangeSet(update.sectionInserts, animation: animation)
            try? view.reloadSectionsInChangeSet(update.sectionReloads, animation: animation)
            try? view.deleteRowsInChangeSet(update.itemDeletes, animation: animation)
            try? view.insertRowsInChangeSet(update.itemInserts, animation: animation)
            try? view.reloadRowsInChangeSet(update.itemReconfigures, animation: animation)
        }
        self.target = target
        queue.target = target
        tableNode.dataSource = self
    }

    // MARK: Snapshots & identifiers

    /// Submit without suspending. The completion runs after this generation or a newer one is displayed.
    public func apply(
        _ snapshot: ListSnapshot<SectionID, ItemID>,
        animatingDifferences: Bool = true,
        completion: (@MainActor () -> Void)? = nil
    ) {
        queue.apply(snapshot, animatingDifferences: animatingDifferences, completion: completion)
    }

    /// Cancellation stops waiting. A snapshot already submitted to UIKit remains queued.
    public func apply(_ snapshot: ListSnapshot<SectionID, ItemID>, animatingDifferences: Bool = true) async throws {
        try Task.checkCancellation()
        await queue.apply(snapshot, animatingDifferences: animatingDifferences)
        try Task.checkCancellation()
    }

    public func itemIdentifier(at indexPath: IndexPath) -> ItemID? {
        itemIdentifier(indexPath: indexPath)
    }

    public func indexPath(for item: ItemID) -> IndexPath? {
        indexPath(item: item)
    }

    public func snapshot() -> ListSnapshot<SectionID, ItemID> {
        queue.latest
    }

    public func apply(snapshot: ListSnapshot<SectionID, ItemID>, animatingDifferences: Bool = true) async {
        await queue.apply(snapshot, animatingDifferences: animatingDifferences)
    }

    public func apply(
        snapshot: ListSnapshot<SectionID, ItemID>,
        animatingDifferences: Bool = true,
        completion: (@MainActor () -> Void)?
    ) {
        queue.apply(snapshot, animatingDifferences: animatingDifferences, completion: completion)
    }

    public func applyUsingReloadData(snapshot: ListSnapshot<SectionID, ItemID>) async {
        await queue.applySnapshotUsingReloadData(snapshot)
    }

    public func itemIdentifier(indexPath: IndexPath) -> ItemID? {
        queue.itemIdentifier(at: indexPath)
    }

    public func indexPath(item: ItemID) -> IndexPath? {
        queue.current.indexPath(item: item)
    }

    public func sectionIdentifier(index: Int) -> SectionID? {
        queue.sectionIdentifier(for: index)
    }

    public func index(section: SectionID) -> Int? {
        queue.current.index(section: section)
    }

    public var batchUpdateCount: Int {
        queue.batchCount
    }

    // MARK: TableDataSource

    open func sectionCount(table: TableNode) -> Int {
        queue.current.sectionCount
    }

    open func rowCount(table: TableNode, section: Int) -> Int {
        queue.numberOfItems(inSection: section)
    }

    open func model(table: TableNode, indexPath: IndexPath) -> (any Sendable)? {
        queue.nodeModel(at: indexPath, provider: nodeModelProvider)
    }

    open func cellFactory(table: TableNode, indexPath: IndexPath) -> CellFactory? {
        queue.nodeBlock(at: indexPath, modelProvider: nodeModelProvider) { item in
            cellProvider(table, indexPath, item)
        }
    }
}
