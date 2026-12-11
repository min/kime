import Foundation
import KimeData
import KimeDisplay
import KimeLayout
import UIKit

/// A node that manages the interface state of the cell nodes it displays: `CollectionNode` and `TableNode`.
public protocol RangeManagingNode: AnyObject, Sendable {
    /// The index path of `node` in data-source coordinates, or `nil` if it is not displayed by this
    /// node. Callable from any thread.
    nonisolated func indexPath(node: CellNode) -> IndexPath?

    /// The traits elements are created with.
    nonisolated var traitCollection: TraitCollection { get }
}

/// Lets a parent (a view controller or navigation controller in KimeControllers) force the range mode of a
/// list, for example `.minimum` while it is off screen. The forced mode lasts until the next range update
/// caused by scrolling or visibility.
@MainActor public protocol RangeModeUpdating: AnyObject {
    /// Updates the current range mode and schedules a range update if it changed.
    func update(rangeMode: LayoutRangeMode)
}

/// A section context that wants to know the collection view showing its section. The data controller sets it
/// on main when the section is inserted.
public protocol CollectionSectionContext: SectionContext {
    /// The collection view that displays the section. Main actor.
    @MainActor var collectionView: CollectionNodeView? { get set }
}
