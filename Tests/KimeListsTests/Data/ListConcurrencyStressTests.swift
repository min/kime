import Foundation
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLayout
@testable import KimeLists
import KimeUITestSupport
import Testing
import UIKit

// New suite (no upstream test file): concurrency stress for the list pipeline, meant to run under
// Thread Sanitizer in the implementation pass. Several tasks submit batch updates (each hopping to
// the main actor for its edit) while the main actor keeps moving the content offset, and background
// tasks read `indexPath(for:)` concurrently (the any-thread API cell nodes use). The final state must
// match the model. Sizes are kept small so the suite stays fast.

@MainActor private final class ListConcurrencyStressTestsModel: CollectionDataSource, TableDataSource {
    var count = 0

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        count
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        { FixedSizeCellNode(size: CGSize(width: 40, height: 40)) }
    }

    func rowCount(table: TableNode, section: Int) -> Int {
        count
    }

    func cellFactory(table: TableNode, indexPath: IndexPath) -> CellFactory? {
        { TestTextCellNode(text: "row") }
    }

    /// Inserts one item at a position derived from `seed` (main actor, inside a batch update).
    func insert(into node: CollectionNode, seed: Int) async throws {
        _ = try await node.performBatchUpdates {
            let index = count == 0 ? 0 : seed % (count + 1)
            count += 1
            node.insert(items: [ip(0, index)])
        }
    }

    /// Deletes one item if any (main actor, inside a batch update).
    func delete(from node: CollectionNode, seed: Int) async throws {
        _ = try await node.performBatchUpdates {
            guard count > 0 else { return }
            let index = seed % count
            count -= 1
            node.delete(items: [ip(0, index)])
        }
    }

    func insert(into node: TableNode, seed: Int) async throws {
        _ = try await node.performBatchUpdates {
            let index = count == 0 ? 0 : seed % (count + 1)
            count += 1
            node.insert(rows: [ip(0, index)], animation: .none)
        }
    }
}

private enum ListConcurrencyStressConstants {
    static let initialCount = 20
    static let taskCount = 4
    static let editsPerTask = 10
    static let readerCount = 3
    static let readsPerReader = 200
}

/// Moves the content offset `steps` times on the main actor, yielding between moves.
@MainActor private func scroll(_ node: CollectionNode, steps: Int, stride: CGFloat, period: Int) async {
    for step in 0..<steps {
        node.contentOffset = CGPoint(x: 0, y: CGFloat(step % period) * stride)
        await Task.yield()
    }
}

@MainActor private func scroll(_ node: TableNode, steps: Int, stride: CGFloat, period: Int) async {
    for step in 0..<steps {
        node.contentOffset = CGPoint(x: 0, y: CGFloat(step % period) * stride)
        await Task.yield()
    }
}

@Suite @MainActor struct ListConcurrencyStressTests {
    // new: concurrent batch updates from several tasks while the collection scrolls, with concurrent
    // background `indexPath(node:)` reads; the item count ends equal to the model.
    @Test func collectionBatchUpdatesWhileScrollingAndReading() async throws {
        let model = ListConcurrencyStressTestsModel()
        model.count = ListConcurrencyStressConstants.initialCount
        let node = CollectionNode(layout: UICollectionViewFlowLayout())
        node.dataSource = model
        let (window, _) = hostInWindow(node)
        defer { window.isHidden = true }
        await node.reloadData()
        let watched = try #require(node.node(indexPath: ip(0, 0)))

        // Background readers: `indexPath(node:)` is callable from any thread.
        let readers = (0..<ListConcurrencyStressConstants.readerCount).map { _ in
            Task.detached { () -> Int in
                var found = 0
                for _ in 0..<ListConcurrencyStressConstants.readsPerReader {
                    if node.indexPath(node: watched) != nil {
                        found += 1
                    }
                    await Task.yield()
                }
                return found
            }
        }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for taskIndex in 0..<ListConcurrencyStressConstants.taskCount {
                group.addTask {
                    for edit in 0..<ListConcurrencyStressConstants.editsPerTask {
                        let seed = taskIndex * 31 + edit * 7
                        if edit % 3 == 2 {
                            try await model.delete(from: node, seed: seed)
                        } else {
                            try await model.insert(into: node, seed: seed)
                        }
                    }
                }
            }
            // Scroll on the main actor while the edits run.
            group.addTask {
                await scroll(node, steps: 60, stride: 20, period: 12)
            }
            try await group.waitForAll()
        }

        for reader in readers {
            _ = await reader.value
        }
        try await node.whenUpdatesFinish()
        node.waitForUpdates()

        #expect(node.itemCount(section: 0) == model.count)
        #expect(node.visibleElements.itemCount(section: 0) == model.count)
        // 4 tasks × 10 edits: 7 inserts and 3 deletes each.
        #expect(model.count == ListConcurrencyStressConstants.initialCount + 4 * (7 - 3))
        for item in 0..<model.count {
            let cell = node.node(indexPath: ip(0, item))
            #expect(cell != nil)
            if let cell {
                #expect(node.indexPath(node: cell) == ip(0, item))
            }
        }
    }

    // new: the same with a table node: concurrent inserts while scrolling, background reads, final
    // row count equals the model.
    @Test func tableBatchUpdatesWhileScrollingAndReading() async throws {
        let model = ListConcurrencyStressTestsModel()
        model.count = ListConcurrencyStressConstants.initialCount
        let node = TableNode()
        node.dataSource = model
        let (window, _) = hostInWindow(node)
        defer { window.isHidden = true }
        await node.reloadData()
        let watched = try #require(node.node(indexPath: ip(0, 0)))

        let reader = Task.detached { () -> Int in
            var found = 0
            for _ in 0..<ListConcurrencyStressConstants.readsPerReader {
                if node.indexPath(node: watched) != nil {
                    found += 1
                }
                await Task.yield()
            }
            return found
        }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for taskIndex in 0..<ListConcurrencyStressConstants.taskCount {
                group.addTask {
                    for edit in 0..<ListConcurrencyStressConstants.editsPerTask {
                        try await model.insert(into: node, seed: taskIndex * 13 + edit)
                    }
                }
            }
            group.addTask {
                await scroll(node, steps: 60, stride: 30, period: 10)
            }
            try await group.waitForAll()
        }
        _ = await reader.value
        node.waitForUpdates()

        let expected = ListConcurrencyStressConstants.initialCount
            + ListConcurrencyStressConstants.taskCount * ListConcurrencyStressConstants.editsPerTask
        #expect(model.count == expected)
        #expect(node.rowCount(section: 0) == expected)
        // The watched node was only ever shifted down by inserts, never deleted.
        #expect(node.indexPath(node: watched) != nil)
    }
}
