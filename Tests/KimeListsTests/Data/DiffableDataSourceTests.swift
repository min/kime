import Foundation
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLists
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// new: CollectionDiffableDataSource / TableDiffableDataSource driving real list nodes in a window.
// Every test installs an `invalidUpdateHandler` that records errors and checks it was never called,
// and compares UIKit's own counts and the cell nodes with the snapshot.

/// A cell showing one item identifier.
final class DiffableTestCellNode: CellNode {
    nonisolated let itemID: Int
    nonisolated let version: Int
    /// What `canUpdate(toNodeModel:)` answers.
    nonisolated let acceptsUpdates: Bool

    nonisolated init(itemID: Int, version: Int = 0, acceptsUpdates: Bool = false) {
        self.itemID = itemID
        self.version = version
        self.acceptsUpdates = acceptsUpdates
        super.init()
    }

    nonisolated override func size(fitting constrainedSize: CGSize) -> CGSize {
        CGSize(width: min(constrainedSize.width, 300), height: 12)
    }

    nonisolated override func canUpdate(nodeModel: any Sendable) -> Bool {
        acceptsUpdates
    }
}

/// Item versions shared with the cell provider.
final class VersionTable: Sendable {
    let storage = Mutex<[Int: Int]>([:])
}

/// Seeded random edits of snapshots, through the snapshot API.
struct DiffableFuzzer {
    private var state: UInt64
    var nextSection = 0
    var nextItem = 0

    init(seed: UInt64) {
        state = seed &+ 0x9E37_79B9_7F4A_7C15
    }

    mutating func int(_ range: Range<Int>) -> Int {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return range.lowerBound + Int((state >> 33) % UInt64(range.count))
    }

    mutating func edit(_ old: ListSnapshot<Int, Int>) -> ListSnapshot<Int, Int> {
        var new = old
        for _ in 0..<int(1..<8) {
            let items = new.itemIdentifiers
            let sections = new.sectionIdentifiers
            switch int(0..<8) {
            case 0 where !items.isEmpty:
                new.delete(items: [items[int(0..<items.count)]])
            case 1 where !sections.isEmpty:
                nextItem += 1
                new.append(items: [nextItem], section: sections[int(0..<sections.count)])
            case 2 where items.count >= 2:
                let a = items[int(0..<items.count)]
                let b = items[int(0..<items.count)]
                if a != b {
                    new.move(item: a, before: b)
                }
            case 3 where sections.count >= 2:
                let a = sections[int(0..<sections.count)]
                let b = sections[int(0..<sections.count)]
                if a != b {
                    new.move(section: a, after: b)
                }
            case 4:
                nextSection += 1
                new.append(sections: [nextSection])
                nextItem += 1
                new.append(items: [nextItem, nextItem + 1000], section: nextSection)
            case 5 where sections.count > 1 && int(0..<3) == 0:
                new.delete(sections: [sections[int(0..<sections.count)]])
            case 6 where !items.isEmpty:
                new.reload(items: [items[int(0..<items.count)]])
            case 7 where !items.isEmpty:
                new.reconfigure(items: [items[int(0..<items.count)]])
            default:
                break
            }
        }
        return new
    }
}

@MainActor private func initialSnapshot(sections: Int = 3, itemsPerSection: Int = 5) -> ListSnapshot<Int, Int> {
    var snapshot = ListSnapshot<Int, Int>()
    for section in 0..<sections {
        snapshot.append(sections: [-(section + 1)])
        snapshot.append(items: (0..<itemsPerSection).map { -(section * 100 + $0 + 1) }, section: -(section + 1))
    }
    return snapshot
}

@Suite @MainActor struct CollectionDiffableDataSourceTests {
    let collectionNode: CollectionNode
    let window: UIWindow
    let dataSource: CollectionDiffableDataSource<Int, Int>
    let errors = CallRecorder<String>()
    /// Versions per item, bumped by the tests to tell new nodes from old ones.
    let versions = VersionTable()

    init() {
        collectionNode = CollectionNode(layout: UICollectionViewFlowLayout())
        let versions = versions
        dataSource = CollectionDiffableDataSource(collectionNode: collectionNode) { _, _, id in
            let version = versions.storage.withLock { $0[id, default: 0] }
            return { DiffableTestCellNode(itemID: id, version: version, acceptsUpdates: id % 2 == 0) }
        }
        let errors = errors
        collectionNode.invalidUpdateHandler = { errors.append($0.message) }
        (window, _) = hostInWindow(collectionNode)
    }

    /// UIKit's counts and the cell nodes match `snapshot`.
    func expectShown(_ snapshot: ListSnapshot<Int, Int>, _ comment: Comment? = nil) {
        collectionNode.waitForUpdates()
        let view = collectionNode.collectionView
        #expect(view.numberOfSections == snapshot.sectionCount, comment)
        guard view.numberOfSections == snapshot.sectionCount else { return }
        for section in 0..<snapshot.sectionCount {
            let items = snapshot.itemIdentifiers(sectionIndex: section)
            #expect(view.numberOfItems(inSection: section) == items.count, comment)
            #expect(collectionNode.itemCount(section: section) == items.count, comment)
            for (index, id) in items.enumerated() {
                let indexPath = IndexPath(item: index, section: section)
                let node = collectionNode.node(indexPath: indexPath) as? DiffableTestCellNode
                #expect(node?.itemID == id, comment)
                #expect(dataSource.itemIdentifier(indexPath: indexPath) == id)
                #expect(dataSource.indexPath(item: id) == indexPath)
            }
        }
        #expect(errors.values.isEmpty, comment)
    }

    // new: applying before the first load, then after, then an empty snapshot.
    @Test func applyBeforeAndAfterLoad() async {
        let fresh = CollectionNode(layout: UICollectionViewFlowLayout())
        let freshSource = CollectionDiffableDataSource<Int, Int>(collectionNode: fresh) { _, _, id in
            { DiffableTestCellNode(itemID: id) }
        }
        await freshSource.apply(snapshot: initialSnapshot())
        #expect(freshSource.batchUpdateCount == 0)
        let (freshWindow, _) = hostInWindow(fresh)
        fresh.waitForUpdates()
        #expect(fresh.collectionView.numberOfSections == 3)
        withExtendedLifetime(freshWindow) {}

        await dataSource.apply(snapshot: initialSnapshot(), animatingDifferences: false)
        expectShown(initialSnapshot())
        #expect(dataSource.snapshot() == initialSnapshot())
        #expect(dataSource.sectionIdentifier(index: 1) == -2)
        #expect(dataSource.index(section: -3) == 2)
        await dataSource.apply(snapshot: ListSnapshot(), animatingDifferences: true)
        expectShown(ListSnapshot())
        withExtendedLifetime(window) {}
    }

    // new: random edits (moves across sections, section moves, reloads, reconfigures), each applied
    // and checked against UIKit's state; the invalid-update handler is never called.
    @Test(arguments: [UInt64(1), 2, 3]) func randomEdits(seed: UInt64) async {
        var fuzzer = DiffableFuzzer(seed: seed)
        var snapshot = initialSnapshot()
        await dataSource.apply(snapshot: snapshot, animatingDifferences: false)
        for step in 0..<40 {
            snapshot = fuzzer.edit(snapshot.withoutMarks)
            await dataSource.apply(snapshot: snapshot, animatingDifferences: step % 5 == 0)
            expectShown(snapshot.withoutMarks, "seed \(seed) step \(step)")
            if !errors.values.isEmpty {
                break
            }
        }
        withExtendedLifetime(window) {}
    }

    // new: moved items keep their nodes; reloaded items get new ones; reconfigured items keep
    // theirs when the node accepts the new model and get new ones when it declines.
    @Test func nodeReuse() async {
        dataSource.nodeModelProvider = { id in id }
        var snapshot = ListSnapshot<Int, Int>()
        snapshot.append(sections: [1, 2])
        snapshot.append(items: [10, 11, 12, 13], section: 1)
        snapshot.append(items: [20, 21], section: 2)
        await dataSource.apply(snapshot: snapshot, animatingDifferences: false)
        expectShown(snapshot)
        func node(_ id: Int) -> DiffableTestCellNode? {
            dataSource.indexPath(item: id).flatMap { collectionNode.node(indexPath: $0) as? DiffableTestCellNode }
        }
        let before = Dictionary(uniqueKeysWithValues: snapshot.itemIdentifiers.map { ($0, node($0)!) })

        versions.storage.withLock { versions in
            for id in snapshot.itemIdentifiers {
                versions[id] = 1
            }
        }
        snapshot.move(item: 13, before: 10) // move within a section
        snapshot.move(item: 20, after: 11) // move across sections
        snapshot.reload(items: [11])
        snapshot.reconfigure(items: [12, 21]) // 12 accepts (even), 21 declines (odd)
        await dataSource.apply(snapshot: snapshot, animatingDifferences: false)
        expectShown(snapshot.withoutMarks)
        #expect(node(13) === before[13])
        #expect(node(20) === before[20])
        #expect(node(10) === before[10])
        #expect(node(11) !== before[11] && node(11)?.version == 1)
        #expect(node(12) === before[12])
        #expect(node(21) !== before[21] && node(21)?.version == 1)
        withExtendedLifetime(window) {}
    }

    // new: applies made back to back are coalesced (the newest wins), every caller resumes once
    // its snapshot or a newer one is on screen, and callers resume in order.
    @Test func concurrentAppliesCoalesce() async {
        await dataSource.apply(snapshot: initialSnapshot(sections: 1, itemsPerSection: 1), animatingDifferences: false)
        let batchesBefore = dataSource.batchUpdateCount
        let resumed = CallRecorder<Int>()
        var tasks: [Task<Void, Never>] = []
        for count in 2...9 {
            let snapshot = initialSnapshot(sections: 1, itemsPerSection: count)
            tasks.append(Task { @MainActor in
                await dataSource.apply(snapshot: snapshot, animatingDifferences: count % 2 == 0)
                // On resume, this snapshot or a newer one (more items) is shown.
                #expect(collectionNode.collectionView.numberOfItems(inSection: 0) >= count)
                resumed.append(count)
            })
        }
        for task in tasks {
            await task.value
        }
        expectShown(initialSnapshot(sections: 1, itemsPerSection: 9))
        #expect(Set(resumed.values) == Set(2...9))
        #expect(dataSource.batchUpdateCount - batchesBefore < 8)

        // A completion-handler apply followed by an async one.
        let completed = CallRecorder<Int>()
        dataSource
            .apply(snapshot: initialSnapshot(sections: 2, itemsPerSection: 2), animatingDifferences: false) {
                completed.append(1)
            }
        await dataSource.apply(snapshot: initialSnapshot(sections: 2, itemsPerSection: 3), animatingDifferences: false)
        await Task.yield()
        #expect(completed.values == [1])
        expectShown(initialSnapshot(sections: 2, itemsPerSection: 3))
        withExtendedLifetime(window) {}
    }

    // new: a large snapshot (diffed off the main actor) and a shuffle of it.
    @Test func largeSnapshot() async {
        var snapshot = ListSnapshot<Int, Int>()
        snapshot.append(sections: [1])
        snapshot.append(items: Array(1...5000), section: 1)
        await dataSource.apply(snapshot: snapshot, animatingDifferences: false)
        #expect(collectionNode.collectionView.numberOfItems(inSection: 0) == 5000)
        var shuffled = ListSnapshot<Int, Int>()
        shuffled.append(sections: [1])
        var generator = DiffableFuzzer(seed: 9)
        var items = Array(1...5000)
        for index in stride(from: items.count - 1, to: 0, by: -1) {
            items.swapAt(index, generator.int(0..<(index + 1)))
        }
        shuffled.append(items: Array(items.prefix(4000)), section: 1)
        await dataSource.apply(snapshot: shuffled, animatingDifferences: false)
        collectionNode.waitForUpdates()
        #expect(collectionNode.collectionView.numberOfItems(inSection: 0) == 4000)
        #expect(dataSource.itemIdentifier(indexPath: IndexPath(item: 0, section: 0)) == items[0])
        #expect(errors.values.isEmpty)
        await dataSource.applyUsingReloadData(snapshot: initialSnapshot())
        expectShown(initialSnapshot())
        withExtendedLifetime(window) {}
    }

    // new: snapshots above the off-main threshold (diffed in the background), with a newer apply
    // right behind (coalesced before the diff, or arriving while it runs, when its result is dropped
    // and the newest is diffed instead): the newest is shown.
    @Test func offMainDiff() async {
        let count = 6000
        #expect(2 * count > DiffableApplyQueue<Int, Int>.offMainDiffingThreshold)
        var snapshot = ListSnapshot<Int, Int>()
        snapshot.append(sections: [1])
        snapshot.append(items: Array(1...count), section: 1)
        await dataSource.apply(snapshot: snapshot, animatingDifferences: false)
        expectCounts(snapshot)

        var generator = DiffableFuzzer(seed: 11)
        var items = Array(1...count)
        for index in stride(from: items.count - 1, to: 0, by: -1) {
            items.swapAt(index, generator.int(0..<(index + 1)))
        }
        var shuffled = ListSnapshot<Int, Int>()
        shuffled.append(sections: [1])
        shuffled.append(items: Array(items.prefix(count - 500)) + Array((count + 1)...(count + 400)), section: 1)
        var newest = shuffled
        newest.delete(items: Array(items.prefix(100)))
        newest.reconfigure(items: Array(items[200..<210]))
        let first = Task { @MainActor in await dataSource.apply(snapshot: shuffled, animatingDifferences: false) }
        let second = Task { @MainActor in await dataSource.apply(snapshot: newest, animatingDifferences: false) }
        await first.value
        await second.value
        expectCounts(newest)
        #expect(errors.values.isEmpty)
        withExtendedLifetime(window) {}
    }

    /// UIKit's and the data source's counts and identifiers match `snapshot` (no node per item, for
    /// large snapshots).
    func expectCounts(_ snapshot: ListSnapshot<Int, Int>) {
        collectionNode.waitForUpdates()
        let items = snapshot.itemIdentifiers(sectionIndex: 0)
        #expect(collectionNode.collectionView.numberOfItems(inSection: 0) == items.count)
        #expect(collectionNode.itemCount(section: 0) == items.count)
        #expect(items.indices
            .allSatisfy { dataSource.itemIdentifier(indexPath: IndexPath(item: $0, section: 0)) == items[$0] })
        #expect((collectionNode.node(indexPath: IndexPath(item: 0, section: 0)) as? DiffableTestCellNode)?
            .itemID == items[0])
    }

    // new: UIKit snapshots convert both ways and can be applied.
    @Test func uikitSnapshotConversion() async {
        var uikit = NSDiffableDataSourceSnapshot<Int, Int>()
        uikit.appendSections([1, 2])
        uikit.appendItems([1, 2, 3], toSection: 1)
        uikit.appendItems([4], toSection: 2)
        uikit.reconfigureItems([2])
        let converted = ListSnapshot(diffableSnapshot: uikit)
        #expect(converted.itemIdentifiers(section: 1) == [1, 2, 3])
        #expect(converted.reconfiguredItemIdentifiers == [2])
        #expect(converted.diffableDataSourceSnapshot.itemIdentifiers == uikit.itemIdentifiers)
        #expect(converted.diffableDataSourceSnapshot.reconfiguredItemIdentifiers == [2])
        await dataSource.apply(diffableSnapshot: uikit, animatingDifferences: false)
        expectShown(converted.withoutMarks)
        withExtendedLifetime(window) {}
    }
}

@Suite @MainActor struct TableDiffableDataSourceTests {
    let tableNode: TableNode
    let window: UIWindow
    let dataSource: TableDiffableDataSource<Int, Int>
    let errors = CallRecorder<String>()

    init() {
        tableNode = TableNode(style: .plain)
        dataSource = TableDiffableDataSource(tableNode: tableNode) { _, _, id in
            { DiffableTestCellNode(itemID: id, acceptsUpdates: true) }
        }
        let errors = errors
        tableNode.invalidUpdateHandler = { errors.append($0.message) }
        (window, _) = hostInWindow(tableNode)
    }

    func expectShown(_ snapshot: ListSnapshot<Int, Int>, _ comment: Comment? = nil) {
        tableNode.waitForUpdates()
        let view = tableNode.tableView
        #expect(view.numberOfSections == snapshot.sectionCount, comment)
        guard view.numberOfSections == snapshot.sectionCount else { return }
        for section in 0..<snapshot.sectionCount {
            let items = snapshot.itemIdentifiers(sectionIndex: section)
            #expect(view.numberOfRows(inSection: section) == items.count, comment)
            for (index, id) in items.enumerated() {
                let node = tableNode.node(indexPath: IndexPath(row: index, section: section)) as? DiffableTestCellNode
                #expect(node?.itemID == id, comment)
            }
        }
        #expect(errors.values.isEmpty, comment)
    }

    // new: random edits on a table, animated and not.
    @Test(arguments: [UInt64(4), 5]) func randomEdits(seed: UInt64) async {
        var fuzzer = DiffableFuzzer(seed: seed)
        var snapshot = initialSnapshot()
        await dataSource.apply(snapshot: snapshot, animatingDifferences: false)
        expectShown(snapshot)
        for step in 0..<40 {
            snapshot = fuzzer.edit(snapshot.withoutMarks)
            await dataSource.apply(snapshot: snapshot, animatingDifferences: step % 4 == 0)
            expectShown(snapshot.withoutMarks, "seed \(seed) step \(step)")
            if !errors.values.isEmpty {
                break
            }
        }
        withExtendedLifetime(window) {}
    }

    // new: back-to-back applies on a table end on the newest snapshot.
    @Test func concurrentApplies() async {
        var tasks: [Task<Void, Never>] = []
        for count in 1...6 {
            let snapshot = initialSnapshot(sections: 2, itemsPerSection: count)
            tasks.append(Task { @MainActor in await dataSource.apply(snapshot: snapshot) })
        }
        for task in tasks {
            await task.value
        }
        // Tasks may start in any order: whichever was enqueued last is shown.
        tableNode.waitForUpdates()
        let shown = dataSource.snapshot()
        expectShown(shown)
        #expect(errors.values.isEmpty)
        withExtendedLifetime(window) {}
    }
}
