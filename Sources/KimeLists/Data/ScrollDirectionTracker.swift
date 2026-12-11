import Foundation
import KimeCore
import KimeData
import UIKit

/// Tracks the scroll direction of a list from content-offset changes and release velocity.
@MainActor package struct ScrollDirectionTracker {
    package private(set) var scrollDirection: ScrollDirection = []
    package private(set) var lastContentOffset: CGPoint = .zero
    package private(set) var deceleratingVelocity: CGPoint = .zero

    package init() {}

    package mutating func scrollViewDidScroll(contentOffset: CGPoint, scrollableDirections: ScrollDirection) {
        let delta = CGPoint(x: contentOffset.x - lastContentOffset.x, y: contentOffset.y - lastContentOffset.y)
        lastContentOffset = contentOffset
        guard delta != .zero else { return }
        scrollDirection = Self.scrollDirection(forVelocity: delta, scrollableDirections: scrollableDirections)
    }

    package mutating func willEndDragging(velocity: CGPoint, scrollableDirections: ScrollDirection) {
        deceleratingVelocity = velocity
        let direction = Self.scrollDirection(forVelocity: velocity, scrollableDirections: scrollableDirections)
        if !direction.isEmpty {
            scrollDirection = direction
        }
    }

    package mutating func didEndDecelerating() {
        deceleratingVelocity = .zero
    }

    nonisolated package static func scrollDirection(
        forVelocity velocity: CGPoint,
        scrollableDirections: ScrollDirection
    ) -> ScrollDirection {
        var direction: ScrollDirection = []
        if scrollableDirections.containsHorizontalDirection {
            if velocity.x > 0 {
                direction.insert(.right)
            } else if velocity.x < 0 {
                direction.insert(.left)
            }
        }
        if scrollableDirections.containsVerticalDirection {
            if velocity.y > 0 {
                direction.insert(.down)
            } else if velocity.y < 0 {
                direction.insert(.up)
            }
        }
        return direction
    }

    nonisolated package static func scrollableDirections(
        bounds: CGRect,
        contentSize: CGSize,
        contentInset: UIEdgeInsets,
        alwaysBounceHorizontal: Bool,
        alwaysBounceVertical: Bool
    ) -> ScrollDirection {
        var directions: ScrollDirection = []
        if alwaysBounceHorizontal || contentSize.width + contentInset.left + contentInset.right > bounds.width {
            directions.formUnion(.horizontal)
        }
        if alwaysBounceVertical || contentSize.height + contentInset.top + contentInset.bottom > bounds.height {
            directions.formUnion(.vertical)
        }
        return directions
    }
}

/// Selection, highlight, and visibility plumbing shared by collection and table views.
@MainActor package enum CellInteractionPlumbing {
    package static func applySelectedFromUIKit(_ selected: Bool, to node: CellNode?) {
        node?.setSelectedFromUIKit(selected)
    }

    package static func applyHighlightedFromUIKit(_ highlighted: Bool, to node: CellNode?) {
        node?.setHighlightedFromUIKit(highlighted)
    }

    package static func sendVisibilityEvent(
        _ event: CellNodeVisibilityEvent,
        to nodes: some Sequence<CellNode>,
        in scrollView: UIScrollView
    ) {
        for node in nodes where node.requestsVisibilityEvents {
            node.sendVisibilityEvent(event, in: scrollView)
        }
    }

    package static func syncCellState(selected: inout Bool, highlighted: inout Bool, from node: CellNode) {
        node.setSelectedFromUIKit(selected)
        node.setHighlightedFromUIKit(highlighted)
    }
}
