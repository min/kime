import KimeCore
import KimeLayout
import Synchronization
import UIKit

extension Node {
    // MARK: Initialisation and teardown

    /// Computes `synchronousFlag` and ensures framework initialisation.
    nonisolated func baseInit(viewClass: UIView.Type, layerClass: CALayer.Type) {
        // Compare default classes by identity first to avoid a metatype cast on every node init.
        let asyncView = viewClass == NodeView.self || viewClass is NodeView.Type
        let asyncLayer = layerClass == NodeLayer.self || layerClass is NodeLayer.Type
        synchronousFlag.store(!asyncView || !asyncLayer, ordering: .relaxed)
        if MainThread.isCurrent {
            MainActor.assumeIsolated { KimeDisplayFramework.initializeIfNeeded() }
        } else {
            KimeDisplayFramework.scheduleInitialization()
        }
    }

    /// Detaches subnodes and releases backing UIKit objects on the main thread if deinit runs off main.
    nonisolated func baseDeinit() {
        let (view, subnodes) = withLock {
            storage._flags.isDeallocating = true
            let taken = (storage._view, storage._subnodes)
            storage._view = nil
            storage._subnodes = []
            return taken
        }
        let layers = withLock { Self.lockedTakeLayers(from: storage) }

        for subnode in subnodes {
            subnode.setSupernode(nil)
        }

        if !MainThread.isCurrent {
            if let view {
                MainThread.releaseOnMain(view)
            }
            if !layers.isEmpty {
                MainThread.releaseOnMain(layers as NSArray)
            }
        }
    }

    nonisolated private static func lockedTakeLayers(from storage: DisplayNodeStorage) -> sending [CALayer] {
        var layers: [CALayer] = []
        if let layer = storage._layer {
            layers.append(layer)
        }
        if let placeholderLayer = storage._placeholderLayer {
            layers.append(placeholderLayer)
        }
        layers.append(contentsOf: storage._clipCornerLayers.compactMap(\.self))
        storage._layer = nil
        storage._placeholderLayer = nil
        storage._clipCornerLayers = []
        return layers
    }

    // MARK: View and layer blocks

    /// Sets the closure that creates the node's view. Precondition: not loaded. Makes the node synchronous.
    nonisolated public func set(viewProvider: @escaping ViewProvider) {
        withLock {
            assert(storage._layer == nil, "Cannot set a view provider after the node has loaded")
            storage._viewBlock = viewProvider
            synchronousFlag.store(true, ordering: .relaxed)
        }
    }

    /// Sets the closure that creates the node's layer. Precondition: not loaded. Makes the node layer-backed and
    /// synchronous.
    nonisolated public func set(layerProvider: @escaping LayerProvider) {
        withLock {
            assert(storage._layer == nil, "Cannot set a layer provider after the node has loaded")
            storage._layerBlock = layerProvider
            storage._flags.layerBacked = true
            synchronousFlag.store(true, ordering: .relaxed)
        }
    }

    /// Runs `handler` on main once the node's view or layer is loaded, before `didLoad()`. Thread safe.
    nonisolated public func whenLoaded(handler: @escaping LoadHandler) {
        let loaded = withLock { () -> Bool in
            if storage._layer != nil {
                return true
            }
            storage._onDidLoadBlocks.append(handler)
            return false
        }
        guard loaded else { return }
        assertThreadAffinity()
        MainThread.perform { handler(self) }
    }

    /// Suspends until the node's view or layer has loaded and `didLoad()` has run.
    nonisolated public func waitUntilLoaded() async throws {
        try Task.checkCancellation()
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                enum Outcome { case loaded, cancelled, waiting }
                let outcome = withLock { () -> Outcome in
                    if storage._layer != nil {
                        return .loaded
                    }
                    if Task.isCancelled {
                        return .cancelled
                    }
                    storage._loadContinuations[id] = continuation
                    return .waiting
                }
                switch outcome {
                case .loaded: continuation.resume()
                case .cancelled: continuation.resume(throwing: CancellationError())
                case .waiting: break
                }
            }
        } onCancel: {
            let continuation = withLock { storage._loadContinuations.removeValue(forKey: id) }
            continuation?.resume(throwing: CancellationError())
        }
    }

    // MARK: View and layer

    /// The node's view, created on first access. Asserts for layer-backed nodes.
    @MainActor public var view: UIView {
        let (layerBacked, existing) = withLock { (storage._flags.layerBacked, storage._view) }
        if layerBacked {
            assertionFailure("Call to view is undefined on layer-backed nodes")
            return UIView()
        }
        if let existing {
            return existing
        }
        loadViewOrLayerIfNeeded()
        return withLock { storage._view } ?? UIView()
    }

    /// The node's layer, created on first access.
    @MainActor public var layer: CALayer {
        if let existing = withLock({ storage._layer }) {
            return existing
        }
        loadViewOrLayerIfNeeded()
        return withLock { storage._layer } ?? CALayer()
    }

    /// The layer if it is a `NodeLayer`.
    @MainActor package var asyncLayer: NodeLayer? {
        withLock { storage._layer as? NodeLayer }
    }

    /// Whether the view (or, if layer-backed, the layer) has been created. Any thread.
    nonisolated public var isLoaded: Bool {
        withLock { storage._layer != nil }
    }

    /// Whether the node renders synchronously.
    nonisolated public var isSynchronous: Bool {
        synchronousFlag.load(ordering: .relaxed)
    }

    // MARK: Loading internals

    /// Whether loading may proceed (not deallocating, not rasterized). Lock held.
    nonisolated package func lockedShouldLoadViewOrLayer() -> Bool {
        !storage._flags.isDeallocating && !storage._hierarchyState.contains(.rasterized)
    }

    /// Creates the view from the block or `_viewClass`. Lock held.
    @MainActor package func lockedViewToLoad() -> UIView {
        let view: UIView
        if let viewBlock = storage._viewBlock {
            view = viewBlock()
            storage._viewBlock = nil
            storage._viewClass = type(of: view)
        } else if storage._viewClass == NodeView.self {
            view = NodeView(frame: .zero)
        } else {
            view = storage._viewClass.init(frame: .zero)
        }

        if isSynchronous {
            if view is UIImageView {
                storage._flags.canClearContentsOfLayer = false
                storage._flags.canCallSetNeedsDisplayOfLayer = false
            }
            if view is UIActivityIndicatorView || view is UIVisualEffectView {
                view.isOpaque = false
            }
        }
        return view
    }

    /// Creates the layer from the block or `_layerClass`. Lock held.
    @MainActor package func lockedLayerToLoad() -> CALayer {
        assert(storage._flags.layerBacked, "_layerToLoad is only for layer-backed nodes")
        if let layerBlock = storage._layerBlock {
            let layer = layerBlock()
            storage._layerBlock = nil
            storage._layerClass = type(of: layer)
            return layer
        }
        return storage._layerClass == NodeLayer.self ? NodeLayer() : storage._layerClass.init()
    }

    /// Creates the view/layer and links them back to the node. Lock held.
    /// When `deferNodeLink` is true, linking the node and delegate proxy is deferred until after initial
    /// pending state is applied to avoid Core Animation action/bounds callbacks during initial writes.
    @MainActor package func lockedLoadViewOrLayer(deferNodeLink: Bool = false) -> LayerDelegateProxy? {
        var delegateProxy: LayerDelegateProxy?
        if storage._flags.layerBacked {
            let layer = lockedLayerToLoad()
            storage._layer = layer
            if !deferNodeLink {
                NodeLookup.setNode(self, for: layer, view: nil)
            }
            let proxy = LayerDelegateProxy(node: self)
            NodeLookup.withRecord(for: layer) { $0.delegateProxy = proxy }
            delegateProxy = proxy
        } else {
            let view = lockedViewToLoad()
            storage._view = view
            storage._layer = view.layer
            if !deferNodeLink {
                NodeLookup.setNode(self, for: view.layer, view: view)
            }
        }
        if let asyncLayer = storage._layer as? NodeLayer {
            asyncLayer.asyncDelegate = self
        }
        return delegateProxy
    }

    /// Returns the backing view/layer, loading it first if needed, in a single lock on the hot path.
    @MainActor package func loadAndGetBacking() -> (view: UIView?, layer: CALayer?, layerBacked: Bool) {
        let existing = withLock { () -> (UIView?, CALayer?, Bool)? in
            guard let layer = storage._layer else { return nil }
            return (storage._view, layer, storage._flags.layerBacked)
        }
        if let existing {
            return existing
        }
        loadViewOrLayerIfNeeded()
        return withLock { (storage._view, storage._layer, storage._flags.layerBacked) }
    }

    /// Creates the backing view or layer under the lock, applies pending state, installs children, and runs `didLoad`.
    @MainActor func loadViewOrLayerIfNeeded() {
        instanceLock.lock()
        guard storage._layer == nil, lockedShouldLoadViewOrLayer() else {
            instanceLock.unlock()
            return
        }
        let deferNodeLink = !isSynchronous && !storage._pendingViewState.needsLayoutIfNeeded
        let delegateProxy = lockedLoadViewOrLayer(deferNodeLink: deferNodeLink)

        if storage._pendingViewState.needsLayout {
            instanceLock.unlock()
            invalidateLayout()
            instanceLock.lock()
        }
        lockedApplyPendingStateToViewOrLayer(isInitialLoad: true)
        if let layer = storage._layer {
            if deferNodeLink {
                NodeLookup.setNode(self, for: layer, view: storage._view)
            }
            if let delegateProxy {
                layer.delegate = delegateProxy
            }
        }
        let (onDidLoadBlocks, loadContinuations) = lockedTakeOnDidLoadCallbacks()
        instanceLock.unlock()

        addSubnodeViewsAndLayers()
        didLoadInternal(blocks: onDidLoadBlocks, continuations: loadContinuations)
    }

    /// Runs `onDidLoad` blocks, calls `didLoad()`, notifies delegates, and resumes `waitUntilLoaded()` callers.
    @MainActor package func didLoadInternal() {
        let (blocks, continuations) = withLock { lockedTakeOnDidLoadCallbacks() }
        didLoadInternal(blocks: blocks, continuations: continuations)
    }

    @MainActor private func lockedTakeOnDidLoadCallbacks()
        -> ([LoadHandler], [UUID: CheckedContinuation<Void, any Error>]) {
        var blocks: [LoadHandler] = []
        if !storage._onDidLoadBlocks.isEmpty {
            swap(&blocks, &storage._onDidLoadBlocks)
        }
        var continuations: [UUID: CheckedContinuation<Void, any Error>] = [:]
        if !storage._loadContinuations.isEmpty {
            swap(&continuations, &storage._loadContinuations)
        }
        return (blocks, continuations)
    }

    @MainActor private func didLoadInternal(
        blocks: [LoadHandler],
        continuations: [UUID: CheckedContinuation<Void, any Error>]
    ) {
        for block in blocks {
            block(self)
        }
        didLoad()
        enumerateInterfaceStateObservers { $0.nodeDidLoad() }
        if let handler = withLock({ storage._onLoad }) {
            handler()
        }
        for continuation in continuations.values {
            continuation.resume()
        }
    }

    /// Asserts that a loaded node is accessed on main unless main-thread assertions are disabled.
    nonisolated package func assertThreadAffinity(file: StaticString = #fileID, line: UInt = #line) {
        assert(
            MainThread.isCurrent || MainThreadAssertions.areDisabled || !isLoaded,
            "Incorrect display node thread affinity - this method should not be called off the main thread after the node's view or layer have been created",
            file: file, line: line
        )
    }
}

/// The delegate of a layer-backed node's layer (`kCAOnOrderIn` / `kCAOnOrderOut` and layer actions).
@MainActor package final class LayerDelegateProxy: NSObject, @MainActor CALayerDelegate {
    private let node: WeakReference<Node>

    init(node: Node) {
        self.node = WeakReference(node)
    }

    package func action(for layer: CALayer, forKey event: String) -> (any CAAction)? {
        guard let node = node.object else { return nil }
        if event == kCAOnOrderIn {
            node.enterHierarchy()
        } else if event == kCAOnOrderOut {
            node.exitHierarchy()
        }
        return node.layerAction(event: event)
    }
}

package extension Node {
    /// Handles layer ordering on the main thread before asking the node for its layer action.
    @MainActor func action(for layer: CALayer, forKey event: String) -> (any CAAction)? {
        if withLock({ storage._flags.layerBacked }) {
            if event == kCAOnOrderIn {
                enterHierarchy()
            } else if event == kCAOnOrderOut {
                exitHierarchy()
            }
        }
        return layerAction(event: event)
    }
}

/// One-time framework initialisation on main.
package enum KimeDisplayFramework {
    private static let initialized = Atomic<Bool>(false)
    private static let initializationScheduled = Atomic<Bool>(false)

    private static let layerDefaults: (allowsGroupOpacity: Bool, allowsEdgeAntialiasing: Bool) = {
        let layer = CALayer()
        return (layer.allowsGroupOpacity, layer.allowsEdgeAntialiasing)
    }()

    /// Runs initialisation if it has not run yet. Idempotent; main thread only.
    @MainActor package static func initializeIfNeeded() {
        guard !initialized.load(ordering: .acquiring) else { return }
        initialized.store(true, ordering: .releasing)
        _ = layerDefaults
        _ = AsyncTransactionGroup.main
        KimeConfigurationManager.shared.frameworkDidInitialize()
    }

    nonisolated static func scheduleInitialization() {
        guard !isInitialized, !initializationScheduled.exchange(true, ordering: .relaxed) else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated { initializeIfNeeded() }
        }
    }

    /// Whether initialisation has run.
    public static var isInitialized: Bool {
        initialized.load(ordering: .acquiring)
    }

    /// The value a new `CALayer` reports (Info.plist driven).
    public static var defaultAllowsGroupOpacity: Bool {
        layerDefaults.allowsGroupOpacity
    }

    /// Whether newly created nodes allow edge antialiasing by default.
    public static var defaultAllowsEdgeAntialiasing: Bool {
        layerDefaults.allowsEdgeAntialiasing
    }
}
