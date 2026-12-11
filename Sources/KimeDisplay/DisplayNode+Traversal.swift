import UIKit

public extension Node {
    /// The root of this node's tree, including `self`.
    nonisolated var rootNode: Node {
        DisplayNodeExtras.ultimateParent(of: self)
    }

    /// Whether this node is currently in the `.visible` interface state.
    nonisolated var isVisibleInHierarchy: Bool {
        DisplayNodeExtras.isVisibleInHierarchy(self)
    }

    /// Calls `body` on `self` and every descendant, depth first, pre-order.
    nonisolated func forEachDescendant(traverseSublayers: Bool = false, body: (Node) -> Void) {
        DisplayNodeExtras.performOnEveryNode(self, traverseSublayers: traverseSublayers, body)
    }

    /// Calls `body` on `self` and every descendant, breadth first.
    nonisolated func forEachDescendantBreadthFirst(body: (Node) -> Void) {
        DisplayNodeExtras.performOnEveryNodeBreadthFirst(self, body)
    }

    /// Calls `body` on every ancestor of this node, nearest first, optionally including `self`.
    nonisolated func forEachSupernode(includingSelf: Bool = false, body: (Node) -> Void) {
        DisplayNodeExtras.performOnEverySupernode(self, includingSelf: includingSelf, body)
    }

    /// The first ancestor (or `self`) satisfying `predicate`.
    nonisolated func firstSupernode(predicate: (Node) -> Bool) -> Node? {
        DisplayNodeExtras.findFirstSupernode(of: self, where: predicate)
    }

    /// The first ancestor (or `self`) of type `T`.
    nonisolated func firstSupernode<T: Node>(type: T.Type) -> T? {
        DisplayNodeExtras.findFirstSupernode(of: self, ofType: type)
    }

    /// The closest node that is an ancestor of (or equal to) both `self` and `other`.
    nonisolated func closestCommonAncestor(other: Node) -> Node? {
        DisplayNodeExtras.findClosestCommonAncestor(self, other)
    }

    /// All descendants (excluding `self`) satisfying `predicate`, depth first.
    nonisolated func allSubnodes(predicate: (Node) -> Bool) -> [Node] {
        DisplayNodeExtras.findAllSubnodes(of: self, where: predicate)
    }

    /// All descendants (excluding `self`) of type `T`, depth first.
    nonisolated func allSubnodes<T: Node>(type: T.Type) -> [T] {
        DisplayNodeExtras.findAllSubnodes(of: self, ofType: type)
    }

    /// The first descendant (or `self`) satisfying `predicate`, depth first.
    nonisolated func firstNode(predicate: (Node) -> Bool) -> Node? {
        DisplayNodeExtras.findFirstNode(in: self, where: predicate)
    }

    /// The first descendant (excluding `self`) satisfying `predicate`, depth first.
    nonisolated func firstSubnode(predicate: (Node) -> Bool) -> Node? {
        DisplayNodeExtras.findFirstSubnode(of: self, where: predicate)
    }

    /// The first descendant (excluding `self`) of type `T`, depth first.
    nonisolated func firstSubnode<T: Node>(type: T.Type) -> T? {
        DisplayNodeExtras.findFirstSubnode(of: self, ofType: type)
    }

    /// Whether `self` is a descendant of `ancestor` at any depth.
    nonisolated func isDescendant(ancestor: Node) -> Bool {
        DisplayNodeExtras.isDescendant(self, of: ancestor)
    }
}

public extension UIView {
    /// The `Node` backing this view, if any.
    @MainActor var node: Node? {
        NodeLookup.node(for: self)
    }

    /// All `Node`s in this view's layer subtree, depth first, in sublayer order.
    @MainActor func collectNodes() -> [Node] {
        DisplayNodeExtras.collectDisplayNodes(in: self)
    }
}

public extension CALayer {
    /// The `Node` backing this layer, if any.
    @MainActor var node: Node? {
        NodeLookup.node(for: self)
    }

    /// The `Node`s whose layers are direct sublayers of this layer.
    @MainActor var subnodes: [Node] {
        DisplayNodeExtras.subnodesOfLayer(self)
    }
}
