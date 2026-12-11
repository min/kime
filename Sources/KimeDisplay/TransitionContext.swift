import KimeCore
import KimeLayout
import UIKit

/// Which side of a layout transition.
public enum TransitionContextKey: Sendable, Hashable {
    case from, to
}

/// What `animateLayoutTransition(context:)` receives. Main thread.
@MainActor public protocol ContextTransitioning: AnyObject {
    var isAnimated: Bool { get }
    func layout(key: TransitionContextKey) -> ComputedLayout?
    func sizeRange(key: TransitionContextKey) -> SizeRange
    func subnodes(key: TransitionContextKey) -> [Node]
    var insertedSubnodes: [Node] { get }
    var removedSubnodes: [Node] { get }
    func initialFrame(node: Node) -> CGRect
    func finalFrame(node: Node) -> CGRect
    func complete(didComplete: Bool)
}

/// Concrete transition context backed by a `LayoutTransition`.
@MainActor public final class TransitionContext: ContextTransitioning {
    public let isAnimated: Bool
    private let layoutTransition: LayoutTransition
    private let completion: @MainActor (TransitionContext, Bool) -> Void

    package init(
        animated: Bool,
        layoutTransition: LayoutTransition,
        completion: @escaping @MainActor (TransitionContext, Bool) -> Void
    ) {
        isAnimated = animated
        self.layoutTransition = layoutTransition
        self.completion = completion
    }

    public func layout(key: TransitionContextKey) -> ComputedLayout? {
        layoutTransition.layout(forKey: key)
    }

    public func sizeRange(key: TransitionContextKey) -> SizeRange {
        layoutTransition.constrainedSize(forKey: key)
    }

    public func subnodes(key: TransitionContextKey) -> [Node] {
        (layout(key: key)?.sublayouts ?? []).compactMap { $0.element as? Node }
    }

    public var insertedSubnodes: [Node] {
        layoutTransition.insertedSubnodes
    }

    public var removedSubnodes: [Node] {
        layoutTransition.removedSubnodes
    }

    public func initialFrame(node: Node) -> CGRect {
        layout(key: .from)?.frame(element: node) ?? .null
    }

    public func finalFrame(node: Node) -> CGRect {
        layout(key: .to)?.frame(element: node) ?? .null
    }

    public func complete(didComplete: Bool) {
        completion(self, didComplete)
    }
}

/// Captures a node and its alpha for fade animations during a layout transition.
@MainActor package final class AnimatedTransitionContext {
    package let node: Node
    package let alpha: CGFloat

    package init(node: Node, alpha: CGFloat) {
        self.node = node
        self.alpha = alpha
    }
}
