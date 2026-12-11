import Foundation
import KimeCore
import KimeData
import UIKit

/// Adapts a `UICollectionViewLayout` to KimeData's `LayoutAttributesProvider`.
@MainActor package struct UICollectionViewLayoutAttributesProvider: @MainActor LayoutAttributesProvider {
    package let layout: UICollectionViewLayout

    package init(layout: UICollectionViewLayout) {
        self.layout = layout
    }

    package func layoutAttributes(rect: CGRect) -> [LayoutAttributes] {
        if let collectionLayout = layout as? CollectionLayout {
            return collectionLayout.currentLayout?.layoutAttributes(rect: rect) ?? []
        }
        return (layout.layoutAttributesForElements(in: rect) ?? []).map(Self.layoutAttributes)
    }

    package static func layoutAttributes(_ attributes: UICollectionViewLayoutAttributes) -> LayoutAttributes {
        let category: ElementCategory = switch attributes.representedElementCategory {
        case .cell: .cell
        case .supplementaryView: .supplementaryView
        case .decorationView: .decorationView
        @unknown default: .cell
        }
        return LayoutAttributes(
            frame: attributes.frame,
            indexPath: attributes.indexPath,
            category: category,
            representedElementKind: attributes.representedElementKind,
            isTransformIdentity: CATransform3DIsIdentity(attributes.transform3D)
        )
    }
}

/// Selects a collection view's range elements with a `CollectionLayoutController`.
@MainActor package final class CollectionRangeLayoutSource: RangeLayoutSource {
    package weak var collectionView: CollectionNodeView?
    package var layoutController = CollectionLayoutController()

    package init(collectionView: CollectionNodeView) {
        self.collectionView = collectionView
    }

    package var tuningParameters: RangeTuningTable {
        get { layoutController.tuningParameters }
        set { layoutController.tuningParameters = newValue }
    }

    package func elements(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        rangeType: LayoutRangeType,
        map: CellElementMap
    ) -> Set<CellElement> {
        guard let collectionView else { return [] }
        return layoutController.elements(
            forScrolling: scrollDirection,
            rangeMode: rangeMode,
            rangeType: rangeType,
            viewBounds: collectionView.bounds,
            scrollableDirections: collectionView.scrollableDirections,
            map: map,
            layout: UICollectionViewLayoutAttributesProvider(layout: collectionView.collectionViewLayout)
        )
    }

    package func allElements(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        map: CellElementMap
    ) -> RangeElements<CellElementPayload> {
        guard let collectionView else { return RangeElements() }
        return layoutController.allElements(
            forScrolling: scrollDirection,
            rangeMode: rangeMode,
            viewBounds: collectionView.bounds,
            scrollableDirections: collectionView.scrollableDirections,
            map: map,
            layout: UICollectionViewLayoutAttributesProvider(layout: collectionView.collectionViewLayout)
        )
    }

    package func visitAllItemPositions(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        map: CellElementMap,
        _ visit: (ItemPosition, _ inDisplay: Bool, _ inPreload: Bool) -> Void
    ) {
        guard let collectionView else { return }
        let viewBounds = collectionView.bounds
        let scrollableDirections = collectionView.scrollableDirections
        let displayBounds = layoutController.rangeBounds(
            viewBounds: viewBounds,
            scrollableDirections: scrollableDirections,
            scrollDirection: scrollDirection,
            tuningParameters: layoutController.tuningParameters[rangeMode, .display]
        )
        let preloadBounds = layoutController.rangeBounds(
            viewBounds: viewBounds,
            scrollableDirections: scrollableDirections,
            scrollDirection: scrollDirection,
            tuningParameters: layoutController.tuningParameters[rangeMode, .preload]
        )
        let unionBounds = displayBounds.union(preloadBounds)
        let layout = collectionView.collectionViewLayout
        let sectionCount = map.sectionCount

        func visitIfMatching(frame: CGRect, indexPath: IndexPath) {
            let intersectsDisplay = displayBounds.intersects(frame)
            let intersectsPreload = preloadBounds.intersects(frame)
            guard intersectsDisplay || intersectsPreload, indexPath.count >= 2 else { return }
            let section = indexPath[0], item = indexPath[1]
            guard section >= 0, section < sectionCount, item >= 0,
                  item < map.itemCount(section: section) else { return }
            visit(ItemPosition(section: section, item: item), intersectsDisplay, intersectsPreload)
        }

        if let collectionLayout = layout as? CollectionLayout {
            for attr in collectionLayout.currentLayout?.layoutAttributes(rect: unionBounds) ?? []
                where attr.category == .cell {
                visitIfMatching(frame: attr.frame, indexPath: attr.indexPath)
            }
            return
        }

        for attr in layout.layoutAttributesForElements(in: unionBounds) ?? []
            where attr.representedElementCategory == .cell {
            let frame = attr.frame
            let intersectsDisplay = displayBounds.intersects(frame)
            let intersectsPreload = preloadBounds.intersects(frame)
            guard intersectsDisplay || intersectsPreload else { continue }
            let indexPath = attr.indexPath
            guard indexPath.count >= 2 else { continue }
            let section = indexPath[0], item = indexPath[1]
            guard section >= 0, section < sectionCount, item >= 0,
                  item < map.itemCount(section: section) else { continue }
            visit(ItemPosition(section: section, item: item), intersectsDisplay, intersectsPreload)
        }
    }
}
