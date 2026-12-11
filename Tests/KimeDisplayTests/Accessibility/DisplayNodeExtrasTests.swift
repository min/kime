@testable import KimeDisplay
import Testing
import UIKit

// Upstream: Tests/ASDisplayNodeExtrasTests.mm, plus new tests for ASDisplayNodeExtras traversal,
// ASDisplayNode+Ancestry, the node lookup replacing `asyncdisplaykit_node` associated objects, and
// ASResponderChainEnumerator / UIResponder+AsyncDisplayKit.
//
// Group: A (accessibility and extras).

/// Upstream `TestDisplayNode`.
private final class ExtrasTestDisplayNode: Node {}

/// A second subclass for type-filtered lookups.
private final class ExtrasMarkerNode: Node {}

private func extrasIDs(_ nodes: [Node]) -> [ObjectIdentifier] {
    nodes.map(ObjectIdentifier.init)
}

private func extrasHex(_ object: AnyObject) -> String {
    String(UInt(bitPattern: ObjectIdentifier(object)), radix: 16)
}

/// Upstream `+addSubnodesToNode:number:remainingLevels:accumulated:` (pre-order).
private func extrasAddSubnodes(
    to supernode: Node,
    number: Int,
    remainingLevels level: Int,
    accumulated expected: inout [Node]
) {
    if level == 0 {
        return
    }
    for _ in 0..<number {
        let node = ExtrasTestDisplayNode(layerProvider: { CALayer() })
        supernode.add(subnode: node)
        expected.append(node)
        extrasAddSubnodes(to: node, number: number, remainingLevels: level - 1, accumulated: &expected)
    }
}

/// Upstream `+capacityForCount:levels:`.
private func extrasCapacity(count: Int, levels level: Int) -> Int {
    if level == 0 {
        return 0
    }
    var power = 1
    for _ in 0..<level {
        power *= count
    }
    return power + extrasCapacity(count: count, levels: level - 1)
}

/// root ─┬─ a ─┬─ a1
///       │     └─ a2
///       └─ b ─── b1
private struct ExtrasTree {
    let root = Node()
    let a = ExtrasMarkerNode()
    let a1 = Node()
    let a2 = ExtrasMarkerNode()
    let b = Node()
    let b1 = Node()

    init() {
        root.add(subnode: a)
        a.add(subnode: a1)
        a.add(subnode: a2)
        root.add(subnode: b)
        b.add(subnode: b1)
    }
}

@Suite @MainActor struct DisplayNodeExtrasTests {
    // upstream: ASDisplayNodeExtrasTests.testShallowFindSubnodesOfSubclass
    @Test func shallowFindSubnodesOfSubclass() {
        let supernode = Node(layerProvider: { CALayer() })
        let count = 10
        var expected: [Node] = []
        for _ in 0..<count {
            let node = ExtrasTestDisplayNode(layerProvider: { CALayer() })
            supernode.add(subnode: node)
            expected.append(node)
        }
        let found = DisplayNodeExtras.findAllSubnodes(of: supernode, ofType: ExtrasTestDisplayNode.self)
        #expect(
            extrasIDs(found) == extrasIDs(expected),
            "Expecting \(count) ExtrasTestDisplayNode nodes, found \(found.count)"
        )
    }

    // upstream: ASDisplayNodeExtrasTests.testDeepFindSubnodesOfSubclass
    @Test func deepFindSubnodesOfSubclass() {
        let supernode = Node(layerProvider: { CALayer() })

        let count = 2
        let levels = 2
        var expected: [Node] = []
        expected.reserveCapacity(extrasCapacity(count: count, levels: levels))

        extrasAddSubnodes(to: supernode, number: count, remainingLevels: levels, accumulated: &expected)

        let found = DisplayNodeExtras.findAllSubnodes(of: supernode, ofType: ExtrasTestDisplayNode.self)
        #expect(expected.count == 6)
        #expect(
            extrasIDs(found) == extrasIDs(expected),
            "Expecting \(expected.count) ExtrasTestDisplayNode nodes, found \(found.count)"
        )
    }

    // MARK: - Traversal

    // new: performOnEveryNode visits the node and its subtree depth first, pre-order
    @Test func performOnEveryNodeIsDepthFirstPreOrder() {
        let tree = ExtrasTree()
        var visited: [Node] = []
        DisplayNodeExtras.performOnEveryNode(tree.root) { visited.append($0) }
        #expect(extrasIDs(visited) == extrasIDs([tree.root, tree.a, tree.a1, tree.a2, tree.b, tree.b1]))
    }

    // new: performOnEveryNodeBreadthFirst visits level by level
    @Test func performOnEveryNodeBreadthFirstOrder() {
        let tree = ExtrasTree()
        var visited: [Node] = []
        DisplayNodeExtras.performOnEveryNodeBreadthFirst(tree.root) { visited.append($0) }
        #expect(extrasIDs(visited) == extrasIDs([tree.root, tree.a, tree.b, tree.a1, tree.a2, tree.b1]))
    }

    // new: performOnEverySupernode walks nearest first, optionally including the node
    @Test func performOnEverySupernode() {
        let tree = ExtrasTree()
        var visited: [Node] = []
        DisplayNodeExtras.performOnEverySupernode(tree.a1) { visited.append($0) }
        #expect(extrasIDs(visited) == extrasIDs([tree.a, tree.root]))

        visited.removeAll()
        DisplayNodeExtras.performOnEverySupernode(tree.a1, includingSelf: true) { visited.append($0) }
        #expect(extrasIDs(visited) == extrasIDs([tree.a1, tree.a, tree.root]))
    }

    // new: findFirstSupernode starts with the node itself (upstream's documented quirk)
    @Test func findFirstSupernodeIncludesSelf() {
        let tree = ExtrasTree()
        #expect(DisplayNodeExtras.findFirstSupernode(of: tree.a1) { _ in true } === tree.a1)
        #expect(DisplayNodeExtras.findFirstSupernode(of: tree.a1) { $0 === tree.root } === tree.root)
        #expect(DisplayNodeExtras.findFirstSupernode(of: tree.a1) { $0 === tree.b } == nil)
    }

    // new: findFirstSupernode(ofType:) returns the nearest match, including the node itself
    @Test func findFirstSupernodeOfType() {
        let tree = ExtrasTree()
        #expect(DisplayNodeExtras.findFirstSupernode(of: tree.a1, ofType: ExtrasMarkerNode.self) === tree.a)
        #expect(DisplayNodeExtras.findFirstSupernode(of: tree.a2, ofType: ExtrasMarkerNode.self) === tree.a2)
        #expect(DisplayNodeExtras.findFirstSupernode(of: tree.b1, ofType: ExtrasMarkerNode.self) == nil)
    }

    // new: findAllSubnodes excludes the node itself and keeps depth-first order
    @Test func findAllSubnodesExcludesSelf() {
        let tree = ExtrasTree()
        let all = DisplayNodeExtras.findAllSubnodes(of: tree.root) { _ in true }
        #expect(extrasIDs(all) == extrasIDs([tree.a, tree.a1, tree.a2, tree.b, tree.b1]))

        let markers = DisplayNodeExtras.findAllSubnodes(of: tree.root, ofType: ExtrasMarkerNode.self)
        #expect(extrasIDs(markers) == extrasIDs([tree.a, tree.a2]))

        // `a` is a marker but is the node searched from, so it is not included.
        let markersUnderA = DisplayNodeExtras.findAllSubnodes(of: tree.a, ofType: ExtrasMarkerNode.self)
        #expect(extrasIDs(markersUnderA) == extrasIDs([tree.a2]))
    }

    // new: ultimateParent is the root of the tree, or the node itself when it has no supernode
    @Test func ultimateParent() {
        let tree = ExtrasTree()
        #expect(DisplayNodeExtras.ultimateParent(of: tree.b1) === tree.root)
        #expect(DisplayNodeExtras.ultimateParent(of: tree.a) === tree.root)
        #expect(DisplayNodeExtras.ultimateParent(of: tree.root) === tree.root)
    }

    // MARK: - Ancestry

    // new: supernodes / supernodesIncludingSelf yield ancestors nearest first
    @Test func supernodeSequences() {
        let tree = ExtrasTree()
        #expect(extrasIDs(Array(tree.a1.supernodes)) == extrasIDs([tree.a, tree.root]))
        #expect(extrasIDs(Array(tree.a1.supernodesIncludingSelf)) == extrasIDs([tree.a1, tree.a, tree.root]))
        #expect(Array(tree.root.supernodes).isEmpty)
        #expect(extrasIDs(Array(tree.root.supernodesIncludingSelf)) == extrasIDs([tree.root]))
    }

    // new: supernode(type:includingSelf:)
    @Test func supernodeOfType() {
        let tree = ExtrasTree()
        #expect(tree.a1.supernode(type: ExtrasMarkerNode.self) === tree.a)
        #expect(tree.a2.supernode(type: ExtrasMarkerNode.self) === tree.a)
        #expect(tree.a2.supernode(type: ExtrasMarkerNode.self, includingSelf: true) === tree.a2)
        #expect(tree.b1.supernode(type: ExtrasMarkerNode.self, includingSelf: true) == nil)
    }

    // new: ancestryDescription lists the supernodes (tiny descriptions), nearest first, not the node
    @Test func ancestryDescription() throws {
        let tree = ExtrasTree()
        let description = tree.a1.ancestryDescription
        let parentRange = try #require(description.range(of: extrasHex(tree.a)))
        let rootRange = try #require(description.range(of: extrasHex(tree.root)))
        #expect(parentRange.lowerBound < rootRange.lowerBound)
        #expect(!description.contains(extrasHex(tree.a1)))
        #expect(description.contains("ExtrasMarkerNode"))
    }

    // MARK: - Node lookup

    // new: NodeLookup finds the node of a NodeView and of a NodeLayer
    @Test func nodeLookupForDisplayViewAndLayer() {
        let viewNode = Node()
        #expect(viewNode.view is NodeView)
        #expect(NodeLookup.node(for: viewNode.view) === viewNode)
        #expect(NodeLookup.node(for: viewNode.layer) === viewNode)

        let layerNode = Node()
        layerNode.isLayerBacked = true
        #expect(layerNode.layer is NodeLayer)
        #expect(NodeLookup.node(for: layerNode.layer) === layerNode)
    }

    // new: NodeLookup finds synchronous nodes from their plain views and layers (view/layer blocks)
    @Test func nodeLookupForSynchronousNodes() {
        let viewNode = Node(viewProvider: { UIView() })
        let view = viewNode.view
        #expect(!(view is NodeView))
        #expect(NodeLookup.node(for: view) === viewNode)
        #expect(NodeLookup.node(for: view.layer) === viewNode)

        let layerNode = Node(layerProvider: { CALayer() })
        let layer = layerNode.layer
        #expect(!(layer is NodeLayer))
        #expect(NodeLookup.node(for: layer) === layerNode)
    }

    // new: NodeLookup returns nil for views and layers that back no node
    @Test func nodeLookupForUnrelatedObjects() {
        #expect(NodeLookup.node(for: UIView()) == nil)
        #expect(NodeLookup.node(for: CALayer()) == nil)

        // A plain subview added to a node's view is not that node.
        let node = Node()
        let subview = UIView()
        node.view.addSubview(subview)
        #expect(NodeLookup.node(for: subview) == nil)
    }

    // MARK: - Responder chain

    // new: responderChain starts at the receiver and follows `next`; closestViewController finds
    // the view controller owning the hierarchy
    @Test func responderChainAndClosestViewController() {
        let viewController = UIViewController()
        let node = Node()
        viewController.view.add(subnode: node)

        let chain = Array(node.view.responderChain.prefix(3))
        #expect(chain.count == 3)
        #expect(chain.first === node.view)
        #expect(chain.dropFirst().first === viewController.view)
        #expect(chain.last === viewController)

        #expect(node.view.closestViewController === viewController)
        #expect(node.closestViewController === viewController)
    }

    // new: closestViewController is nil outside any view controller
    @Test func closestViewControllerIsNilWithoutController() {
        let node = Node()
        #expect(node.view.closestViewController == nil)
        #expect(node.closestViewController == nil)
        #expect(Array(UIView().responderChain).count == 1)
    }

    // new: idiomatic Node / UIView / CALayer traversal and lookup extensions
    @Test func idiomaticHierarchyExtensions() {
        let root = Node()
        let child = Node()
        let leaf = Node()
        root.add(subnode: child)
        child.add(subnode: leaf)

        #expect(leaf.rootNode === root)
        #expect(leaf.isDescendant(ancestor: root))
        #expect(leaf.firstSupernode(predicate: { $0 === root }) === root)
        #expect(child.closestCommonAncestor(other: leaf) === child)
        #expect(root.allSubnodes(predicate: { _ in true }).count == 2)
        #expect(root.firstSubnode(predicate: { $0 === leaf }) === leaf)

        var visited: [ObjectIdentifier] = []
        root.forEachDescendant { visited.append(ObjectIdentifier($0)) }
        #expect(visited == [ObjectIdentifier(root), ObjectIdentifier(child), ObjectIdentifier(leaf)])

        #expect(root.view.node === root)
        #expect(root.layer.node === root)
        #expect(root.layer.subnodes.map(ObjectIdentifier.init) == [ObjectIdentifier(child)])
        #expect(root.view.collectNodes().map(ObjectIdentifier.init) == [
            ObjectIdentifier(child),
            ObjectIdentifier(leaf),
        ])
    }
}
