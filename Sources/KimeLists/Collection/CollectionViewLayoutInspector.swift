import Foundation
import KimeCore
import KimeData
import KimeLayout
import UIKit

/// Supplies size ranges and supplementary counts for a custom layout. Main actor.
@MainActor public protocol CollectionViewLayoutInspecting: AnyObject {
    func itemSizeRange(collectionView: CollectionNodeView, indexPath: IndexPath) -> SizeRange
    var scrollableDirections: ScrollDirection { get }
    func didChange(dataSource: (any CollectionDataSource)?)
    func supplementarySizeRange(collectionView: CollectionNodeView, kind: String, indexPath: IndexPath) -> SizeRange
    func supplementarySectionCount(collectionView: CollectionNodeView, kind: String) -> Int
    func supplementaryCount(collectionView: CollectionNodeView, kind: String, section: Int) -> Int
}

public extension CollectionViewLayoutInspecting {
    func didChange(dataSource: (any CollectionDataSource)?) {}

    func supplementarySizeRange(collectionView: CollectionNodeView, kind: String, indexPath: IndexPath) -> SizeRange {
        .zero
    }

    func supplementarySectionCount(collectionView: CollectionNodeView, kind: String) -> Int {
        0
    }

    func supplementaryCount(collectionView: CollectionNodeView, kind: String, section: Int) -> Int {
        0
    }
}

/// The size range for a node in a collection view of `collectionViewSize` scrolling in `scrollableDirections`.
public func nodeConstrainedSize(
    scrollableDirections: ScrollDirection,
    collectionViewSize: CGSize
) -> SizeRange {
    var maxSize = collectionViewSize
    if scrollableDirections.containsHorizontalDirection {
        maxSize.width = .infinity
    } else {
        maxSize.height = .infinity
    }
    return SizeRange(min: .zero, max: CGSize(width: max(0, maxSize.width), height: max(0, maxSize.height)))
}

@MainActor func nodeConstrainedSize(for collectionView: CollectionNodeView) -> SizeRange {
    var size = collectionView.bounds.size
    let inset = collectionView.contentInset
    if collectionView.scrollableDirections.containsHorizontalDirection {
        size.height -= inset.top + inset.bottom
    } else {
        size.width -= inset.left + inset.right
    }
    return nodeConstrainedSize(scrollableDirections: collectionView.scrollableDirections, collectionViewSize: size)
}

@MainActor
private func nodeItemSizeRange(in collectionView: CollectionNodeView, at indexPath: IndexPath) -> SizeRange? {
    collectionView.resolvedCollectionNode?.itemSizeRange?(indexPath)
}

/// Default inspector for layouts that are neither flow layouts nor inspectors themselves.
@MainActor public final class CollectionViewLayoutInspector: CollectionViewLayoutInspecting {
    public init() {}

    public func itemSizeRange(collectionView: CollectionNodeView, indexPath: IndexPath) -> SizeRange {
        nodeItemSizeRange(in: collectionView, at: indexPath) ?? nodeConstrainedSize(for: collectionView)
    }

    public var scrollableDirections: ScrollDirection {
        []
    }

    public func supplementarySectionCount(collectionView: CollectionNodeView, kind: String) -> Int {
        collectionView.dataController.visibleMap.sectionCount
    }
}

/// Uses the layout delegate's scroll directions and fallback sizing.
@MainActor final class CollectionLayoutInspector: CollectionViewLayoutInspecting {
    private let layoutDelegate: any CollectionLayoutDelegate

    init(layoutDelegate: any CollectionLayoutDelegate) {
        self.layoutDelegate = layoutDelegate
    }

    func itemSizeRange(collectionView: CollectionNodeView, indexPath: IndexPath) -> SizeRange {
        nodeItemSizeRange(in: collectionView, at: indexPath) ?? nodeConstrainedSize(for: collectionView)
    }

    var scrollableDirections: ScrollDirection {
        layoutDelegate.scrollableDirections
    }
}

/// The inspector for `UICollectionViewFlowLayout`.
@MainActor public final class CollectionViewFlowLayoutInspector: CollectionViewLayoutInspecting {
    private static let defaultItemSize = CGSize(width: 50, height: 50)

    public private(set) weak var layout: UICollectionViewFlowLayout?

    public init(flowLayout: UICollectionViewFlowLayout) {
        layout = flowLayout
    }

    public func itemSizeRange(collectionView: CollectionNodeView, indexPath: IndexPath) -> SizeRange {
        if let range = nodeItemSizeRange(in: collectionView, at: indexPath), range != .unconstrained {
            return range
        }
        if let itemSize = layout?.itemSize, itemSize != Self.defaultItemSize {
            return SizeRange(size: itemSize)
        }
        return nodeConstrainedSize(for: collectionView)
    }

    public var scrollableDirections: ScrollDirection {
        layout?.scrollDirection == .horizontal ? .horizontal : .vertical
    }

    public func supplementarySizeRange(
        collectionView: CollectionNodeView,
        kind: String,
        indexPath: IndexPath
    ) -> SizeRange {
        guard let layout else { return .zero }
        let node = collectionView.collectionNode
        let uiKitDelegate = node?.uiKitDelegate as? any UICollectionViewDelegateFlowLayout

        var result: SizeRange
        switch kind {
        case UICollectionView.elementKindSectionHeader:
            result = node?.headerSizeRange?(indexPath.section)
                ?? SizeRange(size: uiKitDelegate?.collectionView?(
                    collectionView,
                    layout: layout,
                    referenceSizeForHeaderInSection: indexPath.section
                ) ?? layout.headerReferenceSize)
        case UICollectionView.elementKindSectionFooter:
            result = node?.footerSizeRange?(indexPath.section)
                ?? SizeRange(size: uiKitDelegate?.collectionView?(
                    collectionView,
                    layout: layout,
                    referenceSizeForFooterInSection: indexPath.section
                ) ?? layout.footerReferenceSize)
        default:
            assertionFailure("Unexpected supplementary kind: \(kind)")
            return .zero
        }

        if layout.scrollDirection == .vertical {
            result.min.width = collectionView.bounds.width
            result.max.width = collectionView.bounds.width
        } else {
            result.min.height = collectionView.bounds.height
            result.max.height = collectionView.bounds.height
        }
        return result
    }

    public func supplementarySectionCount(collectionView: CollectionNodeView, kind: String) -> Int {
        collectionView.dataController.visibleMap.sectionCount
    }

    public func supplementaryCount(collectionView: CollectionNodeView, kind: String, section: Int) -> Int {
        let constraint = supplementarySizeRange(
            collectionView: collectionView,
            kind: kind,
            indexPath: IndexPath(item: 0, section: section)
        )
        let extent = (layout?.scrollDirection ?? .vertical) == .vertical ? constraint.max.height : constraint.max.width
        return extent > 0 ? 1 : 0
    }
}

public extension UICollectionViewLayout {
    @MainActor func makeDefaultLayoutInspector() -> any CollectionViewLayoutInspecting {
        if let inspector = self as? any CollectionViewLayoutInspecting {
            return inspector
        }
        if let flowLayout = self as? UICollectionViewFlowLayout {
            return CollectionViewFlowLayoutInspector(flowLayout: flowLayout)
        }
        if let collectionLayout = self as? CollectionLayout {
            return CollectionLayoutInspector(layoutDelegate: collectionLayout.layoutDelegate)
        }
        return CollectionViewLayoutInspector()
    }
}

/// Observes a collection view's edits as they are submitted, e.g. to prepare custom layouts.
@MainActor public protocol CollectionViewLayoutFacilitator: AnyObject, Sendable {
    func willEditCells(indexPaths: [IndexPath], batched: Bool)
    func willEditSections(sections: IndexSet, batched: Bool)
    func willPerformBatchUpdates()
}

public extension CollectionViewLayoutFacilitator {
    func willPerformBatchUpdates() {}
}
