import Foundation
import KimeCore

/// Bookkeeping for one batch update of a sectioned collection.
package struct HierarchyChangeSet: Sendable {
    package typealias Completion = @Sendable (_ finished: Bool) -> Void

    package let oldItemCounts: [Int]
    package private(set) var newItemCounts: [Int] = []
    package private(set) var isCompleted = false
    package var animated = true
    package private(set) var includesReloadData = false
    package var countForAsyncLayout = 0

    private var completionHandlers: [Completion] = []

    // As submitted.
    private var originalInsertItemChanges: [ItemChange] = []
    private var originalDeleteItemChanges: [ItemChange] = []
    private var reloadItemChanges: [ItemChange] = []
    private var originalInsertSectionChanges: [SectionChange] = []
    private var originalDeleteSectionChanges: [SectionChange] = []
    private var reloadSectionChanges: [SectionChange] = []

    // Final (sorted, coalesced, reloads decomposed). Filled by markCompleted.
    private var insertItemChanges: [ItemChange] = []
    private var deleteItemChanges: [ItemChange] = []
    private var insertSectionChanges: [SectionChange] = []
    private var deleteSectionChanges: [SectionChange] = []

    // Filled by markCompleted.
    private var deletedSectionsStorage = IndexSet()
    private var insertedSectionsStorage = IndexSet()
    private var sectionMappingStorage = IndexMap.empty
    private var reverseSectionMappingStorage = IndexMap.empty
    private var itemMappings: [IndexMap] = []
    private var reverseItemMappings: [IndexMap] = []

    package init(oldItemCounts: [Int]) {
        self.oldItemCounts = oldItemCounts
    }

    // MARK: State

    package var isEmpty: Bool {
        !includesReloadData && !includesPerItemOrSectionChanges
    }

    package var deletedSections: IndexSet {
        ensureCompleted()
        return deletedSectionsStorage
    }

    package var insertedSections: IndexSet {
        ensureCompleted()
        return insertedSectionsStorage
    }

    // MARK: Completion handlers

    package mutating func addCompletionHandler(_ completion: Completion?) {
        ensureNotCompleted()
        if let completion {
            completionHandlers.append(completion)
        }
    }

    package mutating func executeCompletionHandler(finished: Bool) {
        let handlers = completionHandlers
        completionHandlers = []
        for handler in handlers {
            handler(finished)
        }
    }

    // MARK: Completing

    package mutating func markCompleted(newItemCounts: [Int]) throws(HierarchyChangeSetError) {
        precondition(!isCompleted, "Attempt to mark already-completed changeset as completed.")
        isCompleted = true
        self.newItemCounts = newItemCounts
        if let error = sortAndCoalesceChangeArrays() {
            throw error
        }
        try validateUpdate()
    }

    // MARK: Queries

    package func sectionChanges(ofType changeType: HierarchyChangeType) -> [SectionChange] {
        ensureCompleted()
        return switch changeType {
        case .insert: insertSectionChanges
        case .reload: reloadSectionChanges
        case .delete: deleteSectionChanges
        case .originalDelete: originalDeleteSectionChanges
        case .originalInsert: originalInsertSectionChanges
        }
    }

    package func itemChanges(ofType changeType: HierarchyChangeType) -> [ItemChange] {
        ensureCompleted()
        return switch changeType {
        case .insert: insertItemChanges
        case .reload: reloadItemChanges
        case .delete: deleteItemChanges
        case .originalInsert: originalInsertItemChanges
        case .originalDelete: originalDeleteItemChanges
        }
    }

    package func indexesForItemChanges(ofType changeType: HierarchyChangeType, inSection section: Int) -> IndexSet {
        itemChanges(ofType: changeType).reduce(into: IndexSet()) { result, change in
            result.formUnion(IndexSet(itemsOf: change.indexPaths, inSection: section))
        }
    }

    package func newSection(forOldSection oldSection: Int) -> Int? {
        sectionMapping[oldSection]
    }

    package func oldSection(forNewSection newSection: Int) -> Int? {
        reverseSectionMapping[newSection]
    }

    package var sectionMapping: IndexMap {
        ensureCompleted()
        return sectionMappingStorage
    }

    package var reverseSectionMapping: IndexMap {
        ensureCompleted()
        return reverseSectionMappingStorage
    }

    package func itemMapping(inSection oldSection: Int) -> IndexMap {
        ensureCompleted()
        guard !includesReloadData, itemMappings.indices.contains(oldSection) else { return .empty }
        return itemMappings[oldSection]
    }

    package func reverseItemMapping(inSection newSection: Int) -> IndexMap {
        ensureCompleted()
        guard !includesReloadData, reverseItemMappings.indices.contains(newSection) else { return .empty }
        return reverseItemMappings[newSection]
    }

    package func oldIndexPath(forNewIndexPath indexPath: IndexPath) -> IndexPath? {
        ensureCompleted()
        let newSection = indexPath.sectionIndex
        guard let oldSection = oldSection(forNewSection: newSection),
              let oldItem = reverseItemMapping(inSection: newSection)[indexPath.itemIndex] else { return nil }
        return IndexPath(section: oldSection, item: oldItem)
    }

    package func newIndexPath(forOldIndexPath indexPath: IndexPath) -> IndexPath? {
        ensureCompleted()
        let oldSection = indexPath.sectionIndex
        guard let newSection = newSection(forOldSection: oldSection),
              let newItem = itemMapping(inSection: oldSection)[indexPath.itemIndex] else { return nil }
        return IndexPath(section: newSection, item: newItem)
    }

    // MARK: Building

    package mutating func reloadData() {
        ensureNotCompleted()
        precondition(!includesReloadData, "Attempt to reload data multiple times")
        includesReloadData = true
    }

    package mutating func deleteSections(_ sections: IndexSet, animationOptions: AnimationOptions = 0) {
        recordSectionChange(
            sections,
            type: .originalDelete,
            options: animationOptions,
            into: \.originalDeleteSectionChanges
        )
    }

    package mutating func insertSections(_ sections: IndexSet, animationOptions: AnimationOptions = 0) {
        recordSectionChange(
            sections,
            type: .originalInsert,
            options: animationOptions,
            into: \.originalInsertSectionChanges
        )
    }

    package mutating func reloadSections(_ sections: IndexSet, animationOptions: AnimationOptions = 0) {
        recordSectionChange(sections, type: .reload, options: animationOptions, into: \.reloadSectionChanges)
    }

    package mutating func insertItems(at indexPaths: [IndexPath], animationOptions: AnimationOptions = 0) {
        recordItemChange(
            indexPaths,
            type: .originalInsert,
            options: animationOptions,
            into: \.originalInsertItemChanges
        )
    }

    package mutating func deleteItems(at indexPaths: [IndexPath], animationOptions: AnimationOptions = 0) {
        recordItemChange(
            indexPaths,
            type: .originalDelete,
            options: animationOptions,
            into: \.originalDeleteItemChanges
        )
    }

    package mutating func reloadItems(at indexPaths: [IndexPath], animationOptions: AnimationOptions = 0) {
        recordItemChange(indexPaths, type: .reload, options: animationOptions, into: \.reloadItemChanges)
    }

    package mutating func moveSection(
        _ section: Int,
        toSection newSection: Int,
        animationOptions: AnimationOptions = 0
    ) {
        deleteSections(IndexSet(integer: section), animationOptions: animationOptions)
        insertSections(IndexSet(integer: newSection), animationOptions: animationOptions)
    }

    package mutating func moveItem(
        at indexPath: IndexPath,
        to newIndexPath: IndexPath,
        animationOptions: AnimationOptions = 0
    ) {
        deleteItems(at: [indexPath], animationOptions: animationOptions)
        insertItems(at: [newIndexPath], animationOptions: animationOptions)
    }

    // MARK: Private

    private mutating func recordSectionChange(
        _ sections: IndexSet,
        type: HierarchyChangeType,
        options: AnimationOptions,
        into keyPath: WritableKeyPath<Self, [SectionChange]>
    ) {
        ensureNotCompleted()
        guard !sections.isEmpty else { return }
        self[keyPath: keyPath].append(SectionChange(changeType: type, indexSet: sections, animationOptions: options))
    }

    private mutating func recordItemChange(
        _ indexPaths: [IndexPath],
        type: HierarchyChangeType,
        options: AnimationOptions,
        into keyPath: WritableKeyPath<Self, [ItemChange]>
    ) {
        ensureNotCompleted()
        guard !indexPaths.isEmpty else { return }
        self[keyPath: keyPath].append(ItemChange(changeType: type, indexPaths: indexPaths, animationOptions: options))
    }

    private func ensureNotCompleted() {
        precondition(!isCompleted, "Attempt to modify completed changeset")
    }

    private func ensureCompleted() {
        precondition(isCompleted, "Attempt to process incomplete changeset")
    }

    private var includesPerItemOrSectionChanges: Bool {
        !originalDeleteSectionChanges.isEmpty || !originalDeleteItemChanges.isEmpty
            || !originalInsertSectionChanges.isEmpty || !originalInsertItemChanges.isEmpty
            || !reloadSectionChanges.isEmpty || !reloadItemChanges.isEmpty
    }

    private mutating func sortAndCoalesceChangeArrays() -> HierarchyChangeSetError? {
        guard !includesReloadData else { return nil }
        var failure: HierarchyChangeSetError?

        sectionMappingStorage = .forUpdate(
            oldCount: oldItemCounts.count,
            deleted: SectionChange.allIndexes(in: originalDeleteSectionChanges),
            inserted: SectionChange.allIndexes(in: originalInsertSectionChanges)
        )
        reverseSectionMappingStorage = sectionMappingStorage.inverse
        computeItemMappings()

        deleteSectionChanges = originalDeleteSectionChanges.map { $0.finalizingType() }
        insertSectionChanges = originalInsertSectionChanges.map { $0.finalizingType() }
        for change in reloadSectionChanges {
            let newSections = change.indexSet.mappingIndexes { oldSection in
                guard let newSection = sectionMappingStorage[oldSection] else {
                    failure = failure ?? .reloadAndDeleteSameSection(oldSection)
                    return nil
                }
                return newSection
            }
            deleteSectionChanges.append(SectionChange(
                changeType: .delete,
                indexSet: change.indexSet,
                animationOptions: change.animationOptions
            ))
            if !newSections.isEmpty {
                insertSectionChanges.append(SectionChange(
                    changeType: .insert,
                    indexSet: newSections,
                    animationOptions: change.animationOptions
                ))
            }
        }
        SectionChange.sortAndCoalesce(&deleteSectionChanges)
        SectionChange.sortAndCoalesce(&insertSectionChanges)
        deletedSectionsStorage = SectionChange.allIndexes(in: deleteSectionChanges)
        insertedSectionsStorage = SectionChange.allIndexes(in: insertSectionChanges)

        deleteItemChanges = originalDeleteItemChanges.map { $0.finalizingType() }
        insertItemChanges = originalInsertItemChanges.map { $0.finalizingType() }
        for change in reloadItemChanges {
            let newIndexPaths = change.indexPaths.compactMap { newIndexPath(forOldIndexPath: $0) }
            deleteItemChanges.append(ItemChange(
                changeType: .delete,
                indexPaths: change.indexPaths,
                animationOptions: change.animationOptions
            ))
            if !newIndexPaths.isEmpty {
                insertItemChanges.append(ItemChange(
                    changeType: .insert,
                    indexPaths: newIndexPaths,
                    animationOptions: change.animationOptions
                ))
            }
        }

        ItemChange.sortAndCoalesce(&deleteItemChanges, ignoringChangesInSections: deletedSectionsStorage)
        ItemChange.sortAndCoalesce(&insertItemChanges, ignoringChangesInSections: insertedSectionsStorage)
        return failure
    }

    private mutating func computeItemMappings() {
        let insertMap = ItemChange.sectionToIndexSetMap(from: originalInsertItemChanges)
        let deleteMap = ItemChange.sectionToIndexSetMap(from: originalDeleteItemChanges)
        itemMappings = oldItemCounts.enumerated().map { oldSection, oldCount in
            guard let newSection = sectionMappingStorage[oldSection] else { return .empty }
            return .forUpdate(
                oldCount: oldCount,
                deleted: deleteMap[oldSection] ?? IndexSet(),
                inserted: insertMap[newSection] ?? IndexSet()
            )
        }
        reverseItemMappings = newItemCounts.indices.map { newSection in
            guard let oldSection = reverseSectionMappingStorage[newSection],
                  itemMappings.indices.contains(oldSection) else { return .empty }
            return itemMappings[oldSection].inverse
        }
    }

    private func validateUpdate() throws(HierarchyChangeSetError) {
        guard !includesReloadData else { return }

        let allReloadedSections = SectionChange.allIndexes(in: reloadSectionChanges)
        let newSectionCount = newItemCounts.count
        let oldSectionCount = oldItemCounts.count
        let insertedSectionCount = insertedSectionsStorage.count
        let deletedSectionCount = deletedSectionsStorage.count

        if newSectionCount != oldSectionCount + insertedSectionCount - deletedSectionCount {
            throw .invalidNumberOfSections(
                newCount: newSectionCount,
                oldCount: oldSectionCount,
                inserted: insertedSectionCount,
                deleted: deletedSectionCount
            )
        }
        if let invalid = deletedSectionsStorage.first(where: { $0 >= oldSectionCount }) {
            throw .deleteSectionOutOfBounds(section: invalid, oldSectionCount: oldSectionCount)
        }

        try validateItemChanges(
            deleteItemChanges,
            counts: oldItemCounts,
            invalidSection: { .deleteItemFromInvalidSection(item: $0, section: $1, oldSectionCount: $2) },
            outOfBounds: { .deleteItemOutOfBounds(item: $0, section: $1, oldItemCount: $2) }
        )
        try validateItemChanges(
            insertItemChanges,
            counts: newItemCounts,
            invalidSection: { .insertItemIntoInvalidSection(item: $0, section: $1, newSectionCount: $2) },
            outOfBounds: { .insertItemOutOfBounds(item: $0, section: $1, newItemCount: $2) }
        )

        if let invalid = insertedSectionsStorage.first(where: { $0 >= newSectionCount }) {
            throw .insertSectionOutOfBounds(section: invalid, newSectionCount: newSectionCount)
        }

        for (oldSection, oldItemCount) in oldItemCounts.enumerated() {
            if allReloadedSections.contains(oldSection) {
                continue
            }
            guard let newSection = sectionMappingStorage[oldSection] else { continue }

            let originalInsertedItems = indexesForItemChanges(ofType: .originalInsert, inSection: newSection)
            let originalDeletedItems = indexesForItemChanges(ofType: .originalDelete, inSection: oldSection)
            let reloadedItems = indexesForItemChanges(ofType: .reload, inSection: oldSection)

            if let deletedReloadedItem = originalDeletedItems.intersection(reloadedItems).first {
                throw .deleteAndReloadSameItem(IndexPath(section: oldSection, item: deletedReloadedItem))
            }

            let newItemCount = newItemCounts[newSection]
            let insertedItemCount = originalInsertedItems.count
            let deletedItemCount = originalDeletedItems.count
            if newItemCount != oldItemCount + insertedItemCount - deletedItemCount {
                throw .invalidNumberOfItems(
                    section: oldSection,
                    newCount: newItemCount,
                    oldCount: oldItemCount,
                    inserted: insertedItemCount,
                    deleted: deletedItemCount
                )
            }
        }
    }

    private func validateItemChanges(
        _ changes: [ItemChange],
        counts: [Int],
        invalidSection: (Int, Int, Int) -> HierarchyChangeSetError,
        outOfBounds: (Int, Int, Int) -> HierarchyChangeSetError
    ) throws(HierarchyChangeSetError) {
        for change in changes {
            for indexPath in change.indexPaths {
                let section = indexPath.sectionIndex
                let item = indexPath.itemIndex
                if section >= counts.count {
                    throw invalidSection(item, section, counts.count)
                }
                if item >= counts[section] {
                    throw outOfBounds(item, section, counts[section])
                }
            }
        }
    }
}
