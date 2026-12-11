import CoreGraphics
import Foundation
@testable import KimeData
import KimeLayout
import Testing

private final class DelegateA {}
private final class DelegateB {}

private func context(
    viewport: CGSize = CGSize(width: 100, height: 200),
    offset: CGPoint = .zero,
    directions: ScrollDirection = .vertical,
    elements: TestMap,
    delegate: ObjectIdentifier? = ObjectIdentifier(DelegateA.self),
    info: (any Hashable & Sendable)? = nil
) -> CollectionLayoutContext<String> {
    CollectionLayoutContext(
        viewportSize: viewport,
        initialContentOffset: offset,
        scrollableDirections: directions,
        elements: elements,
        layoutDelegateID: delegate,
        additionalInfo: info
    )
}

/// Upstream has no tests for ASCollectionLayoutContext / ASCollectionLayoutDefines; expected values
/// follow ASCollectionLayoutContext.mm and ASCollectionLayoutDefines.mm.
@Suite struct CollectionLayoutContextTests {
    // new: -isEqualToContext: ignores the initial content offset
    @Test func equalityIgnoresInitialContentOffset() {
        let map = TestMap(sections: makeSections(1), items: makeItems([2]), supplementaryElements: [:])
        let a = context(offset: .zero, elements: map, info: "x")
        let b = context(offset: CGPoint(x: 0, y: 300), elements: map, info: "x")
        #expect(a == b)
        #expect(a.hashValue == b.hashValue)
    }

    // new: -isEqualToContext: compares every other field
    @Test func equalityComparesFields() {
        let map = TestMap(sections: makeSections(1), items: makeItems([2]), supplementaryElements: [:])
        let base = context(elements: map, info: 1)
        #expect(base != context(viewport: CGSize(width: 101, height: 200), elements: map, info: 1))
        #expect(base != context(directions: .horizontal, elements: map, info: 1))
        #expect(base != context(elements: map, delegate: ObjectIdentifier(DelegateB.self), info: 1))
        #expect(base != context(elements: map, delegate: nil, info: 1))
        #expect(base != context(elements: map, info: 2))
        #expect(base != context(elements: map, info: "1"))
        #expect(base != context(elements: map, info: nil))
        #expect(context(elements: map) == context(elements: map))
    }

    // new: -isEqualToContext: compares element maps by identity — equal content is not enough
    @Test func equalityUsesElementMapIdentity() {
        let sections = makeSections(1)
        let items = makeItems([2])
        let first = TestMap(sections: sections, items: items, supplementaryElements: [:])
        let second = TestMap(sections: sections, items: items, supplementaryElements: [:])
        #expect(context(elements: first) != context(elements: second))
        let copy = first
        #expect(context(elements: first) == context(elements: copy))
    }

    // new: ASSizeRangeForCollectionLayoutThatFitsViewportSize
    @Test func sizeRangeFittingViewport() {
        let viewport = CGSize(width: 100, height: 200)
        let infinity = CGFloat.infinity
        #expect(SizeRange.fitting(viewportSize: viewport, scrollableDirections: .vertical)
            == SizeRange(min: CGSize(width: 100, height: 0), max: CGSize(width: 100, height: infinity)))
        #expect(SizeRange.fitting(viewportSize: viewport, scrollableDirections: .horizontal)
            == SizeRange(min: CGSize(width: 0, height: 200), max: CGSize(width: infinity, height: 200)))
        #expect(SizeRange.fitting(viewportSize: viewport, scrollableDirections: [])
            == SizeRange(min: viewport, max: viewport))
        #expect(SizeRange.fitting(viewportSize: viewport, scrollableDirections: [.vertical, .horizontal])
            == .unconstrained)
        #expect(SizeRange.unconstrained == SizeRange(min: .zero, max: CGSize(width: infinity, height: infinity)))
    }
}
