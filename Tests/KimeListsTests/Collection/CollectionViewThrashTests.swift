import Foundation
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLists
import KimeTestSupport
import KimeUITestSupport
import Testing
import UIKit

// Upstream: Tests/ASCollectionViewThrashTests.mm, with the collection half of Tests/ASThrashUtility.{h,m}
// (`ASThrashDataSource initCollectionViewDataSourceWithData:`, `ASThrashTestNode`) as fileprivate types.
// The data-model half (sections, items, `ASThrashUpdate`) is Support/ThrashModel.swift.
//
// Upstream's `CollectionNodeView` macro is `ASCollectionNode`, so the harness drives the node API.
// Upstream's random generation used `arc4random`; here each iteration uses a `SeededGenerator` so a
// failure is reproducible (the seed is in the failure context instead of upstream's logged Base64).
// Upstream's `setUp` set `ASExperimentalOptimizeDataControllerPipeline`; there is no such switch here.

/// Upstream `ASThrashTestNode`: full width, 44 points tall.
private final class CollectionThrashTestNode: CellNode {
    nonisolated let item: ThrashItem

    nonisolated init(item: ThrashItem) {
        self.item = item
        super.init()
    }

    nonisolated override func size(fitting constrainedSize: CGSize) -> CGSize {
        assert(constrainedSize.width.isFinite)
        return CGSize(width: constrainedSize.width, height: 44)
    }
}

/// Upstream `ASWeakSet` of every node the data source created (main only).
@MainActor private final class CollectionThrashNodeSet {
    private struct WeakNode {
        weak var node: CellNode?
    }

    private var nodes: [WeakNode] = []

    func add(_ node: CellNode) {
        nodes.append(WeakNode(node: node))
    }

    var isEmpty: Bool {
        nodes.allSatisfy { $0.node == nil }
    }
}

/// Upstream `ASThrashDataSource` (collection flavour).
@MainActor private final class CollectionThrashDataSource: CollectionDataSource {
    let window: UIWindow
    let collectionNode: CollectionNode
    var data: [ThrashSection]
    let allNodes = CollectionThrashNodeSet()

    /// Upstream `-initCollectionViewDataSourceWithData:`. As upstream (which added the nil
    /// `_tableView` to the window), the collection node is not put in the window.
    init(data: [ThrashSection]?) {
        self.data = data ?? []
        window = makeTestWindow()
        collectionNode = CollectionNode(layout: UICollectionViewFlowLayout())
        collectionNode.dataSource = self
        collectionNode.reloadData()
        collectionNode.waitForUpdates()
        collectionNode.view.layoutIfNeeded()
    }

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        data[section].items.count
    }

    func sectionCount(collection: CollectionNode) -> Int {
        data.count
    }

    func node(collection: CollectionNode, indexPath: IndexPath) -> CellNode? {
        let node = CollectionThrashTestNode(item: data[indexPath.section].items[indexPath.item])
        allNodes.add(node)
        return node
    }

    /// Upstream `-predicateForDeallocatedHierarchy`: the window, the view and every node are gone.
    func predicateForDeallocatedHierarchy() -> @MainActor () -> Bool {
        let allNodes = allNodes
        weak let window = window
        weak let node = collectionNode
        return { window == nil && node == nil && allNodes.isEmpty }
    }
}

/// Upstream `-[NSIndexSet indexPathsInSection:]`.
private func indexPaths(_ indexes: IndexSet, inSection section: Int) -> [IndexPath] {
    indexes.map { IndexPath(item: $0, section: section) }
}

/// Upstream `-verifyDataSource:`.
@MainActor private func verifyDataSource(_ ds: CollectionThrashDataSource, _ context: String = "") {
    let collectionNode = ds.collectionNode
    let data = ds.data
    for i in 0..<collectionNode.sectionCount {
        #expect(collectionNode.itemCount(section: i) == data[i].items.count, "\(context)")

        for j in 0..<collectionNode.itemCount(section: i) {
            let indexPath = IndexPath(item: j, section: i)
            let item = data[i].items[j]
            let node = collectionNode.node(indexPath: indexPath) as? CollectionThrashTestNode
            #expect(node?.item == item, "Wrong node at index path \(indexPath) \(context)")
        }
    }
}

/// Upstream `updateBlock` of `-applyUpdateUsingBatchUpdates:toDataSource:animated:useXCTestWait:`.
@MainActor private func submit(_ update: ThrashUpdate, to dataSource: CollectionThrashDataSource) {
    let collectionNode = dataSource.collectionNode
    dataSource.data = update.data

    collectionNode.insert(sections: update.insertedSectionIndexes)
    collectionNode.delete(sections: update.deletedSectionIndexes)
    collectionNode.reload(sections: update.replacedSectionIndexes)

    for (idx, indexes) in update.insertedItemIndexes.enumerated() {
        collectionNode.insert(items: indexPaths(indexes, inSection: idx))
    }
    for (idx, indexes) in update.deletedItemIndexes.enumerated() {
        collectionNode.delete(items: indexPaths(indexes, inSection: idx))
    }
    for (idx, indexes) in update.replacedItemIndexes.enumerated() {
        collectionNode.reload(items: indexPaths(indexes, inSection: idx))
    }
}

/// Upstream `-applyUpdateUsingBatchUpdates:…useXCTestWait:NO`: submits without waiting for UIKit.
@MainActor private func applyUpdateUsingBatchUpdates(
    _ update: ThrashUpdate,
    to dataSource: CollectionThrashDataSource,
    animated: Bool
) {
    dataSource.collectionNode.performBatchUpdates(
        animated: animated,
        updates: { submit(update, to: dataSource) },
        completion: nil
    )
}

/// Upstream `-applyUpdateUsingBatchUpdates:…useXCTestWait:YES`: returns when the batch completed.
/// An invalid batch throws `InvalidBatchUpdateError` (upstream caught the exception and failed).
@MainActor private func applyUpdateUsingBatchUpdatesAndWait(
    _ update: ThrashUpdate,
    to dataSource: CollectionThrashDataSource,
    animated: Bool
) async throws {
    try await dataSource.collectionNode.performBatchUpdates(animated: animated) { submit(update, to: dataSource) }
}

/// One iteration of `testThrashingWildly` / `testThrashingWildlyDispatchWildly`; returns the
/// deallocation predicate (upstream's `@autoreleasepool` scope ends when this returns).
@MainActor private func thrashOnce(seed: UInt64) -> @MainActor () -> Bool {
    var ids = ThrashIDs()
    var rng = SeededGenerator(seed: seed)
    let sections = ids.sections(count: ThrashConstants.initialSectionCount)
    let update = ThrashUpdate(data: sections, ids: &ids, rng: &rng)
    let ds = CollectionThrashDataSource(data: sections)

    applyUpdateUsingBatchUpdates(update, to: ds, animated: false)
    verifyDataSource(ds, "seed \(seed): \(update)")
    return ds.predicateForDeallocatedHierarchy()
}

@Suite @MainActor struct CollectionViewThrashTests {
    // upstream: ASCollectionViewThrashTests.testInitialDataRead
    @Test func initialDataRead() {
        var ids = ThrashIDs()
        let ds = CollectionThrashDataSource(data: ids.sections(count: ThrashConstants.initialSectionCount))
        verifyDataSource(ds)
    }

    // upstream: ASCollectionViewThrashTests.testRecordedThrashCase
    /// Replays the Base64 representation of a `ThrashUpdate` from the "ASThrashTestRecordedCase" file.
    @Test func recordedThrashCase() async throws {
        let base64 = try String(contentsOf: Fixtures.resource("ASThrashTestRecordedCase"), encoding: .utf8)
        let update = try decodeRecordedThrashUpdate(base64: base64)

        let ds = CollectionThrashDataSource(data: update.oldData)
        try await applyUpdateUsingBatchUpdatesAndWait(update, to: ds, animated: false)
        verifyDataSource(ds, "\(update)")
    }

    // upstream: ASCollectionViewThrashTests.testThrashingWildly
    @Test func thrashingWildly() async {
        for i in 0..<ThrashConstants.thrashingIterationCount {
            let isDeallocated = thrashOnce(seed: UInt64(i))
            #expect(await waitUntil(timeout: 3) { isDeallocated() }, "seed \(i): hierarchy was not deallocated")
        }
    }

    // upstream: ASCollectionViewThrashTests.testThrashingWildlyOnSameCollectionView
    @Test func thrashingWildlyOnSameCollectionView() {
        var ids = ThrashIDs()
        var lastIterationRan = false
        let ds = CollectionThrashDataSource(data: nil)
        for i in 0..<1000 {
            var rng = SeededGenerator(seed: UInt64(i))
            let sections = ids.sections(count: ThrashConstants.initialSectionCount)
            let update = ThrashUpdate(data: sections, ids: &ids, rng: &rng)
            ds.data = sections
            ds.collectionNode.reloadData()

            applyUpdateUsingBatchUpdates(update, to: ds, animated: false)
            verifyDataSource(ds, "iteration \(i): \(update)")
            if i == 999 {
                lastIterationRan = true
            }
        }
        #expect(lastIterationRan)
    }

    // upstream: ASCollectionViewThrashTests.testThrashingWildlyDispatchWildly
    @Test func thrashingWildlyDispatchWildly() async {
        // Upstream enqueued every iteration on the main queue at once and waited (100 s) for the last.
        // Here each iteration is submitted from its own task and hops onto the main actor.
        let iterationsRan = Counter()
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<ThrashConstants.thrashingIterationCount {
                group.addTask {
                    await MainActor.run {
                        _ = thrashOnce(seed: UInt64(i))
                        _ = iterationsRan.increment()
                    }
                }
            }
        }
        #expect(iterationsRan.count == ThrashConstants.thrashingIterationCount)
    }
}
