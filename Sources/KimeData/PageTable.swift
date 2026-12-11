import CoreGraphics
import Foundation

/// The x and y position of a page in a grid of equally sized pages (upstream `ASPageCoordinate`).
///
/// Upstream packed both values into one `uintptr_t` (offset by one so it could be a map key);
/// Kime stores them as fields.
package struct PageCoordinate: Hashable, Sendable {
    package let x: UInt16
    package let y: UInt16

    /// - Precondition: both values are less than 65,535 (upstream `ASPageCoordinateMake`).
    package init(x: UInt16, y: UInt16) {
        precondition(x < UInt16.max, "x coordinate must be less than 65,535")
        precondition(y < UInt16.max, "y coordinate must be less than 65,535")
        self.x = x
        self.y = y
    }

    /// The page that contains `point`. A point on a page's minimum x or y edge is inside it.
    /// Negative coordinates are treated as 0 (upstream `ASPageCoordinateForPageThatContainsPoint`).
    ///
    /// Upstream truncated the page index to `uint16_t` (undefined for out-of-range values); here it is
    /// clamped to the largest valid coordinate, 65,534.
    package init(containing point: CGPoint, pageSize: CGSize) {
        self.init(x: Self.pageIndex(point.x, pageSize.width), y: Self.pageIndex(point.y, pageSize.height))
    }

    private static func pageIndex(_ position: CGFloat, _ pageLength: CGFloat) -> UInt16 {
        let index = (max(0, position) / pageLength).rounded(.towardZero)
        guard index.isFinite else { return index.isNaN ? 0 : UInt16.max - 1 }
        return UInt16(min(index, CGFloat(UInt16.max - 1)))
    }

    /// The rect of this page (upstream `ASPageCoordinateGetPageRect`).
    package func pageRect(pageSize: CGSize) -> CGRect {
        CGRect(
            x: CGFloat(x) * pageSize.width,
            y: CGFloat(y) * pageSize.height,
            width: pageSize.width,
            height: pageSize.height
        )
    }

    /// The pages that intersect `rect`, after clipping it to a content rect at the origin with
    /// `contentSize`. Ordered by x, then y. Empty if the clipped rect is null or empty
    /// (upstream `ASPageCoordinatesForPagesThatIntersectRect`).
    ///
    /// Also empty when `pageSize` is empty (upstream divided by zero).
    package static func pages(intersecting rect: CGRect, contentSize: CGSize, pageSize: CGSize) -> [PageCoordinate] {
        guard pageSize.width > 0, pageSize.height > 0 else { return [] }
        let contentRect = CGRect(origin: .zero, size: contentSize)
        // Make sure the rect is within the content rect.
        let clipped = rect.intersection(contentRect)
        guard !clipped.isNull, !clipped.isEmpty else { return [] }

        let minPage = PageCoordinate(containing: CGPoint(x: clipped.minX, y: clipped.minY), pageSize: pageSize)
        let maxPage = PageCoordinate(containing: CGPoint(x: clipped.maxX, y: clipped.maxY), pageSize: pageSize)
        if minPage == maxPage {
            return [minPage]
        }
        var result: [PageCoordinate] = []
        result.reserveCapacity((Int(maxPage.x) - Int(minPage.x) + 1) * (Int(maxPage.y) - Int(minPage.y) + 1))
        for x in minPage.x...maxPage.x {
            for y in minPage.y...maxPage.y {
                result.append(PageCoordinate(x: x, y: y))
            }
        }
        return result
    }
}

/// Values stored by page (upstream `ASPageTable`, an `NSMapTable` keyed by page coordinate).
///
/// Upstream's weak-valued variant has no counterpart: values are `Sendable` values.
package struct PageTable<Value: Sendable>: Sendable {
    private var storage: [PageCoordinate: Value]

    package init() {
        storage = [:]
    }

    /// The value for `page`, or `nil`.
    package subscript(page: PageCoordinate) -> Value? {
        get { storage[page] }
        set { storage[page] = newValue }
    }

    package mutating func removeValue(forPage page: PageCoordinate) {
        storage.removeValue(forKey: page)
    }

    /// The number of pages with a value.
    package var count: Int {
        storage.count
    }

    package var isEmpty: Bool {
        storage.isEmpty
    }

    /// The pages with a value, in no particular order.
    package var pages: [PageCoordinate] {
        Array(storage.keys)
    }
}

package extension PageTable where Value == [LayoutAttributes] {
    /// Buckets `layoutAttributes` by the pages their frames intersect. An attribute spanning several
    /// pages is added to each; one outside the content rect to none. Order within a page follows the
    /// input (upstream `+pageTableWithLayoutAttributes:contentSize:pageSize:`).
    init(layoutAttributes: some Sequence<LayoutAttributes>, contentSize: CGSize, pageSize: CGSize) {
        self.init()
        for attributes in layoutAttributes {
            // The attributes may span several pages; register them with each.
            for page in PageCoordinate.pages(
                intersecting: attributes.frame,
                contentSize: contentSize,
                pageSize: pageSize
            ) {
                storage[page, default: []].append(attributes)
            }
        }
    }
}
