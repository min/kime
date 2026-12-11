import Foundation
@testable import KimeData
import Testing

typealias DiffSnapshot = ListSnapshot<Int, Int>

/// Random snapshots and random edits of them, through the snapshot's own API.
struct SnapshotFuzzer {
    var rng: SplitMix64
    var nextSection = 1000
    var nextItem = 100_000

    init(seed: UInt64) {
        rng = SplitMix64(seed: seed)
    }

    mutating func int(_ range: Range<Int>) -> Int {
        Int.random(in: range, using: &rng)
    }

    mutating func chance(_ p: Double) -> Bool {
        Double.random(in: 0..<1, using: &rng) < p
    }

    mutating func snapshot(maxSections: Int = 6, maxItems: Int = 12) -> DiffSnapshot {
        var snapshot = DiffSnapshot()
        for _ in 0..<int(0..<(maxSections + 1)) {
            nextSection += 1
            snapshot.append(sections: [nextSection])
            let items = (0..<int(0..<(maxItems + 1))).map { _ -> Int in nextItem += 1; return nextItem }
            snapshot.append(items: items, section: nextSection)
        }
        return snapshot
    }

    /// A random edit of `old`, with random reload/reconfigure marks.
    mutating func edit(_ old: DiffSnapshot) -> DiffSnapshot {
        var new = old.withoutMarks
        for _ in 0..<int(0..<10) {
            let items = new.itemIdentifiers
            let sections = new.sectionIdentifiers
            switch int(0..<9) {
            case 0 where !items.isEmpty:
                new.delete(items: [items[int(0..<items.count)]])
            case 1 where !sections.isEmpty:
                nextItem += 1
                if let anchor = items.isEmpty ? nil : items[int(0..<items.count)], chance(0.5) {
                    new.insert(items: [nextItem], before: anchor)
                } else {
                    new.append(items: [nextItem], section: sections[int(0..<sections.count)])
                }
            case 2 where items.count >= 2:
                // Move within or across sections.
                let a = items[int(0..<items.count)]
                let b = items[int(0..<items.count)]
                if a != b {
                    if chance(0.5) {
                        new.move(item: a, before: b)
                    } else {
                        new.move(item: a, after: b)
                    }
                }
            case 3 where !sections.isEmpty && chance(0.4):
                new.delete(sections: [sections[int(0..<sections.count)]])
            case 4:
                nextSection += 1
                if !sections.isEmpty, chance(0.5) {
                    new.insert(sections: [nextSection], before: sections[int(0..<sections.count)])
                } else {
                    new.append(sections: [nextSection])
                }
                if chance(0.7) {
                    // A new section may take items from elsewhere.
                    nextItem += 1
                    new.append(items: [nextItem], section: nextSection)
                    if !items.isEmpty, chance(0.5) {
                        let moved = items[int(0..<items.count)]
                        new.move(item: moved, after: nextItem)
                    }
                }
            case 5 where sections.count >= 2:
                let a = sections[int(0..<sections.count)]
                let b = sections[int(0..<sections.count)]
                if a != b {
                    if chance(0.5) {
                        new.move(section: a, before: b)
                    } else {
                        new.move(section: a, after: b)
                    }
                }
            case 6 where !items.isEmpty:
                new.reload(items: [items[int(0..<items.count)]])
            case 7 where !items.isEmpty:
                new.reconfigure(items: [items[int(0..<items.count)]])
            case 8 where !sections.isEmpty && chance(0.3):
                new.reload(sections: [sections[int(0..<sections.count)]])
            default:
                break
            }
        }
        return new
    }
}

/// Length of a longest strictly increasing subsequence, by the O(n²) dynamic programme.
private func bruteForceLISLength(_ values: [Int]) -> Int {
    guard !values.isEmpty else { return 0 }
    var lengths = [Int](repeating: 1, count: values.count)
    for i in values.indices {
        for j in 0..<i where values[j] < values[i] {
            lengths[i] = max(lengths[i], lengths[j] + 1)
        }
    }
    return lengths.max()!
}

/// Checks `update` against an independent model of batch-update semantics, and against
/// `HierarchyChangeSet` validation. Returns the problems found.
func verify(_ update: ListUpdate, from old: DiffSnapshot, to new: DiffSnapshot) -> [String] {
    var problems: [String] = []

    // Sections: what survives the deletes must be what the inserts leave out.
    let survivingOld = old.sectionIdentifiers.enumerated().filter { !update.sectionDeletes.contains($0.offset) }
        .map(\.element)
    let survivingNew = new.sectionIdentifiers.enumerated().filter { !update.sectionInserts.contains($0.offset) }
        .map(\.element)
    if survivingOld != survivingNew {
        problems.append("sections: \(survivingOld) vs \(survivingNew)")
    }
    if update.sectionDeletes
        .contains(where: { $0 >= old.sectionCount }) {
        problems.append("section delete out of bounds")
    }
    if update.sectionInserts
        .contains(where: { $0 >= new.sectionCount }) {
        problems.append("section insert out of bounds")
    }
    for move in update.sectionMoves where old.sectionIdentifiers[move.from] != new.sectionIdentifiers[move.to] {
        problems.append("section move \(move) changes identity")
    }
    // Every section that vanished or appeared is accounted for.
    let deletedIDs = Set(old.sectionIdentifiers).subtracting(new.sectionIdentifiers)
    for id in deletedIDs
        where !update.sectionDeletes.contains(old.index(section: id)!) {
        problems.append("section \(id) not deleted")
    }

    // Item-level sections: surviving and not reloaded.
    var itemLevel: [(old: Int, new: Int)] = []
    for id in survivingOld {
        let oldIndex = old.index(section: id)!
        let newIndex = new.index(section: id)!
        if update.sectionReloads.contains(oldIndex) {
            if !new.reloadedSectionIdentifiers.contains(id) {
                problems.append("section \(id) reloaded without a mark")
            }
        } else {
            itemLevel.append((oldIndex, newIndex))
        }
    }
    for id in new.reloadedSectionIdentifiers
        where survivingOld.contains(id) && !update.sectionReloads.contains(old.index(section: id)!) {
        problems.append("marked section \(id) not reloaded")
    }
    let itemLevelOld = Set(itemLevel.map(\.old))
    let itemLevelNew = Set(itemLevel.map(\.new))
    for path in update.itemDeletes
        where !itemLevelOld.contains(path.sectionIndex) {
        problems.append("item delete \(path) in a replaced section")
    }
    for path in update.itemInserts
        where !itemLevelNew.contains(path.sectionIndex) {
        problems.append("item insert \(path) in a replaced section")
    }
    for path in update.itemReconfigures
        where !itemLevelOld.contains(path.sectionIndex) {
        problems.append("reconfigure \(path) in a replaced section")
    }
    if Set(update.itemDeletes).count != update.itemDeletes.count {
        problems.append("duplicate item deletes")
    }
    if Set(update.itemInserts).count != update.itemInserts.count {
        problems.append("duplicate item inserts")
    }

    var minimalMoves = 0
    for pair in itemLevel {
        let oldItems = old.itemIdentifiers(sectionIndex: pair.old)
        let newItems = new.itemIdentifiers(sectionIndex: pair.new)
        let deleted = Set(update.itemDeletes.filter { $0.sectionIndex == pair.old }.map(\.itemIndex))
        let inserted = Set(update.itemInserts.filter { $0.sectionIndex == pair.new }.map(\.itemIndex))
        let survivors = oldItems.enumerated().filter { !deleted.contains($0.offset) }.map(\.element)
        let remaining = newItems.enumerated().filter { !inserted.contains($0.offset) }.map(\.element)
        if survivors != remaining {
            problems.append("section \(pair): survivors \(survivors) vs \(remaining)")
        }
        for id in survivors
            where new.reloadedItemIdentifiers.contains(id) {
            problems.append("reloaded item \(id) kept its cell")
        }
        // Reconfigured items that stay are reconfigured in place.
        for (index, id) in oldItems.enumerated() where survivors.contains(id) {
            let marked = new.reconfiguredItemIdentifiers.contains(id)
            let listed = update.itemReconfigures.contains(IndexPath(section: pair.old, item: index))
            if marked != listed {
                problems.append("reconfigure of \(id): marked \(marked), listed \(listed)")
            }
        }
        // Fewest moves: the items kept in the section, minus a longest run in order.
        let keptOld = newItems.compactMap { id -> Int? in oldItems.firstIndex(of: id) }
        minimalMoves += keptOld.count - bruteForceLISLength(keptOld)
    }

    // Moves keep identity, and every surviving, unreloaded item whose cell is deleted is moved.
    for move in update.itemMoves
        where old.itemIdentifier(indexPath: move.from) != new.itemIdentifier(indexPath: move.to) {
        problems.append("item move \(move) changes identity")
    }
    let moved = Set(update.itemMoves.map { old.itemIdentifier(indexPath: $0.from)! })
    for id in old.itemIdentifiers where new.contains(item: id) {
        let oldPath = old.indexPath(item: id)!
        let newPath = new.indexPath(item: id)!
        let newSectionID = new.sectionIdentifiers[newPath.sectionIndex]
        let deletedHere = update.itemDeletes.contains(oldPath) || !itemLevelOld.contains(oldPath.sectionIndex)
        let insertedThere = update.itemInserts.contains(newPath) || !itemLevelNew.contains(newPath.sectionIndex)
        if deletedHere !=
            insertedThere {
            problems.append("item \(id): deleted \(deletedHere), inserted \(insertedThere)")
        }
        let recreated = new.reloadedItemIdentifiers.contains(id)
            || old.index(section: newSectionID).map { update.sectionReloads.contains($0) } == true
        let shouldMove = deletedHere && !recreated
        if shouldMove != moved
            .contains(id) {
            problems.append("item \(id): should move \(shouldMove), moved \(moved.contains(id))")
        }
    }
    let inPlaceMoves = update.itemMoves.filter { move in
        itemLevel.contains { $0.old == move.from.sectionIndex && $0.new == move.to.sectionIndex }
    }
    let reloadedMovers = itemLevel.reduce(0) { total, pair in
        let oldItems = old.itemIdentifiers(sectionIndex: pair.old)
        let newItems = new.itemIdentifiers(sectionIndex: pair.new)
        let keptOld = newItems.compactMap { oldItems.firstIndex(of: $0) }
        let stayCount = keptOld.isEmpty ? 0 : longestIncreasingSubsequence(keptOld).count
        let reloadedMoving = newItems
            .count(where: { oldItems.contains($0) && new.reloadedItemIdentifiers.contains($0) })
        return total + (keptOld.count - stayCount > 0 ? min(reloadedMoving, keptOld.count - stayCount) : 0)
    }
    if inPlaceMoves.count > minimalMoves || inPlaceMoves.count < minimalMoves - reloadedMovers {
        problems.append("in-section moves \(inPlaceMoves.count), minimum \(minimalMoves)")
    }

    // The batch-update validation the lists run.
    var changeSet = HierarchyChangeSet(oldItemCounts: (0..<old.sectionCount)
        .map { old.itemIdentifiers(sectionIndex: $0).count })
    changeSet.deleteSections(update.sectionDeletes)
    changeSet.insertSections(update.sectionInserts)
    changeSet.reloadSections(update.sectionReloads)
    changeSet.deleteItems(at: update.itemDeletes)
    changeSet.insertItems(at: update.itemInserts)
    changeSet.reloadItems(at: update.itemReconfigures)
    do {
        try changeSet
            .markCompleted(newItemCounts: (0..<new.sectionCount).map { new.itemIdentifiers(sectionIndex: $0).count })
    } catch {
        problems.append("change set rejected: \(error)")
    }
    return problems
}

@Suite struct ListSnapshotDiffTests {
    // new: hand-picked cases.
    @Test func examples() {
        var old = DiffSnapshot()
        old.append(sections: [1, 2])
        old.append(items: [10, 11, 12], section: 1)
        old.append(items: [20, 21], section: 2)

        var new = old
        new.delete(items: [11])
        new.append(items: [13], section: 1)
        new.move(item: 20, before: 10)
        new.reconfigure(items: [12])
        new.reload(items: [21])
        let update = old.difference(target: new)
        #expect(update.itemDeletes == [
            IndexPath(section: 0, item: 1),
            IndexPath(section: 1, item: 0),
            IndexPath(section: 1, item: 1),
        ])
        #expect(update.itemInserts == [
            IndexPath(section: 0, item: 0),
            IndexPath(section: 0, item: 3),
            IndexPath(section: 1, item: 0),
        ])
        #expect(update.itemReconfigures == [IndexPath(section: 0, item: 2)])
        #expect(update.itemMoves == [ListUpdate.ItemMove(
            from: IndexPath(section: 1, item: 0),
            to: IndexPath(section: 0, item: 0)
        )])
        #expect(verify(update, from: old, to: new).isEmpty)

        // Section move: one section moves, its items go with it.
        var swapped = old.withoutMarks
        swapped.move(section: 2, before: 1)
        let sectionUpdate = old.difference(target: swapped)
        #expect(sectionUpdate.sectionMoves.count == 1)
        #expect(sectionUpdate.sectionDeletes.count == 1 && sectionUpdate.sectionInserts.count == 1)
        #expect(sectionUpdate.itemDeletes.isEmpty && sectionUpdate.itemInserts.isEmpty)
        #expect(sectionUpdate.itemMoves.count == 2)
        #expect(verify(sectionUpdate, from: old, to: swapped).isEmpty)

        #expect(old.difference(target: old).isEmpty)
        #expect(DiffSnapshot().difference(target: old).sectionInserts == [0, 1])
    }

    // new: randomised snapshots and edits (moves across sections, section moves, inserts and
    // deletes, reloads and reconfigures) checked against the brute-force model and HierarchyChangeSet.
    @Test(arguments: 0..<8) func randomised(seed: UInt64) {
        var fuzzer = SnapshotFuzzer(seed: seed &* 7919 &+ 1)
        for iteration in 0..<400 {
            let old = fuzzer.snapshot()
            let new = fuzzer.edit(old)
            let update = old.difference(target: new)
            let problems = verify(update, from: old, to: new)
            #expect(problems.isEmpty, "seed \(seed) iteration \(iteration): \(problems)")
            if !problems.isEmpty {
                return
            }
        }
    }

    // new: unrelated random snapshots (everything changes).
    @Test func unrelatedSnapshots() {
        var fuzzer = SnapshotFuzzer(seed: 42)
        for _ in 0..<200 {
            let old = fuzzer.snapshot()
            let new = fuzzer.snapshot()
            #expect(verify(old.difference(target: new), from: old, to: new).isEmpty)
        }
    }

    // new: a large append and a large shuffle stay fast (O(n) and O(n log n)).
    @Test func largeSnapshots() {
        var old = DiffSnapshot()
        old.append(sections: [0])
        old.append(items: Array(0..<100_000), section: 0)
        var appended = old
        appended.append(items: Array(100_000..<101_000), section: 0)
        let clock = ContinuousClock()
        var update = ListUpdate()
        let appendTime = clock.measure { update = old.difference(target: appended) }
        #expect(update.itemInserts.count == 1000 && update.itemDeletes.isEmpty && update.itemMoves.isEmpty)

        var rng = SplitMix64(seed: 1)
        var shuffled = DiffSnapshot()
        shuffled.append(sections: [0])
        shuffled.append(items: Array(0..<100_000).shuffled(using: &rng), section: 0)
        let shuffleTime = clock.measure { update = old.difference(target: shuffled) }
        #expect(update.itemMoves.count == update.itemDeletes.count)
        // Generous bounds (debug builds, sanitizers, shared machines): an O(n²) diff of 100k items would take minutes.
        #expect(appendTime < .seconds(10))
        #expect(shuffleTime < .seconds(20))
    }
}

/// Timings of `ListSnapshot.difference(target:)` for the docs. Enabled with `KIME_DIFF_BENCH=1`:
/// `KIME_PURE=1 KIME_DIFF_BENCH=1 swift test -c release --scratch-path .build-release --filter
/// ListSnapshotDiffBenchmarkTests`
@Suite(.enabled(if: ProcessInfo.processInfo.environment["KIME_DIFF_BENCH"] == "1"))
struct ListSnapshotDiffBenchmarkTests {
    private func snapshot(_ sections: Int, _ perSection: Int, order: (inout [Int]) -> Void = { _ in }) -> DiffSnapshot {
        var all = Array(0..<(sections * perSection))
        order(&all)
        var snapshot = DiffSnapshot()
        for section in 0..<sections {
            snapshot.append(sections: [section])
            snapshot.append(items: Array(all[(section * perSection)..<((section + 1) * perSection)]), section: section)
        }
        return snapshot
    }

    private func median(_ body: () -> Void) -> Duration {
        let clock = ContinuousClock()
        var samples: [Duration] = []
        for _ in 0..<15 {
            samples.append(clock.measure(body))
        }
        return samples.sorted()[samples.count / 2]
    }

    @Test func timings() {
        for count in [1000, 10000, 100_000] {
            let old = snapshot(10, count / 10)
            var appended = old
            appended.append(items: Array(count..<(count + 100)), section: 9)
            var deleted = old
            deleted.delete(items: Array(stride(from: 0, to: count, by: 10)))
            var reconfigured = old
            reconfigured.reconfigure(items: Array(stride(from: 0, to: count, by: 50)))
            var rng = SplitMix64(seed: 3)
            let shuffled = snapshot(10, count / 10) { $0.shuffle(using: &rng) }
            var moved = old
            for i in stride(from: 0, to: count / 10, by: 1) where i % 97 == 0 {
                moved.move(
                    item:
                    i,
                    after: count - 1 - i
                )
            }
            var results: [String] = []
            for (name, new) in [
                ("unchanged", old),
                ("append 100", appended),
                ("delete 10%", deleted),
                ("reconfigure 2%", reconfigured),
                ("cross-section moves", moved),
                (
                    "full shuffle",
                    shuffled
                ),
            ] {
                var update = ListUpdate()
                let time = median { update = old.difference(target: new) }
                results
                    .append(
                        "\(name): \(time.formatted(.units(allowed: [.milliseconds, .microseconds], fractionalPart: .show(length: 2)))) (\(update.changeCount) changes)"
                    )
            }
            print("ListSnapshot diff, \(count) items in 10 sections: " + results.joined(separator: "; "))
        }
    }

    private func formatted(_ time: Duration) -> String {
        time.formatted(.units(allowed: [.milliseconds, .microseconds], fractionalPart: .show(length: 2)))
    }

    /// One section, the shapes of the device scenarios: the first load (`testCollectionDiffableApply`),
    /// pagination, 10% deletes, the mixed update of `testCollectionDiffableUpdate` (10% deleted, 10%
    /// inserted, 10% moved) and a shuffle. Called from specialised code (`Int`), and from generic
    /// code as the data sources' queue calls it, for each identifier type with a specialised kernel
    /// and for one without (`CustomItemID`).
    @Test func scenarioShapes() {
        func ids(_ count: Int) -> [String: (old: [Int], new: [Int])] {
            let base = Array(0..<count)
            var mixed: [Int] = []
            for start in stride(from: 0, to: count, by: 10) {
                mixed.append(start + 7)
                mixed.append(contentsOf: [0, 1, 2, 4, 5, 6, 8, 9].map { start + $0 })
                mixed.append(count + start / 10)
            }
            var rng = SplitMix64(seed: 5)
            return [
                "first load": ([], base),
                "append 10%": (base, base + Array(count..<(count + count / 10))),
                "delete 10%": (base, base.filter { $0 % 10 != 3 }),
                "mixed 10/10/10": (base, mixed),
                "shuffle": (base, base.shuffled(using: &rng)),
            ]
        }
        func oneSection<I: Hashable & Sendable>(_ items: [Int], _ map: (Int) -> I) -> ListSnapshot<Int, I> {
            var snapshot = ListSnapshot<Int, I>()
            snapshot.append(sections: [0])
            snapshot.append(items: items.map(map), section: 0)
            return snapshot
        }
        let order = ["first load", "append 10%", "delete 10%", "mixed 10/10/10", "shuffle"]
        for count in [100, 1000, 10000] {
            let shapes = ids(count)
            func row(_ map: (Int) -> some Hashable & Sendable, generic: Bool) -> String {
                let cells = order.map { shape -> String in
                    let old = oneSection(shapes[shape]!.old, map)
                    let new = oneSection(shapes[shape]!.new, map)
                    let time = generic ? median { _ = genericDifference(old, new) } :
                        median { _ = old.difference(target: new) }
                    return "\(shape) \(formatted(time))"
                }
                return cells.joined(separator: "; ")
            }
            print("ListSnapshot diff, \(count) items in 1 section")
            print("  Int, specialised caller: " + row({ $0 }, generic: false))
            print("  Int, generic caller: " + row({ $0 }, generic: true))
            print("  String, generic caller: " + row({ "item-\($0)" }, generic: true))
            print("  UUID, generic caller: " + row(uuid, generic: true))
            print("  CustomItemID, generic caller: " + row({ CustomItemID(value: $0, tag: "t") }, generic: true))
        }
    }

    /// Building a snapshot: one section of `count` items with `appendItems`.
    @Test func building() {
        for count in [1000, 10000] {
            let items = Array(0..<count)
            let time = median {
                var snapshot = DiffSnapshot()
                snapshot.append(sections: [0])
                snapshot.append(items: items, section: 0)
                precondition(snapshot.itemCount == count)
            }
            let incremental = median {
                var snapshot = DiffSnapshot()
                snapshot.append(sections: [0])
                for item in items {
                    snapshot.append(items: [item], section: 0)
                }
                precondition(snapshot.itemCount == count)
            }
            print(
                "ListSnapshot appendItems, \(count) items: one call \(formatted(time)); one call per item \(formatted(incremental))"
            )
        }
    }
}
