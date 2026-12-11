import CoreGraphics
import Foundation
import KimeCore

/// Supplies layout attributes by rect; the part of `UICollectionViewLayout` range selection needs.
public protocol LayoutAttributesProvider {
    func layoutAttributes(rect: CGRect) -> [LayoutAttributes]
}

package protocol RowIndexPathProvider {
    func indexPathsForRows(in rect: CGRect) -> [IndexPath]
}

package struct RangeElements<Payload: Sendable>: Sendable {
    package var display: Set<CollectionElement<Payload>>
    package var preload: Set<CollectionElement<Payload>>

    @inlinable package init(
        display: Set<CollectionElement<Payload>> = [],
        preload: Set<CollectionElement<Payload>> = []
    ) {
        self.display = display
        self.preload = preload
    }
}

package protocol LayoutController {
    var tuningParameters: RangeTuningTable { get set }
}

package extension LayoutController {
    func tuningParameters(for rangeMode: LayoutRangeMode, rangeType: LayoutRangeType) -> RangeTuningParameters {
        tuningParameters[rangeMode, rangeType]
    }

    mutating func setTuningParameters(
        _ parameters: RangeTuningParameters,
        for rangeMode: LayoutRangeMode,
        rangeType: LayoutRangeType
    ) {
        tuningParameters[rangeMode, rangeType] = parameters
    }

    func tuningParameters(for rangeType: LayoutRangeType) -> RangeTuningParameters {
        tuningParameters(for: .full, rangeType: rangeType)
    }

    mutating func setTuningParameters(_ parameters: RangeTuningParameters, for rangeType: LayoutRangeType) {
        setTuningParameters(parameters, for: .full, rangeType: rangeType)
    }
}

package struct CollectionLayoutController: LayoutController, Sendable {
    package var tuningParameters: RangeTuningTable

    package init(tuningParameters: RangeTuningTable = .default) {
        self.tuningParameters = tuningParameters
    }

    @inlinable package func rangeBounds(
        viewBounds: CGRect,
        scrollableDirections: ScrollDirection,
        scrollDirection: ScrollDirection,
        tuningParameters parameters: RangeTuningParameters
    ) -> CGRect {
        viewBounds.expandedToRange(
            parameters,
            scrollableDirections: scrollableDirections,
            scrollDirection: scrollDirection
        )
    }

    @inlinable package func elements<Payload>(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        rangeType: LayoutRangeType,
        viewBounds: CGRect,
        scrollableDirections: ScrollDirection,
        map: ElementMap<Payload>,
        layout: some LayoutAttributesProvider
    ) -> Set<CollectionElement<Payload>> {
        let bounds = rangeBounds(
            viewBounds: viewBounds,
            scrollableDirections: scrollableDirections,
            scrollDirection: scrollDirection,
            tuningParameters: tuningParameters[rangeMode, rangeType]
        )
        var result = Set<CollectionElement<Payload>>()
        for attributes in layout.layoutAttributes(rect: bounds) {
            if attributes.isTransformIdentity, !attributes.frame.intersects(bounds) {
                continue
            }
            if let element = map.element(attributes: attributes) {
                result.insert(element)
            }
        }
        return result
    }

    @inlinable package func allElements<Payload>(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        viewBounds: CGRect,
        scrollableDirections: ScrollDirection,
        map: ElementMap<Payload>,
        layout: some LayoutAttributesProvider
    ) -> RangeElements<Payload> {
        let displayBounds = rangeBounds(
            viewBounds: viewBounds,
            scrollableDirections: scrollableDirections,
            scrollDirection: scrollDirection,
            tuningParameters: tuningParameters[rangeMode, .display]
        )
        let preloadBounds = rangeBounds(
            viewBounds: viewBounds,
            scrollableDirections: scrollableDirections,
            scrollDirection: scrollDirection,
            tuningParameters: tuningParameters[rangeMode, .preload]
        )

        var result = RangeElements<Payload>()
        for attributes in layout.layoutAttributes(rect: displayBounds.union(preloadBounds)) {
            let intersectsDisplay = displayBounds.intersects(attributes.frame)
            let intersectsPreload = preloadBounds.intersects(attributes.frame)
            if !intersectsDisplay, !intersectsPreload, attributes.isTransformIdentity {
                continue
            }
            guard let element = map.element(attributes: attributes) else { continue }
            if intersectsDisplay {
                result.display.insert(element)
            }
            if intersectsPreload {
                result.preload.insert(element)
            }
        }
        return result
    }
}

package struct TableLayoutController: LayoutController, Sendable {
    package var tuningParameters: RangeTuningTable

    package init(tuningParameters: RangeTuningTable = .default) {
        self.tuningParameters = tuningParameters
    }

    @inlinable package func elements<Payload>(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        rangeType: LayoutRangeType,
        viewBounds: CGRect,
        map: ElementMap<Payload>,
        rows: some RowIndexPathProvider
    ) -> Set<CollectionElement<Payload>> {
        let rangeBounds = viewBounds.expandedToRange(
            tuningParameters[rangeMode, rangeType],
            scrollableDirections: .vertical,
            scrollDirection: scrollDirection
        )
        return Set(rows.indexPathsForRows(in: rangeBounds).compactMap { map.element(indexPath: $0) })
    }

    @inlinable package func allElements<Payload>(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        viewBounds: CGRect,
        map: ElementMap<Payload>,
        rows: some RowIndexPathProvider
    ) -> RangeElements<Payload> {
        RangeElements(
            display: elements(
                forScrolling: scrollDirection,
                rangeMode: rangeMode,
                rangeType: .display,
                viewBounds: viewBounds,
                map: map,
                rows: rows
            ),
            preload: elements(
                forScrolling: scrollDirection,
                rangeMode: rangeMode,
                rangeType: .preload,
                viewBounds: viewBounds,
                map: map,
                rows: rows
            )
        )
    }
}
