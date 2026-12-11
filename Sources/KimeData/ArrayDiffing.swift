import Foundation

/// The result of diffing two arrays.
///
/// The changes transform the old array into the new one *without shifting* other elements: write each
/// insertion from the new array at its index, and blank out each deletion in the old array. When moves
/// are detected they replace delete/insert pairs and must be applied in order.
///
/// All indexes are offsets from the collections' `startIndex`.
///
/// - No index is both moved from and deleted.
/// - Every old index is either moved from or deleted, unless it stays in place.
/// - Every new index is the destination of one move or one insertion, unless it stays in place.
public struct ArrayDiff: Sendable, Hashable {
    /// An element that moved from `from` (old index) to `to` (new index).
    public struct Move: Sendable, Hashable {
        public var from: Int
        public var to: Int

        public init(from: Int, to: Int) {
            self.from = from
            self.to = to
        }
    }

    /// Indexes in the new array.
    public var insertions: IndexSet
    /// Indexes in the old array.
    public var deletions: IndexSet
    /// In ascending order of destination. Always empty when moves were not requested.
    public var moves: [Move]

    public init(insertions: IndexSet = [], deletions: IndexSet = [], moves: [Move] = []) {
        self.insertions = insertions
        self.deletions = deletions
        self.moves = moves
    }
}

extension Collection where Index == Int {
    /// Insertions and deletions that transform `self` into `target`, comparing elements with `areEquivalent`.
    /// Bottom-up memoised longest common subsequence, O(mn).
    public func difference<Other: Collection>(
        target: Other,
        areEquivalent: (Element, Element) -> Bool
    ) -> ArrayDiff where Other.Element == Element, Other.Index == Int {
        let old = Array(self)
        let new = Array(target)
        let common = longestCommonSubsequence(old, new, by: areEquivalent)

        var deletions = IndexSet(integersIn: 0..<old.count)
        deletions.subtract(common)

        // Walk the new array against the common subsequence; anything not matched is an insertion.
        let commonObjects = common.map { old[$0] }
        var insertions = IndexSet()
        var i = 0
        for (j, element) in new.enumerated() {
            if i < commonObjects.count, areEquivalent(commonObjects[i], element) {
                i += 1
            } else {
                insertions.insert(j)
            }
        }
        return ArrayDiff(insertions: insertions, deletions: deletions)
    }

    /// Indexes into `self` of the longest common subsequence with `other`.
    package func commonIndexes<Other: Collection>(
        with other: Other,
        by areEquivalent: (Element, Element) -> Bool
    ) -> IndexSet where Other.Element == Element, Other.Index == Int {
        longestCommonSubsequence(Array(self), Array(other), by: areEquivalent)
    }
}

public extension Collection where Index == Int, Element: Equatable {
    /// Insertions and deletions that transform `self` into `target`, comparing with `==`.
    func difference<Other: Collection>(target: Other) -> ArrayDiff
        where Other.Element == Element, Other.Index == Int {
        difference(target: target, areEquivalent: ==)
    }
}

public extension Collection where Index == Int, Element: Hashable {
    /// Insertions, deletions and moves that transform `self` into `target`. Move detection needs hashing, so
    /// it is only offered for `Hashable` elements.
    ///
    /// When an element occurs more than once, which old occurrence a move comes from is an
    /// implementation detail, but applying the result always reproduces `target`.
    func differenceDetectingMoves<Other: Collection>(target: Other) -> ArrayDiff
        where Other.Element == Element, Other.Index == Int {
        let old = Array(self)
        let new = Array(target)
        var common = longestCommonSubsequence(old, new, by: ==)

        var deletions = IndexSet(integersIn: 0..<old.count)
        deletions.subtract(common)

        // Keep duplicate indices in encounter order. Consume the earliest remaining occurrence only when
        // it becomes a move.
        var potentialMoves: [Element: [Int]] = [:]
        for (index, element) in old.enumerated() {
            potentialMoves[element, default: []].append(index)
        }

        var moves: [ArrayDiff.Move] = []
        var insertions = IndexSet()
        var commonObjects = common.map { old[$0] }
        var i = 0
        for (j, element) in new.enumerated() {
            var movedFrom: Int?
            if let from = potentialMoves[element]?.first, from != j {
                movedFrom = from
                potentialMoves[element]?.removeFirst()
                moves.append(ArrayDiff.Move(from: from, to: j))
            }
            if i < commonObjects.count, commonObjects[i] == element {
                i += 1
            } else if let movedFrom {
                // A move coalesces a delete/insert pair: the insert is not done, and the delete is dropped…
                deletions.remove(movedFrom)
                // …or the move came out of the common subsequence.
                if common.contains(movedFrom) {
                    common.remove(movedFrom)
                    commonObjects = common.map { old[$0] }
                }
            } else {
                insertions.insert(j)
            }
        }
        return ArrayDiff(insertions: insertions, deletions: deletions, moves: moves)
    }
}

/// Bottom-up LCS length table, then a backtrack collecting indexes into `old`.
private func longestCommonSubsequence<Element>(
    _ old: [Element],
    _ new: [Element],
    by areEquivalent: (Element, Element) -> Bool
) -> IndexSet {
    let oldCount = old.count
    let newCount = new.count
    guard oldCount > 0, newCount > 0 else { return IndexSet() }

    // lengths[i][j] is the LCS length of old[..<i] and new[..<j], stored row-major.
    let width = newCount + 1
    var lengths = [Int](repeating: 0, count: (oldCount + 1) * width)
    for i in 1...oldCount {
        for j in 1...newCount {
            if areEquivalent(old[i - 1], new[j - 1]) {
                lengths[i * width + j] = 1 + lengths[(i - 1) * width + (j - 1)]
            } else {
                lengths[i * width + j] = Swift.max(lengths[(i - 1) * width + j], lengths[i * width + (j - 1)])
            }
        }
    }

    var common = IndexSet()
    var i = oldCount
    var j = newCount
    while i > 0, j > 0 {
        if areEquivalent(old[i - 1], new[j - 1]) {
            common.insert(i - 1)
            i -= 1
            j -= 1
        } else if lengths[(i - 1) * width + j] > lengths[i * width + (j - 1)] {
            i -= 1
        } else {
            j -= 1
        }
    }
    return common
}
