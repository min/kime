import CoreGraphics
import Foundation
import KimeCore

/// The geometry deciding whether to fetch another batch (upstream `ASBatchFetching`).
///
/// The scroll-view convenience (`ASDisplayShouldFetchBatchForScrollView`) gathers these inputs from a
/// `UIScrollView` and belongs to KimeLists.
package enum BatchFetching {
    /// Whether to begin a batch fetch (upstream `ASDisplayShouldFetchBatchForContext`).
    ///
    /// - Parameters:
    ///   - context: never fetches while it is fetching.
    ///   - scrollDirection: the current scrolling direction.
    ///   - scrollableDirections: vertical if it contains a vertical direction, otherwise horizontal.
    ///   - bounds: the scroll view's bounds; no fetch when empty.
    ///   - contentSize: the scroll view's content size; content shorter than the view always fetches.
    ///   - targetOffset: the offset the scroll view will come to rest at.
    ///   - leadingScreens: remaining screens that trigger a fetch; no fetch when ≤ 0.
    ///   - visible: an invisible view with enough content does not fetch.
    ///   - shouldRenderRTLLayout: whether the layout is right-to-left.
    ///   - velocity: in points, at the moment the touch was released.
    ///   - flipsHorizontallyInOppositeLayoutDirection: whether the layout flips itself in RTL, in which
    ///     case RTL behaves like LTR for the remaining distance.
    ///   - delegate: consulted when given and velocity is positive, with the remaining time
    ///     (`remainingDistance / (velocity * 1000)`) and the geometric answer as a hint
    ///     (upstream `ASBatchFetchingDelegate`).
    package static func shouldFetchBatch(
        context: BatchContext,
        scrollDirection: ScrollDirection,
        scrollableDirections: ScrollDirection,
        bounds: CGRect,
        contentSize: CGSize,
        targetOffset: CGPoint,
        leadingScreens: CGFloat,
        visible: Bool,
        shouldRenderRTLLayout: Bool,
        velocity: CGPoint,
        flipsHorizontallyInOppositeLayoutDirection: Bool,
        delegate: ((_ remainingTime: TimeInterval, _ hint: Bool) -> Bool)? = nil
    ) -> Bool {
        // No fetching while a batch is in flight and has not been completed or cancelled.
        if context.isFetching {
            return false
        }
        // No fetching for null states.
        if leadingScreens <= 0 || bounds.isEmpty {
            return false
        }

        let viewLength: CGFloat
        let offset: CGFloat
        let contentLength: CGFloat
        let velocityLength: CGFloat
        if scrollableDirections.containsVerticalDirection {
            viewLength = bounds.height
            offset = targetOffset.y
            contentLength = contentSize.height
            velocityLength = velocity.y
        } else {
            viewLength = bounds.width
            offset = targetOffset.x
            contentLength = contentSize.width
            velocityLength = velocity.x
        }

        // Content shorter than the view always fetches.
        if contentLength < viewLength {
            return true
        }
        // Not visible, but enough content to fill the visible area: don't fetch.
        if !visible {
            return false
        }
        // Scrolling toward the head of the content: don't fetch.
        let towardHead = scrollDirection.contains(.up)
            || (shouldRenderRTLLayout ? scrollDirection.contains(.right) : scrollDirection.contains(.left))
        if towardHead {
            return false
        }

        let triggerDistance = viewLength * leadingScreens
        let remainingDistance: CGFloat = if !flipsHorizontallyInOppositeLayoutDirection, shouldRenderRTLLayout,
                                            scrollableDirections.containsHorizontalDirection {
            offset
        } else {
            contentLength - viewLength - offset
        }
        var result = remainingDistance <= triggerDistance

        if let delegate, velocityLength > 0 {
            // Both distance and velocity are positive when scrolling toward the tail.
            let remainingTime = TimeInterval(remainingDistance / (velocityLength * 1000))
            result = delegate(remainingTime, result)
        }
        return result
    }
}
