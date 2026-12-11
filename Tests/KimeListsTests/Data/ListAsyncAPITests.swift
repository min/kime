import Dispatch
import Foundation
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLayout
@testable import KimeLists
import KimeUITestSupport
import Testing
import UIKit

// New suite (no upstream test file): pins the async surface Kime adds over upstream's
// completion-block API — `await performBatchUpdates`, `await reloadData()`,
// `onDidFinishProcessingUpdates()` cancellation — and the async batch-fetch protocol that replaces
// `collectionNode:willBeginBatchFetchWithContext:` (`CollectionBatchFetching.fetchBatchWith`, run
// through `BatchContext.performBatchFetch` by `BatchFetchCoordinator`).

// MARK: - Fakes

private final class ListAsyncAPITestsCollectionDataSource: CollectionDataSource {
    var count = 0
    /// When set, every node block waits for the group (keeps updates "processing").
    var gate: DispatchGroup?

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        count
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        let gate = gate
        return {
            gate?.wait()
            return FixedSizeCellNode(size: CGSize(width: 50, height: 50))
        }
    }
}

private final class ListAsyncAPITestsTableDataSource: TableDataSource {
    var count = 0

    func rowCount(table: TableNode, section: Int) -> Int {
        count
    }

    func cellFactory(table: TableNode, indexPath: IndexPath) -> CellFactory? {
        { TestTextCellNode(text: "row \(indexPath.row)") }
    }
}

private struct ListAsyncAPITestsFetchError: Error {}

/// Tracks batch-fetch calls and cancellation for a `CollectionNode.onFetchBatch` handler.
@MainActor private final class ListAsyncAPITestsFetchTracker {
    var fetchCount = 0
    var sawCancellation = false
    var behaviour: @MainActor (ListAsyncAPITestsFetchTracker, BatchContext) async throws -> Bool = { _, _ in true }

    func fetch(_ context: BatchContext) async throws -> Bool {
        fetchCount += 1
        return try await behaviour(self, context)
    }

    /// Sleeps until cancelled, recording the cancellation.
    func waitForCancellation() async throws -> Bool {
        do {
            try await Task.sleep(for: .seconds(60))
        } catch {
            sawCancellation = true
            throw error
        }
        return true
    }
}

/// A hosted, loaded, empty collection node (empty content is within the leading screens, so a
/// batch-fetch check starts a fetch).
@MainActor private func makeHostedCollectionNode(
    dataSource: ListAsyncAPITestsCollectionDataSource
) async -> (CollectionNode, UIWindow) {
    let node = CollectionNode(layout: UICollectionViewFlowLayout())
    node.dataSource = dataSource
    let (window, _) = hostInWindow(node)
    await node.reloadData()
    return (node, window)
}

@Suite @MainActor struct ListAsyncAPITests {
    // MARK: Batch updates and reload

    // new: `await performBatchUpdates` returns `true` once the change is in the visible map
    // (upstream `performBatchUpdates:completion:` completion with finished == YES).
    @Test func performBatchUpdatesReturnsAfterChangeIsVisible() async throws {
        let dataSource = ListAsyncAPITestsCollectionDataSource()
        let (node, window) = await makeHostedCollectionNode(dataSource: dataSource)
        defer { window.isHidden = true }
        #expect(node.itemCount(section: 0) == 0)

        let finished = try await node.performBatchUpdates {
            dataSource.count = 3
            node.insert(items: [ip(0, 0), ip(0, 1), ip(0, 2)])
        }

        #expect(finished)
        #expect(node.visibleElements.itemCount(section: 0) == 3)
        #expect(node.itemCount(section: 0) == 3)
        #expect(node.node(indexPath: ip(0, 2)) != nil)
    }

    // new: `await performBatchUpdates` on a table node.
    @Test func tablePerformBatchUpdates() async throws {
        let dataSource = ListAsyncAPITestsTableDataSource()
        let node = TableNode()
        node.dataSource = dataSource
        let (window, _) = hostInWindow(node)
        defer { window.isHidden = true }
        await node.reloadData()

        let finished = try await node.performBatchUpdates {
            dataSource.count = 2
            node.insert(rows: [ip(0, 0), ip(0, 1)], animation: .none)
        }
        #expect(finished)
        #expect(node.rowCount(section: 0) == 2)
        #expect(node.node(indexPath: ip(0, 1)) != nil)
    }

    // new: `await reloadData()` returns once the reloaded data is visible (upstream
    // `reloadDataWithCompletion:`).
    @Test func reloadDataAsync() async {
        let dataSource = ListAsyncAPITestsCollectionDataSource()
        let (node, window) = await makeHostedCollectionNode(dataSource: dataSource)
        defer { window.isHidden = true }

        dataSource.count = 5
        await node.reloadData()
        #expect(node.visibleElements.itemCount(section: 0) == 5)
        #expect(!node.isProcessingUpdates)
    }

    // new: the completion form of `reloadData` runs its completion after the data is visible.
    // The completion is delivered through the main queue, which a run loop spun inside a
    // `@MainActor` test never drains (see CONVENTIONS.md), so this test is async.
    @Test func reloadDataCompletionForm() async {
        let dataSource = ListAsyncAPITestsCollectionDataSource()
        let node = CollectionNode(layout: UICollectionViewFlowLayout())
        node.dataSource = dataSource
        let (window, _) = hostInWindow(node)
        defer { window.isHidden = true }

        dataSource.count = 4
        var completed = false
        node.reloadData { completed = true }
        #expect(await waitUntil { completed })
        #expect(node.visibleElements.itemCount(section: 0) == 4)
    }

    // new: cancelling a task awaiting `whenUpdatesFinish()` throws `CancellationError`
    // while the update itself still finishes (Kime addition).
    @Test func onDidFinishProcessingUpdatesCancellation() async throws {
        let dataSource = ListAsyncAPITestsCollectionDataSource()
        let node = CollectionNode(layout: UICollectionViewFlowLayout())
        node.dataSource = dataSource
        _ = node.view
        let gate = DispatchGroup()
        gate.enter()
        dataSource.gate = gate
        dataSource.count = 3

        var reloaded = false
        node.reloadData { reloaded = true }
        #expect(node.isProcessingUpdates)

        let waiter = Task { @MainActor in
            try await node.whenUpdatesFinish()
        }
        await Task.yield()
        waiter.cancel()
        let result = await waiter.result
        #expect(throws: CancellationError.self) { try result.get() }
        #expect(!reloaded)

        gate.leave()
        node.waitForUpdates()
        #expect(runRunLoop(until: { reloaded }))
        #expect(node.itemCount(section: 0) == 3)
    }

    // new: the uncancelled async wait returns once processing finished.
    @Test func onDidFinishProcessingUpdatesReturns() async throws {
        let dataSource = ListAsyncAPITestsCollectionDataSource()
        let (node, window) = await makeHostedCollectionNode(dataSource: dataSource)
        defer { window.isHidden = true }

        dataSource.count = 2
        node.reloadData(completion: nil)
        try await node.whenUpdatesFinish()
        #expect(!node.isProcessingUpdates)
        #expect(node.visibleElements.itemCount(section: 0) == 2)
    }

    // MARK: Batch fetching (node)

    // new: a fetch that returns true completes the context (upstream: the delegate called
    // `-completeBatchFetching:YES`).
    @Test func batchFetchReturningTrueCompletesContext() async {
        let dataSource = ListAsyncAPITestsCollectionDataSource()
        let (node, window) = await makeHostedCollectionNode(dataSource: dataSource)
        defer { window.isHidden = true }
        let tracker = ListAsyncAPITestsFetchTracker()
        tracker.behaviour = { _, context in
            #expect(context.isFetching)
            return true
        }
        node.onFetchBatch = { try await tracker.fetch($0) }

        node.forceCheckForBatchFetching()
        #expect(await waitUntil { tracker.fetchCount >= 1 })
        #expect(await waitUntil { node.batchContext.state == .completed })
    }

    // new: a fetch that throws cancels the context (Kime: `perform` cancels on error;
    // upstream's equivalent was `-cancelBatchFetching`).
    @Test func batchFetchThrowingCancelsContext() async {
        let dataSource = ListAsyncAPITestsCollectionDataSource()
        let (node, window) = await makeHostedCollectionNode(dataSource: dataSource)
        defer { window.isHidden = true }
        let tracker = ListAsyncAPITestsFetchTracker()
        tracker.behaviour = { _, _ in throw ListAsyncAPITestsFetchError() }
        node.onFetchBatch = { try await tracker.fetch($0) }

        node.forceCheckForBatchFetching()
        #expect(await waitUntil { tracker.fetchCount >= 1 })
        #expect(await waitUntil { node.batchContext.state == .cancelled })
        #expect(node.batchContext.isCancelled)
    }

    // new: `cancelBatchFetching()` cancels the running fetch task; the fetch sees the cancellation and
    // the context ends `.cancelled`.
    @Test func cancelBatchFetchingCancelsRunningTask() async {
        let dataSource = ListAsyncAPITestsCollectionDataSource()
        let (node, window) = await makeHostedCollectionNode(dataSource: dataSource)
        defer { window.isHidden = true }
        let tracker = ListAsyncAPITestsFetchTracker()
        tracker.behaviour = { tracker, _ in try await tracker.waitForCancellation() }
        node.onFetchBatch = { try await tracker.fetch($0) }

        node.forceCheckForBatchFetching()
        #expect(await waitUntil { node.batchContext.isFetching })

        node.cancelBatchFetching()
        #expect(await waitUntil { tracker.sawCancellation })
        #expect(await waitUntil { node.batchContext.state == .cancelled })
    }

    // new: replacing `onFetchBatch` cancels the running fetch.
    @Test func replacingDelegateCancelsFetch() async {
        let dataSource = ListAsyncAPITestsCollectionDataSource()
        let (node, window) = await makeHostedCollectionNode(dataSource: dataSource)
        defer { window.isHidden = true }
        let tracker = ListAsyncAPITestsFetchTracker()
        tracker.behaviour = { tracker, _ in try await tracker.waitForCancellation() }
        node.onFetchBatch = { try await tracker.fetch($0) }

        node.forceCheckForBatchFetching()
        #expect(await waitUntil { node.batchContext.isFetching })

        node.onFetchBatch = nil
        #expect(await waitUntil { tracker.sawCancellation })
        #expect(await waitUntil { node.batchContext.state == .cancelled })
    }

    // new: a fetch that inserts items and awaits them sees them when it returns (the documented
    // pattern: `await performBatchUpdates` before returning).
    @Test func batchFetchInsertingItems() async {
        let dataSource = ListAsyncAPITestsCollectionDataSource()
        let (node, window) = await makeHostedCollectionNode(dataSource: dataSource)
        defer { window.isHidden = true }
        let tracker = ListAsyncAPITestsFetchTracker()
        tracker.behaviour = { _, _ in
            let start = dataSource.count
            _ = try await node.performBatchUpdates {
                dataSource.count += 10
                node.insert(items: (start..<(start + 10)).map { ip(0, $0) })
            }
            #expect(node.itemCount(section: 0) == start + 10)
            return true
        }
        node.onFetchBatch = { try await tracker.fetch($0) }

        node.forceCheckForBatchFetching()
        #expect(await waitUntil { tracker.fetchCount >= 1 && !node.batchContext.isFetching })
        #expect(node.itemCount(section: 0) >= 10)
    }

    // MARK: Batch fetching (coordinator)

    // new: the coordinator runs one fetch at a time and completes the context with its result.
    @Test func coordinatorCompletesContext() async {
        let coordinator = BatchFetchCoordinator()
        var starts = 0
        coordinator.begin { context in
            starts += 1
            #expect(context.isFetching)
            return true
        }
        #expect(await waitUntil { coordinator.context.state == .completed && starts == 1 })
    }

    // new: `begin` does nothing while a fetch runs (upstream `_beginBatchFetching` only after the
    // context left `.fetching`).
    @Test func coordinatorIgnoresBeginWhileFetching() async {
        let coordinator = BatchFetchCoordinator()
        var starts = 0
        coordinator.begin { _ in
            starts += 1
            try await Task.sleep(for: .seconds(60))
            return true
        }
        #expect(await waitUntil { coordinator.context.isFetching })
        coordinator.begin { _ in
            starts += 1
            return true
        }
        await Task.yield()
        #expect(starts == 1)
        coordinator.cancel()
        #expect(await waitUntil { coordinator.context.state == .cancelled })
    }

    // new: `cancel()` cancels the running task, the fetch sees the cancellation and the context ends
    // `.cancelled`.
    @Test func coordinatorCancel() async {
        let coordinator = BatchFetchCoordinator()
        var sawCancellation = false
        coordinator.begin { _ in
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                sawCancellation = true
                throw error
            }
            return true
        }
        #expect(await waitUntil { coordinator.context.isFetching })
        #expect(coordinator.fetchTask != nil)

        coordinator.cancel()
        #expect(await waitUntil { sawCancellation })
        #expect(await waitUntil { coordinator.context.state == .cancelled })
    }
}
