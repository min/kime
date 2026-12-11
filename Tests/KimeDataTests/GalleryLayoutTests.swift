import CoreGraphics
import Foundation
@testable import KimeData
import Testing

private func galleryContext(
    itemCount: Int,
    viewport: CGSize,
    directions: ScrollDirection,
    info: GalleryLayoutInfo?
) -> (CollectionLayoutContext<String>, [TestElement]) {
    let items = makeItems([itemCount])
    let map = TestMap(sections: makeSections(1), items: items, supplementaryElements: [:])
    let context = CollectionLayoutContext(
        viewportSize: viewport,
        initialContentOffset: .zero,
        scrollableDirections: directions,
        elements: map,
        additionalInfo: info
    )
    return (context, items[0])
}

// Upstream has no tests for ASCollectionGalleryLayoutDelegate. Expected frames follow its
// +calculateLayoutWithContext:, a wrapping start-aligned ASStackLayoutSpec (in an ASInsetLayoutSpec)
// laid out within ASSizeRangeForCollectionLayoutThatFitsViewportSize.
@Suite struct GalleryLayoutTests {
    // new: vertical scrolling fills rows across the viewport width
    @Test func verticalRows() {
        let info = GalleryLayoutInfo(
            itemSize: CGSize(width: 30, height: 30),
            minimumLineSpacing: 10,
            minimumInteritemSpacing: 5
        )
        let (context, items) = galleryContext(
            itemCount: 7,
            viewport: CGSize(width: 100, height: 300),
            directions: .vertical,
            info: info
        )
        let state = GalleryLayout.calculateLayout(context: context)
        // 30 + 5 + 30 + 5 + 30 = 100 → three per row, three rows.
        #expect(state.contentSize == CGSize(width: 100, height: 110))
        for (i, item) in items.enumerated() {
            let expected = CGRect(x: CGFloat(i % 3) * 35, y: CGFloat(i / 3) * 40, width: 30, height: 30)
            #expect(state.layoutAttributes(element: item)?.frame == expected, "item \(i)")
            #expect(state.layoutAttributes(element: item)?.indexPath == ip(0, i))
        }
    }

    // new: section insets shrink the line and offset every item
    @Test func verticalRowsWithInsets() {
        let info = GalleryLayoutInfo(
            itemSize: CGSize(width: 30, height: 30),
            minimumLineSpacing: 10,
            minimumInteritemSpacing: 5,
            sectionInset: ContentInsets(top: 10, left: 5, bottom: 10, right: 5)
        )
        let (context, items) = galleryContext(
            itemCount: 4,
            viewport: CGSize(width: 100, height: 300),
            directions: .vertical,
            info: info
        )
        let state = GalleryLayout.calculateLayout(context: context)
        // 90pt available: two per row.
        #expect(state.contentSize == CGSize(width: 100, height: 90))
        for (i, item) in items.enumerated() {
            let expected = CGRect(x: 5 + CGFloat(i % 2) * 35, y: 10 + CGFloat(i / 2) * 40, width: 30, height: 30)
            #expect(state.layoutAttributes(element: item)?.frame == expected, "item \(i)")
        }
    }

    // new: horizontal scrolling fills columns down the viewport height
    @Test func horizontalColumns() {
        let info = GalleryLayoutInfo(
            itemSize: CGSize(width: 30, height: 30),
            minimumLineSpacing: 10,
            minimumInteritemSpacing: 5
        )
        let (context, items) = galleryContext(
            itemCount: 5,
            viewport: CGSize(width: 300, height: 100),
            directions: .horizontal,
            info: info
        )
        let state = GalleryLayout.calculateLayout(context: context)
        #expect(state.contentSize == CGSize(width: 70, height: 100))
        for (i, item) in items.enumerated() {
            let expected = CGRect(x: CGFloat(i / 3) * 40, y: CGFloat(i % 3) * 35, width: 30, height: 30)
            #expect(state.layoutAttributes(element: item)?.frame == expected, "item \(i)")
        }
    }

    // new: an item wider than the line still gets a line of its own
    @Test func oversizedItems() {
        let info = GalleryLayoutInfo(itemSize: CGSize(width: 150, height: 20))
        let (context, items) = galleryContext(
            itemCount: 2,
            viewport: CGSize(width: 100, height: 300),
            directions: .vertical,
            info: info
        )
        let state = GalleryLayout.calculateLayout(context: context)
        #expect(state.layoutAttributes(element: items[0])?.frame == CGRect(x: 0, y: 0, width: 150, height: 20))
        #expect(state.layoutAttributes(element: items[1])?.frame == CGRect(x: 0, y: 20, width: 150, height: 20))
    }

    // new: no info, a zero item size or no items give an empty layout (+initWithContext:)
    @Test func emptyLayouts() {
        let viewport = CGSize(width: 100, height: 300)
        let (noInfo, _) = galleryContext(itemCount: 3, viewport: viewport, directions: .vertical, info: nil)
        #expect(GalleryLayout.calculateLayout(context: noInfo).contentSize == .zero)
        #expect(GalleryLayout.calculateLayout(context: noInfo).allLayoutAttributes.isEmpty)
        let (zeroSize, _) = galleryContext(
            itemCount: 3,
            viewport: viewport,
            directions: .vertical,
            info: GalleryLayoutInfo(itemSize: .zero)
        )
        #expect(GalleryLayout.calculateLayout(context: zeroSize).allLayoutAttributes.isEmpty)
        let (noItems, _) = galleryContext(
            itemCount: 0,
            viewport: viewport,
            directions: .vertical,
            info: GalleryLayoutInfo(itemSize: CGSize(width: 10, height: 10))
        )
        #expect(GalleryLayout.calculateLayout(context: noItems).contentSize == .zero)
    }

    // new: the result is tied to the context it was calculated for
    @Test func stateKeepsContext() {
        let (context, _) = galleryContext(
            itemCount: 1,
            viewport: CGSize(width: 100, height: 300),
            directions: .vertical,
            info: GalleryLayoutInfo(itemSize: CGSize(width: 10, height: 10))
        )
        #expect(GalleryLayout.calculateLayout(context: context).context == context)
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: -initWithScrollableDirections: asserts exactly one of vertical or horizontal
        @Test func bothDirectionsTraps() async {
            await #expect(processExitsWith: .failure) {
                let items = makeItems([1])
                let map = ElementMap<String>(sections: makeSections(1), items: items, supplementaryElements: [:])
                let context = CollectionLayoutContext(
                    viewportSize: CGSize(width: 10, height: 10),
                    initialContentOffset: .zero,
                    scrollableDirections: [.vertical, .horizontal],
                    elements: map,
                    additionalInfo: GalleryLayoutInfo(itemSize: CGSize(width: 1, height: 1))
                )
                _ = GalleryLayout.calculateLayout(context: context)
            }
        }
    #endif
}
