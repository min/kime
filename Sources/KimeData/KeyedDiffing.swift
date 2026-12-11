import Foundation

// Diffing for collections of unique identifiers: O(n) to match elements by hash, plus a longest
// increasing subsequence over the elements that stayed (O(k log k), O(k) when their order did not
// change) to find the fewest moves. `ArrayDiffing`'s LCS-based diffs stay O(mn) and allow
// duplicates; this is the variant for identifiers.

/// Indexes into `sequence` of one longest strictly increasing subsequence.
/// O(n) when `sequence` is already increasing, O(n log n) otherwise.
package func longestIncreasingSubsequence(_ sequence: [Int]) -> IndexSet {
    var result = IndexSet()
    for (index, isMember) in longestIncreasingSubsequenceMask(sequence).enumerated() where isMember {
        result.insert(index)
    }
    return result
}

/// `longestIncreasingSubsequence(_:)` (the same subsequence) as one flag per element of
/// `sequence`: cheaper to build and to query than an `IndexSet` in the diff's loops.
@usableFromInline package func longestIncreasingSubsequenceMask(_ sequence: [Int]) -> [Bool] {
    guard !sequence.isEmpty else { return [] }
    // Fast path: unchanged order.
    var increasing = true
    for index in 1..<sequence.count where sequence[index] <= sequence[index - 1] {
        increasing = false
        break
    }
    if increasing {
        return [Bool](repeating: true, count: sequence.count)
    }
    // Patience sorting: tails[k] is the index of the smallest tail of an increasing run of length k+1.
    var tails: [Int] = []
    tails.reserveCapacity(sequence.count)
    var predecessors = [Int](repeating: -1, count: sequence.count)
    for (index, value) in sequence.enumerated() {
        var low = 0
        var high = tails.count
        while low < high {
            let mid = (low + high) / 2
            if sequence[tails[mid]] < value {
                low = mid + 1
            } else {
                high = mid
            }
        }
        if low > 0 {
            predecessors[index] = tails[low - 1]
        }
        if low == tails.count {
            tails.append(index)
        } else {
            tails[low] = index
        }
    }
    var result = [Bool](repeating: false, count: sequence.count)
    var index = tails.last ?? -1
    while index >= 0 {
        result[index] = true
        index = predecessors[index]
    }
    return result
}

public extension Collection where Index == Int, Element: Hashable {
    /// Insertions, deletions and moves that transform `self` into `other`, for collections whose
    /// elements are each unique (identifiers). O(n) for unchanged order, O(n + k log k) otherwise,
    /// where k is the number of elements in both.
    ///
    /// The moves are the fewest possible: the elements in both collections that are not part of
    /// a longest run kept in relative order. Same contract as `differenceDetectingMoves(to:)`.
    ///
    /// - Precondition: neither collection contains an element twice.
    func differenceOfUniqueElements<Other: Collection>(target: Other) -> ArrayDiff
        where Other.Element == Element, Other.Index == Int {
        var oldIndexes: [Element: Int] = [:]
        oldIndexes.reserveCapacity(count)
        for (index, element) in enumerated() {
            precondition(oldIndexes.updateValue(index, forKey: element) == nil, "Duplicate element \(element)")
        }
        var seen = Set<Element>()
        seen.reserveCapacity(target.count)
        var insertions = IndexSet()
        // (old index, new index) of the elements in both, in new order.
        var kept: [(old: Int, new: Int)] = []
        kept.reserveCapacity(Swift.min(count, target.count))
        for (newIndex, element) in target.enumerated() {
            precondition(seen.insert(element).inserted, "Duplicate element \(element)")
            if let oldIndex = oldIndexes[element] {
                kept.append((oldIndex, newIndex))
            } else {
                insertions.insert(newIndex)
            }
        }
        var deletions = IndexSet()
        for (index, element) in enumerated() where !seen.contains(element) {
            deletions.insert(index)
        }
        let stay = longestIncreasingSubsequence(kept.map(\.old))
        var moves: [ArrayDiff.Move] = []
        for (position, pair) in kept.enumerated() where !stay.contains(position) {
            moves.append(ArrayDiff.Move(from: pair.old, to: pair.new))
        }
        return ArrayDiff(insertions: insertions, deletions: deletions, moves: moves)
    }
}
