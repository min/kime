import KimeCore
import UIKit

/// Tree traversal and lookup helpers.
package enum DisplayNodeExtras {
    /// Suppresses hierarchy notifications under `node` while `body` runs.
    package static func withHierarchyNotificationsDisabled<R>(
        on node: Node,
        _ body: () throws -> R
    ) rethrows -> R {
        node.incrementVisibilityNotificationsDisabled()
        defer { node.decrementVisibilityNotificationsDisabled() }
        return try body()
    }

    /// Calls `body` on `node` and every descendant, depth first, pre-order.
    package static func performOnEveryNode(
        _ node: Node,
        traverseSublayers: Bool = false,
        _ body: (Node) -> Void
    ) {
        if traverseSublayers, node.isLoaded, MainThread.isCurrent {
            let nodes = MainActor.assumeIsolated {
                var nodes: [Node] = []
                node.performOnEveryNodeTraversingLayers { nodes.append($0) }
                return nodes
            }
            nodes.forEach(body)
            return
        }
        body(node)
        for subnode in node.subnodes {
            performOnEveryNode(subnode, traverseSublayers: traverseSublayers, body)
        }
    }

    /// Calls `body` on `node` and every descendant, breadth first.
    package static func performOnEveryNodeBreadthFirst(_ node: Node, _ body: (Node) -> Void) {
        var queue = [node]
        var index = 0
        while index < queue.count {
            let current = queue[index]
            index += 1
            body(current)
            queue.append(contentsOf: current.subnodes)
        }
    }

    /// Calls `body` on every ancestor of `node`, nearest first, optionally including `node`.
    package static func performOnEverySupernode(
        _ node: Node,
        includingSelf: Bool = false,
        _ body: (Node) -> Void
    ) {
        for ancestor in includingSelf ? node.supernodesIncludingSelf : node.supernodes {
            body(ancestor)
        }
    }

    /// The root of `node`'s tree, including `node` itself.
    package static func ultimateParent(of node: Node) -> Node {
        var current = node
        while let supernode = current.supernode {
            current = supernode
        }
        return current
    }

    /// The first ancestor (or `node`) for which `predicate` holds.
    package static func findFirstSupernode(
        of node: Node,
        where predicate: (Node) -> Bool
    ) -> Node? {
        node.supernodesIncludingSelf.first(where: predicate)
    }

    /// The first ancestor (or `node`) of type `T`.
    package static func findFirstSupernode<T: Node>(of node: Node, ofType type: T.Type) -> T? {
        findFirstSupernode(of: node) { $0 is T } as? T
    }

    /// The closest node that is an ancestor of (or equal to) both nodes; nil when they share no tree.
    package static func findClosestCommonAncestor(_ node1: Node, _ node2: Node) -> Node? {
        let possibleAncestor = node1.supernodesIncludingSelf.first { candidate in
            node2.supernodesIncludingSelf.contains { $0 === candidate }
        }
        assert(possibleAncestor != nil, "Could not find a common ancestor between node1: \(node1) and node2: \(node2)")
        return possibleAncestor
    }

    /// All descendants (not `node`) satisfying `predicate`, depth first.
    package static func findAllSubnodes(of node: Node, where predicate: (Node) -> Bool) -> [Node] {
        var result: [Node] = []
        collectSubnodes(of: node, into: &result, where: predicate)
        return result
    }

    private static func collectSubnodes(
        of node: Node,
        into result: inout [Node],
        where predicate: (Node) -> Bool
    ) {
        for subnode in node.subnodes {
            if predicate(subnode) {
                result.append(subnode)
            }
            collectSubnodes(of: subnode, into: &result, where: predicate)
        }
    }

    /// All descendants of type `T`.
    package static func findAllSubnodes<T: Node>(of node: Node, ofType type: T.Type) -> [T] {
        findAllSubnodes(of: node) { $0 is T }.compactMap { $0 as? T }
    }

    /// The first descendant (or `node`) satisfying `predicate`, depth first (post-order).
    package static func findFirstNode(in node: Node, where predicate: (Node) -> Bool) -> Node? {
        findFirstNode(in: node, includingStartNode: true, where: predicate)
    }

    private static func findFirstNode(
        in node: Node,
        includingStartNode: Bool,
        where predicate: (Node) -> Bool
    ) -> Node? {
        for subnode in node.subnodes {
            if let found = findFirstNode(in: subnode, includingStartNode: true, where: predicate) {
                return found
            }
        }
        return (includingStartNode && predicate(node)) ? node : nil
    }

    /// The first descendant (not `node`) satisfying `predicate`.
    package static func findFirstSubnode(of node: Node, where predicate: (Node) -> Bool) -> Node? {
        findFirstNode(in: node, includingStartNode: false, where: predicate)
    }

    /// The first descendant of type `T`.
    package static func findFirstSubnode<T: Node>(of node: Node, ofType type: T.Type) -> T? {
        findFirstSubnode(of: node) { $0 is T } as? T
    }

    /// Nodes in the layer tree under `view`, depth first, in sublayer order.
    @MainActor package static func collectDisplayNodes(in view: UIView) -> [Node] {
        var result: [Node] = []
        for sublayer in view.layer.sublayers ?? [] {
            collectDisplayNodes(in: sublayer, into: &result)
        }
        return result
    }

    @MainActor private static func collectDisplayNodes(in layer: CALayer, into result: inout [Node]) {
        if let node = NodeLookup.node(for: layer) {
            result.append(node)
        }
        for sublayer in layer.sublayers ?? [] {
            collectDisplayNodes(in: sublayer, into: &result)
        }
    }

    /// The nodes whose layers are sublayers of `layer`.
    @MainActor package static func subnodesOfLayer(_ layer: CALayer) -> [Node] {
        (layer.sublayers ?? []).compactMap { NodeLookup.node(for: $0) }
    }

    /// Whether `node` is in the visible interface state.
    package static func isVisibleInHierarchy(_ node: Node) -> Bool {
        node.interfaceState.contains(.visible)
    }

    /// The interface state for `node` given `window`.
    package static func interfaceState(forDisplayNode node: Node, window: UIWindow?) -> InterfaceState {
        assert(!node.isLayerBacked, "displayNode must not be layer backed as it may have a nil window")
        if node.supportsRangeManagedInterfaceState {
            let interfaceState = node.pendingInterfaceState
            return window == nil ? interfaceState.subtracting(.visible) : interfaceState
        }
        return window == nil ? [] : [.visible, .display]
    }

    /// Whether `node` is a subnode of `ancestor`, at any depth.
    package static func isDescendant(_ node: Node, of ancestor: Node) -> Bool {
        node.supernodes.contains { $0 === ancestor }
    }
}
