import Foundation

/// The batch update that turns one `ListSnapshot` into another, in the terms of a sectioned list's
/// batch-update API (`HierarchyChangeSet`, UIKit's `performBatchUpdates`).
public struct ListUpdate: Sendable, Equatable {
    /// An item that keeps its identity across the update at a new index path.
    public struct ItemMove: Sendable, Hashable {
        public var from: IndexPath
        public var to: IndexPath
        public var reconfigured: Bool

        public init(from: IndexPath, to: IndexPath, reconfigured: Bool = false) {
            self.from = from
            self.to = to
            self.reconfigured = reconfigured
        }
    }

    public var sectionDeletes = IndexSet()
    public var sectionInserts = IndexSet()
    public var sectionReloads = IndexSet()
    public var sectionMoves: [ArrayDiff.Move] = []
    public var itemDeletes: [IndexPath] = []
    public var itemInserts: [IndexPath] = []
    public var itemReconfigures: [IndexPath] = []
    public var itemMoves: [ItemMove] = []

    public init() {}

    public var isEmpty: Bool {
        sectionDeletes.isEmpty && sectionInserts.isEmpty && sectionReloads.isEmpty
            && itemDeletes.isEmpty && itemInserts.isEmpty && itemReconfigures.isEmpty
    }

    public var changeCount: Int {
        sectionDeletes.count + sectionInserts.count + sectionReloads.count
            + itemDeletes.count + itemInserts.count + itemReconfigures.count
    }
}

extension ListSnapshot {
    /// The batch update from `self` to `target`, honouring `target`'s reload and reconfigure marks.
    @inlinable public func difference(target: ListSnapshot) -> ListUpdate {
        difference(to: target, fastPaths: true)
    }

    @inlinable package func difference(to new: ListSnapshot, fastPaths: Bool) -> ListUpdate {
        var update = ListUpdate()
        let old = self

        var newSectionOfOld = [Int](repeating: -1, count: old.sectionCount)
        var oldSectionOfNew = [Int](repeating: -1, count: new.sectionCount)
        var reloadedInPlace = [Bool](repeating: false, count: new.sectionCount)
        let reloadedSections = new._reloadedSectionIdentifiers
        if fastPaths && old._sectionIdentifiers == new._sectionIdentifiers {
            for index in 0..<new.sectionCount {
                if !reloadedSections.isEmpty, reloadedSections.contains(new._sectionIdentifiers[index]) {
                    update.sectionReloads.insert(index)
                    reloadedInPlace[index] = true
                } else {
                    newSectionOfOld[index] = index
                    oldSectionOfNew[index] = index
                }
            }
        } else {
            var persisting: [(old: Int, new: Int)] = []
            persisting.reserveCapacity(Swift.min(old.sectionCount, new.sectionCount))
            for (newIndex, section) in new._sectionIdentifiers.enumerated() {
                if let oldIndex = old.index(section: section) {
                    persisting.append((oldIndex, newIndex))
                } else {
                    update.sectionInserts.insert(newIndex)
                }
            }
            for (oldIndex, section) in old._sectionIdentifiers.enumerated() where !new.contains(section: section) {
                update.sectionDeletes.insert(oldIndex)
            }
            let staying = longestIncreasingSubsequenceMask(persisting.map(\.old))
            for (position, pair) in persisting.enumerated() {
                if staying[position] {
                    if reloadedSections.contains(new._sectionIdentifiers[pair.new]) {
                        update.sectionReloads.insert(pair.old)
                        reloadedInPlace[pair.new] = true
                    } else {
                        newSectionOfOld[pair.old] = pair.new
                        oldSectionOfNew[pair.new] = pair.old
                    }
                } else {
                    update.sectionMoves.append(ArrayDiff.Move(from: pair.old, to: pair.new))
                    update.sectionDeletes.insert(pair.old)
                    update.sectionInserts.insert(pair.new)
                }
            }
            update.sectionMoves.sort { $0.to < $1.to }
        }

        let reloaded = new._reloadedItemIdentifiers
        let reconfigured = new._reconfiguredItemIdentifiers
        var marked = [Bool](repeating: false, count: new.sectionCount)
        if !reloaded.isEmpty || !reconfigured.isEmpty {
            for id in reloaded.union(reconfigured) {
                if let section = new.sectionIdentifier(item: id), let index = new.index(section: section) {
                    marked[index] = true
                }
            }
        }

        ListItemDiff.run(
            ListItemDiffInput(oldItems: old.items, newItems: new.items, reloaded: reloaded, reconfigured: reconfigured),
            ListSectionPlan(
                newSectionOfOld: newSectionOfOld,
                oldSectionOfNew: oldSectionOfNew,
                reloadedInPlace: reloadedInPlace,
                marked: marked
            ),
            fastPaths: fastPaths, into: &update
        )
        return update
    }
}

// MARK: Item level

@usableFromInline struct ListItemDiffInput<ItemID: Hashable> {
    @usableFromInline let oldItems: [[ItemID]]
    @usableFromInline let newItems: [[ItemID]]
    @usableFromInline let reloaded: Set<ItemID>
    @usableFromInline let reconfigured: Set<ItemID>

    @inlinable init(oldItems: [[ItemID]], newItems: [[ItemID]], reloaded: Set<ItemID>, reconfigured: Set<ItemID>) {
        self.oldItems = oldItems
        self.newItems = newItems
        self.reloaded = reloaded
        self.reconfigured = reconfigured
    }
}

@usableFromInline struct ListSectionPlan {
    @usableFromInline let newSectionOfOld: [Int]
    @usableFromInline let oldSectionOfNew: [Int]
    @usableFromInline let reloadedInPlace: [Bool]
    @usableFromInline let marked: [Bool]

    @inlinable init(newSectionOfOld: [Int], oldSectionOfNew: [Int], reloadedInPlace: [Bool], marked: [Bool]) {
        self.newSectionOfOld = newSectionOfOld
        self.oldSectionOfNew = oldSectionOfNew
        self.reloadedInPlace = reloadedInPlace
        self.marked = marked
    }
}

@usableFromInline struct ListPathAccumulator {
    @usableFromInline var pairs: [(section: Int, item: Int)] = []
    @usableFromInline var isSorted = true

    @inlinable init() {}

    @inlinable mutating func append(_ section: Int, _ item: Int) {
        if isSorted, let last = pairs.last, (last.section, last.item) >= (section, item) {
            isSorted = false
        }
        pairs.append((section, item))
    }

    @inlinable func indexPaths() -> [IndexPath] {
        var pairs = pairs
        if !isSorted {
            pairs.sort { ($0.section, $0.item) < ($1.section, $1.item) }
        }
        return pairs.map { IndexPath(index: $0.section).appending($0.item) }
    }
}

@usableFromInline enum ListItemDiff {
    /// Explicit specialisation dispatch for common identifier types across vtable/generic boundaries.
    @inlinable static func run<ItemID: Hashable>(
        _ input: ListItemDiffInput<ItemID>,
        _ plan: ListSectionPlan,
        fastPaths: Bool,
        into update: inout ListUpdate
    ) {
        if ItemID.self == Int.self, let input = input as? ListItemDiffInput<Int> {
            diff(input, plan, fastPaths: fastPaths, into: &update)
        } else if ItemID.self == String.self, let input = input as? ListItemDiffInput<String> {
            diff(input, plan, fastPaths: fastPaths, into: &update)
        } else if ItemID.self == UUID.self, let input = input as? ListItemDiffInput<UUID> {
            diff(input, plan, fastPaths: fastPaths, into: &update)
        } else if ItemID.self == ObjectIdentifier.self, let input = input as? ListItemDiffInput<ObjectIdentifier> {
            diff(input, plan, fastPaths: fastPaths, into: &update)
        } else {
            diff(input, plan, fastPaths: fastPaths, into: &update)
        }
    }

    @inlinable static func diff<ItemID: Hashable>(
        _ input: ListItemDiffInput<ItemID>,
        _ plan: ListSectionPlan,
        fastPaths: Bool,
        into update: inout ListUpdate
    ) {
        let oldItems = input.oldItems
        let newItems = input.newItems
        let reloaded = input.reloaded
        let reconfigured = input.reconfigured
        let hasReloads = !reloaded.isEmpty
        let hasReconfigures = !reconfigured.isEmpty
        let oldSectionCount = oldItems.count
        let newSectionCount = newItems.count

        var untouchedOld = [Bool](repeating: false, count: oldSectionCount)
        var untouchedNew = [Bool](repeating: false, count: newSectionCount)
        var prefix = [Int](repeating: 0, count: newSectionCount)
        var suffix = [Int](repeating: 0, count: newSectionCount)
        var oldMiddleStart = [Int](repeating: 0, count: oldSectionCount)
        var oldMiddleEnd = [Int](repeating: 0, count: oldSectionCount)
        var oldOffsets = [Int](repeating: 0, count: oldSectionCount)
        var oldTotal = 0
        for section in 0..<oldSectionCount {
            oldOffsets[section] = oldTotal
            oldTotal += oldItems[section].count
            oldMiddleEnd[section] = oldItems[section].count
        }
        for newSection in 0..<newSectionCount {
            let oldSection = plan.oldSectionOfNew[newSection]
            guard oldSection >= 0 else { continue }
            let oldSectionItems = oldItems[oldSection]
            let newSectionItems = newItems[newSection]
            if !plan.marked[newSection], oldSectionItems == newSectionItems {
                untouchedOld[oldSection] = true
                untouchedNew[newSection] = true
                continue
            }
            guard fastPaths else { continue }
            let oldCount = oldSectionItems.count
            let newCount = newSectionItems.count
            let limit = Swift.min(oldCount, newCount)
            var start = 0
            while start < limit, oldSectionItems[start] == newSectionItems[start] {
                start += 1
            }
            var end = 0
            while end < limit - start,
                  oldSectionItems[oldCount - 1 - end] == newSectionItems[newCount - 1 - end] {
                end += 1
            }
            prefix[newSection] = start
            suffix[newSection] = end
            oldMiddleStart[oldSection] = start
            oldMiddleEnd[oldSection] = oldCount - end
        }

        var hashedCount = 0
        for section in 0..<oldSectionCount where !untouchedOld[section] {
            hashedCount += oldMiddleEnd[section] - oldMiddleStart[section]
        }
        var oldPositions: [ItemID: (section: Int, item: Int)] = [:]
        var matched: [Bool] = []
        if hashedCount > 0 {
            oldPositions.reserveCapacity(hashedCount)
            matched = [Bool](repeating: false, count: oldTotal)
            for section in 0..<oldSectionCount where !untouchedOld[section] {
                let sectionItems = oldItems[section]
                for item in oldMiddleStart[section]..<oldMiddleEnd[section] {
                    oldPositions[sectionItems[item]] = (section, item)
                }
            }
        }

        var deletes = ListPathAccumulator()
        var inserts = ListPathAccumulator()
        var reconfigures = ListPathAccumulator()
        var moves: [(to: (section: Int, item: Int), from: (section: Int, item: Int), reconfigured: Bool)] = []
        var kept: [(old: Int, new: Int)] = []

        for newSection in 0..<newSectionCount where !untouchedNew[newSection] {
            let oldSection = plan.oldSectionOfNew[newSection]
            let isItemLevel = oldSection >= 0
            let newSectionIsReloaded = plan.reloadedInPlace[newSection]
            let sectionItems = newItems[newSection]
            let start = prefix[newSection]
            let end = sectionItems.count - suffix[newSection]
            kept.removeAll(keepingCapacity: true)
            for newItem in start..<end {
                guard hashedCount > 0, let position = oldPositions[sectionItems[newItem]] else {
                    if isItemLevel {
                        inserts.append(newSection, newItem)
                    }
                    continue
                }
                matched[oldOffsets[position.section] + position.item] = true
                if isItemLevel, position.section == oldSection {
                    kept.append((position.item, newItem))
                    continue
                }
                let id = sectionItems[newItem]
                if plan.newSectionOfOld[position.section] >= 0 {
                    deletes.append(position.section, position.item)
                }
                if isItemLevel {
                    inserts.append(newSection, newItem)
                }
                if !(hasReloads && reloaded.contains(id)), !newSectionIsReloaded {
                    moves.append(((newSection, newItem), position, hasReconfigures && reconfigured.contains(id)))
                }
            }
            guard isItemLevel else { continue }

            if hasReloads || hasReconfigures {
                let shift = oldItems[oldSection].count - sectionItems.count
                for newItem in Array(0..<start) + Array(end..<sectionItems.count) {
                    let id = sectionItems[newItem]
                    let oldItem = newItem < start ? newItem : newItem + shift
                    if hasReloads, reloaded.contains(id) {
                        deletes.append(oldSection, oldItem)
                        inserts.append(newSection, newItem)
                    } else if hasReconfigures, reconfigured.contains(id) {
                        reconfigures.append(oldSection, oldItem)
                    }
                }
            }

            guard !kept.isEmpty else { continue }
            let stay = longestIncreasingSubsequenceMask(kept.map(\.old))
            for (position, pair) in kept.enumerated() {
                let id = sectionItems[pair.new]
                let isStaying = stay[position]
                let isReloaded = hasReloads && reloaded.contains(id)
                if isStaying, !isReloaded {
                    if hasReconfigures, reconfigured.contains(id) {
                        reconfigures.append(oldSection, pair.old)
                    }
                    continue
                }
                deletes.append(oldSection, pair.old)
                inserts.append(newSection, pair.new)
                if !isStaying, !isReloaded {
                    moves.append((
                        (newSection, pair.new),
                        (oldSection, pair.old),
                        hasReconfigures && reconfigured.contains(id)
                    ))
                }
            }
        }

        if hashedCount > 0 {
            for oldSection in 0..<oldSectionCount
                where plan.newSectionOfOld[oldSection] >= 0 && !untouchedOld[oldSection] {
                let offset = oldOffsets[oldSection]
                for item in oldMiddleStart[oldSection]..<oldMiddleEnd[oldSection] where !matched[offset + item] {
                    deletes.append(oldSection, item)
                }
            }
        }

        update.itemDeletes = deletes.indexPaths()
        update.itemInserts = inserts.indexPaths()
        update.itemReconfigures = reconfigures.indexPaths()
        if !moves.isEmpty {
            moves.sort { ($0.to.section, $0.to.item) < ($1.to.section, $1.to.item) }
            update.itemMoves = moves.map {
                ListUpdate.ItemMove(
                    from: IndexPath(index: $0.from.section).appending($0.from.item),
                    to: IndexPath(index: $0.to.section).appending($0.to.item),
                    reconfigured: $0.reconfigured
                )
            }
        }
    }
}
