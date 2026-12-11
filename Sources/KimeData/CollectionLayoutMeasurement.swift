import CoreGraphics
import Foundation
import KimeCore

/// The pure geometry of upstream `ASCollectionLayout` (the `UICollectionViewLayout` subclass itself,
/// and the node measuring it drives, belong to KimeLists).
package enum CollectionLayoutMeasurement {
    /// Elements this far around a requested rect are measured ahead of time
    /// (upstream `kASDefaultMeasureRangeTuningParameters`).
    package static let defaultMeasureRangeTuningParameters = RangeTuningParameters(
        leadingBufferScreenfuls: 2,
        trailingBufferScreenfuls: 2
    )

    /// The scroll direction assumed when expanding the measure range (upstream `kASStaticScrollDirection`).
    package static let staticScrollDirection: ScrollDirection = [.right, .down]

    /// `rect` expanded by the measure range along `scrollableDirections`.
    package static func measureRect(for rect: CGRect, scrollableDirections: ScrollDirection) -> CGRect {
        rect.expandedToRange(
            defaultMeasureRangeTuningParameters,
            scrollableDirections: scrollableDirections,
            scrollDirection: staticScrollDirection
        )
    }

    /// The viewport for a collection of `boundsSize`: the content inset is subtracted along the axis
    /// that does not scroll — height if the layout scrolls horizontally, width otherwise
    /// (upstream `+_viewportSizeForCollectionNode:scrollableDirections:`).
    package static func viewportSize(
        boundsSize: CGSize,
        contentInset: ContentInsets,
        scrollableDirections: ScrollDirection
    ) -> CGSize {
        var result = boundsSize
        if scrollableDirections.containsHorizontalDirection {
            result.height -= contentInset.top + contentInset.bottom
        } else {
            result.width -= contentInset.left + contentInset.right
        }
        return result
    }

    /// The elements to measure: takes the unmeasured attributes in `rect` out of `layout` and splits
    /// them into those intersecting `blockingRect` (measure before returning) and the rest (measure in
    /// the background). Both rects are first clipped to the content rect. Each attribute appears at
    /// most once even if it spans pages. Steps 1–3 of upstream `+_measureElementsInRect:blockingRect:layout:`.
    ///
    /// Returns empty arrays if `rect` is empty, or `blockingRect` is not empty and not inside `rect`
    /// (upstream asserted).
    package static func elementsToMeasure(
        in rect: CGRect,
        blockingRect: CGRect,
        layout: CollectionLayoutState<some Any>
    ) -> (blocking: [LayoutAttributes], nonBlocking: [LayoutAttributes]) {
        guard !rect.isEmpty else { return ([], []) }
        var hasBlockingRect = !blockingRect.isEmpty
        if hasBlockingRect, !rect.contains(blockingRect) {
            // Upstream asserted: the blocking rect, if given, must be within the outer rect.
            return ([], [])
        }

        // Step 1: clamp both rects to the content rect.
        let contentRect = CGRect(origin: .zero, size: layout.contentSize)
        let clippedRect = contentRect.intersection(rect)
        guard !clippedRect.isNull else { return ([], []) }
        var clippedBlockingRect = CGRect.null
        if hasBlockingRect {
            clippedBlockingRect = contentRect.intersection(blockingRect)
            hasBlockingRect = !clippedBlockingRect.isNull
        }

        // Step 2: the unmeasured attributes within the outer rect.
        guard let table = layout.takeUnmeasuredLayoutAttributes(in: clippedRect),
              !table.isEmpty else { return ([], []) }

        // Step 3: split them into blocking and non-blocking. Attributes spanning several pages occur
        // in each; keep each once, preferring the blocking bucket (upstream's ordered sets deduplicated
        // within a bucket only).
        let pageSize = layout.context.viewportSize
        var blocking: [LayoutAttributes] = []
        var nonBlocking: [LayoutAttributes] = []
        for page in table.pages.sorted(by: { ($0.x, $0.y) < ($1.x, $1.y) }) {
            let attributesInPage = table[page] ?? []
            let pageRect = page.pageRect(pageSize: pageSize)
            if hasBlockingRect, clippedBlockingRect.contains(pageRect) {
                blocking += attributesInPage
            } else if hasBlockingRect, clippedBlockingRect.intersects(pageRect) {
                for attributes in attributesInPage {
                    if clippedBlockingRect.intersects(attributes.frame) {
                        blocking.append(attributes)
                    } else {
                        nonBlocking.append(attributes)
                    }
                }
            } else {
                nonBlocking += attributesInPage
            }
        }

        var seen = Set<LayoutAttributes>()
        let uniqueBlocking = blocking.filter { seen.insert($0).inserted }
        let uniqueNonBlocking = nonBlocking.filter { seen.insert($0).inserted }
        return (uniqueBlocking, uniqueNonBlocking)
    }
}
