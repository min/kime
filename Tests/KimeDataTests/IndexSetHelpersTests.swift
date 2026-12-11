import Foundation
@testable import KimeData
import Testing

/// Upstream has no tests for NSIndexSet+ASHelpers or -asdk_inverseCompare:; expected values follow
/// Source/Details/NSIndexSet+ASHelpers.mm and Source/ASInternalHelpers.mm.
@Suite struct IndexSetHelpersTests {
    // new: -as_indexesByMapping: drops NSNotFound (nil)
    @Test func mappingIndexes() {
        let set: IndexSet = [0, 1, 2, 5]
        #expect(set.mappingIndexes { $0 * 2 } == [0, 2, 4, 10])
        #expect(set.mappingIndexes { $0 == 1 ? nil : $0 + 1 } == [1, 3, 6])
        #expect(set.mappingIndexes { _ in 7 } == [7])
        #expect(IndexSet().mappingIndexes { $0 } == [])
    }

    // new: +as_indexSetFromIndexPaths:inSection:
    @Test func itemsOfIndexPathsInSection() {
        let paths = [ip(0, 3), ip(1, 0), ip(0, 1), ip(1, 4)]
        #expect(IndexSet(itemsOf: paths, inSection: 0) == [1, 3])
        #expect(IndexSet(itemsOf: paths, inSection: 1) == [0, 4])
        #expect(IndexSet(itemsOf: paths, inSection: 2) == [])
    }

    // new: +as_sectionsFromIndexPaths:
    @Test func sectionsOfIndexPaths() {
        #expect(IndexSet(sectionsOf: [ip(0, 3), ip(4, 0), ip(0, 1)]) == [0, 4])
        #expect(IndexSet(sectionsOf: []) == [])
    }

    // new: -as_indexChangeByInsertingItemsBelowIndex:
    @Test func indexChangeByInsertingItemsBelow() {
        #expect(IndexSet().indexChange(byInsertingItemsBelow: 3) == 0)
        #expect(IndexSet([5]).indexChange(byInsertingItemsBelow: 1) == 0)
        #expect(IndexSet([0, 1, 2]).indexChange(byInsertingItemsBelow: 0) == 3)
        #expect(IndexSet([1, 3]).indexChange(byInsertingItemsBelow: 2) == 2) // 1 ≤ 2 → 3; 3 ≤ 3 → 4
        #expect(IndexSet([0, 2]).indexChange(byInsertingItemsBelow: 1) == 2)
        #expect(IndexSet([0, 4]).indexChange(byInsertingItemsBelow: 1) == 1)
    }

    // new: -as_smallDescription
    @Test func smallDescription() {
        #expect(IndexSet([0, 1, 2, 5]).smallDescription == "{ 0-2 5 }")
        #expect(IndexSet([3]).smallDescription == "{ 3 }")
        #expect(IndexSet().smallDescription == "{ }")
        #expect(IndexSet([1, 2, 4, 5, 6]).smallDescription == "{ 1-2 4-6 }")
    }

    // new: -asdk_inverseCompare:
    @Test func inverseCompare() {
        #expect(ip(0, 1).inverseCompare(ip(0, 2)) == .orderedDescending)
        #expect(ip(1, 0).inverseCompare(ip(0, 9)) == .orderedAscending)
        #expect(ip(2, 2).inverseCompare(ip(2, 2)) == .orderedSame)
        let sorted = [ip(0, 0), ip(1, 0), ip(0, 2)].sorted { $0.inverseCompare($1) == .orderedAscending }
        #expect(sorted == [ip(1, 0), ip(0, 2), ip(0, 0)])
    }

    // new: the section/item accessors used instead of UIKit's
    @Test func sectionAndItemAccessors() {
        let path = IndexPath(section: 3, item: 7)
        #expect(path == ip(3, 7))
        #expect(path.sectionIndex == 3)
        #expect(path.itemIndex == 7)
    }
}
