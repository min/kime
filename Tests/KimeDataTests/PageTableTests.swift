import CoreGraphics
import Foundation
@testable import KimeData
import Testing

private func page(_ x: UInt16, _ y: UInt16) -> PageCoordinate {
    PageCoordinate(x: x, y: y)
}

/// Upstream has no tests for ASPageTable; expected values follow Source/Details/ASPageTable.{h,mm}.
@Suite struct PageTableTests {
    private let pageSize = CGSize(width: 100, height: 100)

    // new: ASPageCoordinateMake / ASPageCoordinateGetX / ASPageCoordinateGetY
    @Test func coordinateComponents() {
        let coordinate = page(3, 7)
        #expect(coordinate.x == 3)
        #expect(coordinate.y == 7)
        #expect(page(65534, 0).x == 65534)
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: ASPageCoordinateMake asserts both values are below 65,535
        @Test func coordinateAtLimitTraps() async {
            await #expect(processExitsWith: .failure) {
                _ = PageCoordinate(x: UInt16.max, y: 0)
            }
            await #expect(processExitsWith: .failure) {
                _ = PageCoordinate(x: 0, y: UInt16.max)
            }
        }
    #endif

    // new: ASPageCoordinateForPageThatContainsPoint
    @Test func pageContainingPoint() {
        #expect(PageCoordinate(containing: CGPoint(x: 250, y: 99), pageSize: pageSize) == page(2, 0))
        #expect(PageCoordinate(containing: CGPoint(x: 0, y: 0), pageSize: pageSize) == page(0, 0))
        // On the minimum edge counts as inside.
        #expect(PageCoordinate(containing: CGPoint(x: 100, y: 200), pageSize: pageSize) == page(1, 2))
        // Negative coordinates are corrected to 0.
        #expect(PageCoordinate(containing: CGPoint(x: -5, y: -500), pageSize: pageSize) == page(0, 0))
        #expect(PageCoordinate(containing: CGPoint(x: 30, y: 30), pageSize: CGSize(width: 20, height: 40)) == page(
            1,
            0
        ))
    }

    // new: ASPageCoordinateGetPageRect
    @Test func pageRect() {
        #expect(page(2, 1).pageRect(pageSize: CGSize(width: 100, height: 50)) == CGRect(
            x: 200,
            y: 50,
            width: 100,
            height: 50
        ))
        #expect(page(0, 0).pageRect(pageSize: pageSize) == CGRect(x: 0, y: 0, width: 100, height: 100))
    }

    // new: ASPageCoordinatesForPagesThatIntersectRect, ordered by x then y
    @Test func pagesIntersectingRect() {
        let content = CGSize(width: 300, height: 300)
        #expect(PageCoordinate.pages(
            intersecting: CGRect(x: 50, y: 50, width: 100, height: 100),
            contentSize: content,
            pageSize: pageSize
        )
            == [page(0, 0), page(0, 1), page(1, 0), page(1, 1)])
        #expect(PageCoordinate.pages(
            intersecting: CGRect(x: 110, y: 10, width: 20, height: 20),
            contentSize: content,
            pageSize: pageSize
        )
            == [page(1, 0)])
        #expect(PageCoordinate.pages(
            intersecting: CGRect(x: 10, y: 10, width: 20, height: 250),
            contentSize: content,
            pageSize: pageSize
        )
            == [page(0, 0), page(0, 1), page(0, 2)])
    }

    // new: ASPageCoordinatesForPagesThatIntersectRect clips to the content rect; the max page comes
    // from the clipped rect's max x/y, which can be the page just past the content
    @Test func pagesIntersectingClippedRect() {
        let content = CGSize(width: 300, height: 300)
        #expect(PageCoordinate.pages(
            intersecting: CGRect(x: 250, y: 250, width: 500, height: 500),
            contentSize: content,
            pageSize: pageSize
        )
            == [page(2, 2), page(2, 3), page(3, 2), page(3, 3)])
    }

    // new: ASPageCoordinatesForPagesThatIntersectRect returns nothing for null or empty intersections
    @Test func pagesIntersectingNothing() {
        let content = CGSize(width: 300, height: 300)
        #expect(PageCoordinate.pages(
            intersecting: CGRect(x: 400, y: 0, width: 50, height: 50),
            contentSize: content,
            pageSize: pageSize
        ).isEmpty)
        #expect(PageCoordinate.pages(
            intersecting: CGRect(x: 10, y: 10, width: 0, height: 50),
            contentSize: content,
            pageSize: pageSize
        ).isEmpty)
        #expect(PageCoordinate.pages(
            intersecting: CGRect(x: 10, y: 10, width: 50, height: 50),
            contentSize: .zero,
            pageSize: pageSize
        ).isEmpty)
        #expect(PageCoordinate.pages(intersecting: .null, contentSize: content, pageSize: pageSize).isEmpty)
    }

    // new: -objectForPage: / -setObject:forPage: / -removeObjectForPage:
    @Test func storage() {
        var table = PageTable<String>()
        #expect(table.isEmpty)
        #expect(table[page(1, 2)] == nil)
        table[page(1, 2)] = "a"
        table[page(0, 0)] = "b"
        #expect(table[page(1, 2)] == "a")
        #expect(table.count == 2)
        #expect(Set(table.pages) == [page(1, 2), page(0, 0)])
        table[page(1, 2)] = "c"
        #expect(table[page(1, 2)] == "c")
        table.removeValue(forPage: page(1, 2))
        #expect(table[page(1, 2)] == nil)
        table[page(0, 0)] = nil
        #expect(table.isEmpty)
        table.removeValue(forPage: page(9, 9)) // absent: no-op
    }

    // new: +pageTableWithLayoutAttributes:contentSize:pageSize: registers attributes on every page they touch
    @Test func layoutAttributesTable() {
        let a = LayoutAttributes.cell(indexPath: ip(0, 0), frame: CGRect(x: 10, y: 10, width: 20, height: 20))
        let spanning = LayoutAttributes.cell(indexPath: ip(0, 1), frame: CGRect(x: 10, y: 90, width: 20, height: 20))
        let b = LayoutAttributes.supplementary(
            kind: "header",
            indexPath: ip(0, 0),
            frame: CGRect(x: 20, y: 20, width: 10, height: 10)
        )
        let outside = LayoutAttributes.cell(indexPath: ip(0, 2), frame: CGRect(x: 10, y: 500, width: 20, height: 20))
        let table = PageTable(
            layoutAttributes: [a, spanning, b, outside],
            contentSize: CGSize(width: 100, height: 200),
            pageSize: pageSize
        )
        #expect(table.count == 2)
        #expect(table[page(0, 0)] == [a, spanning, b])
        #expect(table[page(0, 1)] == [spanning])
    }
}
