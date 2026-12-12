import KimeCore
import KimeLayout
import UIKit

/// Bridged properties may be read/written from any thread before load (pending state).
/// After load: reads assert main thread; main-thread writes hit view/layer directly;
/// off-main writes record in pending state and register with `PendingStateController`.
public extension Node {
    // MARK: Shared plumbing

    /// Reads pending state until loaded, then reads the backing view or layer with thread affinity.
    nonisolated package func bridgedValue<Value>(_ key: BridgedKey<Value>) -> Value {
        assertThreadAffinity()
        let property = key.property
        return withLock {
            guard storage._layer != nil, MainThread.isCurrent else {
                return storage._pendingViewState[key]
            }
            MainActor.assumeIsolated {
                let (view, layer) = withLock { (storage._view, storage._layer) }
                guard let layer else { return }
                storage._bridgeTransfer = BridgedPropertyTable.rawValue(for: property, view: view, layer: layer)
            }
            let raw = storage._bridgeTransfer
            storage._bridgeTransfer = nil
            if let raw, let value = raw as? Value {
                return value
            }
            return PendingState()[key]
        }
    }

    /// Writes a bridged property.
    nonisolated package func setBridgedValue<Value>(_ value: Value, for key: BridgedKey<Value>) {
        let property = key.property
        withLock {
            if lockedShouldApplyBridgedWrite(), storage._layer != nil {
                storage._bridgeTransfer = value
                MainActor.assumeIsolated {
                    let (view, layer, raw) = withLock { (storage._view, storage._layer, storage._bridgeTransfer) }
                    guard let layer, let raw else { return }
                    BridgedPropertyTable.setRawValue(raw, for: property, view: view, layer: layer)
                }
                storage._bridgeTransfer = nil
            } else {
                storage._pendingViewState[key] = value
            }
        }
    }

    /// On main, writes go to a loaded view/layer; off main they go to pending state and register once. Lock held.
    internal nonisolated func lockedShouldApplyBridgedWrite() -> Bool {
        let loaded = storage._layer != nil
        if MainThread.isCurrent {
            return loaded
        }
        if loaded, !storage._pendingViewState.hasChanges {
            PendingStateController.shared.register(self)
        }
        return false
    }

    /// Whether frame and background colour must be applied directly to a synchronous backing view.
    nonisolated package var needsSpecialPropertiesHandling: Bool {
        withLock { isSynchronous && !storage._flags.layerBacked }
    }

    /// Applies and clears the pending state on main.
    @MainActor package func applyPendingViewState() {
        instanceLock.lock()
        let hadNeedsLayout = storage._pendingViewState.needsLayout
        if hadNeedsLayout {
            instanceLock.unlock()
            invalidateLayout()
            instanceLock.lock()
        }
        lockedApplyPendingViewState()
        let observer = hadNeedsLayout ? storage._layoutInvalidationObserver : nil
        instanceLock.unlock()
        observer?.nodeDidInvalidateLayout(self)
    }

    /// Applies pending state while loading the view or layer. Lock held.
    @MainActor package func lockedApplyPendingStateToViewOrLayer(isInitialLoad: Bool = false) {
        assert(storage._layer != nil, "must have a view or layer")
        lockedApplyPendingViewState(isInitialLoad: isInitialLoad && !isSynchronous)

        if let asyncLayer = storage._layer as? NodeLayer {
            if storage._flags.displaySuspended {
                asyncLayer.isDisplaySuspended = true
            }
            if !storage._flags.displaysAsynchronously {
                asyncLayer.displaysAsynchronously = false
            }
        }
    }

    /// Lock held.
    @MainActor private func lockedApplyPendingViewState(isInitialLoad: Bool = false) {
        guard let layer = storage._layer else {
            assertionFailure("Expected node to be loaded before applying pending state.")
            return
        }
        guard storage._pendingViewState.hasChanges else { return }
        // Swap out before invoking UIKit setters, which can re-enter the node.
        var pending = PendingState()
        swap(&pending, &storage._pendingViewState)
        if storage._flags.layerBacked {
            pending.apply(to: layer, isInitialLoad: isInitialLoad)
            if pending.isSet(.backgroundColor) {
                // A layer has no traits to resolve a dynamic colour with: use the node's, as the setter of a
                // loaded node does (a view resolves the colour for its own traits).
                layer.backgroundColor = storage._backgroundColor?.resolved(for: storage._traitCollection).cgColor
            }
        } else if let view = storage._view {
            let specialPropertiesHandling = isSynchronous && !storage._flags.layerBacked
            pending.apply(
                to: view,
                specialPropertiesHandling: specialPropertiesHandling,
                isInitialLoad: isInitialLoad
            )
        }
    }

    // MARK: Display and layout requests

    internal nonisolated func baseSetNeedsDisplay() {
        let (isRasterized, shouldApply, view, layer) = withLock { () -> (Bool, Bool, UIView?, CALayer?) in
            let isRasterized = storage._hierarchyState.contains(.rasterized)
            let shouldApply = lockedShouldApplyBridgedWrite()
            if !isRasterized, !shouldApply {
                storage._pendingViewState.needsDisplay = true
            }
            return (isRasterized, shouldApply, storage._view, storage._layer)
        }

        if isRasterized {
            MainThread.perform {
                var container = self.supernode
                while let candidate = container, !candidate.rasterizesSubtree {
                    container = candidate.supernode
                }
                container?.setNeedsDisplay()
            }
        } else {
            if shouldApply {
                MainActor.assumeIsolated {
                    if let view {
                        view.setNeedsDisplay()
                    } else {
                        layer?.setNeedsDisplay()
                    }
                }
            }
            scheduleDisplay()
        }
    }

    internal nonisolated func bridgedSetNeedsLayout() {
        let (shouldApply, loaded, view, layer, observer) = withLock {
            () -> (Bool, Bool, UIView?, CALayer?, (any NodeLayoutInvalidationObserver)?) in
            let shouldApply = lockedShouldApplyBridgedWrite()
            let loaded = storage._layer != nil
            if !shouldApply, loaded {
                storage._pendingViewState.needsLayout = true
            }
            return (shouldApply, loaded, storage._view, storage._layer, storage._layoutInvalidationObserver)
        }
        if shouldApply {
            invalidateLayout()
            MainActor.assumeIsolated {
                if let view {
                    view.setNeedsLayout()
                } else {
                    layer?.setNeedsLayout()
                }
                observer?.nodeDidInvalidateLayout(self)
            }
        } else if !loaded {
            invalidateLayout()
            if let observer {
                MainThread.perform {
                    observer.nodeDidInvalidateLayout(self)
                }
            }
        } else if let observer {
            MainThread.perform {
                self.applyPendingViewState()
                observer.nodeDidInvalidateLayout(self)
            }
        }
    }

    /// Performs a layout pass now if needed; any thread.
    nonisolated func layoutIfNeeded() {
        let (shouldApply, loaded, view, layer) = withLock { () -> (Bool, Bool, UIView?, CALayer?) in
            let shouldApply = lockedShouldApplyBridgedWrite()
            let loaded = storage._layer != nil
            if !shouldApply, loaded {
                storage._pendingViewState.needsLayoutIfNeeded = true
            }
            return (shouldApply, loaded, storage._view, storage._layer)
        }
        if shouldApply {
            MainActor.assumeIsolated {
                if let view {
                    view.layoutIfNeeded()
                } else {
                    layer?.layoutIfNeeded()
                }
            }
        } else if !loaded {
            if MainThread.isCurrent {
                MainActor.assumeIsolated { layoutPass() }
            } else {
                MainThread.perform { self.layoutPass() }
            }
        }
    }

    // MARK: Geometry

    /// The frame derived from bounds, position, and anchor point, ignoring transforms.
    nonisolated var frame: CGRect {
        get {
            assertThreadAffinity()
            return withLock {
                if storage._layer == nil, storage._pendingViewState.isSet(.frame) {
                    return storage._pendingViewState[.frame]
                }
                let position = self.position
                let bounds = self.bounds
                let anchorPoint = self.anchorPoint
                let origin = CGPoint(
                    x: position.x - bounds.size.width * anchorPoint.x,
                    y: position.y - bounds.size.height * anchorPoint.y
                )
                return CGRect(origin: origin, size: bounds.size)
            }
        }
        set {
            enum Action { case none, setToView(UIView), setToLoadedLayer }
            let isMainThread = MainThread.isCurrent
            let action = withLock { () -> Action in
                let specialPropertiesHandling = isSynchronous && !storage._flags.layerBacked
                let nodeLoaded = storage._layer != nil
                if !specialPropertiesHandling {
                    if nodeLoaded {
                        if isMainThread {
                            return .setToLoadedLayer
                        }
                        _ = lockedShouldApplyBridgedWrite()
                        storage._pendingViewState[.frame] = newValue
                        return .none
                    }
                    let origin = storage._pendingViewState[.bounds].origin
                    let anchorPoint = storage._pendingViewState[.anchorPoint]
                    let (newBounds, newPosition) = PendingState.boundsAndPosition(
                        forFrame: newValue, boundsOrigin: origin, anchorPoint: anchorPoint
                    )
                    guard NonFatalAssertion.check(
                        newBounds.isValidForLayout && newPosition.isValidForLayout,
                        "Node.frame - The new frame (\(newValue)) is invalid and unsafe to be set."
                    ) else { return .none }
                    storage._pendingViewState[.bounds] = newBounds
                    storage._threadSafeBounds = newBounds
                    storage._pendingViewState[.position] = newPosition
                    return .none
                }
                if nodeLoaded, isMainThread, let view = storage._view {
                    return .setToView(view)
                }
                _ = lockedShouldApplyBridgedWrite()
                storage._pendingViewState[.frame] = newValue
                return .none
            }
            switch action {
            case .none:
                break
            case .setToView(let view):
                MainActor.assumeIsolated { view.frame = newValue }
            case .setToLoadedLayer:
                MainActor.assumeIsolated {
                    let (view, layer) = self.withLock { (self.storage._view, self.storage._layer) }
                    guard let layer else { return }
                    let (newBounds, newPosition) = PendingState.boundsAndPosition(
                        forFrame: newValue, boundsOrigin: layer.bounds.origin, anchorPoint: layer.anchorPoint
                    )
                    guard NonFatalAssertion.check(
                        newBounds.isValidForLayout && newPosition.isValidForLayout,
                        "Node.frame - The new frame (\(newValue)) is invalid and unsafe to be set."
                    ) else { return }
                    if let view {
                        view.bounds = newBounds
                    } else {
                        layer.bounds = newBounds
                    }
                    layer.position = newPosition
                    if !(view is NodeView), !(layer is NodeLayer) {
                        self.threadSafeBounds = newBounds
                    }
                }
            }
        }
    }

    /// Main-actor fast path for `frame = newValue` (avoids `MainActor.assumeIsolated` closure
    /// allocation and double-locking when laying out subnodes on the main thread).
    @MainActor func setFrameOnMain(_ newValue: CGRect) {
        enum Action { case none, setToView(UIView), setToLoadedLayer(UIView?, CALayer) }
        let action = withLock { () -> Action in
            let specialPropertiesHandling = isSynchronous && !storage._flags.layerBacked
            if !specialPropertiesHandling {
                if let layer = storage._layer {
                    return .setToLoadedLayer(storage._view, layer)
                }
                let origin = storage._pendingViewState[.bounds].origin
                let anchorPoint = storage._pendingViewState[.anchorPoint]
                let (newBounds, newPosition) = PendingState.boundsAndPosition(
                    forFrame: newValue, boundsOrigin: origin, anchorPoint: anchorPoint
                )
                guard NonFatalAssertion.check(
                    newBounds.isValidForLayout && newPosition.isValidForLayout,
                    "Node.frame - The new frame (\(newValue)) is invalid and unsafe to be set."
                ) else { return .none }
                storage._pendingViewState[.bounds] = newBounds
                storage._threadSafeBounds = newBounds
                storage._pendingViewState[.position] = newPosition
                return .none
            }
            if storage._layer != nil, let view = storage._view {
                return .setToView(view)
            }
            _ = lockedShouldApplyBridgedWrite()
            storage._pendingViewState[.frame] = newValue
            return .none
        }
        switch action {
        case .none:
            break
        case .setToView(let view):
            if view.frame != newValue {
                view.frame = newValue
            }
        case .setToLoadedLayer(let view, let layer):
            let currentBounds = view?.bounds ?? layer.bounds
            let (newBounds, newPosition) = PendingState.boundsAndPosition(
                forFrame: newValue, boundsOrigin: currentBounds.origin, anchorPoint: layer.anchorPoint
            )
            guard NonFatalAssertion.check(
                newBounds.isValidForLayout && newPosition.isValidForLayout,
                "Node.frame - The new frame (\(newValue)) is invalid and unsafe to be set."
            ) else { return }
            let boundsChanged = currentBounds != newBounds
            if boundsChanged {
                if let view {
                    view.bounds = newBounds
                } else {
                    layer.bounds = newBounds
                }
            }
            if layer.position != newPosition {
                layer.position = newPosition
            }
            if boundsChanged, !(view is NodeView), !(layer is NodeLayer) {
                threadSafeBounds = newBounds
            }
        }
    }

    /// Default `.zero`. Also updates `threadSafeBounds`.
    nonisolated var bounds: CGRect {
        get { bridgedValue(.bounds) }
        set {
            let applyOnMain = withLock { () -> Bool in
                storage._threadSafeBounds = newValue
                if lockedShouldApplyBridgedWrite(), storage._layer != nil {
                    return true
                }
                storage._pendingViewState[.bounds] = newValue
                return false
            }
            if applyOnMain {
                MainActor.assumeIsolated {
                    let (view, layer) = self.withLock { (self.storage._view, self.storage._layer) }
                    if let view {
                        view.bounds = newValue
                    } else {
                        layer?.bounds = newValue
                    }
                }
            }
        }
    }

    /// Bounds readable from any thread, also after load.
    nonisolated package var threadSafeBounds: CGRect {
        get { withLock { storage._threadSafeBounds } }
        set { withLock { storage._threadSafeBounds = newValue } }
    }

    /// Default `.zero`.
    nonisolated var position: CGPoint {
        get { bridgedValue(.position) }
        set {
            let applyOnMain = withLock { () -> Bool in
                if lockedShouldApplyBridgedWrite(), storage._layer != nil {
                    return true
                }
                storage._pendingViewState[.position] = newValue
                return false
            }
            if applyOnMain {
                MainActor.assumeIsolated {
                    let layer = self.withLock { self.storage._layer }
                    layer?.position = newValue
                }
            }
        }
    }

    /// Default (0.5, 0.5).
    nonisolated var anchorPoint: CGPoint {
        get { bridgedValue(.anchorPoint) }
        set { setBridgedValue(newValue, for: .anchorPoint) }
    }

    /// Default 0.
    nonisolated var zPosition: CGFloat {
        get { bridgedValue(.zPosition) }
        set { setBridgedValue(newValue, for: .zPosition) }
    }

    /// Default identity.
    nonisolated var transform: CATransform3D {
        get { bridgedValue(.transform) }
        set { setBridgedValue(newValue, for: .transform) }
    }

    /// The layer's `sublayerTransform`. Default identity.
    nonisolated var subnodeTransform: CATransform3D {
        get { bridgedValue(.sublayerTransform) }
        set { setBridgedValue(newValue, for: .sublayerTransform) }
    }

    // MARK: Appearance

    /// Default 1 (`opacity` on layers).
    nonisolated var alpha: CGFloat {
        get { bridgedValue(.alpha) }
        set { setBridgedValue(newValue, for: .alpha) }
    }

    /// Default false (`masksToBounds` on layers).
    nonisolated var clipsToBounds: Bool {
        get { bridgedValue(.clipsToBounds) }
        set { setBridgedValue(newValue, for: .clipsToBounds) }
    }

    /// Default false.
    nonisolated var isHidden: Bool {
        get { bridgedValue(.isHidden) }
        set { setBridgedValue(newValue, for: .isHidden) }
    }

    /// Also marks the layer as needing display when it changes.
    internal nonisolated func baseSetOpaque(_ isOpaque: Bool) {
        withLock {
            if lockedShouldApplyBridgedWrite(), let layer = storage._layer {
                let view = storage._view
                let changed = MainActor.assumeIsolated { () -> Bool in
                    let oldOpaque = layer.isOpaque
                    BridgedPropertyTable.setValue(isOpaque, for: .isOpaque, view: view, layer: layer)
                    return oldOpaque != isOpaque
                }
                if changed {
                    setNeedsDisplay()
                }
            } else {
                storage._pendingViewState[.isOpaque] = isOpaque
            }
        }
    }

    internal nonisolated func baseSetBackgroundColor(_ color: UIColor?) {
        withLock {
            storage._backgroundColor = color
            if lockedShouldApplyBridgedWrite(), let layer = storage._layer {
                let view = storage._view
                let traits = storage._traitCollection
                let changed = MainActor.assumeIsolated { () -> Bool in
                    let oldColor = layer.backgroundColor
                    if let view {
                        view.backgroundColor = color
                    } else {
                        layer.backgroundColor = color?.resolved(for: traits).cgColor
                    }
                    return oldColor != layer.backgroundColor
                }
                if changed {
                    setNeedsDisplay()
                }
            } else {
                storage._pendingViewState[.backgroundColor] = color
            }
        }
    }

    /// The view's tint colour; layer-backed nodes keep it on the node and inherit from their supernode.
    nonisolated var tintColor: UIColor! {
        get {
            let (layerBacked, stored) = withLock { () -> (Bool, UIColor?) in
                (storage._flags.layerBacked, storage._flags.layerBacked ? storage._tintColor : nil)
            }
            return layerBacked ? (stored ?? supernode?.tintColor) : bridgedValue(.tintColor)
        }
        set {
            let notify = withLock { () -> Bool in
                guard storage._flags.layerBacked else {
                    storage._tintColor = newValue
                    setBridgedValue(newValue, for: .tintColor)
                    return false
                }
                guard storage._tintColor != newValue else { return false }
                storage._tintColor = newValue
                return storage._layer != nil
            }
            if notify {
                MainThread.perform { self.tintColorDidChange() }
            }
        }
    }

    /// The layer's contents (usually a `CGImage`). Default nil.
    nonisolated var contents: Any? {
        get { bridgedValue(.contents) }
        set { setBridgedValue(newValue, for: .contents) }
    }

    /// Default (0, 0, 1, 1).
    nonisolated var contentsRect: CGRect {
        get { bridgedValue(.contentsRect) }
        set { setBridgedValue(newValue, for: .contentsRect) }
    }

    /// Default (0, 0, 1, 1).
    nonisolated var contentsCenter: CGRect {
        get { bridgedValue(.contentsCenter) }
        set { setBridgedValue(newValue, for: .contentsCenter) }
    }

    /// Default 1. See `contentsScaleForDisplay`.
    nonisolated var contentsScale: CGFloat {
        get { bridgedValue(.contentsScale) }
        set { setBridgedValue(newValue, for: .contentsScale) }
    }

    /// Default 1.
    nonisolated var rasterizationScale: CGFloat {
        get { bridgedValue(.rasterizationScale) }
        set { setBridgedValue(newValue, for: .rasterizationScale) }
    }

    /// Prefer `contentMode`. Default `.resize`.
    nonisolated var contentsGravity: CALayerContentsGravity {
        get { bridgedValue(.contentsGravity) }
        set { setBridgedValue(newValue, for: .contentsGravity) }
    }

    /// Mapped to `contentsGravity` (`.redraw` is not allowed). Default `.scaleToFill`.
    nonisolated var contentMode: UIView.ContentMode {
        get { bridgedValue(.contentMode) }
        set { setBridgedValue(newValue, for: .contentMode) }
    }

    /// Default false.
    nonisolated var needsDisplayOnBoundsChange: Bool {
        get { bridgedValue(.needsDisplayOnBoundsChange) }
        set { setBridgedValue(newValue, for: .needsDisplayOnBoundsChange) }
    }

    /// Default from Info.plist (`UIViewGroupOpacity`).
    nonisolated var allowsGroupOpacity: Bool {
        get { bridgedValue(.allowsGroupOpacity) }
        set { setBridgedValue(newValue, for: .allowsGroupOpacity) }
    }

    /// Default from Info.plist (`UIViewEdgeAntialiasing`).
    nonisolated var allowsEdgeAntialiasing: Bool {
        get { bridgedValue(.allowsEdgeAntialiasing) }
        set { setBridgedValue(newValue, for: .allowsEdgeAntialiasing) }
    }

    /// Default all edges.
    nonisolated var edgeAntialiasingMask: CAEdgeAntialiasingMask {
        get { bridgedValue(.edgeAntialiasingMask) }
        set { setBridgedValue(newValue, for: .edgeAntialiasingMask) }
    }

    /// Default 0.
    nonisolated var borderWidth: CGFloat {
        get { bridgedValue(.borderWidth) }
        set { setBridgedValue(newValue, for: .borderWidth) }
    }

    /// Default opaque black.
    nonisolated var borderColor: CGColor? {
        get { bridgedValue(.borderColor) }
        set { setBridgedValue(newValue, for: .borderColor) }
    }

    /// The layer's actions dictionary. Default nil.
    nonisolated var actions: [String: any CAAction]? {
        get { bridgedValue(.actions) }
        set { setBridgedValue(newValue, for: .actions) }
    }

    // MARK: View-only

    /// Default false.
    nonisolated var isExclusiveTouch: Bool {
        get { bridgedValue(.isExclusiveTouch) }
        set { setBridgedValue(newValue, for: .isExclusiveTouch) }
    }

    /// Default true (undefined for layer-backed nodes).
    nonisolated var autoresizesSubviews: Bool {
        get { bridgedValue(.autoresizesSubviews) }
        set { setBridgedValue(newValue, for: .autoresizesSubviews) }
    }

    /// Default none (undefined for layer-backed nodes).
    nonisolated var autoresizingMask: UIView.AutoresizingMask {
        get { bridgedValue(.autoresizingMask) }
        set { setBridgedValue(newValue, for: .autoresizingMask) }
    }

    /// Also stored on the node for right-to-left layout flipping.
    nonisolated var semanticContentAttribute: UISemanticContentAttribute {
        get {
            withLock { storage._flags.layerBacked }
                ? withLock { storage._semanticContentAttribute }
                : bridgedValue(.semanticContentAttribute)
        }
        set {
            let changedDirection = withLock {
                let traits = storage._traitCollection
                let previous = Self.isRightToLeft(storage._semanticContentAttribute, traits: traits)
                setBridgedValue(newValue, for: .semanticContentAttribute)
                storage._semanticContentAttribute = newValue
                return previous != Self.isRightToLeft(newValue, traits: traits)
            }
            if changedDirection { invalidateLayout() }
        }
    }

    /// Default (8, 8, 8, 8).
    nonisolated var layoutMargins: UIEdgeInsets {
        get { bridgedValue(.layoutMargins) }
        set { setBridgedValue(newValue, for: .layoutMargins) }
    }

    /// Default false.
    nonisolated var preservesSuperviewLayoutMargins: Bool {
        get { bridgedValue(.preservesSuperviewLayoutMargins) }
        set { setBridgedValue(newValue, for: .preservesSuperviewLayoutMargins) }
    }

    /// Default true; layer-backed nodes keep it on the node.
    nonisolated var insetsLayoutMarginsFromSafeArea: Bool {
        get {
            withLock { storage._flags.layerBacked }
                ? withLock { storage._flags.fallbackInsetsLayoutMarginsFromSafeArea }
                : bridgedValue(.insetsLayoutMarginsFromSafeArea)
        }
        set {
            assertThreadAffinity()
            let shouldNotify = withLock { () -> Bool in
                storage._flags.fallbackInsetsLayoutMarginsFromSafeArea = newValue
                if !storage._flags.layerBacked {
                    setBridgedValue(newValue, for: .insetsLayoutMarginsFromSafeArea)
                }
                return storage._layer != nil && storage._flags.layerBacked
            }
            if shouldNotify {
                MainThread.perform { self.layoutMarginsDidChange() }
            }
        }
    }

    /// The view's safe area insets; layer-backed nodes compute them from the supernode.
    nonisolated var safeAreaInsets: UIEdgeInsets {
        assertThreadAffinity()
        let (view, fallback) = withLock { () -> (UIView?, UIEdgeInsets) in
            (storage._flags.layerBacked ? nil : storage._view, storage._fallbackSafeAreaInsets)
        }
        if let view, MainThread.isCurrent {
            return MainActor.assumeIsolated { view.safeAreaInsets }
        }
        return fallback
    }

    /// Recomputes `fallbackSafeAreaInsets` of layer-backed descendants.
    nonisolated package func fallbackUpdateSafeAreaOnChildren() {
        assertThreadAffinity()
        let children = withLock { storage._subnodes }
        guard !children.isEmpty else { return }
        let layerBackedChildren = children.filter { child in
            child.withLock { child.storage._flags.layerBacked && !child.storage._flags.isViewControllerRoot }
        }
        guard !layerBackedChildren.isEmpty else { return }
        let insets = safeAreaInsets
        if insets == .zero {
            for child in layerBackedChildren where child.fallbackSafeAreaInsets != .zero {
                child.fallbackSafeAreaInsets = .zero
            }
            return
        }
        let bounds = bounds
        for child in layerBackedChildren {
            let childFrame = child.frame
            child.fallbackSafeAreaInsets = UIEdgeInsets(
                top: max(insets.top - (childFrame.minY - bounds.minY), 0),
                left: max(insets.left - (childFrame.minX - bounds.minX), 0),
                bottom: max(insets.bottom - (bounds.maxY - childFrame.maxY), 0),
                right: max(insets.right - (bounds.maxX - childFrame.maxX), 0)
            )
        }
    }

    /// Whether this node groups the async transactions of its subtree.
    nonisolated var isAsyncTransactionContainer: Bool {
        get { bridgedValue(.isAsyncTransactionContainer) }
        set { setBridgedValue(newValue, for: .isAsyncTransactionContainer) }
    }

    /// Debug name shown in descriptions. Any thread.
    nonisolated var debugName: String? {
        get { withLock { storage._debugName } }
        set { withLock { storage._debugName = newValue } }
    }

    /// Increases the hit-testing area beyond the bounds. Default `.zero`.
    nonisolated var hitTestSlop: UIEdgeInsets {
        get { withLock { storage._hitTestSlop } }
        set { withLock { storage._hitTestSlop = newValue } }
    }
}

public extension Node {
    @discardableResult nonisolated func contentMode(_ mode: UIView.ContentMode) -> Self {
        contentMode = mode
        return self
    }

    @discardableResult nonisolated func cornerRadius(_ radius: CGFloat) -> Self {
        cornerRadius = radius
        return self
    }
}
