import KimeCore
import KimeLayout
import UIKit

/// The view backing a view-backed `Node`.
open class NodeView: UIView {
    /// The node this view backs (stored directly on `NodeView` for fast `UIView.node` lookup).
    package weak var associatedNode: Node?

    /// Strong reference to `associatedNode` while the view has a superview.
    package var keepaliveNode: Node?

    /// Returns the node without a weak load when `keepaliveNode` already retains it.
    @inline(__always) package var resolvedNode: Node? {
        keepaliveNode ?? associatedNode
    }

    /// Set around `superview.addSubview(self)` inside `Node.addSubnodeViewsAndLayers()` to skip
    /// redundant supernode consistency locks in `willMove(toSuperview:)` / `didMoveToSuperview()`.
    package var isAddingToSupernodeView = false

    /// Main-actor mirror of `Node.isInHierarchy` updated by `enterHierarchy()` / `exitHierarchy()`,
    /// avoiding redundant lock acquisitions on every child `NodeView` during `addSubview` / `removeFromSuperview`.
    package var isInHierarchyCached = false

    /// Bitfield of responder calls currently forwarded to the node (`ResponderReentrancy.Method`).
    package var responderCallsInProgress: UInt8 = 0

    /// The display layer that backs this view.
    open override class var layerClass: AnyClass {
        NodeLayer.self
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
    }

    @available(*, unavailable) public required init?(coder: NSCoder) {
        fatalError("NodeView does not support NSCoding")
    }

    open override func willMove(toWindow newWindow: UIWindow?) {
        guard newWindow != nil, !isInHierarchyCached, let node = resolvedNode, !node.isInHierarchy else { return }
        node.enterHierarchy()
    }

    open override func didMoveToWindow() {
        guard window == nil, isInHierarchyCached, let node = resolvedNode, node.isInHierarchy else { return }
        node.exitHierarchy()
    }

    open override func willMove(toSuperview newSuperview: UIView?) {
        let node = resolvedNode
        if superview == nil, newSuperview != nil {
            keepaliveNode = node
        }
        guard !isAddingToSupernodeView, let newSuperview, let node else { return }

        let supernode = node.supernode
        assert(
            supernode?.isLayerBacked != true,
            "Shouldn't be possible for NodeView's supernode to be layer-backed."
        )
        if supernode?.matchesLoadedSuperview(newSuperview) != true {
            NodeLookup.node(for: newSuperview)?.add(subnode: node)
        }
    }

    open override func didMoveToSuperview() {
        guard !isAddingToSupernodeView else { return }
        let node = resolvedNode
        let superview = superview
        if superview == nil {
            if let node, node.isInHierarchy {
                node.exitHierarchy()
            }
            keepaliveNode = nil
        }
        guard let node, let supernode = node.supernode else { return }
        assert(!supernode.isLayerBacked, "Shouldn't be possible for superview's node to be layer-backed.")
        assert(node.isLoaded)
        let needsSupernodeRemoval: Bool = if let superview {
            !supernode.matchesLoadedSuperview(superview)
        } else {
            supernode.isLoaded && !node.hierarchyState.contains(.rasterized)
        }
        if needsSupernodeRemoval {
            node.removeFromSupernode()
        }
    }

    open override func sizeThatFits(_ size: CGSize) -> CGSize {
        resolvedNode?.measure(sizeRange: SizeRange(size: size)).size ?? super.sizeThatFits(size)
    }

    open override func setNeedsDisplay() {
        assertMainThread()
        layer.setNeedsDisplay()
    }

    open override var contentMode: UIView.ContentMode {
        get { CoreAnimationExtras.contentMode(for: layer.contentsGravity) }
        set {
            assert(newValue != .redraw, "Don't do this. Use needsDisplayOnBoundsChange instead.")
            layer.contentsGravity = CoreAnimationExtras.contentsGravity(for: newValue) ?? .resize
        }
    }

    open override var bounds: CGRect {
        get { super.bounds }
        set {
            let node = resolvedNode
            super.bounds = newValue
            node?.threadSafeBounds = newValue
        }
    }

    open override func addGestureRecognizer(_ gestureRecognizer: UIGestureRecognizer) {
        super.addGestureRecognizer(gestureRecognizer)
        resolvedNode?.nodeViewDidAddGestureRecognizer()
    }

    open override func tintColorDidChange() {
        super.tintColorDidChange()
        resolvedNode?.tintColorDidChange()
    }

    open override func layoutMarginsDidChange() {
        let node = resolvedNode
        super.layoutMarginsDidChange()
        node?.layoutMarginsDidChange()
    }

    open override func safeAreaInsetsDidChange() {
        let node = resolvedNode
        super.safeAreaInsetsDidChange()
        node?.safeAreaInsetsDidChange()
    }

    open override func action(for layer: CALayer, forKey event: String) -> (any CAAction)? {
        let uikitAction = super.action(for: layer, forKey: event)
        if let uikitAction, !(uikitAction is NSNull) {
            return uikitAction
        }
        return resolvedNode?.layerAction(event: event) ?? uikitAction
    }

    open override var description: String {
        guard MainThread.isCurrent else { return super.description }
        let node = MainActor.assumeIsolated { self.node }
        return ObjectDescription.make(self, [DescriptionProperty("node", ObjectDescription.tiny(node))])
    }
}
