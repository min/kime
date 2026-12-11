import Foundation
@testable import KimeData
import Testing

@Suite struct ArrayDiffingTests {
    // upstream: ArrayDiffingTests.testDiffingCommonIndexes
    @Test func diffingCommonIndexes() {
        let tests: [(old: [String], new: [String], common: IndexSet)] = [
            (["bob", "alice", "dave"], ["bob", "alice", "dave", "gary"], [0, 1, 2]),
            (["bob", "alice", "dave"], ["bob", "gary", "dave"], [0, 2]),
            (["bob", "alice"], ["gary", "dave"], []),
            (["bob", "alice", "dave"], [], []),
            ([], ["bob", "alice", "dave"], []),
        ]
        for (n, test) in tests.enumerated() {
            let common = test.old.commonIndexes(with: test.new, by: ==)
            #expect(common == test.common, "Test #\(n)")
        }
    }

    // upstream: ArrayDiffingTests.testDiffingInsertionsAndDeletions
    @Test func diffingInsertionsAndDeletions() {
        let tests: [(old: [String], new: [String], insertions: IndexSet, deletions: IndexSet)] = [
            (["bob", "alice", "dave"], ["bob", "alice", "dave", "gary"], [3], []),
            (["a", "b", "c", "d"], ["d", "c", "b", "a"], [1, 2, 3], [0, 1, 2]),
            (["bob", "alice", "dave"], ["bob", "gary", "alice", "dave"], [1], []),
            (["bob", "alice", "dave"], ["bob", "alice"], [], [2]),
            (["bob", "alice", "dave"], [], [], [0, 1, 2]),
            (["bob", "alice", "dave"], ["gary", "alice", "dave", "jack"], [0, 3], [0]),
            (["bob", "alice", "dave", "judy", "lynda", "tony"], ["gary", "bob", "suzy", "tony"], [0, 2], [1, 2, 3, 4]),
            (["bob", "alice", "dave", "judy"], ["judy", "dave", "alice", "bob"], [1, 2, 3], [0, 1, 2]),
        ]
        for (n, test) in tests.enumerated() {
            let diff = test.old.difference(target: test.new)
            #expect(diff.insertions == test.insertions, "Test #\(n)")
            #expect(diff.deletions == test.deletions, "Test #\(n)")
            #expect(diff.moves.isEmpty, "Test #\(n)")
        }
    }

    // upstream: ArrayDiffingTests.testDiffingInsertsDeletesAndMoves
    @Test func diffingInsertsDeletesAndMoves() {
        typealias Move = ArrayDiff.Move
        // Upstream encodes a move as the index path {from, to}.
        let tests: [(old: [String], new: [String], insertions: IndexSet, deletions: IndexSet, moves: [Move])] = [
            (["a", "b"], ["b", "a"], [], [], [Move(from: 1, to: 0), Move(from: 0, to: 1)]),
            (["bob", "alice", "dave"], ["bob", "alice", "dave", "gary"], [3], [], []),
            (
                ["a", "b", "c", "d"],
                ["d", "c", "b", "a"],
                [],
                [],
                [Move(from: 3, to: 0), Move(from: 2, to: 1), Move(from: 1, to: 2), Move(from: 0, to: 3)]
            ),
            (["bob", "alice", "dave"], ["bob", "gary", "dave", "alice"], [1], [], [Move(from: 1, to: 3)]),
            (["bob", "alice", "dave"], ["bob", "alice"], [], [2], []),
            (["bob", "alice", "dave"], [], [], [0, 1, 2], []),
            (["bob", "alice", "dave"], ["gary", "alice", "dave", "jack"], [0, 3], [0], []),
            (
                ["bob", "alice", "dave", "judy", "lynda", "tony"],
                ["gary", "bob", "suzy", "tony"],
                [0, 2],
                [1, 2, 3, 4],
                [Move(from: 0, to: 1), Move(from: 5, to: 3)]
            ),
            (
                ["bob", "alice", "dave", "judy"],
                ["judy", "dave", "alice", "bob"],
                [],
                [],
                [Move(from: 3, to: 0), Move(from: 2, to: 1), Move(from: 1, to: 2), Move(from: 0, to: 3)]
            ),
        ]
        for (n, test) in tests.enumerated() {
            let diff = test.old.differenceDetectingMoves(target: test.new)
            #expect(diff.insertions == test.insertions, "Test #\(n)")
            #expect(diff.deletions == test.deletions, "Test #\(n)")
            #expect(diff.moves == test.moves, "Test #\(n)")
        }
    }

    /// Upstream's reconstruction: walk the new indexes; take an insertion from `new`, a move from
    /// `old[from]`, otherwise the element left in place at `old[index]`.
    private func rebuild(_ old: [Int], _ new: [Int], _ diff: ArrayDiff) -> [Int] {
        let insertions = Array(diff.insertions)
        var i = 0
        var j = 0
        var result: [Int] = []
        for count in 0..<new.count {
            if i < insertions.count, insertions[i] == count {
                result.append(new[insertions[i]])
                i += 1
            } else if j < diff.moves.count, diff.moves[j].to == count {
                result.append(old[diff.moves[j].from])
                j += 1
            } else {
                result.append(old[count])
            }
        }
        return result
    }

    // upstream: ArrayDiffingTests.testArrayDiffingRebuildingWithRandomElements
    // (arc4random replaced by a seeded generator; the three regression sequences are kept)
    @Test func arrayDiffingRebuildingWithRandomElements() {
        var rng = SeededGenerator(seed: 0xD1FF)
        for testNumber in 0...25 {
            var original = (0..<Int.random(in: 0..<10, using: &rng)).map { _ in Int.random(in: 0..<25, using: &rng) }
            var pending = (0..<Int.random(in: 0..<10, using: &rng)).map { _ in Int.random(in: 0..<25, using: &rng) }
            // Some sequences that presented issues in the past:
            if testNumber == 0 {
                original = [20, 11, 14, 2, 14, 5, 4, 18, 0]
                pending = [9, 18, 18, 19, 20, 18, 22, 10, 3]
            }
            if testNumber == 1 {
                original = [5, 9, 21, 11, 5, 9, 8]
                pending = [2, 12, 17, 19, 9, 1, 8, 5, 21]
            }
            if testNumber == 2 {
                original = [14, 14, 12, 8, 20, 4, 0, 10]
                pending = [14]
            }
            let diff = original.differenceDetectingMoves(target: pending)
            #expect(rebuild(original, pending, diff) == pending, "\(original) -> \(pending): \(diff)")
        }
    }

    // new: the comparator variant (upstream -asdk_diffWithArray:insertions:deletions:compareBlock:)
    @Test func diffingWithCustomComparator() {
        let old = ["Bob", "alice", "DAVE"]
        let new = ["bob", "gary", "dave"]
        let diff = old.difference(target: new) { $0.lowercased() == $1.lowercased() }
        #expect(diff.insertions == [1])
        #expect(diff.deletions == [1])
        #expect(diff.moves.isEmpty)
    }

    // new: identical and empty arrays produce no changes
    @Test func diffingIdenticalAndEmptyArrays() {
        #expect([1, 2, 3].difference(target: [1, 2, 3]) == ArrayDiff())
        #expect([1, 2, 3].differenceDetectingMoves(target: [1, 2, 3]) == ArrayDiff())
        #expect([Int]().difference(target: []) == ArrayDiff())
        #expect([Int]().differenceDetectingMoves(target: [4, 5]) == ArrayDiff(insertions: [0, 1]))
    }

    // new: indexes in the result are offsets from startIndex, also for slices
    @Test func diffingArraySlicesUsesOffsets() {
        let old = [9, 1, 2, 3][1...] // indices 1...3
        let diff = old.difference(target: [7, 1, 3][1...])
        #expect(diff.deletions == [1])
        #expect(diff.insertions == [])
    }
}
