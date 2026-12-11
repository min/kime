import KimeDisplay
import Synchronization

/// Node whose view/layer backing is chosen by `MarkdownNodeBacking`.
protocol MarkdownBackedNode: Node {
    nonisolated var needsOwnView: Bool { get }
    nonisolated var requiresView: Bool { get }
    nonisolated var backedChildren: [Node] { get }
}

extension MarkdownBackedNode {
    nonisolated var needsOwnView: Bool {
        false
    }

    nonisolated var requiresView: Bool {
        false
    }

    nonisolated var backedChildren: [Node] {
        []
    }
}

/// Chooses between view-backed and layer-backed subtrees for KimeMarkdownUI nodes.
enum MarkdownNodeBacking {
    @TaskLocal static var isBuildingParent = false

    nonisolated static func update(root: Node) -> Bool {
        var entries: [(node: Node, needsView: Bool)] = []
        visit(root, inherited: false, into: &entries)
        for entry in entries.reversed() where entry.needsView {
            set(entry.node, layerBacked: false)
        }
        for entry in entries where !entry.needsView {
            set(entry.node, layerBacked: true)
        }
        return entries.allSatisfy { entry in
            !entry.needsView || entry.node.withLock { !(entry.node.isLoaded && entry.node.isLayerBacked) }
        }
    }

    @discardableResult nonisolated private static func visit(
        _ node: Node,
        inherited: Bool,
        into entries: inout [(node: Node, needsView: Bool)]
    ) -> Bool {
        var needsView = inherited
        if let backed = node as? any MarkdownBackedNode {
            let requiresView = inherited || backed.requiresView
            needsView = requiresView || backed.needsOwnView
            for child in backed.backedChildren where visit(child, inherited: requiresView, into: &entries) {
                needsView = true
            }
        }
        if !needsView, node.withLock({ node.isLoaded && !node.isLayerBacked }) {
            needsView = true
        }
        entries.append((node, needsView))
        return needsView
    }

    nonisolated static func set(_ node: Node, layerBacked: Bool) {
        node.withLock {
            guard !node.isLoaded, node.isLayerBacked != layerBacked else { return }
            node.isLayerBacked = layerBacked
        }
    }
}

/// Thread-safe bounded dictionary cache shared by font, symbol, paragraph, pitch, and marker caches.
final class BoundedCache<Key: Hashable & Sendable, Value: Sendable>: Sendable {
    private let limit: Int
    private let storage = Mutex<[Key: Value]>([:])

    nonisolated init(limit: Int) {
        self.limit = limit
    }

    nonisolated func value(for key: Key, build: () -> Value) -> Value {
        if let cached = storage.withLock({ $0[key] }) {
            return cached
        }
        let value = build()
        store(value, for: key)
        return value
    }

    nonisolated func optionalValue(for key: Key, build: () -> Value?) -> Value? {
        if let cached = storage.withLock({ $0[key] }) {
            return cached
        }
        guard let value = build() else { return nil }
        store(value, for: key)
        return value
    }

    nonisolated private func store(_ value: Value, for key: Key) {
        storage.withLock { cache in
            if cache.count >= limit {
                cache.removeAll(keepingCapacity: true)
            }
            cache[key] = value
        }
    }
}
