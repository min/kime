import KimeCore
import KimeLayout
import UIKit

/// The layer backing a `Node`. Main thread only after creation.
open class NodeLayer: CALayer {
    /// The node this layer backs (stored directly on `NodeLayer` for fast `CALayer.node` lookup).
    package weak var associatedNode: Node?

    /// The object asked to display the layer's contents; the node by default.
    package weak var asyncDelegate: DisplayLayerDelegate?

    /// Whether display happens on a background queue. Default true.
    public var displaysAsynchronously = true

    /// Whether `display` is suspended; setting to false triggers display.
    public var isDisplaySuspended = false {
        didSet {
            assertMainThread()
            guard isDisplaySuspended != oldValue else { return }
            if !isDisplaySuspended {
                if !skipNextResumeNeedsDisplay {
                    setNeedsDisplay()
                }
            } else {
                cancelAsyncDisplay()
            }
        }
    }

    /// Set temporarily by `setDisplaySuspended(_:implementsDisplay:)` to avoid marking container
    /// layers dirty when their `Node` does not implement display.
    private var skipNextResumeNeedsDisplay = false

    /// Updates `isDisplaySuspended`, skipping `setNeedsDisplay()` on resume when the owning node
    /// does not draw its own contents (`implementsDisplay == false`).
    package func setDisplaySuspended(_ suspended: Bool, implementsDisplay: Bool) {
        assertMainThread()
        guard isDisplaySuspended != suspended else { return }
        if !suspended, !implementsDisplay {
            skipNextResumeNeedsDisplay = true
            isDisplaySuspended = false
            skipNextResumeNeedsDisplay = false
        } else {
            isDisplaySuspended = suspended
        }
    }

    /// Whether a text-highlight overlay may draw on this layer. Default false.
    public var allowsHighlightDrawing = false

    /// Display was requested while bounds were empty; redisplay when bounds become non-empty.
    package var attemptedDisplayWhileZeroSized = false

    /// Inline `NodeLookup` record (transaction bookkeeping, delegate proxy), avoiding side-table copies.
    package var lookupRecord = NodeLookup.LayerRecord()

    /// Whether the delegate receives bounds size changes through `DisplayLayerBoundsObserving`.
    package var reportsBoundsChangesToDelegate = false

    public override init() {
        super.init()
    }

    /// CALayer's presentation-layer copy initialiser.
    public override init(layer: Any) {
        super.init(layer: layer)
    }

    @available(*, unavailable) public required init?(coder: NSCoder) {
        fatalError("NodeLayer does not support NSCoding")
    }

    open override class func defaultValue(forKey key: String) -> Any? {
        switch key {
        case "opaque": true
        case "contentsScale": ScreenScale.current
        default: super.defaultValue(forKey: key)
        }
    }

    open override class func defaultAction(forKey event: String) -> (any CAAction)? {
        NSNull()
    }

    /// Also updates the node's `threadSafeBounds` and redisplays after a zero-sized display attempt.
    open override var bounds: CGRect {
        get { super.bounds }
        set {
            guard NonFatalAssertion.check(
                newValue.isValidForLayout,
                "Caught attempt to set invalid bounds \(newValue) on \(self)."
            ) else { return }
            let oldSize = reportsBoundsChangesToDelegate ? super.bounds.size : .zero
            super.bounds = newValue
            associatedNode?.threadSafeBounds = newValue
            if attemptedDisplayWhileZeroSized, !newValue.isEmpty, !needsDisplayOnBoundsChange {
                attemptedDisplayWhileZeroSized = false
                setNeedsDisplay()
            }
            if reportsBoundsChangesToDelegate {
                let appliedValue = super.bounds
                if oldSize != appliedValue.size, let observer = delegate as? any DisplayLayerBoundsObserving {
                    MainActor.assumeIsolated { observer.layerDidChangeBounds(appliedValue) }
                }
            }
        }
    }

    open override func layoutSublayers() {
        assertMainThread()
        super.layoutSublayers()
        guard let associatedNode else { return }
        MainActor.assumeIsolated { associatedNode.layoutPass() }
    }

    open override func setNeedsLayout() {
        assertMainThread()
        super.setNeedsLayout()
    }

    open override var description: String {
        guard let associatedNode else { return super.description }
        return ObjectDescription.make(self, [DescriptionProperty("node", ObjectDescription.tiny(associatedNode))])
    }
}

/// Delegate notified of bounds size changes when `reportsBoundsChangesToDelegate` is enabled.
@MainActor package protocol DisplayLayerBoundsObserving: AnyObject, Sendable {
    func layerDidChangeBounds(_ newBounds: CGRect)
}

/// Receives display callbacks for a `NodeLayer` on the main thread.
package protocol DisplayLayerDelegate: AnyObject {
    func displayAsyncLayer(_ layer: NodeLayer, asynchronously: Bool)
    func cancelDisplayAsyncLayer(_ layer: NodeLayer)
    func willDisplayAsyncLayer(_ layer: NodeLayer, asynchronously: Bool)
    func didDisplayAsyncLayer(_ layer: NodeLayer)
}
