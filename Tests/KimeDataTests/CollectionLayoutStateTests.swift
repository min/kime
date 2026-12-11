import CoreGraphics
import Foundation
@testable import KimeData
import Testing

/// One section of 10 items, 80pt tall every 100pt from y = 10, a header at the top; viewport 100×100,
/// content 100×1000.
struct LayoutStateFixture {
    let items = makeItems([10])
    let header = TestElement(supplementaryElementKind: "header", payload: "header")
    let viewport = CGSize(width: 100, height: 100)
    let contentSize = CGSize(width: 100, height: 1000)

    var map: TestMap {
        TestMap(sections: makeSections(1), items: items, supplementaryElements: ["header": [ip(0, 0): header]])
    }

    func frame(_ i: Int) -> CGRect {
        CGRect(x: 0, y: CGFloat(i) * 100 + 10, width: 100, height: 80)
    }

    let headerFrame = CGRect(x: 0, y: 0, width: 100, height: 10)

    func context(_ map: TestMap) -> CollectionLayoutContext<String> {
        CollectionLayoutContext(
            viewportSize: viewport,
            initialContentOffset: .zero,
            scrollableDirections: .vertical,
            elements: map
        )
    }

    func state(isMeasured: (ElementID, LayoutAttributes) -> Bool = { _, _ in false }) -> CollectionLayoutState<String> {
        let map = map
        var frames: [(element: TestElement, frame: CGRect)] = (0..<10).map { (items[0][$0], frame($0)) }
        frames.append((header, headerFrame))
        return CollectionLayoutState(
            context: context(map),
            contentSize: contentSize,
            frames: frames,
            isMeasured: isMeasured
        )
    }

    func cell(_ i: Int) -> LayoutAttributes {
        .cell(indexPath: ip(0, i), frame: frame(i))
    }

    var headerAttributes: LayoutAttributes {
        .supplementary(kind: "header", indexPath: ip(0, 0), frame: headerFrame)
    }
}

/// Upstream has no tests for ASCollectionLayoutState; expected values follow ASCollectionLayoutState.mm.
@Suite struct CollectionLayoutStateTests {
    // new: -initWithContext: is empty with zero content size
    @Test func emptyState() {
        let fixture = LayoutStateFixture()
        let state = CollectionLayoutState(context: fixture.context(fixture.map))
        #expect(state.contentSize == .zero)
        #expect(state.allLayoutAttributes.isEmpty)
        #expect(state.layoutAttributes(rect: CGRect(x: 0, y: 0, width: 100, height: 100)).isEmpty)
        #expect(state.layoutAttributes(indexPath: ip(0, 0)) == nil)
    }

    // new: -initWithContext:layout:getElementBlock: — attributes take index path and kind from the element map
    @Test func attributesFromFrames() {
        let fixture = LayoutStateFixture()
        let state = fixture.state()
        #expect(state.contentSize == fixture.contentSize)
        #expect(state.allLayoutAttributes.count == 11)
        #expect(state.layoutAttributes(indexPath: ip(0, 3)) == fixture.cell(3))
        #expect(state.layoutAttributes(supplementaryKind: "header", indexPath: ip(0, 0)) == fixture
            .headerAttributes)
        #expect(state.layoutAttributes(element: fixture.items[0][9]) == fixture.cell(9))
        #expect(state.layoutAttributes(indexPath: ip(0, 10)) == nil)
        #expect(state.layoutAttributes(supplementaryKind: "footer", indexPath: ip(0, 0)) == nil)
        #expect(state.layoutAttributes(element: TestElement(payload: "stranger")) == nil)
    }

    // new: frames for elements that are not in the context's map are skipped
    @Test func framesForUnknownElementsAreSkipped() {
        let fixture = LayoutStateFixture()
        let stranger = TestElement(payload: "stranger")
        let state = CollectionLayoutState(
            context: fixture.context(fixture.map),
            contentSize: fixture.contentSize,
            frames: [(fixture.items[0][0], fixture.frame(0)), (stranger, fixture.frame(1))]
        )
        #expect(state.allLayoutAttributes == [fixture.cell(0)])
    }

    // new: -layoutAttributesForElementsInRect: returns the intersecting attributes once each
    @Test func attributesInRect() {
        let fixture = LayoutStateFixture()
        let state = fixture.state()
        // y ∈ [150, 350): items 1 (110–190), 2 and 3 (310–390), from three pages.
        let found = state.layoutAttributes(rect: CGRect(x: 0, y: 150, width: 100, height: 200))
        #expect(found.count == 3)
        #expect(Set(found) == [fixture.cell(1), fixture.cell(2), fixture.cell(3)])
        // A rect covering a whole page returns all of that page's attributes.
        let firstPage = state.layoutAttributes(rect: CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(Set(firstPage) == [fixture.headerAttributes, fixture.cell(0)])
    }

    // new: -layoutAttributesForElementsInRect: outside the content returns nothing
    @Test func attributesOutsideContent() {
        let state = LayoutStateFixture().state()
        #expect(state.layoutAttributes(rect: CGRect(x: 0, y: 2000, width: 100, height: 100)).isEmpty)
        #expect(state.layoutAttributes(rect: CGRect(x: 0, y: 0, width: 0, height: 0)).isEmpty)
    }

    // new: -getAndRemoveUnmeasuredLayoutAttributesPageTableInRect: removes what it returns
    @Test func takeUnmeasuredAttributes() {
        let fixture = LayoutStateFixture()
        let state = fixture.state()
        let rect = CGRect(x: 0, y: 150, width: 100, height: 200)
        let taken = state.takeUnmeasuredLayoutAttributes(in: rect)
        #expect(taken != nil)
        let attributes = Set(taken?.pages.flatMap { taken?[$0] ?? [] } ?? [])
        #expect(attributes == [fixture.cell(1), fixture.cell(2), fixture.cell(3)])
        #expect(state.takeUnmeasuredLayoutAttributes(in: rect) == nil)
        // Others are still there.
        let rest = state.takeUnmeasuredLayoutAttributes(in: CGRect(x: 0, y: 0, width: 100, height: 1000))
        let restAttributes = Set(rest?.pages.flatMap { rest?[$0] ?? [] } ?? [])
        #expect(restAttributes.contains(fixture.cell(0)))
        #expect(restAttributes.contains(fixture.headerAttributes))
        #expect(!restAttributes.contains(fixture.cell(2)))
    }

    // new: -_unmeasuredLayoutAttributesTableFromTable: only tracks elements whose node is not measured
    @Test func measuredElementsAreNotTracked() {
        let fixture = LayoutStateFixture()
        let measured = Set([fixture.items[0][1].id, fixture.items[0][2].id])
        let state = fixture.state { id, _ in measured.contains(id) }
        let taken = state.takeUnmeasuredLayoutAttributes(in: CGRect(x: 0, y: 150, width: 100, height: 200))
        let attributes = Set(taken?.pages.flatMap { taken?[$0] ?? [] } ?? [])
        #expect(attributes == [fixture.cell(3)])

        let allMeasured = fixture.state { _, _ in true }
        #expect(allMeasured.takeUnmeasuredLayoutAttributes(in: CGRect(x: 0, y: 0, width: 100, height: 1000)) == nil)
    }

    // new: -getAndRemoveUnmeasuredLayoutAttributesPageTableInRect: bails on empty inputs
    @Test func takeUnmeasuredWithEmptyInputs() {
        let fixture = LayoutStateFixture()
        let state = fixture.state()
        #expect(state.takeUnmeasuredLayoutAttributes(in: .zero) == nil)
        #expect(state.takeUnmeasuredLayoutAttributes(in: .null) == nil)
        let zeroViewport = CollectionLayoutState(
            context: CollectionLayoutContext(
                viewportSize: .zero,
                initialContentOffset: .zero,
                scrollableDirections: .vertical,
                elements: fixture.map
            ),
            contentSize: fixture.contentSize,
            layoutAttributes: [fixture.items[0][0].id: fixture.cell(0)]
        )
        #expect(zeroViewport.takeUnmeasuredLayoutAttributes(in: CGRect(x: 0, y: 0, width: 100, height: 100)) == nil)
    }

    // new: the unmeasured table is taken atomically — concurrent takers never get the same attributes
    @Test func concurrentTakesAreDisjoint() async {
        let fixture = LayoutStateFixture()
        let state = fixture.state()
        let everything = CGRect(x: 0, y: 0, width: 100, height: 1000)
        let results = await withTaskGroup(of: [LayoutAttributes].self) { group in
            for _ in 0..<8 {
                group.addTask {
                    let table = state.takeUnmeasuredLayoutAttributes(in: everything)
                    return table?.pages.flatMap { table?[$0] ?? [] } ?? []
                }
            }
            var all: [[LayoutAttributes]] = []
            for await result in group {
                all.append(result)
            }
            return all
        }
        #expect(results.count(where: { !$0.isEmpty }) == 1)
        #expect(Set(results.flatMap(\.self)).count == 11)
    }

    // new: -layoutAttributesForElementsInRect: uses a set, so an element spanning pages is returned once
    @Test func spanningElementReturnedOnce() {
        let fixture = LayoutStateFixture()
        let tall = fixture.items[0][0]
        let tallFrame = CGRect(x: 0, y: 50, width: 100, height: 300)
        let state = CollectionLayoutState(
            context: fixture.context(fixture.map),
            contentSize: fixture.contentSize,
            frames: [(tall, tallFrame)]
        )
        let found = state.layoutAttributes(rect: CGRect(x: 0, y: 0, width: 100, height: 400))
        #expect(found == [.cell(indexPath: ip(0, 0), frame: tallFrame)])
    }
}
