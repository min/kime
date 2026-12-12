import Foundation
import KimeCore
import KimeData
import UIKit

/// A `CollectionNode` data source driven by `ListSnapshot` diffs with coalesced applies, off-main diffing
/// for large snapshots, and node reuse for moved/reconfigured items.
@MainActor open class CollectionDiffableDataSource<
    SectionID: Hashable & Sendable,
    ItemID: Hashable & Sendable
>: CollectionDataSource {
    public typealias CellProvider = @MainActor (CollectionNode, IndexPath, ItemID) -> CellFactory
    public typealias SupplementaryProvider = @MainActor (CollectionNode, String, IndexPath) -> CellFactory?

    public private(set) weak var collectionNode: CollectionNode?
    public let cellProvider: CellProvider
    public var supplementaryProvider: SupplementaryProvider?
    public var supplementaryElementKindsProvider: (@MainActor (CollectionNode, Int, SectionID) -> [String])?
    public var nodeModelProvider: (@MainActor (ItemID) -> (any Sendable)?)?
    public var sectionContextProvider: (@MainActor (CollectionNode, Int, SectionID) -> (any SectionContext)?)?

    let queue = DiffableApplyQueue<SectionID, ItemID>()
    private let target: DiffableNodeTarget<CollectionNode>

    public init(collectionNode: CollectionNode, cellProvider: @escaping CellProvider) {
        self.collectionNode = collectionNode
        self.cellProvider = cellProvider
        target = DiffableNodeTarget(node: collectionNode) { view, update, _ in
            view.deleteSectionsInChangeSet(update.sectionDeletes)
            view.insertSectionsInChangeSet(update.sectionInserts)
            view.reloadSectionsInChangeSet(update.sectionReloads)
            view.deleteItemsInChangeSet(update.itemDeletes)
            view.insertItemsInChangeSet(update.itemInserts)
            view.reloadItemsInChangeSet(update.itemReconfigures)
        }
        queue.target = target
        collectionNode.dataSource = self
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

    // MARK: CollectionDataSource

    open func sectionCount(collection: CollectionNode) -> Int {
        queue.current.sectionCount
    }

    open func itemCount(collection: CollectionNode, section: Int) -> Int {
        queue.numberOfItems(inSection: section)
    }

    open func model(collection: CollectionNode, indexPath: IndexPath) -> (any Sendable)? {
        queue.nodeModel(at: indexPath, provider: nodeModelProvider)
    }

    open func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        queue.nodeBlock(at: indexPath, modelProvider: nodeModelProvider) { item in
            cellProvider(collection, indexPath, item)
        }
    }

    open func supplementaryCellFactory(
        collection: CollectionNode,
        kind: String,
        indexPath: IndexPath
    ) -> CellFactory? {
        supplementaryProvider?(collection, kind, indexPath)
    }

    open func sectionContext(collection: CollectionNode, section: Int) -> (any SectionContext)? {
        guard let sectionContextProvider, let id = sectionIdentifier(index: section) else { return nil }
        return sectionContextProvider(collection, section, id)
    }

    open func supplementaryKinds(collection: CollectionNode, section: Int) -> [String]? {
        guard let supplementaryElementKindsProvider, let id = sectionIdentifier(index: section) else { return nil }
        return supplementaryElementKindsProvider(collection, section, id)
    }
}
