import CoreGraphics
import Foundation
@testable import KimeData
import Testing

/// Upstream has no tests for ASCollectionLayout; expected values follow the pure parts of
/// Source/Private/ASCollectionLayout.mm.
@Suite struct CollectionLayoutMeasurementTests {
    // new: kASDefaultMeasureRangeTuningParameters / kASStaticScrollDirection
    @Test func constants() {
        #expect(CollectionLayoutMeasurement.defaultMeasureRangeTuningParameters == RangeTuningParameters(
            leadingBufferScreenfuls: 2,
            trailingBufferScreenfuls: 2
        ))
        #expect(CollectionLayoutMeasurement.staticScrollDirection == [.right, .down])
    }

    // new: the measure rect in +calculateLayoutWithContext: / -layoutAttributesForElementsInRect:
    @Test func measureRect() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 100)
        #expect(CollectionLayoutMeasurement.measureRect(for: rect, scrollableDirections: .vertical) == CGRect(
            x: 0,
            y: -200,
            width: 100,
            height: 500
        ))
        #expect(CollectionLayoutMeasurement.measureRect(for: rect, scrollableDirections: .horizontal) == CGRect(
            x: -200,
            y: 0,
            width: 500,
            height: 100
        ))
        #expect(CollectionLayoutMeasurement.measureRect(for: rect, scrollableDirections: []) == rect)
    }

    // new: +_viewportSizeForCollectionNode:scrollableDirections:
    @Test func viewportSize() {
        let bounds = CGSize(width: 320, height: 480)
        let inset = ContentInsets(top: 10, left: 5, bottom: 20, right: 15)
        #expect(CollectionLayoutMeasurement.viewportSize(
            boundsSize: bounds,
            contentInset: inset,
            scrollableDirections: .vertical
        ) == CGSize(width: 300, height: 480))
        #expect(CollectionLayoutMeasurement.viewportSize(
            boundsSize: bounds,
            contentInset: inset,
            scrollableDirections: .horizontal
        ) == CGSize(width: 320, height: 450))
        // Horizontal takes precedence when both scroll.
        #expect(CollectionLayoutMeasurement.viewportSize(
            boundsSize: bounds,
            contentInset: inset,
            scrollableDirections: [.horizontal, .vertical]
        ) == CGSize(width: 320, height: 450))
        #expect(CollectionLayoutMeasurement.viewportSize(
            boundsSize: bounds,
            contentInset: .zero,
            scrollableDirections: .vertical
        ) == bounds)
    }

    // new: +_measureElementsInRect:blockingRect:layout: steps 1–3 split attributes into blocking and non-blocking
    @Test func elementsToMeasure() {
        let fixture = LayoutStateFixture()
        let state = fixture.state()
        // Outer y ∈ [100, 500): items 1–4. Blocking y ∈ [150, 250): items 1 and 2.
        let split = CollectionLayoutMeasurement.elementsToMeasure(
            in: CGRect(x: 0, y: 100, width: 100, height: 400),
            blockingRect: CGRect(x: 0, y: 150, width: 100, height: 100),
            layout: state
        )
        #expect(Set(split.blocking) == [fixture.cell(1), fixture.cell(2)])
        #expect(Set(split.nonBlocking) == [fixture.cell(3), fixture.cell(4)])
        #expect(split.blocking.count == 2)
        #expect(split.nonBlocking.count == 2)

        // They were taken out of the layout: asking again yields nothing for them.
        let again = CollectionLayoutMeasurement.elementsToMeasure(
            in: CGRect(x: 0, y: 100, width: 100, height: 400),
            blockingRect: .zero,
            layout: state
        )
        #expect(again.blocking.isEmpty)
        #expect(again.nonBlocking.isEmpty)
    }

    // new: with an empty blocking rect everything is non-blocking
    @Test func elementsToMeasureWithoutBlockingRect() {
        let fixture = LayoutStateFixture()
        let split = CollectionLayoutMeasurement.elementsToMeasure(
            in: CGRect(x: 0, y: 0, width: 100, height: 200),
            blockingRect: .zero,
            layout: fixture.state()
        )
        #expect(split.blocking.isEmpty)
        #expect(Set(split.nonBlocking) == [fixture.headerAttributes, fixture.cell(0), fixture.cell(1)])
    }

    // new: +_measureElementsInRect:… bails on an empty rect, a blocking rect outside the rect, or nothing unmeasured
    @Test func elementsToMeasureBailsOut() {
        let fixture = LayoutStateFixture()
        let state = fixture.state()
        let empty = CollectionLayoutMeasurement.elementsToMeasure(in: .zero, blockingRect: .zero, layout: state)
        #expect(empty.blocking.isEmpty && empty.nonBlocking.isEmpty)
        let outside = CollectionLayoutMeasurement.elementsToMeasure(
            in: CGRect(x: 0, y: 0, width: 100, height: 100),
            blockingRect: CGRect(x: 0, y: 50, width: 100, height: 100),
            layout: state
        )
        #expect(outside.blocking.isEmpty && outside.nonBlocking.isEmpty)
        let measured = CollectionLayoutMeasurement.elementsToMeasure(
            in: CGRect(x: 0, y: 0, width: 100, height: 1000),
            blockingRect: .zero,
            layout: fixture.state { _, _ in true }
        )
        #expect(measured.blocking.isEmpty && measured.nonBlocking.isEmpty)
    }

    // new: +_measureElementsInRect:… clips both rects to the content rect first
    @Test func elementsToMeasureClipsToContent() {
        let fixture = LayoutStateFixture()
        let split = CollectionLayoutMeasurement.elementsToMeasure(
            in: CGRect(x: 0, y: 800, width: 100, height: 800),
            blockingRect: CGRect(x: 0, y: 950, width: 100, height: 400),
            layout: fixture.state()
        )
        #expect(Set(split.blocking) == [fixture.cell(9)])
        #expect(Set(split.nonBlocking) == [fixture.cell(8)])
    }
}
