import Foundation

package typealias AnimationOptions = UInt

package enum HierarchyChangeType: Sendable, Hashable, CustomStringConvertible {
    case reload
    case delete
    case originalDelete
    case insert
    case originalInsert

    package var isFinal: Bool {
        self == .insert || self == .delete
    }

    package var description: String {
        switch self {
        case .insert: "Insert"
        case .originalInsert: "OriginalInsert"
        case .delete: "Delete"
        case .originalDelete: "OriginalDelete"
        case .reload: "Reload"
        }
    }

    fileprivate var finalized: HierarchyChangeType {
        switch self {
        case .originalInsert: .insert
        case .originalDelete: .delete
        case .reload, .insert, .delete: preconditionFailure("Attempt to finalize change of invalid type \(self).")
        }
    }
}

private func coalescedRuns<Index>(
    _ indexes: [Index],
    optionsAt: (Int) -> AnimationOptions
) -> [(indexes: [Index], options: AnimationOptions)] {
    var result: [(indexes: [Index], options: AnimationOptions)] = []
    var current: [Index] = []
    var currentOptions: AnimationOptions = 0
    for (position, index) in indexes.enumerated() {
        let indexOptions = optionsAt(position)
        if indexOptions != currentOptions, !current.isEmpty {
            result.append((current, currentOptions))
            current.removeAll()
        }
        if current.isEmpty {
            currentOptions = indexOptions
        }
        current.append(index)
    }
    if !current.isEmpty {
        result.append((current, currentOptions))
    }
    return result
}

package struct SectionChange: Sendable, Hashable {
    package let changeType: HierarchyChangeType
    package let indexSet: IndexSet
    package let animationOptions: AnimationOptions

    package init(changeType: HierarchyChangeType, indexSet: IndexSet, animationOptions: AnimationOptions) {
        precondition(!indexSet.isEmpty, "Request to create SectionChange with no sections!")
        self.changeType = changeType
        self.indexSet = indexSet
        self.animationOptions = animationOptions
    }

    package func finalizingType() -> SectionChange {
        SectionChange(changeType: changeType.finalized, indexSet: indexSet, animationOptions: animationOptions)
    }

    package static func sortAndCoalesce(_ changes: inout [SectionChange]) {
        guard let type = changes.first?.changeType else { return }
        precondition(type.isFinal, "Attempt to sort and coalesce section changes of intermediary type \(type).")

        var optionsByIndex: [Int: AnimationOptions] = [:]
        var allIndexes = IndexSet()
        for change in changes {
            precondition(change.changeType == type, "Section changes to coalesce must have the same type.")
            for index in change.indexSet {
                optionsByIndex[index] = change.animationOptions
            }
            allIndexes.formUnion(change.indexSet)
        }

        let ordered = type == .delete ? Array(allIndexes.reversed()) : Array(allIndexes)
        changes = coalescedRuns(ordered, optionsAt: { optionsByIndex[ordered[$0]] ?? 0 }).map { run in
            SectionChange(changeType: type, indexSet: IndexSet(run.indexes), animationOptions: run.options)
        }
    }

    package static func allIndexes(in changes: [SectionChange]) -> IndexSet {
        changes.reduce(into: IndexSet()) { $0.formUnion($1.indexSet) }
    }
}

package struct ItemChange: Sendable, Hashable {
    package let changeType: HierarchyChangeType
    package let indexPaths: [IndexPath]
    package let animationOptions: AnimationOptions

    package init(
        changeType: HierarchyChangeType,
        indexPaths: [IndexPath],
        animationOptions: AnimationOptions,
        presorted: Bool = false
    ) {
        precondition(!indexPaths.isEmpty, "Request to create ItemChange with no items!")
        self.changeType = changeType
        let descending = changeType == .delete
        if presorted || indexPaths.isSorted(descending: descending) {
            self.indexPaths = indexPaths
        } else {
            self.indexPaths = descending ? indexPaths.sorted(by: >) : indexPaths.sorted()
        }
        self.animationOptions = animationOptions
    }

    package static func sectionToIndexSetMap(from changes: [ItemChange]) -> [Int: IndexSet] {
        var builders: [Int: IndexSetBuilder] = [:]
        for change in changes {
            for indexPath in change.indexPaths {
                builders[indexPath.sectionIndex, default: IndexSetBuilder()].insert(indexPath.itemIndex)
            }
        }
        return builders.mapValues { $0.build() }
    }

    package func finalizingType() -> ItemChange {
        ItemChange(
            changeType: changeType.finalized,
            indexPaths: indexPaths,
            animationOptions: animationOptions,
            presorted: true
        )
    }

    package static func sortAndCoalesce(
        _ changes: inout [ItemChange],
        ignoringChangesInSections ignoredSections: IndexSet
    ) {
        guard let type = changes.first?.changeType else { return }
        precondition(type.isFinal, "Attempt to sort and coalesce item changes of intermediary type \(type).")
        for change in changes {
            precondition(change.changeType == type, "Item changes to coalesce must have the same type.")
        }
        let descending = type == .delete

        if changes.count == 1 {
            let change = changes[0]
            var indexPaths = change.indexPaths
            if !ignoredSections.isEmpty {
                indexPaths.removeAll { ignoredSections.contains($0.sectionIndex) }
            }
            if !indexPaths.isSorted(descending: descending) {
                indexPaths = descending ? indexPaths.sorted(by: >) : indexPaths.sorted()
            }
            changes = indexPaths.isEmpty
                ? []
                : [ItemChange(
                    changeType: type,
                    indexPaths: indexPaths,
                    animationOptions: change.animationOptions,
                    presorted: true
                )]
            return
        }

        var entries: [(indexPath: IndexPath, options: AnimationOptions, order: Int)] = []
        entries.reserveCapacity(changes.reduce(0) { $0 + $1.indexPaths.count })
        for change in changes {
            for indexPath in change.indexPaths where !ignoredSections.contains(indexPath.sectionIndex) {
                entries.append((indexPath, change.animationOptions, entries.count))
            }
        }
        entries.sort { lhs, rhs in
            lhs.indexPath == rhs.indexPath ? lhs.order < rhs.order : lhs.indexPath.precedes(rhs.indexPath)
        }
        var groupEnd = entries.count
        while groupEnd > 0 {
            let winner = entries[groupEnd - 1]
            var groupStart = groupEnd - 1
            while groupStart > 0, entries[groupStart - 1].indexPath == winner.indexPath {
                groupStart -= 1
                entries[groupStart].options = winner.options
            }
            groupEnd = groupStart
        }
        if descending {
            entries.reverse()
        }
        changes = coalescedRuns(entries.map(\.indexPath), optionsAt: { entries[$0].options }).map { run in
            ItemChange(changeType: type, indexPaths: run.indexes, animationOptions: run.options, presorted: true)
        }
    }
}
