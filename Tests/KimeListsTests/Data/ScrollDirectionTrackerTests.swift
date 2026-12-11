import Foundation
@testable import KimeData
@testable import KimeLists
import KimeUITestSupport
import Testing
import UIKit

// New suite (no upstream test file): pins `ScrollDirectionTracker`, the shared replacement for the
// scroll-direction halves of ASCollectionView.mm / ASTableView.mm.
//
// Sign conventions. Upstream `-_scrollDirectionForVelocity:` maps a negative y "velocity" to Down and
// a negative x to Right, where that velocity is either the pan gesture's velocity (finger moving up
// = content scrolling down = negative) or `_deceleratingVelocity = contentOffset - targetContentOffset`
// (negative when the target is further down). Kime feeds UIKit's release velocity instead, which has
// the opposite sign (positive when the offset grows), so the skeleton documents "positive y = down,
// positive x = right". Offsets: a growing y offset is a downward scroll, a growing x offset a
// rightward scroll (the same physical direction upstream derived from the pan velocity).

@Suite @MainActor struct ScrollDirectionTrackerTests {
    // MARK: Initial state

    // new: a fresh tracker has no direction, zero last offset and zero deceleration velocity
    // (upstream ivars start zeroed; `ASScrollDirectionNone` before any scroll).
    @Test func initialState() {
        let tracker = ScrollDirectionTracker()
        #expect(tracker.scrollDirection == [])
        #expect(tracker.lastContentOffset == .zero)
        #expect(tracker.deceleratingVelocity == .zero)
    }

    // MARK: Offsets

    // new: a growing y offset scrolls down, a shrinking one up, when vertical scrolling is possible
    // (upstream `_scrollDirectionForVelocity:` vertical branch).
    @Test func verticalOffsetChanges() {
        var tracker = ScrollDirectionTracker()
        tracker.scrollViewDidScroll(contentOffset: CGPoint(x: 0, y: 100), scrollableDirections: .vertical)
        #expect(tracker.scrollDirection == .down)
        #expect(tracker.lastContentOffset == CGPoint(x: 0, y: 100))

        tracker.scrollViewDidScroll(contentOffset: CGPoint(x: 0, y: 50), scrollableDirections: .vertical)
        #expect(tracker.scrollDirection == .up)
        #expect(tracker.lastContentOffset == CGPoint(x: 0, y: 50))
    }

    // new: a growing x offset scrolls right, a shrinking one left, when horizontal scrolling is
    // possible (upstream `_scrollDirectionForVelocity:` horizontal branch, ASCollectionView only).
    @Test func horizontalOffsetChanges() {
        var tracker = ScrollDirectionTracker()
        tracker.scrollViewDidScroll(contentOffset: CGPoint(x: 100, y: 0), scrollableDirections: .horizontal)
        #expect(tracker.scrollDirection == .right)

        tracker.scrollViewDidScroll(contentOffset: CGPoint(x: 40, y: 0), scrollableDirections: .horizontal)
        #expect(tracker.scrollDirection == .left)
    }

    // new: diagonal movement reports both axes when both are scrollable (upstream ORs the two branches).
    @Test func diagonalOffsetChangeReportsBothAxes() {
        var tracker = ScrollDirectionTracker()
        tracker.scrollViewDidScroll(
            contentOffset: CGPoint(x: 10, y: 10),
            scrollableDirections: [.horizontal, .vertical]
        )
        #expect(tracker.scrollDirection == [.right, .down])
    }

    // new: axes that cannot scroll are ignored (upstream checks `ASScrollDirectionContains…Direction`
    // of `scrollableDirections` before each branch).
    @Test func offsetChangeRestrictedToScrollableDirections() {
        var tracker = ScrollDirectionTracker()
        tracker.scrollViewDidScroll(contentOffset: CGPoint(x: 100, y: 100), scrollableDirections: .vertical)
        #expect(tracker.scrollDirection == .down)

        var horizontalOnly = ScrollDirectionTracker()
        horizontalOnly.scrollViewDidScroll(contentOffset: CGPoint(x: 0, y: 100), scrollableDirections: .horizontal)
        #expect(horizontalOnly.scrollDirection == [])
    }

    // MARK: Deceleration

    // new: the release velocity is kept while decelerating and cleared when deceleration ends
    // (upstream `_deceleratingVelocity` set in `scrollViewWillEndDragging:…`, zeroed in
    // `scrollViewDidEndDecelerating:`).
    @Test func deceleratingVelocityLifecycle() {
        var tracker = ScrollDirectionTracker()
        tracker.willEndDragging(velocity: CGPoint(x: 0, y: 2), scrollableDirections: .vertical)
        #expect(tracker.deceleratingVelocity == CGPoint(x: 0, y: 2))

        tracker.didEndDecelerating()
        #expect(tracker.deceleratingVelocity == .zero)
    }

    // MARK: Velocity

    // new: velocity → direction table (upstream `_scrollDirectionForVelocity:`, with the sign flip
    // described at the top of this file).
    @Test(arguments: [
        (CGPoint(x: 0, y: 1), ScrollDirection.vertical, ScrollDirection.down),
        (CGPoint(x: 0, y: -1), ScrollDirection.vertical, ScrollDirection.up),
        (CGPoint(x: 1, y: 0), ScrollDirection.horizontal, ScrollDirection.right),
        (CGPoint(x: -1, y: 0), ScrollDirection.horizontal, ScrollDirection.left),
        (CGPoint(x: 1, y: 1), ScrollDirection([.horizontal, .vertical]), ScrollDirection([.right, .down])),
        (CGPoint(x: -3, y: -3), ScrollDirection([.horizontal, .vertical]), ScrollDirection([.left, .up])),
        (CGPoint(x: 1, y: 1), ScrollDirection.vertical, ScrollDirection.down),
        (CGPoint(x: 5, y: 0), ScrollDirection.vertical, ScrollDirection()),
        (CGPoint(x: 0, y: 5), ScrollDirection(), ScrollDirection()),
        (CGPoint.zero, ScrollDirection([.horizontal, .vertical]), ScrollDirection()),
    ])
    func directionForVelocity(velocity: CGPoint, scrollable: ScrollDirection, expected: ScrollDirection) {
        #expect(ScrollDirectionTracker
            .scrollDirection(forVelocity: velocity, scrollableDirections: scrollable) == expected)
    }

    // MARK: Scrollable directions

    // new: scrollable directions from content size, insets and bounce flags (upstream
    // `-[ASTableView scrollableDirections]`: an axis scrolls when it bounces or when content plus
    // insets is strictly larger than the bounds).
    @Test(arguments: [
        // (content size, insets, bounce horizontal, bounce vertical, expected)
        (CGSize(width: 320, height: 1000), UIEdgeInsets.zero, false, false, ScrollDirection.vertical),
        (CGSize(width: 1000, height: 480), UIEdgeInsets.zero, false, false, ScrollDirection.horizontal),
        (CGSize(width: 1000, height: 1000), UIEdgeInsets.zero, false, false, ScrollDirection([.horizontal, .vertical])),
        (CGSize(width: 320, height: 480), UIEdgeInsets.zero, false, false, ScrollDirection()),
        (CGSize(width: 100, height: 100), UIEdgeInsets.zero, false, false, ScrollDirection()),
        (
            CGSize(width: 320, height: 400),
            UIEdgeInsets(top: 50, left: 0, bottom: 50, right: 0),
            false,
            false,
            ScrollDirection.vertical
        ),
        (
            CGSize(width: 300, height: 480),
            UIEdgeInsets(top: 0, left: 10, bottom: 0, right: 11),
            false,
            false,
            ScrollDirection.horizontal
        ),
        (CGSize(width: 320, height: 480), UIEdgeInsets.zero, false, true, ScrollDirection.vertical),
        (CGSize(width: 320, height: 480), UIEdgeInsets.zero, true, false, ScrollDirection.horizontal),
        (CGSize.zero, UIEdgeInsets.zero, true, true, ScrollDirection([.horizontal, .vertical])),
    ]) func scrollableDirections(
        contentSize: CGSize,
        insets: UIEdgeInsets,
        bounceHorizontal: Bool,
        bounceVertical: Bool,
        expected: ScrollDirection
    ) {
        let result = ScrollDirectionTracker.scrollableDirections(
            bounds: CGRect(x: 0, y: 0, width: 320, height: 480),
            contentSize: contentSize,
            contentInset: insets,
            alwaysBounceHorizontal: bounceHorizontal,
            alwaysBounceVertical: bounceVertical
        )
        #expect(result == expected)
    }
}
