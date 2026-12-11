import Foundation
@testable import KimeData
import Testing

/// Upstream has no tests for ASMutableElementMap; expected values follow Source/Private/ASMutableElementMap.mm.
@Suite struct MutableElementMapTests {
    // new: -[ASElementMap mutableCopyWithZone:] / -[ASMutableElementMap copyWithZone:] round trip
    @Test func roundTrip() {
        let fixture = ElementMapFixture()
        let map = fixture.map.mutableCopy().snapshot()
        #expect(map.count == 8)
        #expect(map.itemElements == fixture.map.itemElements)
        #expect(map.supplementaryElement(kind: "footer", indexPath: ip(1, 0)) == fixture.footer)
        #expect(map.sectionContext(section: 0)?.sectionName == "section 0")
    }

    // new: -insertSection:atIndex:, -removeSectionsAtIndexes:, -removeAllSections touch section metadata only
    @Test func sectionMetadataEdits() {
        let fixture = ElementMapFixture()
        var mutable = fixture.map.mutableCopy()
        mutable.insertSection(Section(sectionID: 50, context: TestSectionContext("inserted")), at: 0)
        #expect(mutable.sections.map(\.sectionID) == [50, 0, 1])
        #expect(mutable.sectionsOfItems.count == 2)
        mutable.removeSections(at: [1])
        #expect(mutable.sections.map(\.sectionID) == [50, 1])
        mutable.removeAllSections()
        #expect(mutable.sections.isEmpty)
        #expect(mutable.sectionsOfItems.count == 2)
    }

    // new: -removeItemsAtIndexPaths: (descending index paths)
    @Test func removeItems() {
        let fixture = ElementMapFixture()
        var mutable = fixture.map.mutableCopy()
        mutable.removeItems(at: [ip(1, 2), ip(1, 0), ip(0, 0)])
        let map = mutable.snapshot()
        #expect(map.itemElements.map(\.payload) == ["s0i1", "s1i1"])
        #expect(map.indexPath(element: fixture.items[1][1]) == ip(1, 0))
        #expect(map.indexPath(element: fixture.items[1][2]) == nil)
    }

    // new: -removeSectionsOfItems: / -insertEmptySectionsOfItemsAtIndexes:
    @Test func sectionsOfItemsEdits() {
        let fixture = ElementMapFixture()
        var mutable = fixture.map.mutableCopy()
        mutable.removeSectionsOfItems([0])
        #expect(mutable.sectionsOfItems.map { $0.map(\.payload) } == [["s1i0", "s1i1", "s1i2"]])
        mutable.insertEmptySectionsOfItems(at: [0, 2])
        #expect(mutable.sectionsOfItems.map(\.count) == [0, 3, 0])
    }

    // new: -insertElement:atIndexPath: inserts items into their section and stores supplementaries by kind
    @Test func insertElements() {
        let fixture = ElementMapFixture()
        var mutable = fixture.map.mutableCopy()
        let item = TestElement(payload: "new item")
        let badge = TestElement(supplementaryElementKind: "badge", payload: "badge")
        mutable.insert(item, at: ip(0, 1))
        mutable.insert(badge, at: ip(1, 2))
        let map = mutable.snapshot()
        #expect(map.itemElements.map(\.payload) == ["s0i0", "new item", "s0i1", "s1i0", "s1i1", "s1i2"])
        #expect(map.supplementaryElement(kind: "badge", indexPath: ip(1, 2)) == badge)
        #expect(map.indexPath(element: badge) == ip(1, 2))
        #expect(Set(map.supplementaryElementKinds) == ["header", "footer", "badge"])
    }

    // new: -removeSupplementaryElementsAtIndexPaths:kind:
    @Test func removeSupplementaryElements() {
        let fixture = ElementMapFixture()
        var mutable = fixture.map.mutableCopy()
        mutable.removeSupplementaryElements(at: [IndexPath(index: 0)], kind: "header")
        mutable.removeSupplementaryElements(at: [ip(0, 0)], kind: "missing")
        let map = mutable.snapshot()
        #expect(map.supplementaryElement(kind: "header", indexPath: IndexPath(index: 0)) == nil)
        #expect(map.supplementaryElement(kind: "header", indexPath: IndexPath(index: 1)) == fixture.headers[1])
    }

    // new: -removeAllElements clears items and supplementaries but keeps section metadata
    @Test func removeAllElements() {
        var mutable = ElementMapFixture().map.mutableCopy()
        mutable.removeAllElements()
        #expect(mutable.sectionsOfItems.isEmpty)
        #expect(mutable.supplementaryElements.isEmpty)
        #expect(mutable.sections.count == 2)
        mutable.removeAllSections()
        #expect(mutable.snapshot().count == 0)
    }

    // new: -migrateSupplementaryElementsWithSectionMapping: moves, keeps and drops by section
    @Test func migrateSupplementaryElements() {
        let headers = (0..<3).map { TestElement(supplementaryElementKind: "header", payload: "h\($0)") }
        var mutable = MutableElementMap<String>(
            sections: makeSections(3),
            items: [[], [], []],
            supplementaryElements: ["header": [ip(0, 0): headers[0], ip(1, 0): headers[1], ip(2, 0): headers[2]]]
        )
        // Old 0 → 1, old 1 deleted, old 2 → 2.
        mutable.migrateSupplementaryElements(withSectionMapping: .forUpdate(oldCount: 3, deleted: [1], inserted: [0]))
        #expect(mutable.supplementaryElements["header"] == [ip(1, 0): headers[0], ip(2, 0): headers[2]])
    }

    // new: -migrateSupplementaryElementsWithSectionMapping: identity fast path
    @Test func migrateWithIdentityIsNoOp() {
        let fixture = ElementMapFixture()
        var mutable = fixture.map.mutableCopy()
        mutable.migrateSupplementaryElements(withSectionMapping: .identity)
        #expect(mutable.supplementaryElements == fixture.supplementaries)
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: -[ASMutableElementMap copyWithZone:] asserts when section metadata and items disagree
        @Test func snapshotWithMismatchedSectionsTraps() async {
            await #expect(processExitsWith: .failure) {
                var mutable = MutableElementMap<String>(
                    sections: makeSections(1),
                    items: [[]],
                    supplementaryElements: [:]
                )
                mutable.insertEmptySectionsOfItems(at: [1])
                _ = mutable.snapshot()
            }
        }
    #endif
}
