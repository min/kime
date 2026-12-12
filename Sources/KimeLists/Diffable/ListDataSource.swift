import Foundation
import KimeData

/// A single section of identifiable values. Retain this object for the lifetime of the list.
/// Model cells update in place. Ordinary cells are recreated when their value changes.
@MainActor public final class ListDataSource<Item: Identifiable & Equatable & Sendable> where Item.ID: Sendable {
    private typealias Queue = DiffableApplyQueue<Int, Item.ID>
    private typealias Snapshot = ListSnapshot<Int, Item.ID>

    @MainActor private final class Models {
        var values: [Item.ID: Item] = [:]

        func factory(id: Item.ID, build: @escaping @Sendable (Item) -> CellNode) -> CellFactory {
            guard let value = values[id] else { preconditionFailure("No model for a current list identifier") }
            return { build(value) }
        }
    }

    private let models: Models
    private let queue: Queue
    private let source: AnyObject
    private let updatesInPlace: Bool

    public init<Cell: CellNode>(_ collection: CollectionNode, cell: @escaping @Sendable (Item) -> Cell) {
        let models = Models()
        let source = CollectionDiffableDataSource<Int, Item.ID>(collectionNode: collection) { _, _, id in
            models.factory(id: id, build: cell)
        }
        updatesInPlace = Cell.self is ModelCellNode<Item>.Type
        if updatesInPlace { source.nodeModelProvider = { id in models.values[id] } }
        self.models = models
        self.source = source
        queue = source.queue
    }

    public init<Cell: CellNode>(_ table: TableNode, cell: @escaping @Sendable (Item) -> Cell) {
        let models = Models()
        let source = TableDiffableDataSource<Int, Item.ID>(tableNode: table) { _, _, id in
            models.factory(id: id, build: cell)
        }
        updatesInPlace = Cell.self is ModelCellNode<Item>.Type
        if updatesInPlace { source.nodeModelProvider = { id in models.values[id] } }
        self.models = models
        self.source = source
        queue = source.queue
    }

    /// Create the data source and wait for the initial collection snapshot.
    public convenience init(
        _ collection: CollectionNode, items: [Item], cell: @escaping @Sendable (Item) -> some CellNode
    ) async throws {
        self.init(collection, cell: cell)
        try await apply(items, animatingDifferences: false)
    }

    /// Create the data source and wait for the initial table snapshot.
    public convenience init(
        _ table: TableNode, items: [Item], cell: @escaping @Sendable (Item) -> some CellNode
    ) async throws {
        self.init(table, cell: cell)
        try await apply(items, animatingDifferences: false)
    }

    /// The item in the currently installed snapshot at this index path.
    public func item(at indexPath: IndexPath) -> Item? {
        queue.itemIdentifier(at: indexPath).flatMap { models.values[$0] }
    }

    /// Validates IDs before replacing any models. Serializes overlapping submissions so that
    /// cell factories see the values associated with their own snapshot.
    public func apply(_ items: [Item], animatingDifferences: Bool = true) async throws {
        try Task.checkCancellation()
        var snapshot = try Snapshot(sections: [(0, items.map(\.id))])
        while queue.isBusy {
            await queue.wait(for: queue.latestGeneration)
            try Task.checkCancellation()
        }
        let changed = items.compactMap { item -> Item.ID? in
            guard let previous = models.values[item.id], previous != item else { return nil }
            return item.id
        }
        if updatesInPlace {
            snapshot.reconfigureItems(changed)
        } else {
            snapshot.reloadItems(changed)
        }
        models.values = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        await queue.apply(snapshot, animatingDifferences: animatingDifferences)
        try Task.checkCancellation()
    }
}
