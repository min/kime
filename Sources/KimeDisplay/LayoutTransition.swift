import KimeCore
import KimeLayout
import Synchronization
import UIKit

/// Computes and applies subnode insertions, moves, and removals between two flattened layouts.
package final class LayoutTransition: Sendable {
    package let node: WeakReference<Node>
    package let previousLayout: DisplayNodeLayout
    package let pendingLayout: DisplayNodeLayout
    private let operations = Mutex<SubnodeOperations?>(nil)

    package init(node: Node, pendingLayout: DisplayNodeLayout, previousLayout: DisplayNodeLayout) {
        self.node = WeakReference(node)
        self.pendingLayout = pendingLayout
        self.previousLayout = previousLayout
    }

    package var isSynchronous: Bool {
        !canLayoutAsynchronous
    }

    /// Whether no element in the pending layout tree is already loaded.
    package var canLayoutAsynchronous: Bool {
        guard let layout = pendingLayout.layout else { return true }
        var queue = [layout]
        var index = 0
        while index < queue.count {
            let current = queue[index]
            index += 1
            if let node = current.element as? Node, node.isLoaded {
                return false
            }
            queue.append(contentsOf: current.sublayouts)
        }
        return true
    }

    /// Removes, then inserts and moves.
    @MainActor package func commitTransition() {
        applySubnodeRemovals()
        applySubnodeInsertionsAndMoves()
    }

    /// Removes moved subnodes, then inserts inserted and moved subnodes in ascending destination index order.
    @MainActor package func applySubnodeInsertionsAndMoves() {
        guard let node = node.object else { return }
        let operations = subnodeOperations
        let inserted = operations.inserted
        let moves = operations.moves
        guard !inserted.isEmpty || !moves.isEmpty else { return }

        for move in moves {
            move.node.removeFromSupernode(ifEqualTo: node)
        }
        var i = 0
        var j = 0
        while i < inserted.count || j < moves.count {
            if j == moves.count || (i < inserted.count && inserted[i].position < moves[j].position) {
                node.insert(subnode: inserted[i].node, index: inserted[i].position)
                i += 1
            } else {
                node.insert(subnode: moves[j].node, index: moves[j].position)
                j += 1
            }
        }
    }

    /// Removes removed subnodes that are still direct children of the transitioning node.
    @MainActor package func applySubnodeRemovals() {
        guard let node = node.object else { return }
        let removed = subnodeOperations.removed
        guard !removed.isEmpty else { return }
        for subnode in removed where node.managesSubnodes {
            subnode.removeFromSupernode(ifEqualTo: node)
        }
    }

    package var insertedSubnodes: [Node] {
        subnodeOperations.inserted.map(\.node)
    }

    package var removedSubnodes: [Node] {
        subnodeOperations.removed
    }

    package var currentSubnodes: [Node] {
        node.object?.subnodes ?? []
    }

    package func layout(forKey key: TransitionContextKey) -> ComputedLayout? {
        key == .from ? previousLayout.layout : pendingLayout.layout
    }

    package func constrainedSize(forKey key: TransitionContextKey) -> SizeRange {
        key == .from ? previousLayout.constrainedSize : pendingLayout.constrainedSize
    }

    private struct Positioned: Sendable {
        let node: Node
        let position: Int
    }

    private struct SubnodeOperations: Sendable {
        var inserted: [Positioned] = []
        var removed: [Node] = []
        var moves: [Positioned] = []
    }

    private var subnodeOperations: SubnodeOperations {
        operations.withLock { cached in
            if let cached {
                return cached
            }
            let computed = computeSubnodeOperations()
            cached = computed
            return computed
        }
    }

    private func computeSubnodeOperations() -> SubnodeOperations {
        var result = SubnodeOperations()
        let pendingSublayouts = pendingLayout.layout?.sublayouts ?? []
        guard previousLayout.hasLayout else {
            let pendingNodes = Self.nodes(of: pendingSublayouts)
            result.inserted = pendingNodes.enumerated().compactMap { index, node in
                node.map { Positioned(node: $0, position: index) }
            }
            return result
        }
        let previousSublayouts = previousLayout.layout?.sublayouts ?? []
        let minCount = min(previousSublayouts.count, pendingSublayouts.count)
        var commonPrefix = 0
        while commonPrefix < minCount,
              previousSublayouts[commonPrefix].elementID == pendingSublayouts[commonPrefix].elementID {
            commonPrefix += 1
        }
        if commonPrefix == previousSublayouts.count, commonPrefix == pendingSublayouts.count {
            return result
        }
        if commonPrefix == previousSublayouts.count {
            for index in commonPrefix..<pendingSublayouts.count {
                if let node = pendingSublayouts[index].element as? Node {
                    result.inserted.append(Positioned(node: node, position: index))
                } else {
                    assertionFailure(
                        "Node was deallocated before it was added to a subnode, or a sublayout is not a node."
                    )
                }
            }
            return result
        }
        if commonPrefix == pendingSublayouts.count {
            for index in commonPrefix..<previousSublayouts.count {
                if let node = previousSublayouts[index].element as? Node {
                    result.removed.append(node)
                } else {
                    assertionFailure(
                        "Node was deallocated before it was added to a subnode, or a sublayout is not a node."
                    )
                }
            }
            return result
        }
        let pendingNodes = Self.nodes(of: pendingSublayouts)
        let previousNodes = Self.nodes(of: previousSublayouts)
        let diff = SubnodeDiff.diff(old: previousNodes, new: pendingNodes)
        result.inserted = diff.inserted.compactMap { index in
            pendingNodes[index].map { Positioned(node: $0, position: index) }
        }
        result.removed = diff.removed.compactMap { previousNodes[$0] }
        result.moves = diff.moves.compactMap { move in
            previousNodes[move.from].map { Positioned(node: $0, position: move.to) }
        }
        return result
    }

    private static func nodes(of sublayouts: [ComputedLayout]) -> [Node?] {
        sublayouts.map { sublayout in
            let node = sublayout.element as? Node
            assert(
                node != nil,
                "Node was deallocated before it was added to a subnode, or a sublayout is not a node."
            )
            return node
        }
    }
}

/// LCS diff of two node arrays by identity, coalescing delete/insert pairs into moves.
package enum SubnodeDiff {
    package struct Move: Sendable, Equatable {
        package var from: Int
        package var to: Int
    }

    package static func diff(
        old: [Node?],
        new: [Node?]
    ) -> (inserted: IndexSet, removed: IndexSet, moves: [Move]) {
        let oldIDs = old.map { $0.map(ObjectIdentifier.init) }
        let newIDs = new.map { $0.map(ObjectIdentifier.init) }
        func same(_ lhs: ObjectIdentifier?, _ rhs: ObjectIdentifier?) -> Bool {
            lhs != nil && lhs == rhs
        }

        var common = commonIndexes(oldIDs, newIDs, same)
        var deletions = IndexSet(integersIn: 0..<old.count).subtracting(common)

        var potentialMoves: [ObjectIdentifier: [Int]] = [:]
        for (index, id) in oldIDs.enumerated() {
            if let id {
                potentialMoves[id, default: []].append(index)
            }
        }

        var moves: [Move] = []
        var insertions = IndexSet()
        var commonObjects = common.map { oldIDs[$0] }
        var i = 0
        for (j, id) in newIDs.enumerated() {
            var movedFrom: Int?
            if let id, let from = potentialMoves[id]?.first, from != j {
                movedFrom = from
                potentialMoves[id]?.removeFirst()
                moves.append(Move(from: from, to: j))
            }
            if i < commonObjects.count, same(commonObjects[i], id) {
                i += 1
            } else if let movedFrom {
                deletions.remove(movedFrom)
                if common.contains(movedFrom) {
                    common.remove(movedFrom)
                    commonObjects = common.map { oldIDs[$0] }
                }
            } else {
                insertions.insert(j)
            }
        }
        return (insertions, deletions, moves)
    }

    private static func commonIndexes<T>(_ old: [T], _ new: [T], _ same: (T, T) -> Bool) -> IndexSet {
        let oldCount = old.count
        let newCount = new.count
        guard oldCount > 0, newCount > 0 else { return IndexSet() }
        let width = newCount + 1
        var lengths = [Int](repeating: 0, count: (oldCount + 1) * width)
        for i in 1...oldCount {
            for j in 1...newCount {
                lengths[i * width + j] = same(old[i - 1], new[j - 1])
                    ? 1 + lengths[(i - 1) * width + (j - 1)]
                    : max(lengths[(i - 1) * width + j], lengths[i * width + (j - 1)])
            }
        }
        var common = IndexSet()
        var i = oldCount
        var j = newCount
        while i > 0, j > 0 {
            if same(old[i - 1], new[j - 1]) {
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
}
