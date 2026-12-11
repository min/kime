import Dispatch
import Foundation
@testable import KimeCore
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLayout
@testable import KimeLists
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// New suite (no upstream test file): pins `DataController` against upstream
// Details/ASDataController.mm with a fake `DataControllerSource` (counts, node blocks, sizes,
// supplementary elements, section contexts) and a fake `DataControllerDelegate` (applies or defers
// the visible-map swap, runs completion handlers as the range controller does).

// MARK: - Fakes

/// What a node block saw when it ran.
private struct DataControllerTestsBlockRecord: Sendable {
    var indexPath: IndexPath
    var isMainThread: Bool
    var maxConstrainedSize: CGSize?
}

/// A cell node that records the sizes it is measured with and returns `size`.
private final class DataControllerTestsCellNode: CellNode {
    nonisolated let size: CGSize
    nonisolated let measuredSizes = CallRecorder<CGSize>()

    nonisolated init(size: CGSize) {
        self.size = size
        super.init()
    }

    nonisolated override func size(fitting constrainedSize: CGSize) -> CGSize {
        measuredSizes.append(constrainedSize)
        return size
    }
}

/// Tracks how many node blocks run at once.
private final class DataControllerTestsConcurrency: Sendable {
    private let state = Mutex((current: 0, max: 0))

    func enter() {
        state.withLock {
            $0.current += 1
            $0.max = Swift.max($0.max, $0.current)
        }
    }

    func leave() {
        state.withLock { $0.current -= 1 }
    }

    var maxConcurrent: Int {
        state.withLock { $0.max }
    }
}

/// Lets `parties` threads wait for each other; `arriveAndWait` returns false on timeout.
private final class DataControllerTestsBarrier: Sendable {
    private let parties: Int
    private let arrived = Mutex(0)
    private let semaphore = DispatchSemaphore(value: 0)

    init(parties: Int) {
        self.parties = parties
    }

    func arriveAndWait(timeout: TimeInterval) -> Bool {
        let count = arrived.withLock {
            $0 += 1
            return $0
        }
        if count == parties {
            for _ in 0..<(parties - 1) {
                semaphore.signal()
            }
            return true
        }
        return semaphore.wait(timeout: .now() + timeout) == .success
    }
}

private final class DataControllerTestsSectionContext: SectionContext {
    let sectionName: String?
    init(sectionName: String) {
        self.sectionName = sectionName
    }
}

@MainActor private final class DataControllerTestsSource: DataControllerSource {
    var itemCounts: [Int] = []
    var models: [IndexPath: any Sendable] = [:]
    var constrainedSize = SizeRange(size: CGSize(width: 100, height: 44))
    var cellSize = CGSize(width: 100, height: 44)
    var eagerlyLayoutNodes = true
    var serializeNodeCreation = false
    var synchronouslyProcess = false

    var supplementaryKinds: [String] = []
    var supplementaryCountPerSection = 0
    var providesSupplementaryBlocks = true
    var supplementarySize = SizeRange(size: CGSize(width: 100, height: 20))
    var sectionContexts: [Int: any SectionContext] = [:]

    /// Requests for item node blocks, in order.
    var nodeBlockRequests: [IndexPath] = []
    /// Requests for item constrained sizes, in order.
    var constrainedSizeRequests: [IndexPath] = []

    let blockRecords = CallRecorder<DataControllerTestsBlockRecord>()
    let concurrency = DataControllerTestsConcurrency()
    /// When set, every item node block arrives at the barrier before returning.
    var barrier: DataControllerTestsBarrier?
    let barrierResults = CallRecorder<Bool>()
    /// When set, every item node block waits for the group before returning.
    var gate: DispatchGroup?

    func dataController(
        _ dataController: DataController,
        nodeBlockAt indexPath: IndexPath
    ) -> (block: CellFactory, shouldAsyncLayout: Bool) {
        nodeBlockRequests.append(indexPath)
        let records = blockRecords
        let concurrency = concurrency
        let barrier = barrier
        let barrierResults = barrierResults
        let gate = gate
        let size = cellSize
        return ({
            concurrency.enter()
            defer { concurrency.leave() }
            records.append(DataControllerTestsBlockRecord(
                indexPath: indexPath,
                isMainThread: Thread.isMainThread,
                maxConstrainedSize: CellNodeAllocation.maxConstrainedSize
            ))
            if let barrier {
                barrierResults.append(barrier.arriveAndWait(timeout: 5))
            }
            gate?.wait()
            return DataControllerTestsCellNode(size: size)
        }, true)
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

    func dataController(_ dataController: DataController, nodeModelForItemAt indexPath: IndexPath) -> (any Sendable)? {
        models[indexPath]
    }

    func dataController(
        _ dataController: DataController,
        shouldSynchronouslyProcess changeSet: HierarchyChangeSet
    ) -> Bool {
        synchronouslyProcess
    }

    var dataControllerShouldEagerlyLayoutNodes: Bool {
        eagerlyLayoutNodes
    }

    var dataControllerShouldSerializeNodeCreation: Bool {
        serializeNodeCreation
    }

    func dataController(_ dataController: DataController, constrainedSizeForNodeAt indexPath: IndexPath) -> SizeRange {
        constrainedSizeRequests.append(indexPath)
        return constrainedSize
    }

    func dataController(_ dataController: DataController, supplementaryNodeKindsIn sections: IndexSet) -> [String] {
        supplementaryKinds
    }

    func dataController(
        _ dataController: DataController,
        supplementaryNodesOfKind kind: String,
        inSection section: Int
    ) -> Int {
        supplementaryCountPerSection
    }

    func dataController(
        _ dataController: DataController,
        supplementaryNodeBlockOfKind kind: String,
        at indexPath: IndexPath
    ) -> (block: CellFactory, shouldAsyncLayout: Bool)? {
        guard providesSupplementaryBlocks else { return nil }
        return ({ DataControllerTestsCellNode(size: CGSize(width: 100, height: 20)) }, true)
    }

    func dataController(
        _ dataController: DataController,
        constrainedSizeForSupplementaryNodeOfKind kind: String,
        at indexPath: IndexPath
    ) -> SizeRange {
        supplementarySize
    }

    func dataController(_ dataController: DataController, contextForSection section: Int) -> (any SectionContext)? {
        sectionContexts[section]
    }
}

@MainActor private final class DataControllerTestsDelegate: DataControllerDelegate {
    /// When true, change sets wait in `pending` until `applyPending()`.
    var deferUpdates = false
    var pending: [(changeSet: HierarchyChangeSet, updates: @MainActor () -> Void)] = []
    var receivedChangeSets: [HierarchyChangeSet] = []
    /// Visible item counts of section 0 seen before and after running `updates`.
    var visibleSectionCountsAroundUpdates: [(before: Int, after: Int)] = []
    weak var dataController: DataController?

    func dataController(
        _ dataController: DataController,
        update changeSet: HierarchyChangeSet,
        updates: @escaping @MainActor () -> Void
    ) {
        self.dataController = dataController
        receivedChangeSets.append(changeSet)
        if deferUpdates {
            pending.append((changeSet, updates))
        } else {
            apply(changeSet, updates)
        }
    }

    func applyPending() {
        let items = pending
        pending = []
        for (changeSet, updates) in items {
            apply(changeSet, updates)
        }
    }

    private func apply(_ changeSet: HierarchyChangeSet, _ updates: @MainActor () -> Void) {
        let before = dataController?.visibleMap.sectionCount ?? 0
        updates()
        let after = dataController?.visibleMap.sectionCount ?? 0
        visibleSectionCountsAroundUpdates.append((before, after))
        var changeSet = changeSet
        changeSet.executeCompletionHandler(finished: true)
    }
}

// MARK: - Helpers

@MainActor private struct DataControllerFixture {
    let source = DataControllerTestsSource()
    let delegate = DataControllerTestsDelegate()
    let dataController: DataController

    init(itemCounts: [Int] = [3]) {
        source.itemCounts = itemCounts
        dataController = DataController(dataSource: source, node: nil)
        dataController.delegate = delegate
    }

    /// The item counts of a map (the "old" counts of the next change set, as the views use).
    static func counts(of map: CellElementMap) -> [Int] {
        (0..<map.sectionCount).map { map.itemCount(section: $0) }
    }

    /// Submits a change set built by `edit` against the pending map's counts.
    func submit(
        completion: HierarchyChangeSet.Completion? = nil,
        _ edit: (inout HierarchyChangeSet) -> Void
    ) throws(InvalidBatchUpdateError) {
        var changeSet = HierarchyChangeSet(oldItemCounts: Self.counts(of: dataController.pendingMap))
        edit(&changeSet)
        changeSet.addCompletionHandler(completion)
        try dataController.update(with: changeSet)
    }

    func reload(completion: HierarchyChangeSet.Completion? = nil) throws(InvalidBatchUpdateError) {
        try submit(completion: completion) { $0.reloadData() }
    }

    func item(_ section: Int, _ item: Int) -> CellElement? {
        dataController.pendingMap.element(indexPath: ip(section, item))
    }
}

/// A main-actor box for state written by `@Sendable` main-actor callbacks.
@MainActor private final class DataControllerTestsBox<Value> {
    var value: Value
    init(_ value: Value) {
        self.value = value
    }
}

/// Returns once a block enqueued on the main queue now has run (and so every block enqueued before
/// it). Async: a `@MainActor` test body is itself a main-queue block, so spinning the run loop from
/// it never drains the main queue.
@MainActor private func flushMainQueue() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        DispatchQueue.main.async { continuation.resume() }
    }
}

@Suite @MainActor struct DataControllerTests {
    // MARK: Reload and updates

    // new: the initial reload builds the pending map synchronously, allocates and measures the nodes,
    // and hands the visible map to the delegate (upstream `updateWithChangeSet:` steps 1–5).
    @Test func initialReloadPopulatesMaps() throws {
        let fixture = DataControllerFixture(itemCounts: [3, 2])
        try fixture.reload()
        #expect(fixture.dataController.initialReloadDataHasBeenCalled)
        #expect(DataControllerFixture.counts(of: fixture.dataController.pendingMap) == [3, 2])

        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        #expect(fixture.delegate.receivedChangeSets.count == 1)
        #expect(DataControllerFixture.counts(of: fixture.dataController.visibleMap) == [3, 2])
        #expect(fixture.source.nodeBlockRequests.count == 5)
        for element in fixture.dataController.visibleMap.itemElements {
            #expect(element.nodeIfAllocated != nil)
        }
    }

    // new: updates after the initial reload are applied in order (upstream `_updateElementsInMap:…`
    // inserts/deletes against the previous pending map).
    @Test func updatesAfterReload() throws {
        let fixture = DataControllerFixture(itemCounts: [3])
        try fixture.reload()
        let first = try #require(fixture.item(0, 0))

        fixture.source.itemCounts = [5]
        try fixture.submit { $0.insertItems(at: [ip(0, 0), ip(0, 4)]) }
        #expect(DataControllerFixture.counts(of: fixture.dataController.pendingMap) == [5])
        // The old first element moved to index 1.
        #expect(fixture.dataController.pendingMap.indexPath(element: first) == ip(0, 1))

        fixture.source.itemCounts = [4]
        try fixture.submit { $0.deleteItems(at: [ip(0, 1)]) }
        #expect(fixture.dataController.pendingMap.indexPath(element: first) == nil)

        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        #expect(fixture.delegate.receivedChangeSets.count == 3)
        #expect(DataControllerFixture.counts(of: fixture.dataController.visibleMap) == [4])
    }

    // new: section inserts and deletes create and remove whole sections with fresh section IDs
    // (upstream `_updateSectionsInMap:changeSet:`, `_insertSectionsIntoMap:indexes:`).
    @Test func sectionInsertsAndDeletes() throws {
        let fixture = DataControllerFixture(itemCounts: [1, 1])
        try fixture.reload()
        let oldSectionIDs = fixture.dataController.pendingMap.sections.map(\.sectionID)

        fixture.source.itemCounts = [1, 2, 1]
        try fixture.submit { $0.insertSections(IndexSet(integer: 1)) }
        let sections = fixture.dataController.pendingMap.sections
        #expect(DataControllerFixture.counts(of: fixture.dataController.pendingMap) == [1, 2, 1])
        #expect(sections[0].sectionID == oldSectionIDs[0])
        #expect(sections[2].sectionID == oldSectionIDs[1])
        #expect(!oldSectionIDs.contains(sections[1].sectionID))

        fixture.source.itemCounts = [2, 1]
        try fixture.submit { $0.deleteSections(IndexSet(integer: 0)) }
        #expect(DataControllerFixture.counts(of: fixture.dataController.pendingMap) == [2, 1])
        fixture.dataController.waitUntilAllUpdatesAreProcessed()
    }

    // new: updates submitted before the initial reload are skipped without validation, and their
    // completion still runs with `finished == true` (upstream `updateWithChangeSet:` "Skipped update
    // because load hasn't happened").
    @Test func updatesBeforeInitialReloadAreSkipped() throws {
        let fixture = DataControllerFixture(itemCounts: [1])
        let completions = CallRecorder<Bool>()

        // Invalid against the old counts []: would throw if it were validated.
        try fixture.submit(completion: { completions.append($0) }, { $0.insertItems(at: [ip(0, 0)]) })

        #expect(completions.values == [true])
        #expect(!fixture.dataController.initialReloadDataHasBeenCalled)
        #expect(fixture.dataController.pendingMap.sectionCount == 0)
        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        #expect(fixture.delegate.receivedChangeSets.isEmpty)
        #expect(fixture.source.nodeBlockRequests.isEmpty)
    }

    // new: an empty change set reuses the previous pending map (upstream `if (changeSet.isEmpty)
    // newMap = previousMap`).
    @Test func emptyChangeSetReusesPendingMap() throws {
        let fixture = DataControllerFixture(itemCounts: [2])
        try fixture.reload()
        let version = fixture.dataController.pendingMap.version

        try fixture.submit { _ in }
        #expect(fixture.dataController.pendingMap.version == version)
        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        #expect(fixture.delegate.receivedChangeSets.count == 2)
    }

    // MARK: Ordering

    // new: completions run in submission order (upstream: one serial editing queue, then the FIFO
    // `_mainSerialQueue`).
    @Test func completionsRunInSubmissionOrder() throws {
        let fixture = DataControllerFixture(itemCounts: [0])
        let order = CallRecorder<Int>()
        try fixture.reload(completion: { _ in order.append(0) })
        for index in 1...4 {
            fixture.source.itemCounts = [index]
            try fixture.submit(completion: { _ in order.append(index) }, { $0.insertItems(at: [ip(0, index - 1)]) })
        }
        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        #expect(order.values == [0, 1, 2, 3, 4])
        #expect(fixture.delegate.receivedChangeSets.count == 5)
    }

    // new: the pending map changes synchronously on submission, the visible map only inside the
    // delegate's update block (upstream step 5, `self.visibleMap = newMap` inside `updates`).
    @Test func visibleMapChangesOnlyInsideUpdateBlock() throws {
        let fixture = DataControllerFixture(itemCounts: [3])
        fixture.delegate.deferUpdates = true

        try fixture.reload()
        #expect(fixture.dataController.pendingMap.sectionCount == 1)
        #expect(fixture.dataController.visibleMap.sectionCount == 0)
        #expect(!fixture.dataController.isSynchronized)

        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        #expect(fixture.delegate.pending.count == 1)
        #expect(fixture.dataController.visibleMap.sectionCount == 0)

        fixture.delegate.applyPending()
        #expect(fixture.delegate.visibleSectionCountsAroundUpdates.count == 1)
        #expect(fixture.delegate.visibleSectionCountsAroundUpdates.first?.before == 0)
        #expect(fixture.delegate.visibleSectionCountsAroundUpdates.first?.after == 1)
        #expect(fixture.dataController.visibleMap.itemCount(section: 0) == 3)
        #expect(fixture.dataController.isSynchronized)
    }

    // new: `onDidFinishSynchronizing` waits for the completion handlers of every submitted change set
    // (upstream `onDidFinishSynchronizing:` + the `_synchronized` completion handler).
    @Test func onDidFinishSynchronizingWaitsForCompletions() throws {
        let fixture = DataControllerFixture(itemCounts: [1])
        var synchronizedCalls = 0
        fixture.dataController.onDidFinishSynchronizing { synchronizedCalls += 1 }
        #expect(synchronizedCalls == 1)

        fixture.delegate.deferUpdates = true
        try fixture.reload()
        fixture.dataController.onDidFinishSynchronizing { synchronizedCalls += 1 }
        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        #expect(synchronizedCalls == 1)

        fixture.delegate.applyPending()
        #expect(runRunLoop(until: { synchronizedCalls == 2 }))
    }

    // MARK: Node allocation

    // new: node blocks run off the main thread (upstream step 3 runs on `_editingTransactionQueue`
    // through `ASDispatchApply` on a global queue).
    @Test func nodeBlocksRunOffMainThread() throws {
        let fixture = DataControllerFixture(itemCounts: [4])
        try fixture.reload()
        fixture.dataController.waitUntilAllUpdatesAreProcessed()

        let records = fixture.source.blockRecords.values
        #expect(records.count == 4)
        #expect(records.allSatisfy { !$0.isMainThread })
    }

    // new: node blocks run concurrently by default (upstream `ASDispatchApply(nodeCount, queue,
    // threadCount = 0, work)`): two blocks can be in flight at the same time.
    @Test func nodeBlocksRunConcurrently() throws {
        let fixture = DataControllerFixture(itemCounts: [2])
        fixture.source.barrier = DataControllerTestsBarrier(parties: 2)
        try fixture.reload()
        fixture.dataController.waitUntilAllUpdatesAreProcessed()

        #expect(fixture.source.barrierResults.values == [true, true])
        #expect(fixture.source.concurrency.maxConcurrent == 2)
    }

    // new: `dataControllerShouldSerializeNodeCreation` runs the blocks one at a time, still off main
    // (upstream `threadCount = 1` when `dataControllerShouldSerializeNodeCreation:`).
    @Test func serializedNodeCreation() throws {
        let fixture = DataControllerFixture(itemCounts: [6])
        fixture.source.serializeNodeCreation = true
        try fixture.reload()
        fixture.dataController.waitUntilAllUpdatesAreProcessed()

        #expect(fixture.source.blockRecords.count == 6)
        #expect(fixture.source.concurrency.maxConcurrent == 1)
        #expect(fixture.source.blockRecords.values.allSatisfy { !$0.isMainThread })
    }

    // new: `CellNodeAllocation.maxConstrainedSize` is the element's max constrained size inside its
    // node block and nil outside (upstream `ASThreadDictMaxConstraintSizeKey` set around `element.node`).
    @Test func maxConstrainedSizeVisibleInNodeBlocks() throws {
        let fixture = DataControllerFixture(itemCounts: [2])
        fixture.source.constrainedSize = SizeRange(
            min: CGSize(width: 10, height: 0),
            max: CGSize(width: 120, height: 300)
        )
        try fixture.reload()
        fixture.dataController.waitUntilAllUpdatesAreProcessed()

        let records = fixture.source.blockRecords.values
        #expect(records.count == 2)
        #expect(records.allSatisfy { $0.maxConstrainedSize == CGSize(width: 120, height: 300) })
        #expect(CellNodeAllocation.maxConstrainedSize == nil)
    }

    // new: each item's constrained size is fetched from the source on main, stored on the element and
    // used to measure the node; the node's frame gets the measured size (upstream
    // `constrainedSizeForNodeOfKind:atIndexPath:`, `_layoutNode:withConstrainedSize:`).
    @Test func constrainedSizesUsedForMeasurement() throws {
        let fixture = DataControllerFixture(itemCounts: [2])
        fixture.source.constrainedSize = SizeRange(size: CGSize(width: 150, height: 60))
        fixture.source.cellSize = CGSize(width: 150, height: 60)
        try fixture.reload()
        #expect(Set(fixture.source.constrainedSizeRequests) == [ip(0, 0), ip(0, 1)])
        fixture.dataController.waitUntilAllUpdatesAreProcessed()

        let element = try #require(fixture.item(0, 1))
        #expect(element.payload.constrainedSize == SizeRange(size: CGSize(width: 150, height: 60)))
        let node = try #require(element.nodeIfAllocated as? DataControllerTestsCellNode)
        #expect(node.measuredSizes.values.last == CGSize(width: 150, height: 60))
        #expect(node.frame.size == CGSize(width: 150, height: 60))
    }

    // new: nodes are allocated but not measured when the source declines eager layout (upstream
    // `_layoutNode:` returns early unless `shouldEagerlyLayoutNode:`).
    @Test func noEagerLayoutLeavesNodesUnmeasured() throws {
        let fixture = DataControllerFixture(itemCounts: [1])
        fixture.source.eagerlyLayoutNodes = false
        try fixture.reload()
        fixture.dataController.waitUntilAllUpdatesAreProcessed()

        let node = try #require(fixture.item(0, 0)?.nodeIfAllocated as? DataControllerTestsCellNode)
        #expect(node.measuredSizes.count == 0)
        #expect(node.frame.size == .zero)
    }

    // new: a size range without significant area allocates the node but skips measurement (upstream
    // `if (ASSizeRangeHasSignificantArea(sizeRange)) [self _layoutNode:…]`).
    @Test func zeroSizeRangeSkipsMeasurement() throws {
        let fixture = DataControllerFixture(itemCounts: [1])
        fixture.source.constrainedSize = .zero
        try fixture.reload()
        fixture.dataController.waitUntilAllUpdatesAreProcessed()

        let node = try #require(fixture.item(0, 0)?.nodeIfAllocated as? DataControllerTestsCellNode)
        #expect(node.measuredSizes.count == 0)
    }

    // new: the static allocation step can run strictly on the calling thread (upstream
    // `_allocateNodesFromElements:strictlyOnCurrentThread:`).
    @Test func allocateNodesStrictlyOnCurrentThread() {
        let ranOnMain = CallRecorder<Bool>()
        let elements = (0..<3).map { _ in
            CellElement.make(
                nodeModel: nil,
                cellFactory: {
                    ranOnMain.append(Thread.isMainThread)
                    return DataControllerTestsCellNode(size: CGSize(width: 10, height: 10))
                },
                supplementaryElementKind: nil,
                constrainedSize: SizeRange(size: CGSize(width: 10, height: 10)),
                owningNode: nil,
                traitCollection: .default
            )
        }
        DataController.allocateNodes(
            for: elements,
            policy: DataController.TransactionPolicy(eagerlyLayoutNodes: true, serializeNodeCreation: false),
            strictlyOnCurrentThread: true
        )
        #expect(ranOnMain.values == [true, true, true])
        #expect(elements.allSatisfy { $0.nodeIfAllocated?.frame.size == CGSize(width: 10, height: 10) })
    }

    // MARK: Waiting

    // new: `isProcessingUpdates` is true from submission until the main-thread step ran;
    // `waitUntilAllUpdatesAreProcessed()` blocks until then (upstream `isProcessingUpdates`,
    // `waitUntilAllUpdatesAreProcessed`).
    @Test func isProcessingUpdatesAndWaiting() throws {
        let fixture = DataControllerFixture(itemCounts: [2])
        #expect(!fixture.dataController.isProcessingUpdates)

        try fixture.reload()
        #expect(fixture.dataController.isProcessingUpdates)

        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        #expect(!fixture.dataController.isProcessingUpdates)
        #expect(fixture.delegate.receivedChangeSets.count == 1)
    }

    // new: `shouldSynchronouslyProcess` makes `update(with:)` return only after the delegate got the
    // change set (upstream: `waitUntilAllUpdatesAreProcessed` at the end of `updateWithChangeSet:`).
    @Test func synchronousProcessing() throws {
        let fixture = DataControllerFixture(itemCounts: [2])
        fixture.source.synchronouslyProcess = true
        try fixture.reload()
        #expect(fixture.delegate.receivedChangeSets.count == 1)
        #expect(!fixture.dataController.isProcessingUpdates)
    }

    // new: the completion form runs immediately when idle and otherwise once processing finished
    // (upstream `onDidFinishProcessingUpdates:`).
    @Test func onDidFinishProcessingUpdatesCompletionForm() async throws {
        let fixture = DataControllerFixture(itemCounts: [2])
        let idleCalls = DataControllerTestsBox(0)
        fixture.dataController.onDidFinishProcessingUpdates { idleCalls.value += 1 }
        #expect(idleCalls.value == 1)

        try fixture.reload()
        let sawProcessedState = DataControllerTestsBox<Bool?>(nil)
        let delegate = fixture.delegate
        let dataController = fixture.dataController
        fixture.dataController.onDidFinishProcessingUpdates {
            sawProcessedState.value = !dataController.isProcessingUpdates && delegate.receivedChangeSets.count == 1
        }
        #expect(sawProcessedState.value == nil)
        #expect(await waitUntil { sawProcessedState.value != nil })
        #expect(sawProcessedState.value == true)
    }

    // new: the async form returns once processing finished.
    @Test func onDidFinishProcessingUpdatesAsyncForm() async throws {
        let fixture = DataControllerFixture(itemCounts: [2])
        try await fixture.dataController.onDidFinishProcessingUpdates()

        try fixture.reload()
        try await fixture.dataController.onDidFinishProcessingUpdates()
        #expect(!fixture.dataController.isProcessingUpdates)
        #expect(fixture.delegate.receivedChangeSets.count == 1)
    }

    // new: cancelling the task awaiting the async form throws `CancellationError` while the update
    // keeps going (Kime addition; upstream's block form could not be cancelled).
    @Test func onDidFinishProcessingUpdatesHonoursCancellation() async throws {
        let fixture = DataControllerFixture(itemCounts: [1])
        let gate = DispatchGroup()
        gate.enter()
        fixture.source.gate = gate
        try fixture.reload()
        #expect(fixture.dataController.isProcessingUpdates)

        let dataController = fixture.dataController
        let waiter = Task { @MainActor in
            try await dataController.onDidFinishProcessingUpdates()
        }
        await Task.yield()
        waiter.cancel()
        let result = await waiter.result
        #expect(throws: CancellationError.self) { try result.get() }

        gate.leave()
        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        #expect(fixture.delegate.receivedChangeSets.count == 1)
        #expect(fixture.dataController.visibleMap.itemCount(section: 0) == 1)
    }

    // MARK: Relayout

    // new: `relayoutAllNodes` counts its calls (test seam replacing upstream `ASTestDataController`)
    // and, after the main serial queue drains, runs the invalidation block and re-measures every
    // element with fresh constrained sizes (upstream `relayoutAllNodesWithInvalidationBlock:`,
    // `_relayoutAllNodes`).
    @Test func relayoutAllNodes() async throws {
        let fixture = DataControllerFixture(itemCounts: [2])
        try fixture.reload()
        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        #expect(fixture.dataController.relayoutAllNodesCount == 0)

        fixture.source.constrainedSize = SizeRange(size: CGSize(width: 200, height: 44))
        fixture.source.cellSize = CGSize(width: 200, height: 44)
        var invalidations = 0
        fixture.dataController.relayoutAllNodes { invalidations += 1 }
        fixture.dataController.relayoutAllNodes()
        #expect(fixture.dataController.relayoutAllNodesCount == 2)

        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        await flushMainQueue()
        #expect(invalidations == 1)
        let element = try #require(fixture.item(0, 0))
        #expect(element.payload.constrainedSize == SizeRange(size: CGSize(width: 200, height: 44)))
        #expect(element.nodeIfAllocated?.frame.size == CGSize(width: 200, height: 44))
    }

    // new: `relayoutNodes` re-measures the given nodes and returns those whose presented size no
    // longer matches (upstream `relayoutNodes:nodesSizeChanged:`); here the source reports matches.
    @Test func relayoutNodesReturnsOnlyChangedNodes() throws {
        let fixture = DataControllerFixture(itemCounts: [2])
        try fixture.reload()
        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        let nodes = fixture.dataController.visibleMap.itemElements.compactMap(\.nodeIfAllocated)
        #expect(nodes.count == 2)
        #expect(fixture.dataController.relayoutNodes(nodes).isEmpty)
    }

    // new: `clearData` empties both maps after waiting for pending updates (upstream `clearData`).
    @Test func clearData() throws {
        let fixture = DataControllerFixture(itemCounts: [2])
        try fixture.reload()
        fixture.dataController.clearData()
        #expect(fixture.dataController.pendingMap.sectionCount == 0)
        #expect(fixture.dataController.visibleMap.sectionCount == 0)
    }

    // MARK: Node reuse

    // new: reloading an item whose new model the old node `canUpdate(toNodeModel:)` reuses the node
    // without asking for a node block, and the node gets the new model; a model of another type gets
    // a new node (upstream `_insertElementsIntoMap:kind:atIndexPaths:…` `canUpdateToNodeModel:` path).
    @Test func nodeReuseThroughNodeModel() throws {
        let fixture = DataControllerFixture(itemCounts: [2])
        fixture.source.models = [ip(0, 0): "first", ip(0, 1): "second"]
        try fixture.reload()
        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        let oldNode = try #require(fixture.item(0, 0)?.nodeIfAllocated)
        #expect(oldNode.nodeModel as? String == "first")
        let requestsAfterReload = fixture.source.nodeBlockRequests.count

        fixture.source.models[ip(0, 0)] = "updated"
        try fixture.submit { $0.reloadItems(at: [ip(0, 0)]) }
        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        let reusedNode = try #require(fixture.item(0, 0)?.node)
        #expect(reusedNode === oldNode)
        #expect(reusedNode.nodeModel as? String == "updated")
        #expect(fixture.source.nodeBlockRequests.count == requestsAfterReload)

        fixture.source.models[ip(0, 0)] = 42
        try fixture.submit { $0.reloadItems(at: [ip(0, 0)]) }
        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        let newNode = try #require(fixture.item(0, 0)?.node)
        #expect(newNode !== oldNode)
        #expect(newNode.nodeModel as? Int == 42)
        #expect(fixture.source.nodeBlockRequests.count == requestsAfterReload + 1)
    }

    // new: a full reload never reuses nodes (upstream: `nodeModel != nil && !changeSet.includesReloadData`).
    @Test func reloadDataDoesNotReuseNodes() throws {
        let fixture = DataControllerFixture(itemCounts: [1])
        fixture.source.models = [ip(0, 0): "model"]
        try fixture.reload()
        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        let oldNode = try #require(fixture.item(0, 0)?.nodeIfAllocated)

        try fixture.reload()
        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        #expect(try #require(fixture.item(0, 0)?.node) !== oldNode)
    }

    // MARK: Supplementary elements

    // new: supplementary elements are created for each kind and section, with their own size ranges,
    // and their nodes report the kind (upstream `_insertElementsIntoMap:sections:…` "Supplementaries").
    @Test func supplementaryElements() throws {
        let fixture = DataControllerFixture(itemCounts: [1, 1])
        fixture.source.supplementaryKinds = ["header"]
        fixture.source.supplementaryCountPerSection = 1
        try fixture.reload()
        fixture.dataController.waitUntilAllUpdatesAreProcessed()

        let map = fixture.dataController.visibleMap
        #expect(map.supplementaryElementKinds == ["header"])
        for section in 0..<2 {
            let element = try #require(map.supplementaryElement(kind: "header", indexPath: ip(section, 0)))
            #expect(element.supplementaryElementKind == "header")
            #expect(element.payload.constrainedSize == SizeRange(size: CGSize(width: 100, height: 20)))
            let node = try #require(element.nodeIfAllocated)
            #expect(node.supplementaryElementKind == "header")
            #expect(node.frame.size == CGSize(width: 100, height: 20))
        }
        #expect(map.supplementaryElement(kind: "footer", indexPath: ip(0, 0)) == nil)
    }

    // new: a source without supplementary node blocks gets no supplementary elements (upstream:
    // "Populating supplementary elements but data source doesn't support" early return).
    @Test func noSupplementaryElementsWithoutBlocks() throws {
        let fixture = DataControllerFixture(itemCounts: [1])
        fixture.source.supplementaryKinds = ["header"]
        fixture.source.supplementaryCountPerSection = 1
        fixture.source.providesSupplementaryBlocks = false
        try fixture.reload()
        fixture.dataController.waitUntilAllUpdatesAreProcessed()
        #expect(fixture.dataController.visibleMap.supplementaryElement(kind: "header", indexPath: ip(0, 0)) == nil)
    }

    // MARK: Section contexts

    // new: section contexts come from the source when sections are inserted (upstream
    // `_insertSectionsIntoMap:indexes:` → `dataController:contextForSection:`).
    @Test func sectionContexts() throws {
        let fixture = DataControllerFixture(itemCounts: [1, 1])
        let context = DataControllerTestsSectionContext(sectionName: "first")
        fixture.source.sectionContexts = [0: context]
        try fixture.reload()

        let map = fixture.dataController.pendingMap
        #expect(map.sectionContext(section: 0) === context)
        #expect(map.sectionContext(section: 1) == nil)
        fixture.dataController.waitUntilAllUpdatesAreProcessed()
    }
}
