import UIKit

/// Keeps a vertical `CollectionNodeView`'s place when its content changes: at the end of the content
/// (`CollectionNode.pinsToEnd`), or with the first visible item where it is on screen
/// (`CollectionNode.maintainsVisibleContentPosition`).
///
/// After every layout pass (UIKit lays a scroll view out on every scroll too) the view asks for
/// `correctedOffsetY(in:)`, applies it, and records an `Observation` of the result. The value itself never
/// touches the view while it is being changed, so code that runs when the offset moves (scroll callbacks)
/// can read and set the options.
struct CollectionContentPosition {
    fileprivate struct Anchor {
        weak var node: CellNode?
        /// The item's top in content coordinates.
        var minY: CGFloat
        /// The item's top relative to the content offset.
        var screenY: CGFloat
    }

    /// Tolerance for “at the end”, in points.
    fileprivate static let endTolerance: CGFloat = 0.5

    var pinsToEnd = false
    var maintainsVisibleContentPosition = false
    /// A list starts at the end, so content that arrives before the reader scrolls is followed.
    private var wasAtEnd = true
    private var contentHeight: CGFloat = 0
    /// The maximum vertical offset at the last recorded layout pass.
    private var maximumOffsetY: CGFloat?
    /// The content offset at the last layout pass or the last change since.
    private var offsetY: CGFloat = 0
    /// The view's size at the last layout pass.
    private var viewSize = CGSize.zero
    private var anchor: Anchor?

    /// Whether a batch update should be followed by a layout pass that keeps the position.
    var isActive: Bool {
        pinsToEnd || maintainsVisibleContentPosition
    }

    /// Whether the list is following the end of its content: `pinsToEnd` is set and the view was at the end
    /// after its last layout pass.
    var followsEnd: Bool {
        pinsToEnd && wasAtEnd
    }

    /// What `record(_:)` keeps of a view after a layout pass.
    struct Observation {
        fileprivate var contentHeight: CGFloat
        fileprivate var maximumOffsetY: CGFloat
        fileprivate var offsetY: CGFloat
        fileprivate var viewSize: CGSize
        fileprivate var isAtEnd: Bool
        fileprivate var anchor: Anchor?

        @MainActor init(view: CollectionNodeView, includesAnchor: Bool) {
            let maximum = CollectionContentPosition.maximumOffsetY(in: view)
            contentHeight = view.contentSize.height
            maximumOffsetY = maximum
            offsetY = view.contentOffset.y
            viewSize = view.bounds.size
            isAtEnd = view.contentOffset.y >= maximum - CollectionContentPosition.endTolerance
            anchor = includesAnchor ? CollectionContentPosition.anchor(in: view) : nil
        }
    }

    /// The vertical content offset the view should have after a layout pass, or `nil` to leave it: the end
    /// when the content changed while the view was at the end before and `pinsToEnd` is set; otherwise,
    /// when `maintainsVisibleContentPosition` is set and the anchor item moved within the content, the
    /// offset that puts the anchor back where it was on screen.
    ///
    /// The view compares the layout with the one recorded after the previous pass: scrolling moves the
    /// content offset but not the items, so only changes of content move the offset.
    @MainActor func correctedOffsetY(in view: CollectionNodeView) -> CGFloat? {
        let end = Self.maximumOffsetY(in: view)
        if pinsToEnd, wasAtEnd, view.contentSize.height != contentHeight || maximumOffsetY != end {
            let scrolledAwayFromEnd = if let maximumOffsetY, view.bounds.size == viewSize {
                view.contentOffset.y < maximumOffsetY - Self.endTolerance
                    && view.contentOffset.y < end - Self.endTolerance
            } else {
                false
            }
            if !scrolledAwayFromEnd {
                return view.contentOffset.y == end ? nil : end
            }
        }
        guard maintainsVisibleContentPosition, let anchor, let node = anchor.node,
              let indexPath = view.indexPath(node: node),
              let attributes = view.layoutAttributesForItem(at: indexPath),
              attributes.frame.minY != anchor.minY else { return nil }
        // UIKit keeps some changes anchored itself (batch updates), so restore the screen position
        // rather than adding the distance the item moved.
        let target = min(
            max(attributes.frame.minY - anchor.screenY, Self.minimumOffsetY(in: view)),
            end
        )
        return view.contentOffset.y == target ? nil : target
    }

    /// Records the state after a layout pass for the next one (also while both options are off, so
    /// turning one on starts from the truth).
    mutating func record(_ observation: Observation) {
        contentHeight = observation.contentHeight
        maximumOffsetY = observation.maximumOffsetY
        offsetY = observation.offsetY
        viewSize = observation.viewSize
        wasAtEnd = observation.isAtEnd
        anchor = observation.anchor
    }

    /// The content offset moved to `newOffsetY` since the last layout pass. A scroll (`isScroll`: the reader
    /// or the client moved the offset, not UIKit's layout work and not this value's own correction) moves
    /// the anchor on screen with it, so a content change that reaches the same layout pass as the scroll
    /// keeps the anchor where the scroll put it and not where it was before. UIKit also moves the offset
    /// itself when the view's size changes; with a `viewSize` other than the recorded one the change is
    /// not a scroll.
    mutating func offsetDidChange(toOffsetY newOffsetY: CGFloat, viewSize newViewSize: CGSize, isScroll: Bool) {
        if isScroll, newViewSize == viewSize {
            anchor?.screenY -= newOffsetY - offsetY
            if let maximumOffsetY {
                wasAtEnd = newOffsetY >= maximumOffsetY - Self.endTolerance
            }
        }
        offsetY = newOffsetY
    }

    /// The first item whose bottom is below the top of the visible area.
    @MainActor fileprivate static func anchor(in view: CollectionNodeView) -> Anchor? {
        let top = view.contentOffset.y + view.adjustedContentInset.top
        var best: (node: CellNode, minY: CGFloat)?
        for indexPath in view.indexPathsForVisibleItems {
            guard let frame = view.layoutAttributesForItem(at: indexPath)?.frame, frame.maxY > top,
                  best.map({ frame.minY < $0.minY }) ?? true,
                  let node = view.node(indexPath: indexPath) else { continue }
            best = (node, frame.minY)
        }
        return best.map { Anchor(node: $0.node, minY: $0.minY, screenY: $0.minY - view.contentOffset.y) }
    }

    @MainActor private static func minimumOffsetY(in view: UIScrollView) -> CGFloat {
        -view.adjustedContentInset.top
    }

    @MainActor fileprivate static func maximumOffsetY(in view: UIScrollView) -> CGFloat {
        let inset = view.adjustedContentInset
        return max(-inset.top, view.contentSize.height + inset.bottom - view.bounds.height)
    }
}
