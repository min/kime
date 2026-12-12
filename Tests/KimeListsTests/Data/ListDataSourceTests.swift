import KimeData
import KimeLayout
import KimeLists
import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

@MainActor @Suite struct ListDataSourceTests {
    private struct Post: Identifiable, Equatable, Sendable {
        let id: Int
        let title: String
    }

    private final class Cell: ModelCellNode<Post> {
        let label = TextNode()
        nonisolated override func update(with model: Post) {
            label.text = model.title
        }

        nonisolated override var body: LayoutBody {
            label.padding(4)
        }
    }

    @Test func refreshesTypedCellsAndRejectsDuplicates() async throws {
        let collection = CollectionNode(layout: UICollectionViewFlowLayout())
        let source = ListDataSource<Post>(collection) { Cell(model: $0) }
        let first = Post(id: 1, title: "First")
        try await source.apply([first])
        let (window, _) = hostInWindow(collection)
        defer { withExtendedLifetime(window) {} }
        collection.flushPendingUpdates()
        let index = IndexPath(item: 0, section: 0)
        let cell = try #require(collection.node(indexPath: index) as? Cell)
        #expect(cell.label.text == "First")
        let updated = Post(id: 1, title: "Updated")
        try await source.apply([updated], animatingDifferences: false)
        try await collection.waitUntilUpdated()
        #expect(collection.node(indexPath: index) === cell)
        #expect(cell.label.text == "Updated")
        await #expect(throws: ListSnapshotError.self) { try await source.apply([first, updated]) }
        #expect(source.item(at: index) == updated)
    }

    @Test func cancelledApplyDoesNotEnqueue() async throws {
        let table = TableNode()
        let source = TableDiffableDataSource<Int, Int>(tableNode: table) { _, _, _ in { CellNode() } }
        let snapshot = try ListSnapshot(sections: [(0, [1])])
        let work = Task { @MainActor in try await source.apply(snapshot) }
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(source.snapshot().itemCount == 0)
    }
}
