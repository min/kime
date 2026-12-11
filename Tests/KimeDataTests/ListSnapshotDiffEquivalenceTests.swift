import Foundation
@testable import KimeData
import Testing

// new: the diff's fast paths (unchanged sections, items kept at the ends of a section, no hashing
// when nothing is left to match) and its specialised kernels (Int, String, UUID, ObjectIdentifier,
// and the generic fallback) must produce exactly the update of the general algorithm.
// `referenceDifference` is the algorithm as it was before the performance pass, kept verbatim.

/// `ListSnapshot.difference(target:)` before the performance pass (one hash map over all old items of
/// changed sections, `IndexSet` subsequences, sorting at the end).
func referenceDifference<S, I>(from old: ListSnapshot<S, I>, to new: ListSnapshot<S, I>) -> ListUpdate {
    var update = ListUpdate()

    var persisting: [(old: Int, new: Int)] = []
    for (newIndex, section) in new.sectionIdentifiers.enumerated() {
        if let oldIndex = old.index(section: section) {
            persisting.append((oldIndex, newIndex))
        } else {
            update.sectionInserts.insert(newIndex)
        }
    }
    for (oldIndex, section) in old.sectionIdentifiers.enumerated() where !new.contains(section: section) {
        update.sectionDeletes.insert(oldIndex)
    }
    let staying = longestIncreasingSubsequence(persisting.map(\.old))
    var itemLevelNewSection = [Int?](repeating: nil, count: old.sectionCount)
    var itemLevelOldSection = [Int?](repeating: nil, count: new.sectionCount)
    var reloadedInPlace = [Bool](repeating: false, count: new.sectionCount)
    for (position, pair) in persisting.enumerated() {
        if staying.contains(position) {
            if new.reloadedSectionIdentifiers.contains(new.sectionIdentifiers[pair.new]) {
                update.sectionReloads.insert(pair.old)
                reloadedInPlace[pair.new] = true
            } else {
                itemLevelNewSection[pair.old] = pair.new
                itemLevelOldSection[pair.new] = pair.old
            }
        } else {
            update.sectionMoves.append(ArrayDiff.Move(from: pair.old, to: pair.new))
            update.sectionDeletes.insert(pair.old)
            update.sectionInserts.insert(pair.new)
        }
    }

    let reloaded = new.reloadedItemIdentifiers
    let reconfigured = new.reconfiguredItemIdentifiers
    var marked = [Bool](repeating: false, count: new.sectionCount)
    for id in reloaded.union(reconfigured) {
        if let section = new.sectionIdentifier(item: id), let index = new.index(section: section) {
            marked[index] = true
        }
    }
    var untouchedOld = [Bool](repeating: false, count: old.sectionCount)
    var untouchedNew = [Bool](repeating: false, count: new.sectionCount)
    for newSection in 0..<new.sectionCount {
        guard let oldSection = itemLevelOldSection[newSection], !marked[newSection],
              old.itemIdentifiers(sectionIndex: oldSection) == new.itemIdentifiers(sectionIndex: newSection) else { continue }
        untouchedOld[oldSection] = true
        untouchedNew[newSection] = true
    }

    var oldPositions: [I: (section: Int, item: Int)] = [:]
    for section in 0..<old.sectionCount where !untouchedOld[section] {
        for (item, id) in old.itemIdentifiers(sectionIndex: section).enumerated() {
            oldPositions[id] = (section, item)
        }
    }

    for newSection in 0..<new.sectionCount where !untouchedNew[newSection] {
        let oldSectionForItems = itemLevelOldSection[newSection]
        let newSectionIsReloaded = reloadedInPlace[newSection]
        let newItems = new.itemIdentifiers(sectionIndex: newSection)
        var kept: [(old: Int, new: Int)] = []
        for (newItem, id) in newItems.enumerated() {
            let newPath = IndexPath(section: newSection, item: newItem)
            guard let position = oldPositions[id] else {
                if oldSectionForItems != nil {
                    update.itemInserts.append(newPath)
                }
                continue
            }
            if let oldSectionForItems, position.section == oldSectionForItems {
                kept.append((position.item, newItem))
                continue
            }
            let oldPath = IndexPath(section: position.section, item: position.item)
            if itemLevelNewSection[position.section] != nil {
                update.itemDeletes.append(oldPath)
            }
            if oldSectionForItems != nil {
                update.itemInserts.append(newPath)
            }
            if !reloaded.contains(id), !newSectionIsReloaded {
                update.itemMoves.append(ListUpdate.ItemMove(
                    from: oldPath,
                    to: newPath,
                    reconfigured: reconfigured.contains(id)
                ))
            }
        }
        guard let oldSection = oldSectionForItems else { continue }
        let stay = longestIncreasingSubsequence(kept.map(\.old))
        for (position, pair) in kept.enumerated() {
            let id = newItems[pair.new]
            let isStaying = stay.contains(position)
            if isStaying, !reloaded.contains(id) {
                if reconfigured.contains(id) {
                    update.itemReconfigures.append(IndexPath(section: oldSection, item: pair.old))
                }
                continue
            }
            let oldPath = IndexPath(section: oldSection, item: pair.old)
            update.itemDeletes.append(oldPath)
            update.itemInserts.append(IndexPath(section: newSection, item: pair.new))
            if !isStaying, !reloaded.contains(id) {
                update.itemMoves.append(ListUpdate.ItemMove(
                    from: oldPath,
                    to: IndexPath(section: newSection, item: pair.new),
                    reconfigured: reconfigured.contains(id)
                ))
            }
        }
    }

    for oldSection in 0..<old.sectionCount
        where itemLevelNewSection[oldSection] != nil && !untouchedOld[oldSection] {
        for (item, id) in old.itemIdentifiers(sectionIndex: oldSection).enumerated() where !new.contains(item: id) {
            update.itemDeletes.append(IndexPath(section: oldSection, item: item))
        }
    }

    update.itemDeletes.sort()
    update.itemInserts.sort()
    update.itemReconfigures.sort()
    update.itemMoves.sort { $0.to < $1.to }
    update.sectionMoves.sort { $0.to < $1.to }
    return update
}

/// `snapshot` with its identifiers mapped (marks included).
func mapped<S, I>(_ snapshot: DiffSnapshot, section: (Int) -> S, item: (Int) -> I) -> ListSnapshot<S, I> {
    let sections = snapshot.sectionIdentifiers.enumerated().map { index, id in
        (section: section(id), items: snapshot.itemIdentifiers(sectionIndex: index).map(item))
    }
    var result = try! ListSnapshot<S, I>(sections: sections)
    result.reload(items: snapshot.reloadedItemIdentifiers.sorted().map(item))
    result.reconfigure(items: snapshot.reconfiguredItemIdentifiers.sorted().map(item))
    result.reload(sections: snapshot.reloadedSectionIdentifiers.sorted().map(section))
    return result
}

/// An identifier type that none of the specialised kernels covers.
struct CustomItemID: Hashable, Sendable {
    let value: Int
    let tag: String
}

/// Deterministic UUIDs, one per integer.
func uuid(_ value: Int) -> UUID {
    UUID(uuidString: String(format: "00000000-0000-4000-8000-%012X", value))!
}

/// Stable objects for `ObjectIdentifier` identifiers.
final class IdentityToken: Sendable {}
let identityTokens: [IdentityToken] = (0..<200_000).map { _ in IdentityToken() }

extension SnapshotFuzzer {
    /// An edit of the kinds the fast paths take: append to one or more sections, prepend, both,
    /// empty the old or the new snapshot, or nothing, with random marks.
    mutating func endsEdit(_ old: DiffSnapshot) -> DiffSnapshot {
        var new = old.withoutMarks
        let sections = new.sectionIdentifiers
        switch int(0..<7) {
        case 0: // empty old: the first load
            return fuzzedMarks(snapshot())
        case 1: // empty new (sections kept or not)
            new = DiffSnapshot()
            if chance(0.5) {
                new.append(sections: sections)
            }
            return new
        case 2, 3: // appends and prepends
            for section in sections where chance(0.6) {
                let items = new.itemIdentifiers(section: section)
                let added = (0..<int(1..<6)).map { _ -> Int in nextItem += 1; return nextItem }
                if let first = items.first, chance(0.4) {
                    new.insert(items: added, before: first)
                } else {
                    new.append(items: added, section: section)
                }
            }
        case 4: // pagination: the last section grows, maybe a new section after it
            if let last = sections.last {
                new.append(items: (0..<int(1..<20)).map { _ -> Int in nextItem += 1; return nextItem }, section: last)
            }
            if chance(0.3) {
                nextSection += 1
                new.append(sections: [nextSection])
                new.append(items: [nextItem + 1], section: nextSection)
                nextItem += 1
            }
        case 5: // the middle changes, the ends stay
            new = edit(old)
        default: // unchanged
            break
        }
        return fuzzedMarks(new)
    }

    mutating func fuzzedMarks(_ snapshot: DiffSnapshot) -> DiffSnapshot {
        var snapshot = snapshot
        let items = snapshot.itemIdentifiers
        let sections = snapshot.sectionIdentifiers
        for _ in 0..<int(0..<3) where !items.isEmpty {
            switch int(0..<3) {
            case 0: snapshot.reload(items: [items[int(0..<items.count)]])
            case 1: snapshot.reconfigure(items: [items[int(0..<items.count)]])
            default: if !sections.isEmpty {
                    snapshot.reload(sections: [sections[int(0..<sections.count)]])
                }
            }
        }
        return snapshot
    }
}

@Suite struct ListSnapshotDiffEquivalenceTests {
    /// Every variant of the diff of `old` → `new` against the reference; returns the problems.
    func check(_ old: DiffSnapshot, _ new: DiffSnapshot) -> [String] {
        let reference = referenceDifference(from: old, to: new)
        var problems: [String] = []
        let fast = old.difference(target: new)
        if fast != reference {
            problems.append("fast paths: \(fast) vs reference \(reference)")
        }
        let general = old.difference(to: new, fastPaths: false)
        if general != reference {
            problems.append("general: \(general) vs reference \(reference)")
        }
        problems += verify(fast, from: old, to: new)

        /// The specialised kernels and the generic fallback, by identifier type.
        func compare(
            _ name: String,
            _ section: (Int) -> some Hashable & Sendable,
            _ item: (Int) -> some Hashable & Sendable
        ) {
            let typedOld = mapped(old, section: section, item: item)
            let typedNew = mapped(new, section: section, item: item)
            if typedOld.difference(target: typedNew) != reference {
                problems.append("\(name): differs")
            }
            if typedOld
                .difference(to: typedNew, fastPaths: false) !=
                reference {
                problems.append("\(name), general: differs")
            }
            if genericDifference(typedOld, typedNew) !=
                reference {
                problems.append("\(name), from generic code: differs")
            }
        }
        compare("String", { "s\($0)" }, { "i\($0)" })
        compare("UUID", { $0 }, uuid)
        compare("ObjectIdentifier", { $0 }, { ObjectIdentifier(identityTokens[$0 % identityTokens.count]) })
        compare("custom", { "s\($0)" }, { CustomItemID(value: $0, tag: "t") })
        return problems
    }

    // new: random edits (moves within and across sections, section moves, inserts, deletes,
    // reloads, reconfigures), unrelated snapshots, and edits of the kinds the fast paths take.
    @Test(arguments: 0..<6) func randomisedEdits(seed: UInt64) {
        var fuzzer = SnapshotFuzzer(seed: seed &* 104_729 &+ 17)
        for iteration in 0..<150 {
            let old = fuzzer.fuzzedMarks(fuzzer.snapshot())
            let new: DiffSnapshot = switch iteration % 3 {
            case 0: fuzzer.edit(old)
            case 1: fuzzer.endsEdit(old)
            default: fuzzer.snapshot()
            }
            let problems = check(old, new)
            #expect(problems.isEmpty, "seed \(seed) iteration \(iteration): \(problems)")
            if !problems.isEmpty {
                return
            }
        }
    }

    // new: the cases named in the fast paths, by hand.
    @Test func namedFastPaths() {
        var page = DiffSnapshot()
        page.append(sections: [1, 2])
        page.append(items: Array(0..<50), section: 1)
        page.append(items: Array(50..<100), section: 2)

        var empty = DiffSnapshot()
        empty.append(sections: [1, 2])
        var appended = page
        appended.append(items: Array(100..<130), section: 2)
        var prepended = page
        prepended.insert(items: Array(200..<210), before: 0)
        var both = appended
        both.insert(items: [300], before: 50)
        var marked = appended
        marked.reload(items: [3, 120])
        marked.reconfigure(items: [99, 4])
        var movedIntoAppend = page
        movedIntoAppend.move(item: 10, after: 99) // an "appended" item that comes from elsewhere
        var reloadedSection = appended
        reloadedSection.reload(sections: [1])

        let pairs: [(DiffSnapshot, DiffSnapshot)] = [
            (empty, page), (page, empty), (DiffSnapshot(), page), (page, DiffSnapshot()),
            (page, appended), (page, prepended), (page, both), (page, marked), (page, movedIntoAppend),
            (page, reloadedSection), (page, page), (page, marked.withoutMarks), (appended, page),
        ]
        for (index, (old, new)) in pairs.enumerated() {
            let problems = check(old, new)
            #expect(problems.isEmpty, "case \(index): \(problems)")
        }
        let firstLoad = empty.difference(target: page)
        #expect(firstLoad.itemInserts.count == 100 && firstLoad.itemDeletes.isEmpty && firstLoad.itemMoves.isEmpty)
        #expect(page.difference(target: appended).itemInserts == (50..<80).map { IndexPath(section: 1, item: $0) })
    }

    // new: duplicates are still rejected by the snapshot, before any diff.
    @Test func duplicatesRejected() {
        #expect(throws: ListSnapshotError.duplicateItem(section: 1, item: 0)) {
            try ListSnapshot<Int, Int>(sections: [(section: 0, items: [1, 2]), (section: 1, items: [2])])
        }
        #expect(throws: ListSnapshotError.duplicateSection(index: 1)) {
            try ListSnapshot<Int, Int>(sections: [(section: 0, items: []), (section: 0, items: [])])
        }
        let built = try? ListSnapshot<Int, Int>(sections: [(section: 0, items: [1, 2]), (section: 1, items: [3])])
        var appended = ListSnapshot<Int, Int>()
        appended.append(sections: [0, 1])
        appended.append(items: [1, 2], section: 0)
        appended.append(items: [3], section: 1)
        #expect(built == appended)
        #expect(appended.itemCount == 3 && appended.index(section: 1) == 1 && appended
            .sectionIdentifier(item: 3) == 1)
    }

    // new: the flag version of the longest increasing subsequence picks the same elements.
    @Test func subsequenceMask() {
        var rng = SplitMix64(seed: 9)
        for length in [0, 1, 2, 5, 40, 300] {
            for _ in 0..<50 {
                let values = (0..<length).map { _ in Int.random(in: 0..<(length + 1), using: &rng) }
                let mask = longestIncreasingSubsequenceMask(values)
                let set = longestIncreasingSubsequence(values)
                #expect(mask.indices.filter { mask[$0] } == Array(set))
            }
        }
    }
}

/// Calls the diff from unspecialised generic code, as the data sources' queue does (its methods
/// are reached through the open classes' vtables, so they are never specialised).
@_semantics("optimize.sil.specialize.generic.never")
@inline(never) func genericDifference<S, I>(_ old: ListSnapshot<S, I>, _ new: ListSnapshot<S, I>) -> ListUpdate {
    old.difference(target: new)
}
