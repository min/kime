import Foundation
@testable import KimeData
import Synchronization
import Testing

// Upstream has no direct tests for _ASHierarchyChangeSet. Expected values follow the implementation
// in Source/Private/_ASHierarchyChangeSet.mm (and ASIntegerMap.mm for the mappings); each test cites
// the function whose behaviour it pins down.

private func completed(
    old: [Int],
    new: [Int],
    _ build: (inout HierarchyChangeSet) -> Void
) throws -> HierarchyChangeSet {
    var changeSet = HierarchyChangeSet(oldItemCounts: old)
    build(&changeSet)
    try changeSet.markCompleted(newItemCounts: new)
    return changeSet
}

private func validationError(
    old: [Int],
    new: [Int],
    _ build: (inout HierarchyChangeSet) -> Void
) -> HierarchyChangeSetError? {
    var changeSet = HierarchyChangeSet(oldItemCounts: old)
    build(&changeSet)
    do {
        try changeSet.markCompleted(newItemCounts: new)
        return nil
    } catch {
        return error
    }
}

/// Collects completion handler calls from any thread.
private final class CompletionRecorder: Sendable {
    private let calls = Mutex<[String]>([])

    func handler(_ name: String) -> HierarchyChangeSet.Completion {
        { finished in self.calls.withLock { $0.append("\(name):\(finished)") } }
    }

    var recorded: [String] {
        calls.withLock { $0 }
    }
}

@Suite struct HierarchyChangeSetTests {
    // MARK: Change types and changes

    // new: ASHierarchyChangeTypeIsFinal
    @Test func onlyInsertAndDeleteAreFinal() {
        #expect(HierarchyChangeType.insert.isFinal)
        #expect(HierarchyChangeType.delete.isFinal)
        #expect(!HierarchyChangeType.reload.isFinal)
        #expect(!HierarchyChangeType.originalInsert.isFinal)
        #expect(!HierarchyChangeType.originalDelete.isFinal)
    }

    // new: NSStringFromASHierarchyChangeType
    @Test func changeTypeDescriptions() {
        #expect(HierarchyChangeType.insert.description == "Insert")
        #expect(HierarchyChangeType.originalInsert.description == "OriginalInsert")
        #expect(HierarchyChangeType.delete.description == "Delete")
        #expect(HierarchyChangeType.originalDelete.description == "OriginalDelete")
        #expect(HierarchyChangeType.reload.description == "Reload")
    }

    // new: -[_ASHierarchySectionChange changeByFinalizingType]
    @Test func sectionChangeFinalizingType() {
        let insert = SectionChange(changeType: .originalInsert, indexSet: [1, 3], animationOptions: 7).finalizingType()
        #expect(insert == SectionChange(changeType: .insert, indexSet: [1, 3], animationOptions: 7))
        let delete = SectionChange(changeType: .originalDelete, indexSet: [2], animationOptions: 1).finalizingType()
        #expect(delete == SectionChange(changeType: .delete, indexSet: [2], animationOptions: 1))
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: -[_ASHierarchySectionChange changeByFinalizingType] on an intermediary type fails validation
        @Test func sectionChangeFinalizingReloadTraps() async {
            await #expect(processExitsWith: .failure) {
                _ = SectionChange(changeType: .reload, indexSet: [0], animationOptions: 0).finalizingType()
            }
        }
    #endif

    #if os(macOS) // exit tests are unavailable on iOS
        // new: -[_ASHierarchySectionChange initWithChangeType:indexSet:animationOptions:] asserts on an empty set
        @Test func sectionChangeWithNoSectionsTraps() async {
            await #expect(processExitsWith: .failure) {
                _ = SectionChange(changeType: .insert, indexSet: [], animationOptions: 0)
            }
        }
    #endif

    // new: -[_ASHierarchyItemChange initWithChangeType:indexPaths:animationOptions:presorted:] sorting
    @Test func itemChangeSortsDeletesDescendingAndOthersAscending() {
        let paths = [ip(0, 2), ip(1, 0), ip(0, 0)]
        #expect(ItemChange(changeType: .delete, indexPaths: paths, animationOptions: 0).indexPaths == [
            ip(1, 0),
            ip(0, 2),
            ip(0, 0),
        ])
        #expect(ItemChange(changeType: .insert, indexPaths: paths, animationOptions: 0).indexPaths == [
            ip(0, 0),
            ip(0, 2),
            ip(1, 0),
        ])
        // Only .delete sorts descending; an original delete is sorted ascending like everything else.
        #expect(ItemChange(changeType: .originalDelete, indexPaths: paths, animationOptions: 0).indexPaths == [
            ip(0, 0),
            ip(0, 2),
            ip(1, 0),
        ])
        #expect(ItemChange(changeType: .reload, indexPaths: paths, animationOptions: 0).indexPaths == [
            ip(0, 0),
            ip(0, 2),
            ip(1, 0),
        ])
        #expect(ItemChange(changeType: .insert, indexPaths: paths, animationOptions: 0, presorted: true)
            .indexPaths == paths)
    }

    // new: -[_ASHierarchyItemChange changeByFinalizingType] keeps order (presorted)
    @Test func itemChangeFinalizingTypeKeepsOrder() {
        let original = ItemChange(changeType: .originalDelete, indexPaths: [ip(0, 3), ip(0, 1)], animationOptions: 4)
        let final = original.finalizingType()
        #expect(final.changeType == .delete)
        #expect(final.indexPaths == original.indexPaths)
        #expect(final.animationOptions == 4)
        #expect(ItemChange(changeType: .originalInsert, indexPaths: [ip(0, 0)], animationOptions: 0).finalizingType()
            .changeType == .insert)
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: -[_ASHierarchyItemChange changeByFinalizingType] on an intermediary type fails validation
        @Test func itemChangeFinalizingReloadTraps() async {
            await #expect(processExitsWith: .failure) {
                _ = ItemChange(changeType: .reload, indexPaths: [ip(0, 0)], animationOptions: 0).finalizingType()
            }
        }
    #endif

    #if os(macOS) // exit tests are unavailable on iOS
        // new: -[_ASHierarchyItemChange initWithChangeType:…] asserts on no items
        @Test func itemChangeWithNoItemsTraps() async {
            await #expect(processExitsWith: .failure) {
                _ = ItemChange(changeType: .insert, indexPaths: [], animationOptions: 0)
            }
        }
    #endif

    // new: +[_ASHierarchyItemChange sectionToIndexSetMapFromChanges:] (example from its comment)
    @Test func sectionToIndexSetMap() {
        let changes = [
            ItemChange(changeType: .insert, indexPaths: [ip(0, 0), ip(0, 1)], animationOptions: 0),
            ItemChange(changeType: .insert, indexPaths: [ip(2, 5)], animationOptions: 0),
        ]
        #expect(ItemChange.sectionToIndexSetMap(from: changes) == [0: [0, 1], 2: [5]])
        #expect(ItemChange.sectionToIndexSetMap(from: []).isEmpty)
    }

    // new: +[_ASHierarchySectionChange allIndexesInSectionChanges:]
    @Test func allIndexesInSectionChanges() {
        let changes = [
            SectionChange(changeType: .delete, indexSet: [0, 4], animationOptions: 0),
            SectionChange(changeType: .delete, indexSet: [2, 4], animationOptions: 1),
        ]
        #expect(SectionChange.allIndexes(in: changes) == [0, 2, 4])
        #expect(SectionChange.allIndexes(in: []) == [])
    }

    // new: +[_ASHierarchySectionChange sortAndCoalesceSectionChanges:] groups descending runs for deletes
    @Test func sortAndCoalesceSectionDeletes() {
        var changes = [
            SectionChange(changeType: .delete, indexSet: [0, 1], animationOptions: 1),
            SectionChange(changeType: .delete, indexSet: [2], animationOptions: 2),
            SectionChange(changeType: .delete, indexSet: [3], animationOptions: 1),
        ]
        SectionChange.sortAndCoalesce(&changes)
        #expect(changes == [
            SectionChange(changeType: .delete, indexSet: [3], animationOptions: 1),
            SectionChange(changeType: .delete, indexSet: [2], animationOptions: 2),
            SectionChange(changeType: .delete, indexSet: [0, 1], animationOptions: 1),
        ])
    }

    // new: +[_ASHierarchySectionChange sortAndCoalesceSectionChanges:] groups ascending runs for inserts;
    // the last change's options win for a repeated index
    @Test func sortAndCoalesceSectionInserts() {
        var changes = [
            SectionChange(changeType: .insert, indexSet: [5], animationOptions: 2),
            SectionChange(changeType: .insert, indexSet: [0, 1], animationOptions: 1),
            SectionChange(changeType: .insert, indexSet: [1, 2], animationOptions: 1),
            SectionChange(changeType: .insert, indexSet: [3], animationOptions: 3),
            SectionChange(changeType: .insert, indexSet: [3], animationOptions: 1),
        ]
        SectionChange.sortAndCoalesce(&changes)
        #expect(changes == [
            SectionChange(changeType: .insert, indexSet: [0, 1, 2, 3], animationOptions: 1),
            SectionChange(changeType: .insert, indexSet: [5], animationOptions: 2),
        ])
        var empty: [SectionChange] = []
        SectionChange.sortAndCoalesce(&empty)
        #expect(empty.isEmpty)
    }

    // new: +[_ASHierarchyItemChange sortAndCoalesceItemChanges:ignoringChangesInSections:]
    @Test func sortAndCoalesceItemChanges() {
        var deletes = [
            ItemChange(changeType: .delete, indexPaths: [ip(0, 0), ip(2, 1)], animationOptions: 1),
            ItemChange(changeType: .delete, indexPaths: [ip(1, 4)], animationOptions: 1),
            ItemChange(changeType: .delete, indexPaths: [ip(0, 3)], animationOptions: 2),
        ]
        ItemChange.sortAndCoalesce(&deletes, ignoringChangesInSections: [1])
        #expect(deletes == [
            ItemChange(changeType: .delete, indexPaths: [ip(2, 1)], animationOptions: 1, presorted: true),
            ItemChange(changeType: .delete, indexPaths: [ip(0, 3)], animationOptions: 2, presorted: true),
            ItemChange(changeType: .delete, indexPaths: [ip(0, 0)], animationOptions: 1, presorted: true),
        ])

        var inserts = [
            ItemChange(changeType: .insert, indexPaths: [ip(1, 0)], animationOptions: 2),
            ItemChange(changeType: .insert, indexPaths: [ip(0, 1), ip(0, 0)], animationOptions: 1),
        ]
        ItemChange.sortAndCoalesce(&inserts, ignoringChangesInSections: [])
        #expect(inserts == [
            ItemChange(changeType: .insert, indexPaths: [ip(0, 0), ip(0, 1)], animationOptions: 1, presorted: true),
            ItemChange(changeType: .insert, indexPaths: [ip(1, 0)], animationOptions: 2, presorted: true),
        ])

        var allIgnored = [ItemChange(changeType: .insert, indexPaths: [ip(3, 0)], animationOptions: 0)]
        ItemChange.sortAndCoalesce(&allIgnored, ignoringChangesInSections: [3])
        #expect(allIgnored.isEmpty)
    }

    // MARK: State

    // new: -initWithOldData: / -isEmpty
    @Test func newChangeSetIsEmptyAndIncomplete() {
        let changeSet = HierarchyChangeSet(oldItemCounts: [1, 2])
        #expect(changeSet.isEmpty)
        #expect(!changeSet.isCompleted)
        #expect(!changeSet.includesReloadData)
        #expect(changeSet.oldItemCounts == [1, 2])
        #expect(changeSet.countForAsyncLayout == 0)
    }

    // new: -isEmpty is false once any change is submitted
    @Test func anyChangeMakesItNonEmpty() {
        let builds: [(inout HierarchyChangeSet) -> Void] = [
            { $0.reloadData() },
            { $0.insertSections([0]) },
            { $0.deleteSections([0]) },
            { $0.reloadSections([0]) },
            { $0.insertItems(at: [ip(0, 0)]) },
            { $0.deleteItems(at: [ip(0, 0)]) },
            { $0.reloadItems(at: [ip(0, 0)]) },
            { $0.moveSection(0, toSection: 1) },
            { $0.moveItem(at: ip(0, 0), to: ip(0, 1)) },
        ]
        for build in builds {
            var changeSet = HierarchyChangeSet(oldItemCounts: [2, 2])
            build(&changeSet)
            #expect(!changeSet.isEmpty)
        }
    }

    // new: empty submissions are ignored (ASCollectionView/ASTableView filtered them before calling the change set)
    @Test func emptySubmissionsAreIgnored() throws {
        var changeSet = HierarchyChangeSet(oldItemCounts: [2])
        changeSet.insertSections([])
        changeSet.deleteSections([])
        changeSet.reloadSections([])
        changeSet.insertItems(at: [])
        changeSet.deleteItems(at: [])
        changeSet.reloadItems(at: [])
        #expect(changeSet.isEmpty)
        try changeSet.markCompleted(newItemCounts: [2])
        #expect(changeSet.sectionChanges(ofType: .originalInsert).isEmpty)
        #expect(changeSet.itemChanges(ofType: .originalDelete).isEmpty)
    }

    // new: -markCompletedWithNewItemCounts: freezes the change set
    @Test func markCompletedRecordsNewCounts() throws {
        let changeSet = try completed(old: [1], new: [1]) { _ in }
        #expect(changeSet.isCompleted)
        #expect(changeSet.newItemCounts == [1])
        #expect(changeSet.deletedSections.isEmpty)
        #expect(changeSet.insertedSections.isEmpty)
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: -_ensureNotCompleted — modifying a completed change set
        @Test func modifyingCompletedChangeSetTraps() async {
            await #expect(processExitsWith: .failure) {
                var changeSet = HierarchyChangeSet(oldItemCounts: [1])
                try? changeSet.markCompleted(newItemCounts: [1])
                changeSet.deleteItems(at: [ip(0, 0)])
            }
        }
    #endif

    #if os(macOS) // exit tests are unavailable on iOS
        // new: -markCompletedWithNewItemCounts: — completing twice
        @Test func completingTwiceTraps() async {
            await #expect(processExitsWith: .failure) {
                var changeSet = HierarchyChangeSet(oldItemCounts: [1])
                try? changeSet.markCompleted(newItemCounts: [1])
                try? changeSet.markCompleted(newItemCounts: [1])
            }
        }
    #endif

    #if os(macOS) // exit tests are unavailable on iOS
        // new: -_ensureCompleted — querying an incomplete change set
        @Test func queryingIncompleteChangeSetTraps() async {
            await #expect(processExitsWith: .failure) {
                let changeSet = HierarchyChangeSet(oldItemCounts: [1])
                _ = changeSet.sectionChanges(ofType: .insert)
            }
            await #expect(processExitsWith: .failure) {
                let changeSet = HierarchyChangeSet(oldItemCounts: [1])
                _ = changeSet.newIndexPath(forOldIndexPath: ip(0, 0))
            }
        }
    #endif

    // MARK: reloadData

    // new: -reloadData; -_validateUpdate skips validation and -_sortAndCoalesceChangeArrays does nothing
    @Test func reloadDataIgnoresOtherChangesAndValidation() throws {
        let changeSet = try completed(old: [3, 3], new: [1]) {
            $0.reloadData()
            $0.deleteSections([7]) // Would be invalid without the reload.
        }
        #expect(changeSet.includesReloadData)
        #expect(!changeSet.isEmpty)
        #expect(changeSet.sectionChanges(ofType: .delete).isEmpty)
        #expect(changeSet.itemChanges(ofType: .insert).isEmpty)
        #expect(changeSet.deletedSections.isEmpty)
        #expect(changeSet.insertedSections.isEmpty)
    }

    // new: -itemMappingInSection: / -reverseItemMappingInSection: return the empty map after reloadData
    @Test func reloadDataHasEmptyMappings() throws {
        let changeSet = try completed(old: [3, 3], new: [3, 3]) { $0.reloadData() }
        #expect(changeSet.itemMapping(inSection: 0)[0] == nil)
        #expect(changeSet.reverseItemMapping(inSection: 1)[2] == nil)
        #expect(changeSet.sectionMapping[0] == nil)
        #expect(changeSet.newIndexPath(forOldIndexPath: ip(0, 0)) == nil)
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: -reloadData asserts when called twice
        @Test func reloadDataTwiceTraps() async {
            await #expect(processExitsWith: .failure) {
                var changeSet = HierarchyChangeSet(oldItemCounts: [1])
                changeSet.reloadData()
                changeSet.reloadData()
            }
        }
    #endif

    // MARK: Completion handlers

    // new: -addCompletionHandler: chains handlers in order; -executeCompletionHandlerWithFinished: runs them once
    @Test func completionHandlersRunInOrderOnce() throws {
        let recorder = CompletionRecorder()
        var changeSet = HierarchyChangeSet(oldItemCounts: [1])
        changeSet.addCompletionHandler(recorder.handler("outer"))
        changeSet.addCompletionHandler(nil)
        changeSet.addCompletionHandler(recorder.handler("inner"))
        changeSet.addCompletionHandler(recorder.handler("innermost"))
        try changeSet.markCompleted(newItemCounts: [1])
        #expect(recorder.recorded.isEmpty)

        changeSet.executeCompletionHandler(finished: true)
        #expect(recorder.recorded == ["outer:true", "inner:true", "innermost:true"])

        // Discarded after the first run.
        changeSet.executeCompletionHandler(finished: false)
        #expect(recorder.recorded == ["outer:true", "inner:true", "innermost:true"])
    }

    // new: -executeCompletionHandlerWithFinished: passes `finished` through; no handler is fine
    @Test func completionHandlerReceivesFinishedFlag() throws {
        let recorder = CompletionRecorder()
        var changeSet = HierarchyChangeSet(oldItemCounts: [])
        changeSet.executeCompletionHandler(finished: true) // nothing to run
        changeSet.addCompletionHandler(recorder.handler("a"))
        try changeSet.markCompleted(newItemCounts: [])
        changeSet.executeCompletionHandler(finished: false)
        #expect(recorder.recorded == ["a:false"])
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: a nested update's handler can only join before the change set completes (-addCompletionHandler: → -_ensureNotCompleted)
        @Test func addingCompletionHandlerAfterCompletionTraps() async {
            await #expect(processExitsWith: .failure) {
                var changeSet = HierarchyChangeSet(oldItemCounts: [1])
                try? changeSet.markCompleted(newItemCounts: [1])
                changeSet.addCompletionHandler { _ in }
            }
        }
    #endif

    // MARK: Validation (-_validateUpdate)

    // new: -_validateUpdate "Invalid number of sections"
    @Test func invalidNumberOfSections() {
        let error = validationError(old: [1, 1], new: [1, 1]) { $0.insertSections([0]) }
        #expect(error == .invalidNumberOfSections(newCount: 2, oldCount: 2, inserted: 1, deleted: 0))
        #expect(error?
            .description ==
            "Invalid number of sections. The number of sections after the update (2) must be equal to the number of sections before the update (2) plus or minus the number of sections inserted or deleted (1 inserted, 0 deleted)")
    }

    // new: -_validateUpdate "Attempt to delete section … but there are only … sections before the update."
    @Test func deleteSectionOutOfBounds() {
        let error = validationError(old: [1, 1], new: [1]) { $0.deleteSections([2]) }
        #expect(error == .deleteSectionOutOfBounds(section: 2, oldSectionCount: 2))
        #expect(error?.description == "Attempt to delete section 2 but there are only 2 sections before the update.")
    }

    // new: -_validateUpdate, delete check when there were no sections before the update
    @Test func deleteSectionWhenThereWereNoSections() {
        let error = validationError(old: [], new: []) {
            $0.insertSections([0])
            $0.deleteSections([0])
        }
        #expect(error == .deleteSectionOutOfBounds(section: 0, oldSectionCount: 0))
    }

    // new: -_validateUpdate "Attempt to delete item … from section …, but there are only … sections before the update."
    @Test func deleteItemFromInvalidSection() {
        let error = validationError(old: [2], new: [2]) { $0.deleteItems(at: [ip(1, 0)]) }
        #expect(error == .deleteItemFromInvalidSection(item: 0, section: 1, oldSectionCount: 1))
        #expect(error?
            .description == "Attempt to delete item 0 from section 1, but there are only 1 sections before the update.")
    }

    // new: -_validateUpdate "Attempt to delete item … from section …, which only contains … items before the update."
    @Test func deleteItemOutOfBounds() {
        let error = validationError(old: [2], new: [1]) { $0.deleteItems(at: [ip(0, 5)]) }
        #expect(error == .deleteItemOutOfBounds(item: 5, section: 0, oldItemCount: 2))
        #expect(error?
            .description == "Attempt to delete item 5 from section 0, which only contains 2 items before the update.")
    }

    // new: -_validateUpdate "Attempt to insert item … into section …, but there are only … sections after the update."
    @Test func insertItemIntoInvalidSection() {
        let error = validationError(old: [2], new: [2]) { $0.insertItems(at: [ip(3, 0)]) }
        #expect(error == .insertItemIntoInvalidSection(item: 0, section: 3, newSectionCount: 1))
        #expect(error?
            .description == "Attempt to insert item 0 into section 3, but there are only 1 sections after the update.")
    }

    // new: -_validateUpdate "Attempt to insert item … into section …, which only contains … items after the update."
    @Test func insertItemOutOfBounds() {
        let error = validationError(old: [2], new: [3]) { $0.insertItems(at: [ip(0, 4)]) }
        #expect(error == .insertItemOutOfBounds(item: 4, section: 0, newItemCount: 3))
        #expect(error?
            .description == "Attempt to insert item 4 into section 0, which only contains 3 items after the update.")
    }

    // new: -_validateUpdate "Attempt to insert section … but there are only … sections after the update."
    @Test func insertSectionOutOfBounds() {
        let error = validationError(old: [1], new: [1, 0]) { $0.insertSections([5]) }
        #expect(error == .insertSectionOutOfBounds(section: 5, newSectionCount: 2))
        #expect(error?.description == "Attempt to insert section 5 but there are only 2 sections after the update.")
    }

    // new: -_validateUpdate "Attempt to delete and reload the same item at index path …"
    @Test func deleteAndReloadSameItem() {
        let error = validationError(old: [3], new: [2]) {
            $0.deleteItems(at: [ip(0, 1)])
            $0.reloadItems(at: [ip(0, 1)])
        }
        #expect(error == .deleteAndReloadSameItem(ip(0, 1)))
        #expect(error?.description.hasPrefix("Attempt to delete and reload the same item at index path") == true)
    }

    // new: -_validateUpdate "Invalid number of items in section …"
    @Test func invalidNumberOfItems() {
        let error = validationError(old: [3], new: [3]) { $0.insertItems(at: [ip(0, 0)]) }
        #expect(error == .invalidNumberOfItems(section: 0, newCount: 3, oldCount: 3, inserted: 1, deleted: 0))
        #expect(error?
            .description ==
            "Invalid number of items in section 0. The number of items after the update (3) must be equal to the number of items before the update (3) plus or minus the number of items inserted or deleted (1 inserted, 0 deleted).")
    }

    // new: -_validateUpdate checks item counts against the *new* section of a moved section
    @Test func itemCountCheckedInMappedSection() {
        // Old section 1 becomes new section 0 and gains an item there.
        #expect(validationError(old: [2, 3], new: [4]) {
            $0.deleteSections([0])
            $0.insertItems(at: [ip(0, 0)])
        } == nil)
        #expect(validationError(old: [2, 3], new: [3]) {
            $0.deleteSections([0])
            $0.insertItems(at: [ip(0, 0)])
        } == .invalidNumberOfItems(section: 1, newCount: 3, oldCount: 3, inserted: 1, deleted: 0))
    }

    // new: -_sortAndCoalesceChangeArrays asserts "Request to reload and delete same section" (an error here)
    @Test func reloadAndDeleteSameSection() {
        let error = validationError(old: [1, 1], new: [1]) {
            $0.deleteSections([0])
            $0.reloadSections([0])
        }
        #expect(error == .reloadAndDeleteSameSection(0))
    }

    // new: reloaded sections may change their item count; -_validateUpdate skips them
    @Test func reloadedSectionMayChangeItemCount() {
        #expect(validationError(old: [2, 2], new: [9, 2]) { $0.reloadSections([0]) } == nil)
    }

    // new: the first failing check wins (section count is checked before anything else)
    @Test func firstValidationFailureWins() {
        let error = validationError(old: [2], new: [2, 2]) {
            $0.deleteItems(at: [ip(0, 9)])
        }
        #expect(error == .invalidNumberOfSections(newCount: 2, oldCount: 1, inserted: 0, deleted: 0))
    }

    // new: a change set that failed validation is still completed and can be queried
    @Test func failedChangeSetIsStillCompleted() {
        var changeSet = HierarchyChangeSet(oldItemCounts: [3])
        changeSet.insertItems(at: [ip(0, 0)])
        #expect(throws: HierarchyChangeSetError.self) {
            try changeSet.markCompleted(newItemCounts: [3])
        }
        #expect(changeSet.isCompleted)
        #expect(changeSet.itemChanges(ofType: .insert) == [ItemChange(
            changeType: .insert,
            indexPaths: [ip(0, 0)],
            animationOptions: 0
        )])
    }

    // MARK: Sorted and coalesced changes

    // new: -_sortAndCoalesceChangeArrays — section deletes sorted descending and coalesced
    @Test func sectionDeletesAreSortedAndCoalesced() throws {
        let changeSet = try completed(old: [1, 1, 1, 1, 1], new: [1]) {
            $0.deleteSections([0, 1], animationOptions: 1)
            $0.deleteSections([2], animationOptions: 2)
            $0.deleteSections([3], animationOptions: 1)
        }
        #expect(changeSet.sectionChanges(ofType: .delete) == [
            SectionChange(changeType: .delete, indexSet: [3], animationOptions: 1),
            SectionChange(changeType: .delete, indexSet: [2], animationOptions: 2),
            SectionChange(changeType: .delete, indexSet: [0, 1], animationOptions: 1),
        ])
        #expect(changeSet.deletedSections == [0, 1, 2, 3])
        // Originals are kept as submitted.
        #expect(changeSet.sectionChanges(ofType: .originalDelete) == [
            SectionChange(changeType: .originalDelete, indexSet: [0, 1], animationOptions: 1),
            SectionChange(changeType: .originalDelete, indexSet: [2], animationOptions: 2),
            SectionChange(changeType: .originalDelete, indexSet: [3], animationOptions: 1),
        ])
    }

    // new: -_sortAndCoalesceChangeArrays — section inserts sorted ascending and coalesced
    @Test func sectionInsertsAreSortedAndCoalesced() throws {
        let changeSet = try completed(old: [1, 1], new: [0, 0, 1, 0, 1]) {
            $0.insertSections([3], animationOptions: 2)
            $0.insertSections([0, 1], animationOptions: 1)
        }
        #expect(changeSet.sectionChanges(ofType: .insert) == [
            SectionChange(changeType: .insert, indexSet: [0, 1], animationOptions: 1),
            SectionChange(changeType: .insert, indexSet: [3], animationOptions: 2),
        ])
        #expect(changeSet.insertedSections == [0, 1, 3])
        #expect(changeSet.sectionChanges(ofType: .originalInsert).count == 2)
    }

    // new: +sortAndCoalesceSectionChanges: — the last submitted options win for a repeated section
    @Test func repeatedSectionUsesLastAnimationOptions() throws {
        let changeSet = try completed(old: [1, 1, 1], new: [1, 1]) {
            $0.deleteSections([1], animationOptions: 1)
            $0.deleteSections([1], animationOptions: 2)
        }
        #expect(changeSet.sectionChanges(ofType: .delete) == [SectionChange(
            changeType: .delete,
            indexSet: [1],
            animationOptions: 2
        )])
        #expect(changeSet.deletedSections == [1])
    }

    // new: -_sortAndCoalesceChangeArrays — item deletes sorted descending across sections
    @Test func itemDeletesAreSortedDescending() throws {
        let changeSet = try completed(old: [3, 3], new: [1, 2]) {
            $0.deleteItems(at: [ip(0, 0), ip(0, 2)], animationOptions: 1)
            $0.deleteItems(at: [ip(1, 1)], animationOptions: 1)
        }
        #expect(changeSet.itemChanges(ofType: .delete) == [
            ItemChange(
                changeType: .delete,
                indexPaths: [ip(1, 1), ip(0, 2), ip(0, 0)],
                animationOptions: 1,
                presorted: true
            ),
        ])
        #expect(changeSet.itemChanges(ofType: .originalDelete) == [
            ItemChange(changeType: .originalDelete, indexPaths: [ip(0, 0), ip(0, 2)], animationOptions: 1),
            ItemChange(changeType: .originalDelete, indexPaths: [ip(1, 1)], animationOptions: 1),
        ])
    }

    // new: -_sortAndCoalesceChangeArrays — item inserts sorted ascending and grouped by options
    @Test func itemInsertsAreSortedAscending() throws {
        let changeSet = try completed(old: [1, 1], new: [3, 2]) {
            $0.insertItems(at: [ip(1, 0)], animationOptions: 2)
            $0.insertItems(at: [ip(0, 1), ip(0, 0)], animationOptions: 1)
        }
        #expect(changeSet.itemChanges(ofType: .insert) == [
            ItemChange(changeType: .insert, indexPaths: [ip(0, 0), ip(0, 1)], animationOptions: 1, presorted: true),
            ItemChange(changeType: .insert, indexPaths: [ip(1, 0)], animationOptions: 2, presorted: true),
        ])
        #expect(changeSet.itemChanges(ofType: .originalInsert) == [
            ItemChange(changeType: .originalInsert, indexPaths: [ip(1, 0)], animationOptions: 2),
            ItemChange(changeType: .originalInsert, indexPaths: [ip(0, 0), ip(0, 1)], animationOptions: 1),
        ])
    }

    // new: "Ignore item deletes in reloaded/deleted sections."
    @Test func itemDeletesInDeletedSectionsAreDropped() throws {
        let changeSet = try completed(old: [2, 2], new: [1]) {
            $0.deleteSections([0])
            $0.deleteItems(at: [ip(0, 1), ip(1, 0)])
        }
        #expect(changeSet.itemChanges(ofType: .delete) == [ItemChange(
            changeType: .delete,
            indexPaths: [ip(1, 0)],
            animationOptions: 0
        )])
        #expect(changeSet.itemChanges(ofType: .originalDelete) == [ItemChange(
            changeType: .originalDelete,
            indexPaths: [ip(0, 1), ip(1, 0)],
            animationOptions: 0
        )])
    }

    // new: "Ignore item inserts in reloaded(new)/inserted sections."
    @Test func itemInsertsInInsertedSectionsAreDropped() throws {
        let changeSet = try completed(old: [1], new: [1, 2]) {
            $0.insertSections([0])
            $0.insertItems(at: [ip(0, 0), ip(1, 1)])
        }
        #expect(changeSet.itemChanges(ofType: .insert) == [ItemChange(
            changeType: .insert,
            indexPaths: [ip(1, 1)],
            animationOptions: 0
        )])
    }

    // new: -indexesForItemChangesOfType:inSection:
    @Test func indexesForItemChangesInSection() throws {
        let changeSet = try completed(old: [4, 2], new: [5, 1]) {
            $0.insertItems(at: [ip(0, 0), ip(0, 4)])
            $0.deleteItems(at: [ip(0, 1), ip(1, 0)])
        }
        #expect(changeSet.indexesForItemChanges(ofType: .originalInsert, inSection: 0) == [0, 4])
        #expect(changeSet.indexesForItemChanges(ofType: .insert, inSection: 0) == [0, 4])
        #expect(changeSet.indexesForItemChanges(ofType: .delete, inSection: 0) == [1])
        #expect(changeSet.indexesForItemChanges(ofType: .originalDelete, inSection: 1) == [0])
        #expect(changeSet.indexesForItemChanges(ofType: .insert, inSection: 1) == [])
        #expect(changeSet.indexesForItemChanges(ofType: .reload, inSection: 0) == [])
    }

    // MARK: Moves

    // new: -moveItemAtIndexPath:toIndexPath:animationOptions: is a delete plus an insert
    @Test func moveItemIsDeleteAndInsert() throws {
        let changeSet = try completed(old: [3], new: [3]) {
            $0.moveItem(at: ip(0, 0), to: ip(0, 2), animationOptions: 5)
        }
        #expect(changeSet.itemChanges(ofType: .delete) == [ItemChange(
            changeType: .delete,
            indexPaths: [ip(0, 0)],
            animationOptions: 5
        )])
        #expect(changeSet.itemChanges(ofType: .insert) == [ItemChange(
            changeType: .insert,
            indexPaths: [ip(0, 2)],
            animationOptions: 5
        )])
        // ASIntegerMap mapForUpdateWithOldCount:3 deleted:{0} inserted:{2} → 1→0, 2→1.
        #expect(changeSet.newIndexPath(forOldIndexPath: ip(0, 0)) == nil)
        #expect(changeSet.newIndexPath(forOldIndexPath: ip(0, 1)) == ip(0, 0))
        #expect(changeSet.newIndexPath(forOldIndexPath: ip(0, 2)) == ip(0, 1))
        #expect(changeSet.oldIndexPath(forNewIndexPath: ip(0, 2)) == nil)
        #expect(changeSet.oldIndexPath(forNewIndexPath: ip(0, 0)) == ip(0, 1))
    }

    // new: -moveSection:section:animationOptions: is a delete plus an insert
    @Test func moveSectionIsDeleteAndInsert() throws {
        let changeSet = try completed(old: [1, 2, 3], new: [2, 3, 1]) { $0.moveSection(0, toSection: 2) }
        #expect(changeSet.deletedSections == [0])
        #expect(changeSet.insertedSections == [2])
        #expect(changeSet.newSection(forOldSection: 0) == nil)
        #expect(changeSet.newSection(forOldSection: 1) == 0)
        #expect(changeSet.newSection(forOldSection: 2) == 1)
        #expect(changeSet.oldSection(forNewSection: 2) == nil)
    }

    // MARK: Reloads

    // new: -_sortAndCoalesceChangeArrays splits reloaded sections into delete(old) + insert(new)
    @Test func reloadSectionsDecompose() throws {
        let changeSet = try completed(old: [1, 2, 3], new: [2, 4]) {
            $0.deleteSections([0], animationOptions: 1)
            $0.reloadSections([2], animationOptions: 1)
        }
        #expect(changeSet.sectionChanges(ofType: .reload) == [SectionChange(
            changeType: .reload,
            indexSet: [2],
            animationOptions: 1
        )])
        #expect(changeSet.sectionChanges(ofType: .delete) == [SectionChange(
            changeType: .delete,
            indexSet: [0, 2],
            animationOptions: 1
        )])
        #expect(changeSet.sectionChanges(ofType: .insert) == [SectionChange(
            changeType: .insert,
            indexSet: [1],
            animationOptions: 1
        )])
        #expect(changeSet.deletedSections == [0, 2])
        #expect(changeSet.insertedSections == [1])
    }

    // new: -sectionMapping is built from the original deletes/inserts (computed and cached inside
    // -_sortAndCoalesceChangeArrays before reloads join the deleted/inserted sets), so a reloaded
    // section still maps to its new index
    @Test func reloadedSectionStillMaps() throws {
        let changeSet = try completed(old: [1, 2, 3], new: [2, 4]) {
            $0.deleteSections([0])
            $0.reloadSections([2])
        }
        #expect(changeSet.newSection(forOldSection: 0) == nil)
        #expect(changeSet.newSection(forOldSection: 1) == 0)
        #expect(changeSet.newSection(forOldSection: 2) == 1)
        #expect(changeSet.oldSection(forNewSection: 1) == 2)
        #expect(changeSet.newIndexPath(forOldIndexPath: ip(2, 0)) == ip(1, 0))
    }

    // new: -_sortAndCoalesceChangeArrays splits reloaded items into delete(old path) + insert(new path)
    @Test func reloadItemsDecompose() throws {
        let changeSet = try completed(old: [3], new: [2]) {
            $0.deleteItems(at: [ip(0, 0)])
            $0.reloadItems(at: [ip(0, 2)])
        }
        #expect(changeSet.itemChanges(ofType: .reload) == [ItemChange(
            changeType: .reload,
            indexPaths: [ip(0, 2)],
            animationOptions: 0
        )])
        #expect(changeSet.itemChanges(ofType: .delete) == [ItemChange(
            changeType: .delete,
            indexPaths: [ip(0, 2), ip(0, 0)],
            animationOptions: 0,
            presorted: true
        )])
        #expect(changeSet.itemChanges(ofType: .insert) == [ItemChange(
            changeType: .insert,
            indexPaths: [ip(0, 1)],
            animationOptions: 0
        )])
        // The reloaded item keeps a mapping (item mappings use the original changes only).
        #expect(changeSet.newIndexPath(forOldIndexPath: ip(0, 2)) == ip(0, 1))
    }

    // new: reloaded items in reloaded sections are dropped from both halves
    @Test func reloadedItemsInReloadedSectionsAreDropped() throws {
        let changeSet = try completed(old: [2, 2], new: [5, 2]) {
            $0.reloadSections([0])
            $0.reloadItems(at: [ip(0, 1), ip(1, 0)])
        }
        #expect(changeSet.itemChanges(ofType: .delete) == [ItemChange(
            changeType: .delete,
            indexPaths: [ip(1, 0)],
            animationOptions: 0
        )])
        #expect(changeSet.itemChanges(ofType: .insert) == [ItemChange(
            changeType: .insert,
            indexPaths: [ip(1, 0)],
            animationOptions: 0
        )])
    }

    // new: a reloaded item in a deleted section has no new index path, so no insert (ASArrayByFlatMapping drops nil)
    @Test func reloadedItemInDeletedSectionIsDropped() throws {
        let changeSet = try completed(old: [2, 2], new: [2]) {
            $0.deleteSections([0])
            $0.reloadItems(at: [ip(0, 0)])
        }
        #expect(changeSet.itemChanges(ofType: .delete).isEmpty)
        #expect(changeSet.itemChanges(ofType: .insert).isEmpty)
    }

    // new: reload halves coalesce with other changes by animation options
    @Test func reloadHalvesCoalesceByAnimationOptions() throws {
        let changeSet = try completed(old: [3], new: [2]) {
            $0.deleteItems(at: [ip(0, 0)], animationOptions: 1)
            $0.reloadItems(at: [ip(0, 1)], animationOptions: 2)
        }
        #expect(changeSet.itemChanges(ofType: .delete) == [
            ItemChange(changeType: .delete, indexPaths: [ip(0, 1)], animationOptions: 2),
            ItemChange(changeType: .delete, indexPaths: [ip(0, 0)], animationOptions: 1),
        ])
        #expect(changeSet.itemChanges(ofType: .insert) == [ItemChange(
            changeType: .insert,
            indexPaths: [ip(0, 0)],
            animationOptions: 2
        )])
    }

    // MARK: Mappings

    // new: -sectionMapping / -itemMappingInSection: with no changes are identity maps (ASIntegerMap.identityMap)
    @Test func noChangesGiveIdentityMappings() throws {
        let changeSet = try completed(old: [2, 3], new: [2, 3]) { _ in }
        #expect(changeSet.sectionMapping.isIdentity)
        #expect(changeSet.reverseSectionMapping.isIdentity)
        #expect(changeSet.itemMapping(inSection: 1).isIdentity)
        #expect(changeSet.newSection(forOldSection: 1) == 1)
        #expect(changeSet.newIndexPath(forOldIndexPath: ip(1, 2)) == ip(1, 2))
        #expect(changeSet.oldIndexPath(forNewIndexPath: ip(0, 1)) == ip(0, 1))
    }

    // new: -itemMappingInSection: / -reverseItemMappingInSection: are empty out of bounds
    @Test func outOfBoundsItemMappingsAreEmpty() throws {
        let changeSet = try completed(old: [2], new: [2]) { _ in }
        #expect(changeSet.itemMapping(inSection: 5)[0] == nil)
        #expect(changeSet.reverseItemMapping(inSection: 5)[0] == nil)
    }

    // new: -itemMappings — a section with no items before the update has the empty map
    @Test func emptyOldSectionHasEmptyItemMapping() throws {
        let changeSet = try completed(old: [0, 1], new: [2, 1]) { $0.insertItems(at: [ip(0, 0), ip(0, 1)]) }
        #expect(changeSet.itemMapping(inSection: 0)[0] == nil)
        #expect(changeSet.oldIndexPath(forNewIndexPath: ip(0, 0)) == nil)
        #expect(changeSet.newIndexPath(forOldIndexPath: ip(1, 0)) == ip(1, 0))
    }

    // new: every mapping query on a mixed update; expected maps from +[ASIntegerMap mapForUpdateWithOldCount:deleted:inserted:]
    @Test func mixedUpdateMappings() throws {
        // Old sections [a(4), b(3), c(2)]; b deleted, a new section inserted in front;
        // in a, item 1 deleted and items inserted at new positions 0 and 4.
        let changeSet = try completed(old: [4, 3, 2], new: [1, 5, 2]) {
            $0.deleteSections([1])
            $0.insertSections([0])
            $0.deleteItems(at: [ip(0, 1)])
            $0.insertItems(at: [ip(1, 0), ip(1, 4)])
        }
        #expect(changeSet.deletedSections == [1])
        #expect(changeSet.insertedSections == [0])

        #expect(changeSet.sectionMapping[0] == 1)
        #expect(changeSet.sectionMapping[1] == nil)
        #expect(changeSet.sectionMapping[2] == 2)
        #expect(changeSet.reverseSectionMapping[0] == nil)
        #expect(changeSet.reverseSectionMapping[1] == 0)
        #expect(changeSet.reverseSectionMapping[2] == 2)
        #expect(changeSet.newSection(forOldSection: 1) == nil)
        #expect(changeSet.oldSection(forNewSection: 0) == nil)
        #expect(changeSet.oldSection(forNewSection: 1) == 0)

        let itemsOfA = changeSet.itemMapping(inSection: 0)
        #expect(itemsOfA[0] == 1)
        #expect(itemsOfA[1] == nil)
        #expect(itemsOfA[2] == 2)
        #expect(itemsOfA[3] == 3)
        let reverseItemsOfA = changeSet.reverseItemMapping(inSection: 1)
        #expect(reverseItemsOfA[0] == nil)
        #expect(reverseItemsOfA[1] == 0)
        #expect(reverseItemsOfA[2] == 2)
        #expect(reverseItemsOfA[3] == 3)
        #expect(reverseItemsOfA[4] == nil)
        #expect(changeSet.itemMapping(inSection: 1)[0] == nil) // deleted section
        #expect(changeSet.reverseItemMapping(inSection: 0)[0] == nil) // inserted section

        #expect(changeSet.newIndexPath(forOldIndexPath: ip(0, 0)) == ip(1, 1))
        #expect(changeSet.newIndexPath(forOldIndexPath: ip(0, 1)) == nil)
        #expect(changeSet.newIndexPath(forOldIndexPath: ip(0, 3)) == ip(1, 3))
        #expect(changeSet.newIndexPath(forOldIndexPath: ip(1, 0)) == nil)
        #expect(changeSet.newIndexPath(forOldIndexPath: ip(2, 1)) == ip(2, 1))

        #expect(changeSet.oldIndexPath(forNewIndexPath: ip(1, 0)) == nil)
        #expect(changeSet.oldIndexPath(forNewIndexPath: ip(1, 1)) == ip(0, 0))
        #expect(changeSet.oldIndexPath(forNewIndexPath: ip(1, 4)) == nil)
        #expect(changeSet.oldIndexPath(forNewIndexPath: ip(0, 0)) == nil)
        #expect(changeSet.oldIndexPath(forNewIndexPath: ip(2, 0)) == ip(2, 0))
    }

    // new: animated and countForAsyncLayout are plain settable properties
    @Test func settableProperties() {
        var changeSet = HierarchyChangeSet(oldItemCounts: [])
        #expect(changeSet.animated)
        changeSet.animated = false
        changeSet.countForAsyncLayout = 4
        #expect(!changeSet.animated)
        #expect(changeSet.countForAsyncLayout == 4)
    }
}
