import KimeCore
import UIKit

public extension Node {
    /// The node's supernodes, nearest first.
    nonisolated var supernodes: UnfoldSequence<Node, (Node?, Bool)> {
        Self.ancestors(startingAt: supernode)
    }

    /// The node and its supernodes, nearest first.
    nonisolated var supernodesIncludingSelf: UnfoldSequence<Node, (Node?, Bool)> {
        Self.ancestors(startingAt: self)
    }

    /// Walks the supernode chain from the starting node, reading one link at a time.
    nonisolated private static func ancestors(startingAt start: Node?) -> UnfoldSequence<Node, (
        Node?,
        Bool
    )> {
        sequence(state: (start, false)) { state -> Node? in
            guard !state.1, let node = state.0 else {
                state.1 = true
                return nil
            }
            state.0 = node.supernode
            return node
        }
    }

    /// The nearest supernode of type `T`, optionally including this node.
    nonisolated func supernode<T: Node>(type: T.Type, includingSelf: Bool = false) -> T? {
        let ancestors = includingSelf ? supernodesIncludingSelf : supernodes
        for ancestor in ancestors {
            if let match = ancestor as? T {
                return match
            }
        }
        return nil
    }

    /// One line per ancestor (tiny descriptions), nearest first, root last.
    nonisolated var ancestryDescription: String {
        supernodes.map { ObjectDescription.tiny($0) }.joined(separator: "\n")
    }

    /// The view controller managing this node's view, found through the responder chain. Main thread.
    @MainActor var closestViewController: UIViewController? {
        assertMainThread()
        // Careful not to trigger node loading here.
        guard isLoaded else { return nil }
        // Get the closest view.
        var layer: CALayer? = layer
        while let current = layer {
            if let view = current.delegate as? UIView {
                return view.closestViewController
            }
            layer = current.superlayer
        }
        return nil
    }
}
