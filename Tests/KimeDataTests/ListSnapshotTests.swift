import Foundation
@testable import KimeData
import Testing

/// A small seeded generator, so that failures of the randomised tests are reproducible.
struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

@Suite struct ListSnapshotTests {
    typealias Snapshot = ListSnapshot<String, Int>

    // new: building a snapshot with the UIKit-style mutators, and querying it.
    @Test func buildAndQuery() {
        var snapshot = Snapshot()
        snapshot.append(sections: ["a", "b"])
        snapshot.append(items: [1, 2, 3], section: "a")
        snapshot.append(items: [4, 5])
        snapshot.insert(items: [0], before: 1)
        snapshot.insert(items: [6], after: 5)
        snapshot.insert(sections: ["z"], before: "a")
        snapshot.insert(sections: ["c"], after: "b")
        #expect(snapshot.sectionIdentifiers == ["z", "a", "b", "c"])
        #expect(snapshot.itemIdentifiers == [0, 1, 2, 3, 4, 5, 6])
        #expect(snapshot.itemCount == 7)
        #expect(snapshot.sectionCount == 4)
        #expect(snapshot.itemCount(section: "b") == 3)
        #expect(snapshot.sectionIdentifier(item: 5) == "b")
        #expect(snapshot.index(item: 5) == 1)
        #expect(snapshot.index(section: "c") == 3)
        #expect(snapshot.indexPath(item: 2) == IndexPath(section: 1, item: 2))
        #expect(snapshot.itemIdentifier(indexPath: IndexPath(section: 2, item: 2)) == 6)
        #expect(snapshot.itemIdentifier(indexPath: IndexPath(section: 9, item: 0)) == nil)
        #expect(snapshot.indexPath(item: 99) == nil)
    }

    // new: moves, deletes and marks.
    @Test func mutate() {
        var snapshot = Snapshot()
        snapshot.append(sections: ["a", "b", "c"])
        snapshot.append(items: [1, 2, 3], section: "a")
        snapshot.append(items: [4, 5], section: "b")
        snapshot.move(item: 1, after: 5)
        snapshot.move(item: 3, before: 2)
        #expect(snapshot.itemIdentifiers(section: "a") == [3, 2])
        #expect(snapshot.itemIdentifiers(section: "b") == [4, 5, 1])
        #expect(snapshot.sectionIdentifier(item: 1) == "b")
        snapshot.move(section: "c", before: "a")
        snapshot.move(section: "a", after: "b")
        #expect(snapshot.sectionIdentifiers == ["c", "b", "a"])
        snapshot.reload(items: [4])
        snapshot.reconfigure(items: [5])
        snapshot.reload(sections: ["c"])
        #expect(snapshot.reloadedItemIdentifiers == [4])
        #expect(snapshot.reconfiguredItemIdentifiers == [5])
        #expect(snapshot.reloadedSectionIdentifiers == ["c"])
        snapshot.delete(items: [4, 99])
        #expect(snapshot.reloadedItemIdentifiers.isEmpty)
        snapshot.delete(sections: ["c", "b"])
        #expect(snapshot.sectionIdentifiers == ["a"])
        #expect(!snapshot.contains(item: 5))
        #expect(snapshot.reconfiguredItemIdentifiers.isEmpty)
        #expect(snapshot.withoutMarks == snapshot)
        snapshot.deleteAllItems()
        #expect(snapshot == Snapshot())
    }

    // new: duplicate identifiers are rejected by the validating initialiser.
    @Test func validatingRejectsDuplicates() throws {
        let snapshot = try Snapshot(sections: [("a", [1, 2]), ("b", [3])])
        #expect(snapshot.itemIdentifiers == [1, 2, 3])
        #expect(throws: ListSnapshotError.duplicateSection(index: 1)) {
            try Snapshot(sections: [("a", [1]), ("a", [2])])
        }
        #expect(throws: ListSnapshotError.duplicateItem(section: 1, item: 1)) {
            try Snapshot(sections: [("a", [1]), ("b", [2, 1])])
        }
        #expect(throws: ListSnapshotError.duplicateItem(section: 0, item: 1)) {
            try Snapshot(sections: [("a", [1, 1])])
        }
    }

    #if os(macOS)
        // new: adding a duplicate item or section traps, as in UIKit.
        @Test func duplicatesTrap() async {
            await #expect(processExitsWith: .failure) {
                var snapshot = ListSnapshot<String, Int>()
                snapshot.append(sections: ["a"])
                snapshot.append(items: [1, 1])
            }
            await #expect(processExitsWith: .failure) {
                var snapshot = ListSnapshot<String, Int>()
                snapshot.append(sections: ["a", "b"])
                snapshot.append(items: [1], section: "a")
                snapshot.append(items: [1], section: "b")
            }
            await #expect(processExitsWith: .failure) {
                var snapshot = ListSnapshot<String, Int>()
                snapshot.append(sections: ["a", "a"])
            }
        }
    #endif

    // new: the keyed diff of flat arrays (inserts, deletes, fewest moves).
    @Test func uniqueElementDifference() {
        let diff = [1, 2, 3, 4, 5].differenceOfUniqueElements(target: [5, 1, 2, 6, 4])
        #expect(diff.insertions == [3])
        #expect(diff.deletions == [2])
        #expect(diff.moves == [ArrayDiff.Move(from: 4, to: 0)])
        #expect([1, 2, 3].differenceOfUniqueElements(target: [1, 2, 3]) == ArrayDiff())
        let reversed = [1, 2, 3, 4].differenceOfUniqueElements(target: [4, 3, 2, 1])
        #expect(reversed.moves.count == 3)
        #expect(longestIncreasingSubsequence([3, 1, 2, 5, 4]) == [1, 2, 4])
        #expect(longestIncreasingSubsequence([]) == [])
    }
}
