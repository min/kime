import KimeCore
import KimeLayout
import Synchronization
import UIKit

/// Creates a node's backing view on the main thread.
public typealias ViewProvider = Node.ViewProvider

/// Creates a node's backing layer on the main thread.
public typealias LayerProvider = Node.LayerProvider

/// Called on the main thread when a node has loaded, before `didLoad()`.
public typealias LoadHandler = Node.LoadHandler

/// Provides a node's layout container instead of overriding `layoutSpecThatFits(_:)`. Called off the main thread.
public typealias LayoutProvider = Node.LayoutProvider

/// An abstraction over `UIView` and `CALayer` that can be created, configured, composed and measured on any
/// task, and that renders its contents asynchronously.
@MainActor open class Node: Locking, LayoutElement {
    public typealias LayoutProvider = @Sendable (Node, SizeRange) -> any LayoutContainer
    public typealias LoadHandler = @MainActor @Sendable (Node) -> Void
    public typealias LayerProvider = @MainActor @Sendable () -> CALayer
    public typealias ViewProvider = @MainActor @Sendable () -> UIView

    // MARK: - Synchronisation

    /// The inline lock for mutable instance state.
    @usableFromInline nonisolated package let instanceLock = RecursiveLock()

    /// Serialises moves of this node between supernodes so concurrent moves of an unloaded node apply
    /// their side effects in structural order. Taken before, and never while holding, any instance lock.
    nonisolated package let moveLock = RecursiveUnfairLock()

    /// Whether a supplied view or layer requires synchronous display.
    nonisolated package let synchronousFlag = Atomic<Bool>(false)

    /// Incremented to cancel in-flight asynchronous display.
    nonisolated package let displaySentinel = Atomic<UInt>(0)

    /// Incremented by `setNeedsLayout` / `invalidateLayout`; starts at 1.
    nonisolated package let layoutVersion = Atomic<UInt>(1)

    /// Incremented whenever any node's `traitCollection` changes (see `propagate(traitCollection:)`).
    nonisolated package static let traitCollectionChanges = Atomic<UInt>(0)

    /// The identifier of the most recently started layout transition.
    nonisolated package let transitionID = Atomic<Int32>(0)

    /// The identifier of the transition whose layout is pending.
    nonisolated package let pendingTransitionID = Atomic<Int32>(0)

    /// Lock-free flag set once `addInterfaceStateDelegate(_:)` has been called on this node.
    nonisolated package let hasHadInterfaceStateObserversFlag = Atomic<Bool>(false)

    // MARK: - Lock-guarded state

    /// Every mutable stored property of the node, guarded by `instanceLock`; UIKit objects are main-thread only.
    nonisolated package let storage: DisplayNodeStorage

    // MARK: - Immutable state

    /// The node's layout style (size constraints and flex/stack options). Thread safe.
    nonisolated public let style = LayoutStyle()

    /// The drawing function, read once from `Self.displayFunction` at initialisation.
    nonisolated package let _displayFunction: DisplayFunction?

    // MARK: - Class-wide settings

    /// The initial drawing priority for a node.
    nonisolated public static let defaultDrawingPriority = AsyncTransaction.defaultPriority

    nonisolated private static let storesUnflattenedLayoutsFlag = Atomic<Bool>(false)

    /// Whether nodes keep their unflattened layout for debugging (`unflattenedMeasuredLayout`). Default false.
    nonisolated public static var storesUnflattenedLayouts: Bool {
        get { storesUnflattenedLayoutsFlag.load(ordering: .relaxed) }
        set { storesUnflattenedLayoutsFlag.store(newValue, ordering: .relaxed) }
    }

    // MARK: - Initialisation (Kernel)

    /// Creates a node whose view is a `NodeView`. Callable from any task.
    nonisolated public init() {
        _displayFunction = Self.displayFunction
        let viewClass = Self.viewClass
        let layerClass = Self.layerClass
        storage = DisplayNodeStorage(viewClass: viewClass, layerClass: layerClass, contentsScale: ScreenScale.current)
        baseInit(viewClass: viewClass, layerClass: layerClass)
    }

    /// Creates a synchronous node whose view is created by `viewProvider` on the main thread.
    nonisolated public convenience init(viewProvider: @escaping ViewProvider, didLoad: LoadHandler? = nil) {
        self.init()
        set(viewProvider: viewProvider)
        if let didLoad {
            whenLoaded(handler: didLoad)
        }
    }

    /// Creates a synchronous layer-backed node whose layer is created by `layerProvider` on the main thread.
    nonisolated public convenience init(layerProvider: @escaping LayerProvider, didLoad: LoadHandler? = nil) {
        self.init()
        set(layerProvider: layerProvider)
        if let didLoad {
            whenLoaded(handler: didLoad)
        }
    }

    /// Creates a view-backed node using `viewClass`. Synchronous unless `viewClass` is a `NodeView`.
    nonisolated package convenience init(viewClass: UIView.Type) {
        self.init()
        withLock {
            storage._viewClass = viewClass
            synchronousFlag.store(!(viewClass is NodeView.Type), ordering: .relaxed)
        }
    }

    /// Creates a layer-backed node using `layerClass`. Synchronous unless `layerClass` is a `NodeLayer`.
    nonisolated package convenience init(layerClass: CALayer.Type) {
        self.init()
        withLock {
            storage._layerClass = layerClass
            synchronousFlag.store(!(layerClass is NodeLayer.Type), ordering: .relaxed)
            storage._flags.layerBacked = true
        }
    }

    deinit {
        baseDeinit()
    }

    // MARK: - Class hooks (Kernel)

    /// The view type a view-backed node instantiates. Non-`NodeView` types make the node synchronous.
    nonisolated open class var viewClass: UIView.Type {
        NodeView.self
    }

    /// The layer type a layer-backed node instantiates. Non-`NodeLayer` types make the node synchronous.
    nonisolated open class var layerClass: CALayer.Type {
        NodeLayer.self
    }

    // MARK: - Locking

    /// Takes the instance lock.
    @available(*, noasync, message: "use withLock from async code")
    @inlinable nonisolated package final func lock() {
        instanceLock.lock()
    }

    /// Releases the instance lock.
    @available(*, noasync, message: "use withLock from async code")
    @inlinable nonisolated package final func unlock() {
        instanceLock.unlock()
    }

    /// Takes the instance lock if available.
    @available(*, noasync, message: "use withLock from async code") nonisolated package final func tryLock() -> Bool {
        instanceLock.tryLock()
    }

    /// Runs `body` holding the instance lock.
    @inlinable nonisolated package final func withLock<R, E: Error>(_ body: () throws(E) -> R) throws(E) -> R {
        try instanceLock.withLock(body)
    }

    // MARK: - Overridable: loading and lifecycle (Kernel)

    /// Whether the node is backed by a layer instead of a view. Settable only before load.
    nonisolated open var isLayerBacked: Bool {
        get { withLock { storage._flags.layerBacked } }
        set {
            assert(!newValue || supportsLayerBacking, "Node \(self) does not support layer backing.")
            withLock {
                guard storage._flags.layerBacked != newValue else { return }
                guard NonFatalAssertion.check(
                    storage._layer == nil,
                    "Cannot change isLayerBacked after the view or layer has loaded."
                ) else { return }
                storage._flags.layerBacked = newValue
            }
        }
    }

    /// Whether the node could be layer-backed (no view-only features in use).
    nonisolated open var supportsLayerBacking: Bool {
        withLock {
            !isSynchronous
                && !storage._flags.viewEverHadAGestureRecognizerAttached
                && storage._viewClass is NodeView.Type
                && storage._layerClass is NodeLayer.Type
        }
    }

    /// Called on main right after the view or layer is created; call super.
    @MainActor open func didLoad() {}

    /// Called just before the view is added to a window; call super.
    @MainActor open func willEnterHierarchy() {
        baseWillEnterHierarchy()
    }

    /// Called just after the view is added to a window (may repeat during VC transitions); call super.
    @MainActor open func didEnterHierarchy() {
        enumerateInterfaceStateObservers { $0.didEnterHierarchy() }
        if let handler = withLock({ storage._onEnterHierarchy }) {
            handler()
        }
    }

    /// Called after the view is removed from the window; call super.
    @MainActor open func didExitHierarchy() {
        baseDidExitHierarchy()
    }

    /// Whether interface state comes from a range controller rather than window membership.
    nonisolated open var supportsRangeManagedInterfaceState: Bool {
        withLock { storage._hierarchyState.contains(.rangeManaged) }
    }

    // MARK: - Overridable: interface state (Kernel). Defaults are empty; call super.

    /// Any bit of `interfaceState` changed.
    @MainActor open func interfaceStateDidChange(newState: InterfaceState, oldState: InterfaceState) {}
    /// The node became visible.
    @MainActor open func didEnterVisible() {}
    /// The node is no longer visible.
    @MainActor open func didExitVisible() {}
    /// The node should be rendering its content.
    @MainActor open func didEnterDisplay() {}
    /// The node should no longer be rendering its content.
    @MainActor open func didExitDisplay() {}
    /// The node's data should be fetched.
    @MainActor open func didEnterPreload() {}
    /// Preloading may be cancelled and preloaded data released.
    @MainActor open func didExitPreload() {}

    // MARK: - Overridable: bridged properties subclasses customise (Kernel bridge)

    /// The background colour of the view. Assigning a transparent colour preserves `isOpaque`.
    nonisolated open var backgroundColor: UIColor? {
        get {
            assertThreadAffinity()
            return withLock { storage._backgroundColor }
        }
        set { baseSetBackgroundColor(newValue) }
    }

    /// Whether the node's contents are opaque. Default true.
    nonisolated open var isOpaque: Bool {
        get { bridgedValue(.isOpaque) }
        set { baseSetOpaque(newValue) }
    }

    /// Whether the view receives touches. Default true (false for layer-backed nodes).
    nonisolated open var isUserInteractionEnabled: Bool {
        get { withLock { storage._flags.layerBacked } ? false : bridgedValue(.isUserInteractionEnabled) }
        set { setBridgedValue(newValue, for: .isUserInteractionEnabled) }
    }

    /// The layer's shadow colour. Default opaque black.
    nonisolated open var shadowColor: CGColor? {
        get { bridgedValue(.shadowColor) }
        set { setBridgedValue(newValue, for: .shadowColor) }
    }

    /// The layer's shadow opacity. Default 0.
    nonisolated open var shadowOpacity: CGFloat {
        get { bridgedValue(.shadowOpacity) }
        set { setBridgedValue(newValue, for: .shadowOpacity) }
    }

    /// The layer's shadow offset. Default (0, -3).
    nonisolated open var shadowOffset: CGSize {
        get { bridgedValue(.shadowOffset) }
        set { setBridgedValue(newValue, for: .shadowOffset) }
    }

    /// The layer's shadow blur radius. Default 3.
    nonisolated open var shadowRadius: CGFloat {
        get { bridgedValue(.shadowRadius) }
        set { setBridgedValue(newValue, for: .shadowRadius) }
    }

    /// Marks the contents as needing display; safe from any thread.
    nonisolated open func setNeedsDisplay() {
        baseSetNeedsDisplay()
    }

    /// Called on main when the tint colour changed (guaranteed once loaded).
    @MainActor open func tintColorDidChange() {}

    /// Called on main when the view's layout margins changed.
    @MainActor open func layoutMarginsDidChange() {
        if relayoutsOnLayoutMarginsChange {
            setNeedsLayout()
        }
    }

    /// Called on main when the view's safe area insets changed.
    @MainActor open func safeAreaInsetsDidChange() {
        if relayoutsOnSafeAreaChange {
            setNeedsLayout()
        }
        fallbackUpdateSafeAreaOnChildren()
    }

    // MARK: - Overridable: layout

    /// The display traits in effect for this node. Calls `asyncTraitCollectionDidChange(previous:)` on change.
    nonisolated open var traitCollection: TraitCollection {
        get { withLock { storage._traitCollection } }
        set {
            let previous = withLock { () -> TraitCollection? in
                guard storage._traitCollection != newValue else { return nil }
                let old = storage._traitCollection
                storage._traitCollection = newValue
                return old
            }
            if let previous {
                invalidatePropagatedTraitCollection()
                asyncTraitCollectionDidChange(previous: previous)
            }
        }
    }

    /// Returns the layout container describing this node and its children, or `nil` by default.
    nonisolated open func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        nil
    }

    /// Returns the node's size for manual layout. Default returns `fitting` if valid, else zero.
    nonisolated open func size(fitting: CGSize) -> CGSize {
        fitting.isValidForSize ? fitting : .zero
    }

    /// Computes the node's layout using `layoutProvider`, `layout(sizeRange:)`, or `size(fitting:)`.
    nonisolated open func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        baseComputeLayout(sizeRange: sizeRange)
    }

    /// Resolves `size` against `parentSize`, intersects with `sizeRange` and calls `computeLayout(sizeRange:)`.
    nonisolated open func computeLayout(
        sizeRange: SizeRange,
        size: ElementSize,
        parentSize: CGSize
    ) -> ComputedLayout {
        willComputeLayout(sizeRange: sizeRange)
        return computeLayout(sizeRange: sizeRange.intersection(other: size.resolve(parentSize: parentSize)))
    }

    /// Whether the node implements a custom layout. Default checks for a `layoutProvider`.
    nonisolated open var implementsLayoutMethod: Bool {
        withLock { storage._layoutSpecBlock != nil }
    }

    /// Called before the node calculates a new layout for `sizeRange`, off main; call super.
    nonisolated open func willComputeLayout(sizeRange: SizeRange) {}

    /// Called when `measuredLayout` changed: off main if not loaded, on main if loaded; call super.
    nonisolated open func measuredLayoutDidChange() {}

    /// Called on main by the view's `layoutSubviews`; lay out subnodes or subviews here. Call super.
    @MainActor open func layout() {
        enumerateInterfaceStateObservers { $0.nodeDidLayout() }
        if let handler = withLock({ storage._onLayout }) {
            handler()
        }
    }

    /// Called on main after `layout()`; call super.
    @MainActor open func layoutDidFinish() {}

    /// Discards the cached layout so the next measurement recalculates it.
    nonisolated open func invalidateLayout() {
        withLock {
            layoutVersion.add(1, ordering: .relaxed)
            storage._unflattenedLayout = nil
        }
    }

    /// Marks the node as needing layout; safe from any thread.
    nonisolated open func setNeedsLayout() {
        bridgedSetNeedsLayout()
    }

    /// Called on the root when a descendant's size became invalid.
    nonisolated open func rootNodeDidInvalidateSize() {
        baseRootNodeDidInvalidateSize()
    }

    /// Performs the transition animation; call `context.complete(didComplete:)` when done.
    @MainActor open func animateLayoutTransition(context: any ContextTransitioning) {
        baseAnimateLayoutTransition(context)
    }

    /// Cleans up after a layout transition.
    @MainActor open func didCompleteLayoutTransition(context: any ContextTransitioning) {
        withLock { storage._pendingLayoutTransition }?.applySubnodeRemovals()
    }

    /// Framework hook after a transition's measurement finished.
    @MainActor open func layoutTransitionMeasurementDidFinish() {}

    /// Framework hook after the pending transition completed.
    @MainActor open func pendingLayoutTransitionDidComplete() {
        measuredLayoutDidChange()
        preparePlaceholderImageIfNeeded()
        withLock { storage._pendingLayoutTransition = nil }
    }

    /// Called when `traitCollection` changes, on the thread that set it; call super.
    nonisolated open func asyncTraitCollectionDidChange(previous: TraitCollection) {
        baseAsyncTraitCollectionDidChange(previous: previous)
    }

    // MARK: - Overridable: display

    /// The function that draws the node's contents, read once at init. Default nil.
    nonisolated open class var displayFunction: DisplayFunction? {
        nil
    }

    /// Captures drawing state into an immutable value before each display pass. Default nil.
    nonisolated open func drawParameters() -> (any Sendable)? {
        nil
    }

    /// Whether display runs on a background queue. Default true; always false for synchronous nodes.
    nonisolated open var displaysAsynchronously: Bool {
        get { withLock { !isSynchronous && storage._flags.displaysAsynchronously } }
        set {
            assertThreadAffinity()
            withLock {
                guard !isSynchronous, storage._flags.displaysAsynchronously != newValue else { return }
                storage._flags.displaysAsynchronously = newValue
                if let asyncLayer = storage._layer as? NodeLayer {
                    MainActor.assumeIsolated { asyncLayer.displaysAsynchronously = newValue }
                }
            }
        }
    }

    /// Called on main when display is about to start; call super.
    @MainActor open func displayWillStart(asynchronously: Bool) {
        pendingNodeWillDisplay(self)
        supernode?.subnodeDisplayWillStart(subnode: self)
    }

    /// Called on main when display finished; call super.
    @MainActor open func displayDidFinish() {
        pendingNodeDidDisplay(self)
        supernode?.subnodeDisplayDidFinish(subnode: self)
    }

    /// Called on main when a subnode is about to display; call super.
    @MainActor open func subnodeDisplayWillStart(subnode: Node) {
        pendingNodeWillDisplay(subnode)
    }

    /// Called on main when a subnode finished displaying; call super.
    @MainActor open func subnodeDisplayDidFinish(subnode: Node) {
        pendingNodeDidDisplay(subnode)
    }

    /// Called on main when this node and its subnodes finished displaying; call super.
    @MainActor open func hierarchyDisplayDidFinish() {}

    /// Marks the contents as needing redraw at `scale`, optionally recursively across subnodes.
    nonisolated open func setNeedsDisplay(scale: CGFloat, recursive: Bool = false) {
        let changed = withLock { () -> Bool in
            guard scale != storage._contentsScaleForDisplay else { return false }
            storage._contentsScaleForDisplay = scale
            return true
        }
        if changed {
            setNeedsDisplay()
        }
        if recursive {
            for subnode in subnodes {
                subnode.setNeedsDisplay(scale: scale, recursive: true)
            }
        }
    }

    /// Clears the backing store and other memory-intensive intermediates; call super. Main thread.
    @MainActor open func clearContents() {
        withLock {
            if storage._flags.canClearContentsOfLayer {
                storage._layer?.contents = nil
            }
            storage._placeholderLayer?.contents = nil
            storage._placeholderImage = nil
        }
    }

    /// An image shown while contents display; thread safe, may be called off main. Default nil.
    nonisolated open func placeholderImage() -> UIImage? {
        nil
    }

    /// Whether the placeholder stays after a display pass that drew nothing. Default false.
    nonisolated open var placeholderShouldPersist: Bool {
        false
    }

    /// The node's custom action for its layer, or `nil` for no action.
    @MainActor open func layerAction(event: String) -> (any CAAction)? {
        nil
    }

    // MARK: - Overridable: events and responder

    @MainActor private func forwardTouch(_ toView: (NodeView) -> Void, _ toResponder: (UIResponder) -> Void) {
        if let view = withLock({ storage._view }) as? NodeView {
            toView(view)
        } else if let next = nextResponder {
            toResponder(next)
        }
    }

    /// Touches began in the node's view. Default forwards up the responder chain.
    @MainActor open func touchesBegan(touches: Set<UITouch>, event: UIEvent?) {
        forwardTouch({ $0.superTouchesBegan(touches, with: event) }, { $0.touchesBegan(touches, with: event) })
    }

    /// Touches moved; see `touchesBegan(touches:event:)`.
    @MainActor open func touchesMoved(touches: Set<UITouch>, event: UIEvent?) {
        forwardTouch({ $0.superTouchesMoved(touches, with: event) }, { $0.touchesMoved(touches, with: event) })
    }

    /// Touches ended; see `touchesBegan(touches:event:)`.
    @MainActor open func touchesEnded(touches: Set<UITouch>, event: UIEvent?) {
        forwardTouch({ $0.superTouchesEnded(touches, with: event) }, { $0.touchesEnded(touches, with: event) })
    }

    /// Touches cancelled; see `touchesBegan(touches:event:)`.
    @MainActor open func touchesCancelled(touches: Set<UITouch>, event: UIEvent?) {
        forwardTouch({ $0.superTouchesCancelled(touches, with: event) }, { $0.touchesCancelled(touches, with: event) })
    }

    /// Whether a gesture recognizer on the view should begin tracking.
    @MainActor open func gestureRecognizerShouldBegin(gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let view = withLock({ storage._view }) else { return true }
        return view.superview?.gestureRecognizerShouldBegin(gestureRecognizer) ?? false
    }

    /// The view that contains `point` (default: UIView hit testing with `hitTestSlop`).
    @MainActor open func hitTest(point: CGPoint, event: UIEvent?) -> UIView? {
        withLock { storage._view }?.hitTest(point, with: event)
    }

    /// Whether `point` (in bounds coordinates) is inside the node, including `hitTestSlop`.
    @MainActor open func pointInside(point: CGPoint, event: UIEvent?) -> Bool {
        let slop = hitTestSlop
        if slop == .zero, let view = withLock({ storage._view }) {
            return view.point(inside: point, with: event)
        }
        return bounds.inset(by: slop).contains(point)
    }

    /// Default false unless the view says otherwise.
    @MainActor open var canBecomeFirstResponder: Bool {
        withLock { storage._view }?.canBecomeFirstResponder ?? false
    }

    /// Default: forwards to the view.
    @MainActor open func becomeFirstResponder() -> Bool {
        guard !isLayerBacked else { return false }
        let view = view
        return canBecomeFirstResponder && view.becomeFirstResponder()
    }

    /// Default true unless the view says otherwise.
    @MainActor open var canResignFirstResponder: Bool {
        withLock { storage._view }?.canResignFirstResponder ?? true
    }

    /// Default: forwards to the view.
    @MainActor open func resignFirstResponder() -> Bool {
        guard !isLayerBacked else { return true }
        let view = view
        return canResignFirstResponder && view.resignFirstResponder()
    }

    /// Whether the view is first responder.
    @MainActor open var isFirstResponder: Bool {
        withLock { storage._view }?.isFirstResponder ?? false
    }

    /// Default: forwards to the view.
    @MainActor open func canPerform(action: Selector, sender: Any?) -> Bool {
        (withLock { storage._view } as? NodeView)?.superCanPerformAction(action, withSender: sender) ?? false
    }

    // MARK: - Overridable: accessibility

    /// Bridged `isAccessibilityElement`.
    nonisolated open var isAccessibilityElement: Bool {
        get { viewForwardedAccessibilityValue(.isAccessibilityElement, \.isAccessibilityElement) }
        set { setAccessibilityValue(newValue, for: .isAccessibilityElement, \.isAccessibilityElement) }
    }

    /// Bridged `accessibilityLabel`; setting it also sets `accessibilityAttributedLabel`.
    nonisolated open var accessibilityLabel: String? {
        get { baseAccessibilityLabel }
        set { baseSetAccessibilityLabel(newValue) }
    }

    /// Bridged `accessibilityValue`; setting it also sets `accessibilityAttributedValue`.
    nonisolated open var accessibilityValue: String? {
        get { accessibilityValue(.accessibilityValue) { $0.value?.string } }
        set {
            setAccessibilityStringPair(
                newValue,
                plainKey: .accessibilityValue,
                attributedKey: .accessibilityAttributedValue,
                \.value
            )
        }
    }

    /// Bridged `accessibilityTraits`.
    nonisolated open var accessibilityTraits: UIAccessibilityTraits {
        get { accessibilityValue(.accessibilityTraits, \.traits) }
        set { setAccessibilityValue(newValue, for: .accessibilityTraits, \.traits) }
    }

    /// The accessibility elements exposed for this node's subtree.
    @MainActor open var accessibilityElements: [Any]? {
        guard let view = withLock({ storage._view }) else { return nil }
        var elements = AccessibilityCollection.collectElements(for: self, in: view)
        AccessibilityCollection.sortElements(&elements)
        return elements.isEmpty ? nil : elements
    }

    /// Default accessibility label supplied by the node type (e.g. a text node's text). Default nil.
    nonisolated open var defaultAccessibilityLabel: String? {
        nil
    }

    /// Default nil.
    nonisolated open var defaultAccessibilityHint: String? {
        nil
    }

    /// Default nil.
    nonisolated open var defaultAccessibilityValue: String? {
        nil
    }

    /// Default nil.
    nonisolated open var defaultAccessibilityIdentifier: String? {
        nil
    }

    /// Default `.none`.
    nonisolated open var defaultAccessibilityTraits: UIAccessibilityTraits {
        .none
    }

    /// A custom accessibility action was performed on this node; return true to stop propagation.
    @MainActor open func perform(accessibilityCustomAction: UIAccessibilityCustomAction) -> Bool {
        false
    }

    /// UIAccessibilityAction methods, forwarded from `NodeView`. Defaults: false / no-op.
    @MainActor open func accessibilityActivate() -> Bool {
        false
    }

    @MainActor open func accessibilityIncrement() {}
    @MainActor open func accessibilityDecrement() {}

    @MainActor open func accessibilityScroll(direction: UIAccessibilityScrollDirection) -> Bool {
        false
    }

    @MainActor open func accessibilityPerformEscape() -> Bool {
        false
    }

    @MainActor open func accessibilityPerformMagicTap() -> Bool {
        false
    }

    // MARK: - Overridable: description

    /// `<TypeName: 0x…; name = …; layer-backed?>`.
    nonisolated open var description: String {
        ObjectDescription.make(self, propertiesForDescription)
    }

    /// Adds frame, layer/view and interface state.
    nonisolated open var debugDescription: String {
        MainThreadAssertions.withDisabled {
            ObjectDescription.make(self, propertiesForDebugDescription)
        }
    }

    /// The line printed for this node in `recursiveDescription`.
    nonisolated open var descriptionForRecursiveDescription: String {
        debugDescription
    }

    /// Key/value pairs for `description`.
    nonisolated package var propertiesForDescription: [DescriptionProperty] {
        MainThreadAssertions.withDisabled {
            [debugName, accessibilityIdentifier].compactMap { raw in
                guard let formatted = ObjectDescription.quotedIfMultiword(raw), !formatted.isEmpty else { return nil }
                return DescriptionProperty(nil, formatted)
            }
        }
    }

    /// Key/value pairs for `debugDescription`.
    nonisolated package var propertiesForDebugDescription: [DescriptionProperty] {
        basePropertiesForDebugDescription
    }
}

/// A weak box for an internal interface-state observer.
package struct WeakInterfaceStateObserver {
    package weak var observer: (any InterfaceStateObserver)?
    package init(_ observer: any InterfaceStateObserver) {
        self.observer = observer
    }
}

/// Mutable stored state of a `Node`, owned by one node and guarded by its `instanceLock`.
/// UIKit objects (`_view`, `_layer`, `_placeholderLayer`, `_clipCornerLayers`, `_pendingLayoutTransitionContext`)
/// are main-thread only (released on main from `deinit`).
/// Release builds apply `@exclusivity(unchecked)` on stored properties; never hold an `inout` or in-place
/// access across re-entrant node calls or last-reference releases.
package final class DisplayNodeStorage: @unchecked Sendable {
    // MARK: - Backing view and layer (Kernel). Main thread after load.

    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _view: UIView?
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _layer: CALayer?

    package var _viewBlock: ViewProvider? {
        get { _cold?.viewBlock }
        set { setCold(\.viewBlock, to: newValue) }
    }

    package var _layerBlock: LayerProvider? {
        get { _cold?.layerBlock }
        set { setCold(\.layerBlock, to: newValue) }
    }

    package var _onDidLoadBlocks: [LoadHandler] {
        get { _cold?.onDidLoadBlocks ?? [] }
        set { setCold(\.onDidLoadBlocks, to: newValue) }
    }

    package var _loadContinuations: [UUID: CheckedContinuation<Void, any Error>] {
        get { _cold?.loadContinuations ?? [:] }
        set { setCold(\.loadContinuations, to: newValue) }
    }

    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _viewClass: UIView.Type
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _layerClass: CALayer.Type
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _pendingViewState = PendingState()
    // Holds one bridged value during a locked main-thread access; cleared before releasing the lock.
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _bridgeTransfer: Any?

    // MARK: - Flags

    package struct Flags: Sendable {
        package var viewEverHadAGestureRecognizerAttached = false
        package var layerBacked = false
        package var displaysAsynchronously = true
        package var rasterizesSubtree = false
        package var shouldBypassEnsureDisplay = false
        package var displaySuspended = false
        package var animatesSizeChanges = true
        /// False when wrapping a view (e.g. UIImageView) whose layer contents must not be cleared.
        package var canClearContentsOfLayer = true
        /// False when wrapping a view whose layer must not receive `setNeedsDisplay`.
        package var canCallSetNeedsDisplayOfLayer = true
        package var isEnteringHierarchy = false
        package var isExitingHierarchy = false
        package var isInHierarchy = false
        /// Nesting count of `DisplayNodeExtras.withHierarchyNotificationsDisabled`.
        package var visibilityNotificationsDisabled = 0
        package var isDeallocating = false
        package var managesSubnodes = false
        package var placeholderEnabled = false
        package var isAccessibilityContainer = false
        package var fallbackInsetsLayoutMarginsFromSafeArea = true
        package var relayoutsOnSafeAreaChange = false
        package var relayoutsOnLayoutMarginsChange = false
        package var isViewControllerRoot = false
        package var hasHadInterfaceStateObservers = false
        /// Every node below has `_traitCollection` since it was last propagated through this node.
        package var subtreeHasTraitCollection = false
        package init() {}
    }

    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _flags = Flags()

    // MARK: - Hierarchy (Kernel)

    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package weak var _supernode: Node?
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _subnodes: [Node] = []
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _interfaceState = InterfaceState()
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _pendingInterfaceState = InterfaceState()
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _preExitingInterfaceState = InterfaceState()
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _hierarchyState = HierarchyState()
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _interfaceStateObservers: [WeakInterfaceStateObserver] = []
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _threadSafeBounds: CGRect = .zero

    package var _fallbackSafeAreaInsets: UIEdgeInsets {
        get { _cold?.fallbackSafeAreaInsets ?? .zero }
        set { setCold(\.fallbackSafeAreaInsets, to: newValue, default: .zero) }
    }

    package var _debugName: String? {
        get { _cold?.debugName }
        set { setCold(\.debugName, to: newValue) }
    }

    package var _hitTestSlop: UIEdgeInsets {
        get { _cold?.hitTestSlop ?? .zero }
        set { setCold(\.hitTestSlop, to: newValue, default: .zero) }
    }

    // MARK: - Layout

    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _layoutSpecBlock: LayoutProvider?
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _traitCollection = TraitCollection()
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _calculatedDisplayNodeLayout = DisplayNodeLayout()
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _pendingDisplayNodeLayout = DisplayNodeLayout()

    package var _unflattenedLayout: ComputedLayout? {
        get { _cold?.unflattenedLayout }
        set { setCold(\.unflattenedLayout, to: newValue) }
    }

    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _pendingLayoutTransition: LayoutTransition?
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _pendingLayoutTransitionContext: TransitionContext?

    package var _defaultLayoutTransitionDuration: TimeInterval {
        get { _cold?.defaultLayoutTransitionDuration ?? DisplayNodeColdStorage.defaultTransitionDuration }
        set {
            setCold(
                \.defaultLayoutTransitionDuration,
                to: newValue,
                default: DisplayNodeColdStorage.defaultTransitionDuration
            )
        }
    }

    package var _defaultLayoutTransitionDelay: TimeInterval {
        get { _cold?.defaultLayoutTransitionDelay ?? 0 }
        set { setCold(\.defaultLayoutTransitionDelay, to: newValue, default: 0) }
    }

    package var _defaultLayoutTransitionOptions: UIView.AnimationOptions {
        get { _cold?.defaultLayoutTransitionOptions ?? DisplayNodeColdStorage.defaultTransitionOptions }
        set {
            setCold(
                \.defaultLayoutTransitionOptions,
                to: newValue,
                default: DisplayNodeColdStorage.defaultTransitionOptions
            )
        }
    }

    package var _transitionContinuations: [CheckedContinuation<Bool, Never>] {
        get { _cold?.transitionContinuations ?? [] }
        set { setCold(\.transitionContinuations, to: newValue) }
    }

    package var _measurementOptions: PerformanceMeasurementOptions {
        get { _cold?.measurementOptions ?? [] }
        set { setCold(\.measurementOptions, to: newValue, default: []) }
    }

    package var _performanceMeasurements: PerformanceMeasurements {
        get { _cold?.performanceMeasurements ?? PerformanceMeasurements() }
        set { setCold(\.performanceMeasurements, to: newValue, default: PerformanceMeasurements()) }
    }

    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _semanticContentAttribute: UISemanticContentAttribute = .unspecified

    // MARK: - Display

    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _contentsScaleForDisplay: CGFloat
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _drawingPriority: Int = Node.defaultDrawingPriority
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _placeholderImage: UIImage?
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _placeholderLayer: CALayer?
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _placeholderFadeDuration: TimeInterval = 0
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _pendingDisplayNodes = WeakSet<Node>()
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _cornerRoundingType: CornerRoundingType = .defaultSlowCALayer
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _cornerRadius: CGFloat = 0
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _maskedCorners: CACornerMask = CornerRoundingType.allCorners
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _clipCornerLayers: [CALayer?] = []

    package var _willDisplayNodeContentWithRenderingContext: ContextModifier? {
        get { _cold?.willRender }
        set { setCold(\.willRender, to: newValue) }
    }

    package var _didDisplayNodeContentWithRenderingContext: ContextModifier? {
        get { _cold?.didRender }
        set { setCold(\.didRender, to: newValue) }
    }

    package var _displayContinuations: [CheckedContinuation<Void, Never>] {
        get { _cold?.displayContinuations ?? [] }
        set { setCold(\.displayContinuations, to: newValue) }
    }

    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _tintColor: UIColor?
    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _backgroundColor: UIColor?

    // MARK: - Accessibility and extras

    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _accessibility = AccessibilityState()

    package var _accessibilityCustomAction: UIAccessibilityCustomAction? {
        get { _cold?.accessibilityCustomAction }
        set { setCold(\.accessibilityCustomAction, to: newValue) }
    }

    package var _strongNodeController: (any AnyNodeController)? {
        get { _cold?.strongNodeController }
        set { setCold(\.strongNodeController, to: newValue) }
    }

    package var _weakNodeController: (any AnyNodeController)? {
        get { _cold?.weakNodeController }
        set { setCold(\.weakNodeController, to: newValue) }
    }

    package var _interfaceStateHandlers: [UUID: @MainActor @Sendable (InterfaceState, InterfaceState) -> Void] {
        get { _cold?.interfaceStateHandlers ?? [:] }
        set { setCold(\.interfaceStateHandlers, to: newValue) }
    }

    package var _onLoad: (@MainActor @Sendable () -> Void)? {
        get { _cold?.onLoad }
        set { setCold(\.onLoad, to: newValue) }
    }

    package var _onLayout: (@MainActor @Sendable () -> Void)? {
        get { _cold?.onLayout }
        set { setCold(\.onLayout, to: newValue) }
    }

    package var _onHierarchyDisplayFinish: (@MainActor @Sendable () -> Void)? {
        get { _cold?.onHierarchyDisplayFinish }
        set { setCold(\.onHierarchyDisplayFinish, to: newValue) }
    }

    package var _onEnterHierarchy: (@MainActor @Sendable () -> Void)? {
        get { _cold?.onEnterHierarchy }
        set { setCold(\.onEnterHierarchy, to: newValue) }
    }

    package var _onExitHierarchy: (@MainActor @Sendable () -> Void)? {
        get { _cold?.onExitHierarchy }
        set { setCold(\.onExitHierarchy, to: newValue) }
    }

    package var _layoutInvalidationObserver: (any NodeLayoutInvalidationObserver)? {
        get { _cold?.layoutInvalidationObserver }
        set { setCold(\.layoutInvalidationObserver, to: newValue) }
    }

    // MARK: - Rarely used state

    #if !DEBUG
        @exclusivity(unchecked)
    #endif
    package var _cold: DisplayNodeColdStorage?

    private var cold: DisplayNodeColdStorage {
        if let cold = _cold {
            return cold
        }
        let cold = DisplayNodeColdStorage()
        _cold = cold
        return cold
    }

    @inline(__always) private func setCold<T>(
        _ keyPath: ReferenceWritableKeyPath<DisplayNodeColdStorage, T?>,
        to value: T?
    ) {
        if _cold != nil || value.isSome {
            cold[keyPath: keyPath] = value
        }
    }

    @inline(__always) private func setCold<T: Equatable>(
        _ keyPath: ReferenceWritableKeyPath<DisplayNodeColdStorage, T>,
        to value: T,
        default defaultValue: T
    ) {
        if _cold != nil || value != defaultValue {
            cold[keyPath: keyPath] = value
        }
    }

    @inline(__always) private func setCold<C: Collection>(
        _ keyPath: ReferenceWritableKeyPath<DisplayNodeColdStorage, C>,
        to value: C
    ) {
        if _cold != nil || !value.isEmpty {
            cold[keyPath: keyPath] = value
        }
    }

    package init(viewClass: UIView.Type, layerClass: CALayer.Type, contentsScale: CGFloat) {
        _viewClass = viewClass
        _layerClass = layerClass
        _contentsScaleForDisplay = contentsScale
    }
}

private extension Optional {
    /// Checks `.some` without copying or comparing `Equatable` wrapped values.
    var isSome: Bool {
        if case .some = self {
            return true
        }
        return false
    }
}

/// Rarely used `DisplayNodeStorage` state, allocated lazily on first non-default write.
package final class DisplayNodeColdStorage {
    static let defaultTransitionDuration: TimeInterval = 0.2
    static let defaultTransitionOptions: UIView.AnimationOptions = .curveEaseInOut

    var viewBlock: ViewProvider?
    var layerBlock: LayerProvider?
    var onDidLoadBlocks: [LoadHandler] = []
    var loadContinuations: [UUID: CheckedContinuation<Void, any Error>] = [:]
    var fallbackSafeAreaInsets: UIEdgeInsets = .zero
    var debugName: String?
    var hitTestSlop: UIEdgeInsets = .zero
    var unflattenedLayout: ComputedLayout?
    var defaultLayoutTransitionDuration = defaultTransitionDuration
    var defaultLayoutTransitionDelay: TimeInterval = 0
    var defaultLayoutTransitionOptions = defaultTransitionOptions
    var transitionContinuations: [CheckedContinuation<Bool, Never>] = []
    var measurementOptions = PerformanceMeasurementOptions()
    var performanceMeasurements = PerformanceMeasurements()
    var willRender: ContextModifier?
    var didRender: ContextModifier?
    var displayContinuations: [CheckedContinuation<Void, Never>] = []
    weak var accessibilityCustomAction: UIAccessibilityCustomAction?
    var strongNodeController: (any AnyNodeController)?
    weak var weakNodeController: (any AnyNodeController)?
    var interfaceStateHandlers: [UUID: @MainActor @Sendable (InterfaceState, InterfaceState) -> Void] = [:]
    var onLoad: (@MainActor @Sendable () -> Void)?
    var onLayout: (@MainActor @Sendable () -> Void)?
    var onHierarchyDisplayFinish: (@MainActor @Sendable () -> Void)?
    var onEnterHierarchy: (@MainActor @Sendable () -> Void)?
    var onExitHierarchy: (@MainActor @Sendable () -> Void)?
    weak var layoutInvalidationObserver: (any NodeLayoutInvalidationObserver)?
}

/// Notified on the main actor when a hosted node invalidates its layout or size.
@MainActor package protocol NodeLayoutInvalidationObserver: AnyObject, Sendable {
    func nodeDidInvalidateLayout(_ node: Node)
}
