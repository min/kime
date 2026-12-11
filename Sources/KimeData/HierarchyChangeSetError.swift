import Foundation

/// A batch update that does not match the old and new item counts.
///
/// Upstream raised `ASCollectionInvalidUpdateException` (or only logged, when
/// `ASDisplayNode.suppressesInvalidCollectionUpdateExceptions` was set). Kime returns the problem to
/// the caller, which decides whether to trap, log or fall back to a reload. `description` keeps
/// upstream's message text.
package enum HierarchyChangeSetError: Error, Sendable, Hashable, CustomStringConvertible {
    /// "Invalid number of sections. The number of sections after the update (…) must be equal to …"
    case invalidNumberOfSections(newCount: Int, oldCount: Int, inserted: Int, deleted: Int)
    /// "Attempt to delete section … but there are only … sections before the update."
    case deleteSectionOutOfBounds(section: Int, oldSectionCount: Int)
    /// "Attempt to delete item … from section …, but there are only … sections before the update."
    case deleteItemFromInvalidSection(item: Int, section: Int, oldSectionCount: Int)
    /// "Attempt to delete item … from section …, which only contains … items before the update."
    case deleteItemOutOfBounds(item: Int, section: Int, oldItemCount: Int)
    /// "Attempt to insert item … into section …, but there are only … sections after the update."
    case insertItemIntoInvalidSection(item: Int, section: Int, newSectionCount: Int)
    /// "Attempt to insert item … into section …, which only contains … items after the update."
    case insertItemOutOfBounds(item: Int, section: Int, newItemCount: Int)
    /// "Attempt to insert section … but there are only … sections after the update."
    case insertSectionOutOfBounds(section: Int, newSectionCount: Int)
    /// "Attempt to delete and reload the same item at index path …"
    case deleteAndReloadSameItem(IndexPath)
    /// "Invalid number of items in section …. The number of items after the update (…) must be equal to …"
    case invalidNumberOfItems(section: Int, newCount: Int, oldCount: Int, inserted: Int, deleted: Int)
    /// "Request to reload and delete same section …" (an assertion upstream; an error here).
    case reloadAndDeleteSameSection(Int)

    package var description: String {
        switch self {
        case .invalidNumberOfSections(let newCount, let oldCount, let inserted, let deleted):
            "Invalid number of sections. The number of sections after the update (\(newCount)) must be equal to the number of sections before the update (\(oldCount)) plus or minus the number of sections inserted or deleted (\(inserted) inserted, \(deleted) deleted)"
        case .deleteSectionOutOfBounds(let section, let oldSectionCount):
            "Attempt to delete section \(section) but there are only \(oldSectionCount) sections before the update."
        case .deleteItemFromInvalidSection(let item, let section, let oldSectionCount):
            "Attempt to delete item \(item) from section \(section), but there are only \(oldSectionCount) sections before the update."
        case .deleteItemOutOfBounds(let item, let section, let oldItemCount):
            "Attempt to delete item \(item) from section \(section), which only contains \(oldItemCount) items before the update."
        case .insertItemIntoInvalidSection(let item, let section, let newSectionCount):
            "Attempt to insert item \(item) into section \(section), but there are only \(newSectionCount) sections after the update."
        case .insertItemOutOfBounds(let item, let section, let newItemCount):
            "Attempt to insert item \(item) into section \(section), which only contains \(newItemCount) items after the update."
        case .insertSectionOutOfBounds(let section, let newSectionCount):
            "Attempt to insert section \(section) but there are only \(newSectionCount) sections after the update."
        case .deleteAndReloadSameItem(let indexPath):
            "Attempt to delete and reload the same item at index path \(indexPath)"
        case .invalidNumberOfItems(let section, let newCount, let oldCount, let inserted, let deleted):
            "Invalid number of items in section \(section). The number of items after the update (\(newCount)) must be equal to the number of items before the update (\(oldCount)) plus or minus the number of items inserted or deleted (\(inserted) inserted, \(deleted) deleted)."
        case .reloadAndDeleteSameSection(let section):
            "Request to reload and delete same section \(section)"
        }
    }
}
