import CoreGraphics
import Foundation
@testable import KimeData
import Synchronization
import Testing

private let passingRect = CGRect(x: 0, y: 0, width: 1, height: 1)
private let passingSize = CGSize(width: 1, height: 1)
private let passingPoint = CGPoint(x: 1, y: 1)
private func verticalRect(_ h: CGFloat) -> CGRect {
    CGRect(x: 0, y: 0, width: 1, height: h)
}

private func verticalSize(_ h: CGFloat) -> CGSize {
    CGSize(width: 0, height: h)
}

private func verticalOffset(_ y: CGFloat) -> CGPoint {
    CGPoint(x: 0, y: y)
}

private func horizontalRect(_ w: CGFloat) -> CGRect {
    CGRect(x: 0, y: 0, width: w, height: 1)
}

private func horizontalSize(_ w: CGFloat) -> CGSize {
    CGSize(width: w, height: 0)
}

private func horizontalOffset(_ x: CGFloat) -> CGPoint {
    CGPoint(x: x, y: 0)
}

/// Upstream's positional `ASDisplayShouldFetchBatchForContext(...)` call, argument for argument.
private func shouldFetch(
    _ context: BatchContext,
    _ scrollDirection: ScrollDirection,
    _ scrollableDirections: ScrollDirection,
    _ bounds: CGRect,
    _ contentSize: CGSize,
    _ targetOffset: CGPoint,
    _ leadingScreens: CGFloat,
    _ visible: Bool,
    _ shouldRenderRTLLayout: Bool,
    _ velocity: CGPoint,
    _ flipsHorizontallyInOppositeLayoutDirection: Bool,
    delegate: ((TimeInterval, Bool) -> Bool)? = nil
) -> Bool {
    BatchFetching.shouldFetchBatch(
        context: context,
        scrollDirection: scrollDirection,
        scrollableDirections: scrollableDirections,
        bounds: bounds,
        contentSize: contentSize,
        targetOffset: targetOffset,
        leadingScreens: leadingScreens,
        visible: visible,
        shouldRenderRTLLayout: shouldRenderRTLLayout,
        velocity: velocity,
        flipsHorizontallyInOppositeLayoutDirection: flipsHorizontallyInOppositeLayoutDirection,
        delegate: delegate
    )
}

@Suite struct BatchFetchingTests {
    // upstream: ASBatchFetchingTests.testBatchNullState
    @Test func batchNullState() {
        let context = BatchContext()
        #expect(
            !shouldFetch(context, .down, .vertical, .zero, .zero, .zero, 0, true, false, .zero, false),
            "Should not fetch in the null state"
        )
        // test RTL
        #expect(
            !shouldFetch(context, .down, .vertical, .zero, .zero, .zero, 0, true, true, .zero, false),
            "Should not fetch in the null state"
        )
        // test RTL with a layout that automatically flips (should act the same as LTR)
        #expect(
            !shouldFetch(context, .down, .vertical, .zero, .zero, .zero, 0, true, true, .zero, true),
            "Should not fetch in the null state"
        )
    }

    // upstream: ASBatchFetchingTests.testBatchAlreadyFetching
    @Test func batchAlreadyFetching() {
        let context = BatchContext()
        context.begin()
        #expect(
            !shouldFetch(
                context,
                .down,
                .vertical,
                passingRect,
                passingSize,
                passingPoint,
                1,
                true,
                false,
                .zero,
                false
            ),
            "Should not fetch when context is already fetching"
        )
        // test RTL
        #expect(
            !shouldFetch(
                context,
                .down,
                .vertical,
                passingRect,
                passingSize,
                passingPoint,
                1,
                true,
                true,
                .zero,
                false
            ),
            "Should not fetch when context is already fetching"
        )
        // test RTL with a layout that automatically flips (should act the same as LTR)
        #expect(
            !shouldFetch(context, .down, .vertical, passingRect, passingSize, passingPoint, 1, true, true, .zero, true),
            "Should not fetch in the null state"
        )
    }

    // upstream: ASBatchFetchingTests.testUnsupportedScrollDirections
    @Test func unsupportedScrollDirections() {
        let context = BatchContext()
        #expect(
            shouldFetch(
                context,
                .right,
                .horizontal,
                passingRect,
                passingSize,
                passingPoint,
                1,
                true,
                false,
                .zero,
                false
            ),
            "Should fetch for scrolling right"
        )
        #expect(
            shouldFetch(
                context,
                .down,
                .vertical,
                passingRect,
                passingSize,
                passingPoint,
                1,
                true,
                false,
                .zero,
                false
            ),
            "Should fetch for scrolling down"
        )
        #expect(
            !shouldFetch(context, .up, .vertical, passingRect, passingSize, passingPoint, 1, true, false, .zero, false),
            "Should not fetch for scrolling up"
        )
        #expect(
            !shouldFetch(
                context,
                .left,
                .horizontal,
                passingRect,
                passingSize,
                passingPoint,
                1,
                true,
                false,
                .zero,
                false
            ),
            "Should not fetch for scrolling left"
        )

        // test RTL
        #expect(
            !shouldFetch(
                context,
                .right,
                .horizontal,
                passingRect,
                passingSize,
                passingPoint,
                1,
                true,
                true,
                .zero,
                false
            ),
            "Should not fetch for scrolling right"
        )
        #expect(
            shouldFetch(context, .down, .vertical, passingRect, passingSize, passingPoint, 1, true, true, .zero, false),
            "Should fetch for scrolling down"
        )
        #expect(
            !shouldFetch(context, .up, .vertical, passingRect, passingSize, passingPoint, 1, true, true, .zero, false),
            "Should not fetch for scrolling up"
        )
        #expect(
            shouldFetch(
                context,
                .left,
                .horizontal,
                passingRect,
                passingSize,
                passingPoint,
                1,
                true,
                true,
                .zero,
                false
            ),
            "Should fetch for scrolling left"
        )

        // test RTL with a layout that automatically flips (should act the same as LTR)
        #expect(
            !shouldFetch(
                context,
                .right,
                .horizontal,
                passingRect,
                passingSize,
                passingPoint,
                1,
                true,
                true,
                .zero,
                true
            ),
            "Should fetch for scrolling right"
        )
        #expect(
            shouldFetch(context, .down, .vertical, passingRect, passingSize, passingPoint, 1, true, true, .zero, true),
            "Should fetch for scrolling down"
        )
        #expect(
            !shouldFetch(context, .up, .vertical, passingRect, passingSize, passingPoint, 1, true, true, .zero, true),
            "Should not fetch for scrolling up"
        )
        #expect(
            shouldFetch(
                context,
                .left,
                .horizontal,
                passingRect,
                passingSize,
                passingPoint,
                1,
                true,
                true,
                .zero,
                true
            ),
            "Should not fetch for scrolling left"
        )
    }

    // upstream: ASBatchFetchingTests.testVerticalScrollToExactLeading
    @Test func verticalScrollToExactLeading() {
        let screen: CGFloat = 1
        let context = BatchContext()
        // scroll to 1-screen top offset, height is 1 screen, so bottom is 1 screen away from end of content
        #expect(
            shouldFetch(
                context,
                .down,
                .vertical,
                verticalRect(screen),
                verticalSize(screen * 3),
                verticalOffset(screen * 1),
                1,
                true,
                false,
                .zero,
                false
            ),
            "Fetch should begin when vertically scrolling to exactly 1 leading screen away"
        )
        // test RTL
        #expect(
            shouldFetch(
                context,
                .down,
                .vertical,
                verticalRect(screen),
                verticalSize(screen * 3),
                verticalOffset(screen * 1),
                1,
                true,
                true,
                .zero,
                false
            ),
            "Fetch should begin when vertically scrolling to exactly 1 leading screen away"
        )
        // test RTL with a layout that automatically flips (should act the same as LTR)
        #expect(
            shouldFetch(
                context,
                .down,
                .vertical,
                verticalRect(screen),
                verticalSize(screen * 3),
                verticalOffset(screen * 1),
                1,
                true,
                true,
                .zero,
                true
            ),
            "Fetch should begin when vertically scrolling to exactly 1 leading screen away"
        )
    }

    // upstream: ASBatchFetchingTests.testVerticalScrollToLessThanLeading
    @Test func verticalScrollToLessThanLeading() {
        let screen: CGFloat = 1
        let context = BatchContext()
        // 3 screens of content, scroll only 1/2 of one screen
        #expect(
            !shouldFetch(
                context,
                .down,
                .vertical,
                verticalRect(screen),
                verticalSize(screen * 3),
                verticalOffset(screen * 0.5),
                1,
                true,
                false,
                .zero,
                false
            ),
            "Fetch should not begin when vertically scrolling less than the leading distance away"
        )
        // test RTL
        #expect(
            !shouldFetch(
                context,
                .down,
                .vertical,
                verticalRect(screen),
                verticalSize(screen * 3),
                verticalOffset(screen * 0.5),
                1,
                true,
                true,
                .zero,
                false
            ),
            "Fetch should not begin when vertically scrolling less than the leading distance away"
        )
        // test RTL with a layout that automatically flips (should act the same as LTR)
        #expect(
            !shouldFetch(
                context,
                .down,
                .vertical,
                verticalRect(screen),
                verticalSize(screen * 3),
                verticalOffset(screen * 0.5),
                1,
                true,
                true,
                .zero,
                true
            ),
            "Fetch should not begin when vertically scrolling less than the leading distance away"
        )
    }

    // upstream: ASBatchFetchingTests.testVerticalScrollingPastContentSize
    @Test func verticalScrollingPastContentSize() {
        let screen: CGFloat = 1
        let context = BatchContext()
        // 3 screens of content, top offset to 3-screens, height 1 screen, so its 1 screen past the leading
        #expect(
            shouldFetch(
                context,
                .down,
                .vertical,
                verticalRect(screen),
                verticalSize(screen * 3),
                verticalOffset(screen * 3),
                1,
                true,
                false,
                .zero,
                false
            ),
            "Fetch should begin when vertically scrolling past the content size"
        )
        // test RTL
        #expect(
            shouldFetch(
                context,
                .down,
                .vertical,
                verticalRect(screen),
                verticalSize(screen * 3),
                verticalOffset(screen * 3),
                1,
                true,
                true,
                .zero,
                false
            ),
            "Fetch should begin when vertically scrolling past the content size"
        )
        // test RTL with a layout that automatically flips (should act the same as LTR)
        #expect(
            shouldFetch(
                context,
                .down,
                .vertical,
                verticalRect(screen),
                verticalSize(screen * 3),
                verticalOffset(screen * 3),
                1,
                true,
                true,
                .zero,
                true
            ),
            "Fetch should begin when vertically scrolling past the content size"
        )
    }

    // upstream: ASBatchFetchingTests.testHorizontalScrollToExactLeading
    // (upstream passes vertical scrollable directions here; kept as is)
    @Test func horizontalScrollToExactLeading() {
        let screen: CGFloat = 1
        let context = BatchContext()
        // scroll to 1-screen left offset, width is 1 screen, so right is 1 screen away from end of content
        #expect(
            shouldFetch(
                context,
                .right,
                .vertical,
                horizontalRect(screen),
                horizontalSize(screen * 3),
                horizontalOffset(screen * 1),
                1,
                true,
                false,
                .zero,
                false
            ),
            "Fetch should begin when horizontally scrolling to exactly 1 leading screen away"
        )
        // test RTL
        #expect(
            shouldFetch(
                context,
                .right,
                .vertical,
                horizontalRect(screen),
                horizontalSize(screen * 3),
                horizontalOffset(screen * 1),
                1,
                true,
                true,
                .zero,
                false
            ),
            "Fetch should begin when horizontally scrolling to exactly 1 leading screen away"
        )
        // test RTL with a layout that automatically flips (should act the same as LTR)
        #expect(
            shouldFetch(
                context,
                .right,
                .vertical,
                horizontalRect(screen),
                horizontalSize(screen * 3),
                horizontalOffset(screen * 1),
                1,
                true,
                true,
                .zero,
                true
            ),
            "Fetch should begin when horizontally scrolling to exactly 1 leading screen away"
        )
    }

    // upstream: ASBatchFetchingTests.testHorizontalScrollToLessThanLeading
    @Test func horizontalScrollToLessThanLeading() {
        let screen: CGFloat = 1
        let context = BatchContext()
        // 3 screens of content, scroll only 1/2 of one screen
        #expect(
            !shouldFetch(
                context,
                .left,
                .horizontal,
                horizontalRect(screen),
                horizontalSize(screen * 3),
                horizontalOffset(screen * 0.5),
                1,
                true,
                false,
                .zero,
                false
            ),
            "Fetch should not begin when horizontally scrolling less than the leading distance away"
        )
        // In RTL since scrolling is reversed, our remaining distance is actually our offset (0.5) which is less than
        // our leading screen (1). So we do want to fetch
        #expect(
            shouldFetch(
                context,
                .left,
                .horizontal,
                horizontalRect(screen),
                horizontalSize(screen * 3),
                horizontalOffset(screen * 0.5),
                1,
                true,
                true,
                .zero,
                false
            ),
            "Fetch should begin when horizontally scrolling less than the leading distance away"
        )
        // test RTL with a layout that automatically flips (should act the same as LTR)
        #expect(
            !shouldFetch(
                context,
                .left,
                .horizontal,
                horizontalRect(screen),
                horizontalSize(screen * 3),
                horizontalOffset(screen * 0.5),
                1,
                true,
                true,
                .zero,
                true
            ),
            "Fetch should not begin when horizontally scrolling less than the leading distance away"
        )
    }

    // upstream: ASBatchFetchingTests.testHorizontalScrollingPastContentSize
    @Test func horizontalScrollingPastContentSize() {
        let screen: CGFloat = 1
        let context = BatchContext()
        // 3 screens of content, left offset to 3-screens, width 1 screen, so its 1 screen past the leading
        #expect(
            shouldFetch(
                context,
                .down,
                .horizontal,
                horizontalRect(screen),
                horizontalSize(screen * 3),
                horizontalOffset(screen * 3),
                1,
                true,
                false,
                .zero,
                false
            ),
            "Fetch should begin when horizontally scrolling past the content size"
        )
        // In RTL scrolling is reversed, our remaining distance is actually our offset (3) which is more than our
        // leading screen (1). So we do no fetch
        #expect(
            !shouldFetch(
                context,
                .down,
                .horizontal,
                horizontalRect(screen),
                horizontalSize(screen * 3),
                horizontalOffset(screen * 3),
                1,
                true,
                true,
                .zero,
                false
            ),
            "Fetch not should begin when horizontally scrolling past the content size"
        )
        // test RTL with a layout that automatically flips (should act the same as LTR)
        #expect(
            shouldFetch(
                context,
                .down,
                .horizontal,
                horizontalRect(screen),
                horizontalSize(screen * 3),
                horizontalOffset(screen * 3),
                1,
                true,
                true,
                .zero,
                true
            ),
            "Fetch should begin when horizontally scrolling past the content size"
        )
    }

    // upstream: ASBatchFetchingTests.testVerticalScrollingSmallContentSize
    @Test func verticalScrollingSmallContentSize() {
        let screen: CGFloat = 1
        let context = BatchContext()
        // when the content size is < screen size, the target offset will always be 0
        #expect(
            shouldFetch(
                context,
                .down,
                .vertical,
                verticalRect(screen),
                verticalSize(screen * 0.5),
                verticalOffset(0),
                1,
                true,
                false,
                .zero,
                false
            ),
            "Fetch should begin when the target is 0 and the content size is smaller than the scree"
        )
        // test RTL
        #expect(
            shouldFetch(
                context,
                .down,
                .vertical,
                verticalRect(screen),
                verticalSize(screen * 0.5),
                verticalOffset(0),
                1,
                true,
                true,
                .zero,
                false
            ),
            "Fetch should begin when the target is 0 and the content size is smaller than the scree"
        )
        // test RTL with a layout that automatically flips (should act the same as LTR)
        #expect(
            shouldFetch(
                context,
                .down,
                .vertical,
                verticalRect(screen),
                verticalSize(screen * 0.5),
                verticalOffset(0),
                1,
                true,
                true,
                .zero,
                true
            ),
            "Fetch should begin when the target is 0 and the content size is smaller than the scree"
        )
    }

    // upstream: ASBatchFetchingTests.testHorizontalScrollingSmallContentSize
    @Test func horizontalScrollingSmallContentSize() {
        let screen: CGFloat = 1
        let context = BatchContext()
        // when the content size is < screen size, the target offset will always be 0
        #expect(
            shouldFetch(
                context,
                .right,
                .horizontal,
                horizontalRect(screen),
                horizontalSize(screen * 0.5),
                horizontalOffset(0),
                1,
                true,
                false,
                .zero,
                false
            ),
            "Fetch should begin when the target is 0 and the content size is smaller than the scree"
        )
        // test RTL
        #expect(
            shouldFetch(
                context,
                .right,
                .horizontal,
                horizontalRect(screen),
                horizontalSize(screen * 0.5),
                horizontalOffset(0),
                1,
                true,
                true,
                .zero,
                false
            ),
            "Fetch should begin when the target is 0 and the content size is smaller than the scree"
        )
        // test RTL with a layout that automatically flips (should act the same as LTR)
        #expect(
            shouldFetch(
                context,
                .right,
                .horizontal,
                horizontalRect(screen),
                horizontalSize(screen * 0.5),
                horizontalOffset(0),
                1,
                true,
                true,
                .zero,
                true
            ),
            "Fetch should begin when the target is 0 and the content size is smaller than the scree"
        )
    }

    // MARK: New

    // new: ASDisplayShouldFetchBatchForContext — an invisible view only fetches to fill small content
    @Test func invisibleViewFetchesOnlyForSmallContent() {
        let context = BatchContext()
        #expect(!shouldFetch(
            context,
            .down,
            .vertical,
            verticalRect(100),
            verticalSize(300),
            verticalOffset(200),
            1,
            false,
            false,
            .zero,
            false
        ))
        #expect(shouldFetch(
            context,
            .down,
            .vertical,
            verticalRect(100),
            verticalSize(50),
            verticalOffset(0),
            1,
            false,
            false,
            .zero,
            false
        ))
    }

    // new: ASDisplayShouldFetchBatchForContext — non-positive leading screens or empty bounds never fetch
    @Test func nullStatesNeverFetch() {
        let context = BatchContext()
        #expect(!shouldFetch(
            context,
            .down,
            .vertical,
            verticalRect(100),
            verticalSize(50),
            .zero,
            -1,
            true,
            false,
            .zero,
            false
        ))
        #expect(!shouldFetch(
            context,
            .down,
            .vertical,
            CGRect(x: 0, y: 0, width: 0, height: 100),
            verticalSize(50),
            .zero,
            1,
            true,
            false,
            .zero,
            false
        ))
    }

    // new: ASDisplayShouldFetchBatchForContext — a cancelled or completed context may fetch again
    @Test func cancelledOrCompletedContextMayFetch() {
        let context = BatchContext()
        context.begin()
        context.cancel()
        #expect(shouldFetch(
            context,
            .down,
            .vertical,
            verticalRect(100),
            verticalSize(50),
            .zero,
            1,
            true,
            false,
            .zero,
            false
        ))
        context.begin()
        context.complete(didComplete: true)
        #expect(shouldFetch(
            context,
            .down,
            .vertical,
            verticalRect(100),
            verticalSize(50),
            .zero,
            1,
            true,
            false,
            .zero,
            false
        ))
    }

    // new: ASDisplayShouldFetchBatchForContext — with positive velocity the delegate decides, given
    // remainingTime = remainingDistance / (velocity * 1000) and the geometric hint
    @Test func delegateDecidesWithRemainingTime() {
        let context = BatchContext()
        let calls = Mutex<[(TimeInterval, Bool)]>([])
        // remaining = 1000 - 100 - 500 = 400 > trigger 100, so the hint is false.
        let result = shouldFetch(
            context,
            .down,
            .vertical,
            verticalRect(100),
            verticalSize(1000),
            verticalOffset(500),
            1,
            true,
            false,
            CGPoint(x: 0, y: 2),
            false
        ) { time, hint in
            calls.withLock { $0.append((time, hint)) }
            return true
        }
        #expect(result)
        let recorded = calls.withLock { $0 }
        #expect(recorded.count == 1)
        #expect(recorded.first?.0 == 0.2)
        #expect(recorded.first?.1 == false)
    }

    // new: ASDisplayShouldFetchBatchForContext — the delegate is not consulted without positive velocity
    @Test func delegateIgnoredWithoutVelocity() {
        let context = BatchContext()
        let called = Mutex(false)
        let result = shouldFetch(
            context,
            .down,
            .vertical,
            verticalRect(100),
            verticalSize(1000),
            verticalOffset(850),
            1,
            true,
            false,
            .zero,
            false
        ) { _, _ in
            called.withLock { $0 = true }
            return false
        }
        #expect(result) // remaining 50 <= trigger 100
        #expect(!called.withLock { $0 })
    }

    // new: ASDisplayShouldFetchBatchForContext — horizontal velocity is used for horizontal scrolling
    @Test func delegateUsesHorizontalVelocity() {
        let context = BatchContext()
        let times = Mutex<[TimeInterval]>([])
        _ = shouldFetch(
            context,
            .right,
            .horizontal,
            horizontalRect(100),
            horizontalSize(1000),
            horizontalOffset(100),
            1,
            true,
            false,
            CGPoint(x: 4, y: 99),
            false
        ) { time, hint in
            times.withLock { $0.append(time) }
            return hint
        }
        // remaining = 1000 - 100 - 100 = 800; 800 / 4000 = 0.2
        #expect(times.withLock { $0 } == [0.2])
    }
}
