import CoreGraphics
import KimeLayout
import KimeLists
import SwiftUI
import UIKit

/// Describes the layout geometry of a `KimeCollectionView`.
public enum KimeCollectionLayout: Sendable {
    /// A vertical scrolling list with full-width, self-sizing cells.
    case list(spacing: CGFloat = 0, insets: EdgeInsets = EdgeInsets())
    /// A horizontal scrolling strip or carousel with full-height, self-sizing cells.
    case horizontal(spacing: CGFloat = 0, insets: EdgeInsets = EdgeInsets())
    /// A vertical multi-column grid with equal-width columns and self-sizing row heights.
    case grid(columns: Int, spacing: CGFloat = 8, lineSpacing: CGFloat? = nil, insets: EdgeInsets = EdgeInsets())
    /// A custom `UICollectionViewLayout` factory (such as a compositional or waterfall layout).
    case custom(@MainActor @Sendable () -> UICollectionViewLayout)

    @MainActor package func makeLayout(layoutDirection: LayoutDirection) -> UICollectionViewLayout {
        switch self {
        case .list(let spacing, let insets):
            let layout = UICollectionViewFlowLayout()
            layout.scrollDirection = .vertical
            layout.minimumLineSpacing = spacing
            layout.minimumInteritemSpacing = 0
            layout.sectionInset = insets.uiEdgeInsets(layoutDirection: layoutDirection)
            return layout

        case .horizontal(let spacing, let insets):
            let layout = UICollectionViewFlowLayout()
            layout.scrollDirection = .horizontal
            layout.minimumLineSpacing = spacing
            layout.minimumInteritemSpacing = 0
            layout.sectionInset = insets.uiEdgeInsets(layoutDirection: layoutDirection)
            return layout

        case .grid(let columns, let spacing, let lineSpacing, let insets):
            let layout = UICollectionViewFlowLayout()
            layout.scrollDirection = .vertical
            layout.minimumInteritemSpacing = spacing
            layout.minimumLineSpacing = lineSpacing ?? spacing
            layout.sectionInset = insets.uiEdgeInsets(layoutDirection: layoutDirection)
            _ = columns
            return layout

        case .custom(let factory):
            return factory()
        }
    }

    @MainActor package func applyUpdates(
        to layout: UICollectionViewLayout,
        layoutDirection: LayoutDirection
    ) {
        guard let flowLayout = layout as? UICollectionViewFlowLayout else { return }
        switch self {
        case .list(let spacing, let insets):
            let uiInsets = insets.uiEdgeInsets(layoutDirection: layoutDirection)
            if flowLayout.scrollDirection != .vertical { flowLayout.scrollDirection = .vertical }
            if flowLayout.minimumLineSpacing != spacing { flowLayout.minimumLineSpacing = spacing }
            if flowLayout.minimumInteritemSpacing != 0 { flowLayout.minimumInteritemSpacing = 0 }
            if flowLayout.sectionInset != uiInsets { flowLayout.sectionInset = uiInsets }

        case .horizontal(let spacing, let insets):
            let uiInsets = insets.uiEdgeInsets(layoutDirection: layoutDirection)
            if flowLayout.scrollDirection != .horizontal { flowLayout.scrollDirection = .horizontal }
            if flowLayout.minimumLineSpacing != spacing { flowLayout.minimumLineSpacing = spacing }
            if flowLayout.minimumInteritemSpacing != 0 { flowLayout.minimumInteritemSpacing = 0 }
            if flowLayout.sectionInset != uiInsets { flowLayout.sectionInset = uiInsets }

        case .grid(_, let spacing, let lineSpacing, let insets):
            let uiInsets = insets.uiEdgeInsets(layoutDirection: layoutDirection)
            let resolvedLineSpacing = lineSpacing ?? spacing
            if flowLayout.scrollDirection != .vertical { flowLayout.scrollDirection = .vertical }
            if flowLayout.minimumInteritemSpacing != spacing { flowLayout.minimumInteritemSpacing = spacing }
            if flowLayout.minimumLineSpacing != resolvedLineSpacing {
                flowLayout.minimumLineSpacing = resolvedLineSpacing
            }
            if flowLayout.sectionInset != uiInsets { flowLayout.sectionInset = uiInsets }

        case .custom:
            break
        }
    }

    @MainActor package func defaultItemSizeRange(
        for collectionNode: CollectionNode,
        layoutDirection: LayoutDirection
    ) -> SizeRange? {
        switch self {
        case .list(_, let insets):
            let uiInsets = insets.uiEdgeInsets(layoutDirection: layoutDirection)
            let contentWidth = availableWidth(in: collectionNode, sectionInset: uiInsets)
            guard contentWidth > 0 else { return nil }
            return SizeRange(
                min: CGSize(width: contentWidth, height: 0),
                max: CGSize(width: contentWidth, height: CGFloat.infinity)
            )

        case .horizontal(_, let insets):
            let uiInsets = insets.uiEdgeInsets(layoutDirection: layoutDirection)
            let contentHeight = max(
                0,
                collectionNode.bounds.height
                    - collectionNode.contentInset.top - collectionNode.contentInset.bottom
                    - uiInsets.top - uiInsets.bottom
            )
            guard contentHeight > 0 else { return nil }
            return SizeRange(
                min: CGSize(width: 0, height: contentHeight),
                max: CGSize(width: CGFloat.infinity, height: contentHeight)
            )

        case .grid(let columns, let spacing, _, let insets):
            let uiInsets = insets.uiEdgeInsets(layoutDirection: layoutDirection)
            let columnCount = max(columns, 1)
            let contentWidth = availableWidth(in: collectionNode, sectionInset: uiInsets)
            let totalSpacing = spacing * CGFloat(columnCount - 1)
            let columnWidth = floor(max(0, contentWidth - totalSpacing) / CGFloat(columnCount))
            guard columnWidth > 0 else { return nil }
            return SizeRange(
                min: CGSize(width: columnWidth, height: 0),
                max: CGSize(width: columnWidth, height: CGFloat.infinity)
            )

        case .custom:
            return nil
        }
    }

    @MainActor package func defaultSupplementarySizeRange(
        for collectionNode: CollectionNode,
        layoutDirection: LayoutDirection
    ) -> SizeRange? {
        switch self {
        case .list(_, let insets), .grid(_, _, _, let insets):
            let uiInsets = insets.uiEdgeInsets(layoutDirection: layoutDirection)
            let contentWidth = availableWidth(in: collectionNode, sectionInset: uiInsets)
            guard contentWidth > 0 else { return nil }
            return SizeRange(
                min: CGSize(width: contentWidth, height: 0),
                max: CGSize(width: contentWidth, height: CGFloat.infinity)
            )

        case .horizontal(_, let insets):
            let uiInsets = insets.uiEdgeInsets(layoutDirection: layoutDirection)
            let contentHeight = max(
                0,
                collectionNode.bounds.height
                    - collectionNode.contentInset.top - collectionNode.contentInset.bottom
                    - uiInsets.top - uiInsets.bottom
            )
            guard contentHeight > 0 else { return nil }
            return SizeRange(
                min: CGSize(width: 0, height: contentHeight),
                max: CGSize(width: CGFloat.infinity, height: contentHeight)
            )

        case .custom:
            return nil
        }
    }

    package var signature: LayoutSignature? {
        switch self {
        case .list(let spacing, let insets):
            .list(spacing: spacing, insets: insets)
        case .horizontal(let spacing, let insets):
            .horizontal(spacing: spacing, insets: insets)
        case .grid(let columns, let spacing, let lineSpacing, let insets):
            .grid(columns: columns, spacing: spacing, lineSpacing: lineSpacing, insets: insets)
        case .custom:
            nil
        }
    }

    package enum LayoutSignature: Equatable {
        case list(spacing: CGFloat, insets: EdgeInsets)
        case horizontal(spacing: CGFloat, insets: EdgeInsets)
        case grid(columns: Int, spacing: CGFloat, lineSpacing: CGFloat?, insets: EdgeInsets)
    }

    @MainActor private func availableWidth(in collectionNode: CollectionNode, sectionInset: UIEdgeInsets) -> CGFloat {
        max(
            0,
            collectionNode.bounds.width
                - collectionNode.contentInset.left - collectionNode.contentInset.right
                - sectionInset.left - sectionInset.right
        )
    }
}

package extension EdgeInsets {
    func uiEdgeInsets(layoutDirection: LayoutDirection) -> UIEdgeInsets {
        switch layoutDirection {
        case .leftToRight:
            UIEdgeInsets(top: top, left: leading, bottom: bottom, right: trailing)
        case .rightToLeft:
            UIEdgeInsets(top: top, left: trailing, bottom: bottom, right: leading)
        @unknown default:
            UIEdgeInsets(top: top, left: leading, bottom: bottom, right: trailing)
        }
    }
}
