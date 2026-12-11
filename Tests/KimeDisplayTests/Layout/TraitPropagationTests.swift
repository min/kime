@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Testing
import UIKit

// New tests for trait propagation through layout containers (`ASTraitCollectionPropagateDown` from
// `layoutThatFits:`): every layout pass hands the node's traits to its container and the nodes below it.
// A subtree that already has those traits from an earlier propagation is skipped; changed traits, subnodes
// added since, and descendants whose traits were set directly still get them.

/// Counts writes to `traitCollection`.
private final class TraitCountingNode: Node {
    nonisolated let traitWrites = Counter()

    override var traitCollection: TraitCollection {
        get { super.traitCollection }
        set {
            traitWrites.increment()
            super.traitCollection = newValue
        }
    }
}

/// Lays out `children` in a vertical stack.
private final class StackNode: Node {
    nonisolated let children: [Node]

    nonisolated init(children: [Node]) {
        self.children = children
        super.init()
    }

    override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        StackLayout(direction: .vertical, children: children)
    }
}

private let range = SizeRange(min: .zero, max: CGSize(width: 200, height: 200))

private func darkTraits() -> TraitCollection {
    var traits = TraitCollection()
    traits.userInterfaceStyle = .dark
    return traits
}

/// root (stack of `child`), `child` with subnode `grandchild`.
private func makeTree() -> (root: StackNode, child: TraitCountingNode, grandchild: TraitCountingNode) {
    let grandchild = TraitCountingNode()
    let child = TraitCountingNode()
    child.add(subnode: grandchild)
    let root = StackNode(children: [child])
    return (root, child, grandchild)
}

private func remeasure(_ node: Node) {
    node.invalidateLayout()
    _ = node.measure(sizeRange: range)
}

@Suite @MainActor struct TraitPropagationTests {
    // new: a layout pass with unchanged traits does not walk the subtree below a node that already has them
    @Test func unchangedTraitsSkipTheSubtree() {
        let (root, child, grandchild) = makeTree()
        root.traitCollection = darkTraits()
        _ = root.measure(sizeRange: range)
        #expect(grandchild.traitCollection == darkTraits())

        let writes = (child.traitWrites.count, grandchild.traitWrites.count)
        for _ in 0..<3 {
            remeasure(root)
        }
        #expect(grandchild.traitWrites.count == writes.1, "the grandchild is not visited again")
        #expect(child.traitWrites.count <= writes.0 + 3)
    }

    // new: changed traits still reach every node of the subtree
    @Test func changedTraitsReachTheWholeSubtree() {
        let (root, child, grandchild) = makeTree()
        _ = root.measure(sizeRange: range)
        root.traitCollection = darkTraits()
        remeasure(root)
        #expect(child.traitCollection == darkTraits())
        #expect(grandchild.traitCollection == darkTraits())

        var light = TraitCollection()
        light.userInterfaceStyle = .light
        root.traitCollection = light
        remeasure(root)
        #expect(grandchild.traitCollection == light)
    }

    // new: a subnode added after the last propagation has the traits after the next layout pass
    @Test func subnodeAddedLaterGetsTheTraits() {
        let (root, child, _) = makeTree()
        root.traitCollection = darkTraits()
        _ = root.measure(sizeRange: range)

        let late = TraitCountingNode()
        child.add(subnode: late)
        remeasure(root)
        #expect(late.traitCollection == darkTraits())

        let later = TraitCountingNode()
        let laterChild = TraitCountingNode()
        later.add(subnode: laterChild)
        child.add(subnode: later)
        remeasure(root)
        #expect(laterChild.traitCollection == darkTraits())
    }

    // new: a descendant whose traits were set directly gets the propagated traits again at the next layout pass
    @Test func directlySetDescendantIsOverwritten() {
        let (root, _, grandchild) = makeTree()
        root.traitCollection = darkTraits()
        _ = root.measure(sizeRange: range)

        grandchild.traitCollection = TraitCollection()
        remeasure(root)
        #expect(grandchild.traitCollection == darkTraits())
    }

    // new: a node whose traits were changed directly and changed back still passes them to subnodes added while
    // they were different
    @Test func traitsChangedAndRestoredReachSubnodesAddedMeanwhile() {
        let (root, child, _) = makeTree()
        root.traitCollection = darkTraits()
        _ = root.measure(sizeRange: range)

        child.traitCollection = TraitCollection()
        let added = TraitCountingNode()
        child.add(subnode: added)
        #expect(added.traitCollection == TraitCollection())
        child.traitCollection = darkTraits()
        remeasure(root)
        #expect(added.traitCollection == darkTraits())
    }
}
