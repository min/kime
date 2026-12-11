import CoreGraphics
import Foundation
@testable import KimeData
import Testing

// Upstream has no tests for ASElementMap; expected values follow Source/Details/ASElementMap.{h,mm}.

/// Two sections of 2 and 3 items, with a "header" for each section and a "footer" for section 1.
struct ElementMapFixture {
    let sections = makeSections(2)
    let items = makeItems([2, 3])
    let headers = [
        TestElement(supplementaryElementKind: "header", payload: "h0"),
        TestElement(supplementaryElementKind: "header", payload: "h1"),
    ]
    let footer = TestElement(supplementaryElementKind: "footer", payload: "f1")

    var supplementaries: TestMap.SupplementaryElements {
        [
            "header": [IndexPath(index: 0): headers[0], IndexPath(index: 1): headers[1]],
            "footer": [ip(1, 0): footer],
        ]
    }

    var map: TestMap {
        TestMap(sections: sections, items: items, supplementaryElements: supplementaries)
    }
}

@Suite struct ElementMapTests {
    // new: -init is the empty map
    @Test func emptyMap() {
        let map = TestMap()
        #expect(map.count == 0)
        #expect(map.sectionCount == 0)
        #expect(map.itemIndexPaths.isEmpty)
        #expect(map.itemElements.isEmpty)
        #expect(map.supplementaryElementKinds.isEmpty)
        #expect(Array(map).isEmpty)
    }

    // new: -count, -numberOfSections, -numberOfItemsInSection:, -supplementaryElementKinds
    @Test func counts() {
        let map = ElementMapFixture().map
        #expect(map.count == 8)
        #expect(map.sectionCount == 2)
        #expect(map.itemCount(section: 0) == 2)
        #expect(map.itemCount(section: 1) == 3)
        #expect(Set(map.supplementaryElementKinds) == ["header", "footer"])
    }

    // new: -numberOfItemsInSection: returns 0 out of bounds
    @Test func numberOfItemsOutOfBounds() {
        let map = ElementMapFixture().map
        #expect(map.itemCount(section: 2) == 0)
        #expect(map.itemCount(section: -1) == 0)
    }

    // new: -contextForSection:
    @Test func contextForSection() {
        let map = ElementMapFixture().map
        #expect(map.sectionContext(section: 1)?.sectionName == "section 1")
        #expect(map.sectionContext(section: 2) == nil)
        let noContext = TestMap(sections: [Section(sectionID: 9)], items: [[]], supplementaryElements: [:])
        #expect(noContext.sectionContext(section: 0) == nil)
    }

    // new: -itemIndexPaths / -itemElements in ascending order
    @Test func itemIndexPathsAndElements() {
        let fixture = ElementMapFixture()
        let map = fixture.map
        #expect(map.itemIndexPaths == [ip(0, 0), ip(0, 1), ip(1, 0), ip(1, 1), ip(1, 2)])
        #expect(map.itemElements.map(\.payload) == ["s0i0", "s0i1", "s1i0", "s1i1", "s1i2"])
    }

    // new: -indexPathForElement: / -indexPathForElementIfCell:
    @Test func indexPathForElement() {
        let fixture = ElementMapFixture()
        let map = fixture.map
        #expect(map.indexPath(element: fixture.items[1][2]) == ip(1, 2))
        #expect(map.indexPath(element: fixture.headers[1]) == IndexPath(index: 1))
        #expect(map.indexPath(element: fixture.footer) == ip(1, 0))
        #expect(map.indexPath(cell: fixture.items[0][1]) == ip(0, 1))
        #expect(map.indexPath(cell: fixture.footer) == nil)
        #expect(map.indexPath(element: TestElement(payload: "stranger")) == nil)
    }

    // new: lookups use element identity, not payload
    @Test func lookupUsesIdentity() {
        let fixture = ElementMapFixture()
        let lookalike = TestElement(payload: fixture.items[0][0].payload)
        #expect(fixture.map.indexPath(element: lookalike) == nil)
        let sameID = TestElement(id: fixture.items[0][0].id, payload: "renamed")
        #expect(fixture.map.indexPath(element: sameID) == ip(0, 0))
    }

    // new: -elementForItemAtIndexPath:
    @Test func elementForItem() {
        let fixture = ElementMapFixture()
        let map = fixture.map
        #expect(map.element(indexPath: ip(1, 1)) == fixture.items[1][1])
        #expect(map.element(indexPath: ip(1, 3)) == nil)
        #expect(map.element(indexPath: ip(2, 0)) == nil)
        #expect(map.element(indexPath: ip(0, -1)) == nil)
    }

    // new: -supplementaryElementOfKind:atIndexPath:
    @Test func supplementaryElement() {
        let fixture = ElementMapFixture()
        let map = fixture.map
        #expect(map.supplementaryElement(kind: "footer", indexPath: ip(1, 0)) == fixture.footer)
        #expect(map.supplementaryElement(kind: "footer", indexPath: ip(0, 0)) == nil)
        #expect(map.supplementaryElement(kind: "badge", indexPath: ip(1, 0)) == nil)
    }

    // new: -elementForLayoutAttributes: regards only category, kind and index path
    @Test func elementForLayoutAttributes() {
        let fixture = ElementMapFixture()
        let map = fixture.map
        let frame = CGRect(x: 5, y: 5, width: 10, height: 10)
        #expect(map.element(attributes: .cell(indexPath: ip(0, 1), frame: frame)) == fixture.items[0][1])
        #expect(map.element(attributes: .supplementary(kind: "footer", indexPath: ip(1, 0), frame: .zero)) == fixture
            .footer)
        let decoration = LayoutAttributes(
            frame: frame,
            indexPath: ip(0, 0),
            category: .decorationView,
            representedElementKind: "header"
        )
        #expect(map.element(attributes: decoration) == nil)
        #expect(map.element(attributes: .cell(indexPath: ip(5, 5), frame: frame)) == nil)
    }

    // new: -convertIndexPath:fromMap: and -convertSection:fromMap: across an update that inserts a section in front
    @Test func convertBetweenMaps() {
        let fixture = ElementMapFixture()
        let old = fixture.map
        let inserted = Section(sectionID: 99)
        let new = TestMap(
            sections: [inserted] + fixture.sections,
            items: [[TestElement(payload: "new")]] + fixture.items,
            supplementaryElements: [:]
        )
        #expect(new.convert(indexPath: ip(1, 2), source: old) == ip(2, 2))
        #expect(new.convert(indexPath: IndexPath(index: 0), source: old) == IndexPath(index: 1))
        #expect(new.convert(section: 1, source: old) == 2)
        #expect(old.convert(section: 0, source: new) == nil) // inserted section is not in old
        #expect(old.convert(indexPath: ip(0, 0), source: new) == nil) // inserted item is not in old
        #expect(new.convert(section: 7, source: old) == nil) // out of bounds in source
        #expect(new.convert(indexPath: ip(9, 9), source: old) == nil)
        #expect(old.convert(indexPath: IndexPath(index: 0), source: new) == nil)
    }

    // new: -smallDescription (format from the header comment)
    @Test func smallDescription() {
        #expect(ElementMapFixture().map.smallDescription == "{ itemCounts = [ <S0: 2> <S1: 3> ] }")
    }

    // new: NSFastEnumeration yields every element
    @Test func iteratesAllElements() {
        let fixture = ElementMapFixture()
        let expected = Set(fixture.items.flatMap(\.self) + fixture.headers + [fixture.footer])
        #expect(Set(fixture.map) == expected)
        #expect(Array(fixture.map).count == 8)
    }

    // new: -copyWithZone: returns self — copies share a version; a new map gets a new one
    @Test func versions() {
        let fixture = ElementMapFixture()
        let map = fixture.map
        let copy = map
        #expect(copy.version == map.version)
        #expect(fixture.map.version != map.version)
        #expect(map.mutableCopy().snapshot().version != map.version)
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: -initWithSections:items:supplementaryElements: asserts items.count == sections.count
        @Test func mismatchedSectionCountTraps() async {
            await #expect(processExitsWith: .failure) {
                _ = ElementMap<String>(sections: makeSections(2), items: [[]], supplementaryElements: [:])
            }
        }
    #endif

    // new: maps are Sendable snapshots readable from many tasks at once
    @Test func concurrentReads() async {
        let fixture = ElementMapFixture()
        let map = fixture.map
        let target = fixture.items[1][2]
        await withTaskGroup(of: IndexPath?.self) { group in
            for _ in 0..<50 {
                group.addTask { map.indexPath(element: target) }
            }
            for await result in group {
                #expect(result == ip(1, 2))
            }
        }
    }
}
