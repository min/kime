import KimeCore
import KimeLayout
import UIKit

/// Display blocks are built on main (capturing Sendable state) and run off main on `NodeLayer.displayQueue`.
extension Node: DisplayLayerDelegate {
    // MARK: Display scheduling

    /// Whether display requests are ignored; the current contents stay.
    nonisolated public var isDisplaySuspended: Bool {
        get { withLock { storage._flags.displaySuspended } }
        set {
            assertThreadAffinity()
            let supernode = withLock { () -> Node?? in
                guard !isSynchronous, storage._flags.displaySuspended != newValue else { return .none }
                storage._flags.displaySuspended = newValue
                if let asyncLayer = storage._layer as? NodeLayer {
                    let doesDisplay = lockedImplementsDisplay
                    MainActor.assumeIsolated {
                        asyncLayer.setDisplaySuspended(newValue, implementsDisplay: doesDisplay)
                    }
                }
                return .some(storage._supernode)
            }
            guard case .some(let supernode) = supernode, implementsDisplay else { return }
            MainThread.perform {
                if newValue {
                    supernode?.subnodeDisplayDidFinish(subnode: self)
                } else {
                    supernode?.subnodeDisplayWillStart(subnode: self)
                }
            }
        }
    }

    /// Main-actor fast path for `isDisplaySuspended` used by `applyPendingInterfaceState`.
    @MainActor package func setDisplaySuspendedOnMain(_ newValue: Bool) {
        let supernode = withLock { () -> Node?? in
            guard !isSynchronous, storage._flags.displaySuspended != newValue else { return .none }
            storage._flags.displaySuspended = newValue
            let doesDisplay = lockedImplementsDisplay
            if let asyncLayer = storage._layer as? NodeLayer {
                asyncLayer.setDisplaySuspended(newValue, implementsDisplay: doesDisplay)
            }
            return .some(doesDisplay ? storage._supernode : nil)
        }
        guard case .some(let supernode) = supernode, let supernode else { return }
        if newValue {
            supernode.subnodeDisplayDidFinish(subnode: self)
        } else {
            supernode.subnodeDisplayWillStart(subnode: self)
        }
    }

    /// Snapshot of `Node` state captured by `ImageNode.drawParameters()` under one lock.
    package struct ImageDrawState: Sendable {
        package var traits: TraitCollection
        package var bounds: CGRect
        package var isOpaque: Bool
        package var backgroundColor: UIColor?
        package var contentMode: UIView.ContentMode
        package var tintColor: UIColor?
        package var contentsScale: CGFloat
        package var willDisplay: ContextModifier?
        package var didDisplay: ContextModifier?
    }

    /// Captures all `Node` properties needed by `ImageNode.drawParameters()` in one lock.
    nonisolated package func captureImageDrawState() -> ImageDrawState {
        assertThreadAffinity()
        var (state, needsSupernodeTint, supernode) = withLock { () -> (ImageDrawState, Bool, Node?) in
            let loadedOnMain = storage._layer != nil && MainThread.isCurrent
            let layerBacked = storage._flags.layerBacked
            let isOpaque: Bool
            let contentMode: UIView.ContentMode
            let tintColor: UIColor?
            if loadedOnMain {
                (isOpaque, contentMode, tintColor) = MainActor.assumeIsolated {
                    let (view, layer) = withLock { (storage._view, storage._layer) }
                    let opaque = view?.isOpaque ?? layer?.isOpaque ?? true
                    let mode: UIView.ContentMode = if let view {
                        view.contentMode
                    } else if let layer {
                        CoreAnimationExtras.contentMode(for: layer.contentsGravity)
                    } else {
                        .scaleToFill
                    }
                    return (opaque, mode, layerBacked ? storage._tintColor : view?.tintColor)
                }
            } else {
                isOpaque = storage._pendingViewState[.isOpaque]
                contentMode = storage._pendingViewState[.contentMode]
                tintColor = layerBacked ? storage._tintColor : storage._pendingViewState[.tintColor]
            }
            let needsSuperTint = layerBacked && tintColor == nil
            return (
                ImageDrawState(
                    traits: storage._traitCollection,
                    bounds: storage._threadSafeBounds,
                    isOpaque: isOpaque,
                    backgroundColor: storage._backgroundColor,
                    contentMode: contentMode,
                    tintColor: tintColor,
                    contentsScale: storage._contentsScaleForDisplay,
                    willDisplay: storage._willDisplayNodeContentWithRenderingContext,
                    didDisplay: storage._didDisplayNodeContentWithRenderingContext
                ),
                needsSuperTint,
                needsSuperTint ? storage._supernode : nil
            )
        }
        if needsSupernodeTint {
            state.tintColor = supernode?.tintColor
        }
        return state
    }

    /// Sets `isDisplaySuspended` on this node and optionally every subnode.
    nonisolated public func set(displaySuspended: Bool, recursive: Bool = true) {
        isDisplaySuspended = displaySuspended
        if recursive {
            for subnode in subnodes {
                subnode.set(displaySuspended: displaySuspended, recursive: true)
            }
        }
    }

    /// Whether `display` should be skipped by `ensureDisplay`.
    nonisolated package var shouldBypassEnsureDisplay: Bool {
        get { withLock { storage._flags.shouldBypassEnsureDisplay } }
        set { withLock { storage._flags.shouldBypassEnsureDisplay = newValue } }
    }

    /// The scale used for drawing; independent of `contentsScale`. Default: the screen scale.
    nonisolated public var contentsScaleForDisplay: CGFloat {
        withLock { storage._contentsScaleForDisplay }
    }

    /// Displays this node and every subnode that needs it, synchronously on main.
    @MainActor public func ensureDisplay(synchronously: Bool) {
        recursivelyTriggerDisplay(shouldBlock: synchronously)
    }

    /// Starts display of this subtree and returns when every display operation finishes.
    @MainActor public func ensureDisplay() async throws {
        try Task.checkCancellation()
        recursivelyTriggerDisplay(shouldBlock: false)

        var transactions: [AsyncTransaction] = []
        var nodes: [Node] = []
        Self.collectPendingDisplay(in: layer, transactions: &transactions, nodes: &nodes)

        let nodesToCancel = nodes
        await withTaskCancellationHandler {
            for transaction in transactions {
                await transaction.completed()
            }
        } onCancel: {
            for node in nodesToCancel {
                node.cancelAsyncDisplay()
            }
        }
        try Task.checkCancellation()
    }

    @MainActor private static func collectPendingDisplay(
        in layer: CALayer,
        transactions: inout [AsyncTransaction],
        nodes: inout [Node]
    ) {
        let node = NodeLookup.node(for: layer)
        if let node {
            nodes.append(node)
            if node.rasterizesSubtree {
                performOnEverySubnode(node) { nodes.append($0) }
            }
        }
        for sublayer in layer.sublayers ?? [] {
            collectPendingDisplay(in: sublayer, transactions: &transactions, nodes: &nodes)
        }
        if !(node?.shouldBypassEnsureDisplay ?? false) {
            for transaction in NodeLookup.existingRecord(for: layer)?.pendingTransactions ?? []
                where !transactions.contains(where: { $0 === transaction }) {
                transactions.append(transaction)
            }
        }
    }

    /// Schedules off-screen display through `renderQueue` when loaded, async, in `.display`, not
    /// yet in the visible hierarchy (in-hierarchy layers are already displayed by Core Animation's
    /// transaction commit at order `2_000_000`), and displaying.
    nonisolated package func scheduleDisplay() {
        let shouldSchedule = withLock {
            storage._layer != nil && !isSynchronous && !storage._flags.isInHierarchy
                && storage._interfaceState.contains(.display) && lockedImplementsDisplay
        }
        if shouldSchedule {
            Node.scheduleNodeForRecursiveDisplay(self)
        }
    }

    /// Bumps the display sentinel so in-flight display results are dropped.
    nonisolated package func cancelAsyncDisplay() {
        displaySentinel.add(1, ordering: .relaxed)
    }

    /// Whether the node draws or rasterizes its subtree.
    nonisolated package var implementsDisplay: Bool {
        withLock { lockedImplementsDisplay }
    }

    nonisolated var lockedImplementsDisplay: Bool {
        _displayFunction != nil || storage._flags.rasterizesSubtree
    }

    /// Budget-paced run-loop queue of nodes awaiting off-screen display.
    ///
    /// Runs at observer order `2_000_001` — immediately after Core Animation's transaction commit
    /// (`2_000_000`) — so pre-rendering off-screen cells never delays the current frame's commit and
    /// `FrameBudget` observes the actual frame + commit cost before deciding whether to run or defer.
    nonisolated private static let renderQueue = RunLoopQueue<Node>(
        retainsObjects: false,
        order: 2_000_001,
        maxFrameElapsed: 0.0032
    ) { node, _ in
        node.triggerBudgetedDisplay()
    }

    /// Queues `node` to display its subtree before the main run loop next waits.
    nonisolated package static func scheduleNodeForRecursiveDisplay(_ node: Node) {
        renderQueue.enqueue(node)
    }

    /// Time-sliced variant of `recursivelyTriggerDisplay(shouldBlock: false)` for `renderQueue`:
    /// yields to the next vsync after initial view/layer loading, after `layoutIfNeeded()`, and
    /// mid-subtree during sublayer display dispatch so one complex off-screen cell cannot blow
    /// past the 8.33 ms 120 Hz frame budget. Already-dispatched layers clear `needsDisplay()`
    /// immediately, so resuming on the next frame skips them at negligible cost.
    @MainActor private func triggerBudgetedDisplay() {
        // Nodes already attached to a window were laid out and displayed by CA::Transaction::commit
        // at order 2_000_000; skipping them prevents `layer.layoutIfNeeded()` from walking back up
        // to an enclosing `CollectionNodeView` after commit.
        guard !isInHierarchy else { return }
        let wasLoaded = isLoaded
        let layer = layer
        if !wasLoaded, Self.renderQueue.isFrameOverBudget(limit: 0.0022) {
            Self.renderQueue.enqueueDeferredFront(self)
            return
        }
        if layer.needsLayout() {
            layer.layoutIfNeeded()
            if Self.renderQueue.isFrameOverBudget(limit: 0.004) {
                Self.renderQueue.enqueueDeferredFront(self)
                return
            }
        }
        var triggeredAny = false
        var yielded = false
        Self.triggerBudgetedDisplay(for: layer, triggeredAny: &triggeredAny, yielded: &yielded)
        if yielded {
            Self.renderQueue.enqueueDeferredFront(self)
        }
    }

    @MainActor private static func triggerBudgetedDisplay(
        for layer: CALayer,
        triggeredAny: inout Bool,
        yielded: inout Bool
    ) {
        if yielded {
            return
        }
        let node = NodeLookup.node(for: layer)
        if let node {
            if node.isSynchronous {
                let (canSetNeedsDisplay, doesDisplay) = node.withLock {
                    (node.storage._flags.canCallSetNeedsDisplayOfLayer, node.lockedImplementsDisplay)
                }
                if canSetNeedsDisplay {
                    layer.setNeedsDisplay()
                }
                if doesDisplay, layer.needsDisplay() {
                    layer.displayIfNeeded()
                    triggeredAny = true
                }
            } else if node.implementsDisplay, layer.needsDisplay() {
                layer.displayIfNeeded()
                triggeredAny = true
                if renderQueue.isFrameOverBudget(limit: 0.0045) {
                    yielded = true
                    return
                }
            }
        }

        for sublayer in layer.sublayers ?? [] {
            triggerBudgetedDisplay(for: sublayer, triggeredAny: &triggeredAny, yielded: &yielded)
            if yielded {
                return
            }
        }
    }

    @MainActor private func recursivelyTriggerDisplay(shouldBlock: Bool) {
        let layer = layer
        if layer.needsLayout() {
            layer.layoutIfNeeded()
        }
        Self.recursivelyTriggerDisplay(for: layer, shouldBlock: shouldBlock)
    }

    @MainActor private static func recursivelyTriggerDisplay(for layer: CALayer, shouldBlock: Bool) {
        let node = NodeLookup.node(for: layer)
        if let node {
            if node.isSynchronous {
                let (canSetNeedsDisplay, doesDisplay) = node.withLock {
                    (node.storage._flags.canCallSetNeedsDisplayOfLayer, node.lockedImplementsDisplay)
                }
                if canSetNeedsDisplay {
                    layer.setNeedsDisplay()
                }
                if doesDisplay {
                    layer.displayIfNeeded()
                }
            } else if node.implementsDisplay {
                layer.displayIfNeeded()
            }
        }

        for sublayer in layer.sublayers ?? [] {
            recursivelyTriggerDisplay(for: sublayer, shouldBlock: shouldBlock)
        }

        if shouldBlock, !(node?.shouldBypassEnsureDisplay ?? false) {
            for transaction in NodeLookup.existingRecord(for: layer)?.pendingTransactions ?? [] {
                transaction.waitUntilComplete()
            }
        }
    }

    // MARK: DisplayLayerDelegate

    nonisolated package func displayAsyncLayer(_ layer: NodeLayer, asynchronously: Bool) {
        assertMainThread()
        MainActor.assumeIsolated { displayOwnAsyncLayer(asynchronously: asynchronously) }
    }

    @MainActor private func displayOwnAsyncLayer(asynchronously: Bool) {
        let state = withLock { () -> (layer: CALayer?, rasterizesSubtree: Bool, scale: CGFloat)? in
            storage._hierarchyState.contains(.rasterized)
                ? nil
                : (storage._layer, storage._flags.rasterizesSubtree, storage._contentsScaleForDisplay)
        }
        guard let state, let ownLayer = state.layer else { return }

        let isCancelled: @Sendable () -> Bool
        if asynchronously {
            let displaySentinelValue = displaySentinel.add(1, ordering: .relaxed).newValue
            let weakSelf = WeakReference(self)
            isCancelled = {
                guard let node = weakSelf.object else { return true }
                return displaySentinelValue != node.displaySentinel.load(ordering: .relaxed)
            }
        } else {
            isCancelled = { false }
        }

        guard let displayBlock = makeDisplayBlock(
            asynchronously: asynchronously,
            isCancelled: isCancelled,
            rasterizing: false
        ) else { return }

        let rasterizesSubtree = state.rasterizesSubtree
        let drawingScale = state.scale
        let completion: @MainActor @Sendable (UIImage?, Bool) -> Void = { image, canceled in
            guard !canceled, !isCancelled(), let ownLayer = self.storageLayer else { return }
            if let image, image.capInsets != .zero {
                CoreAnimationExtras.setResizableContents(image, on: ownLayer)
            } else {
                // Show the contents at the scale the display drew at (`contentsScaleForDisplay` when it started),
                // so a contents gravity that does not resize shows them at the node's size. (Upstream assigns the
                // layer's own scale, which leaves a drawing at another scale magnified or shrunk. The image's own
                // `scale` is not used: display functions may return a source image or a CGImage wrapped at 1.)
                ownLayer.contentsScale = drawingScale
                ownLayer.contents = image?.cgImage
            }
            self.displayDidFinish()
            if rasterizesSubtree {
                Node.performOnEverySubnode(self) { $0.displayDidFinish() }
            }
        }

        displayWillStart(asynchronously: asynchronously)
        if rasterizesSubtree {
            Node.performOnEverySubnode(self) { $0.displayWillStart(asynchronously: asynchronously) }
        }

        if asynchronously {
            let containerLayer = ownLayer.parentTransactionContainer ?? ownLayer
            containerLayer.asyncTransaction.addOperation(
                priority: drawingPriority,
                queue: NodeLayer.displayQueue,
                block: displayBlock
            ) { value, canceled in
                completion(value as? UIImage, canceled)
            }
        } else {
            completion(displayBlock(), false)
        }
    }

    nonisolated package func cancelDisplayAsyncLayer(_ layer: NodeLayer) {
        assertMainThread()
        cancelAsyncDisplay()
    }

    nonisolated package func willDisplayAsyncLayer(_ layer: NodeLayer, asynchronously: Bool) {
        assertMainThread()
        MainActor.assumeIsolated { displayWillStart(asynchronously: asynchronously) }
    }

    nonisolated package func didDisplayAsyncLayer(_ layer: NodeLayer) {
        assertMainThread()
        MainActor.assumeIsolated { displayDidFinish() }
    }

    /// Builds the off-main closure that produces contents for this node (or its rasterized subtree).
    @MainActor package func makeDisplayBlock(
        asynchronously: Bool,
        isCancelled: @escaping @Sendable () -> Bool,
        rasterizing: Bool
    ) -> (@Sendable () -> UIImage?)? {
        if !rasterizing, rasterizesSubtree {
            return makeRasterizingDisplayBlock(isCancelled: isCancelled)
        }
        guard let drawing = captureDrawing() else { return nil }
        switch drawing.displayFunction {
        case .draw:
            if drawing.bounds.isEmpty || rasterizing {
                return nil
            }
            assert(drawing.contentsScale != 0, "Invalid contents scale")
            return {
                guard !isCancelled() else { return nil }
                return NodeGraphics.makeImage(
                    traitCollection: drawing.traits, size: drawing.bounds.size, opaque: drawing.opaque,
                    scale: drawing.contentsScale, isCancelled: isCancelled
                ) { context in
                    drawing.drawRect(in: context, isRasterizing: false, isCancelled: isCancelled)
                }
            }
        case .image:
            return {
                guard !isCancelled() else { return nil }
                return drawing.makeImage(isCancelled: isCancelled, precomposite: !rasterizing)
            }
        }
    }

    @MainActor private func makeRasterizingDisplayBlock(
        isCancelled: @escaping @Sendable () -> Bool
    ) -> (@Sendable () -> UIImage?)? {
        let (layerOpaque, bounds, contentsScale, traits, backgroundColor) = withLock {
            (
                storage._layer?.isOpaque ?? storage._pendingViewState[.isOpaque],
                storage._threadSafeBounds,
                storage._contentsScaleForDisplay,
                storage._traitCollection,
                storage._backgroundColor
            )
        }
        guard !bounds.isEmpty else { return nil }
        assert(contentsScale != 0, "Invalid contents scale")

        var displayBlocks: [@Sendable (CGContext) -> Void] = []
        recursivelyRasterize(isCancelled: isCancelled, into: &displayBlocks)
        guard !isCancelled() else { return nil }

        let opaque = layerOpaque
            && (backgroundColor?.resolvedColor(with: traits.uiTraitCollection).cgColor.alpha ?? 0) == 1
        let blocks = displayBlocks
        return {
            guard !isCancelled() else { return nil }
            return NodeGraphics.makeImage(
                traitCollection: traits,
                size: bounds.size,
                opaque: opaque,
                scale: contentsScale,
                isCancelled: isCancelled
            ) { context in
                for block in blocks {
                    if isCancelled() {
                        return
                    }
                    block(context)
                }
            }
        }
    }

    /// Appends display closures for this node and its subtree into a shared context.
    @MainActor package func recursivelyRasterize(
        isCancelled: @escaping @Sendable () -> Bool,
        into displayBlocks: inout [@Sendable (CGContext) -> Void]
    ) {
        guard !isHidden, alpha > 0 else { return }

        let rasterizingFromAscendant = isRasterizedByAncestor
        if rasterizingFromAscendant {
            layoutPass()
        }

        let backgroundColor = withLock { storage._backgroundColor }
        let bounds = bounds
        let cornerRadius = cornerRadius
        let clipsToBounds = clipsToBounds

        let frame: CGRect
        if rasterizesSubtree {
            frame = CGRect(origin: .zero, size: bounds.size)
        } else {
            let position = position
            let anchorPoint = anchorPoint
            let scaledBoundsSize = bounds.size.applying(CATransform3DGetAffineTransform(transform))
            let origin = CGPoint(
                x: position.x - scaledBoundsSize.width * anchorPoint.x,
                y: position.y - scaledBoundsSize.height * anchorPoint.y
            )
            frame = CGRect(origin: origin, size: bounds.size)
        }

        let drawing = captureDrawing()
        let shouldDisplay = drawing != nil || backgroundColor != nil || frame.origin != .zero || clipsToBounds

        if shouldDisplay {
            displayBlocks.append { context in
                context.saveGState()
                context.translateBy(x: frame.origin.x, y: frame.origin.y)

                if rasterizingFromAscendant, clipsToBounds {
                    if cornerRadius != 0 {
                        context.addPath(UIBezierPath(roundedRect: bounds, cornerRadius: cornerRadius).cgPath)
                        context.clip()
                    } else {
                        context.clip(to: bounds)
                    }
                }

                if let backgroundCGColor = backgroundColor?.resolvedColor(with: UITraitCollection.current).cgColor,
                   backgroundCGColor.alpha > 0 {
                    context.setFillColor(backgroundCGColor)
                    context.fill(bounds)
                }

                if let drawing {
                    switch drawing.displayFunction {
                    case .draw:
                        if !bounds.isEmpty {
                            drawing.drawRect(in: context, isRasterizing: true, isCancelled: isCancelled)
                        }
                    case .image:
                        if let image = drawing.makeImage(isCancelled: isCancelled, precomposite: false) {
                            let alphaInfo = image.cgImage?.alphaInfo ?? .premultipliedLast
                            let opaque = alphaInfo == .none || alphaInfo == .noneSkipFirst || alphaInfo == .noneSkipLast
                            image.draw(in: bounds, blendMode: opaque ? .copy : .normal, alpha: 1)
                        }
                    }
                }
            }
        }

        for subnode in subnodes {
            subnode.recursivelyRasterize(isCancelled: isCancelled, into: &displayBlocks)
        }

        if shouldDisplay {
            displayBlocks.append { context in context.restoreGState() }
        }
    }

    @MainActor private func captureDrawing() -> NodeDrawing? {
        guard let displayFunction = _displayFunction else { return nil }
        var captured = withLock {
            NodeDrawing(
                displayFunction: displayFunction,
                bounds: storage._threadSafeBounds,
                parameters: nil,
                opaque: storage._layer?.isOpaque ?? storage._pendingViewState[.isOpaque],
                backgroundColor: storage._backgroundColor,
                borderWidth: storage._layer?.borderWidth ?? storage._pendingViewState[.borderWidth],
                borderColor: (storage._layer.map(\.borderColor) ?? storage._pendingViewState[.borderColor])
                    .map { UIColor(cgColor: $0) },
                contentsScale: storage._contentsScaleForDisplay,
                traits: storage._traitCollection,
                cornerRoundingType: storage._cornerRoundingType,
                cornerRadius: storage._cornerRadius,
                maskedCorners: storage._maskedCorners,
                willDisplay: storage._willDisplayNodeContentWithRenderingContext,
                didDisplay: storage._didDisplayNodeContentWithRenderingContext
            )
        }
        captured.parameters = drawParameters()
        return captured
    }

    // MARK: Display callbacks

    /// Tracks a pending display for placeholder management.
    @MainActor package func pendingNodeWillDisplay(_ node: Node) {
        withLock { storage._pendingDisplayNodes.insert(node) }
    }

    /// Once nothing in the subtree is pending, notifies and removes the placeholder layer.
    @MainActor package func pendingNodeDidDisplay(_ node: Node) {
        let (isEmpty, placeholderLayer, fadeDuration, isVisible) = withLock { () -> (
            Bool,
            CALayer?,
            TimeInterval,
            Bool
        ) in
            storage._pendingDisplayNodes.remove(node)
            let empty = storage._pendingDisplayNodes.isEmpty
            return (
                empty,
                empty ? storage._placeholderLayer : nil,
                storage._placeholderFadeDuration,
                storage._interfaceState.contains(.visible)
            )
        }
        guard isEmpty else { return }
        hierarchyDisplayDidFinish()
        enumerateInterfaceStateObservers { $0.hierarchyDisplayDidFinish() }
        if let handler = withLock({ storage._onHierarchyDisplayFinish }) {
            handler()
        }

        guard let placeholderLayer, placeholderLayer.superlayer != nil, !placeholderShouldPersist else { return }
        if fadeDuration > 0, isVisible {
            CATransaction.begin()
            CATransaction.setCompletionBlock {
                MainActor.assumeIsolated { placeholderLayer.removeFromSuperlayer() }
            }
            CATransaction.setAnimationDuration(fadeDuration)
            placeholderLayer.opacity = 0
            CATransaction.commit()
        } else {
            placeholderLayer.removeFromSuperlayer()
        }
    }

    // MARK: Contents

    /// Calls `clearContents()` on this node and optionally every subnode. Not overridable.
    @MainActor public func clearContents(recursive: Bool) {
        if recursive {
            performOnEveryNodeTraversingLayers { $0.clearContents() }
        } else {
            clearContents()
        }
    }

    /// Drawing priority of this node's display operations (higher draws first).
    nonisolated public var drawingPriority: Int {
        get { withLock { storage._drawingPriority } }
        set { withLock { storage._drawingPriority = newValue } }
    }

    /// Runs before drawing the node's content.
    nonisolated public var willRender: ContextModifier? {
        get { withLock { storage._willDisplayNodeContentWithRenderingContext } }
        set { withLock { storage._willDisplayNodeContentWithRenderingContext = newValue } }
    }

    /// Runs after drawing the node's content.
    nonisolated public var didRender: ContextModifier? {
        get { withLock { storage._didDisplayNodeContentWithRenderingContext } }
        set { withLock { storage._didDisplayNodeContentWithRenderingContext = newValue } }
    }

    // MARK: Subtree rasterization

    /// Flattens the whole subtree into this node's single backing store. Must be called before load.
    nonisolated public func enableSubtreeRasterization() {
        let subnodes = withLock { () -> [Node]? in
            if storage._flags.rasterizesSubtree {
                return nil
            }
            guard NonFatalAssertion.check(
                !storage._hierarchyState.contains(.rasterized),
                "Subnode of a rasterized node should not have redundant enableSubtreeRasterization."
            ) else { return nil }
            guard NonFatalAssertion.check(
                storage._layer == nil,
                "Cannot call enableSubtreeRasterization on loaded node: \(self)"
            ) else { return nil }
            return storage._subnodes
        }
        guard let subnodes else { return }
        var loadedSubnode: Node?
        Node.performOnEverySubnode(self) { node in
            if loadedSubnode == nil, node.isLoaded {
                loadedSubnode = node
            }
        }
        guard NonFatalAssertion.check(
            loadedSubnode == nil,
            "Cannot call enableSubtreeRasterization on node \(self) with loaded subnode \(loadedSubnode.map { ObjectDescription.tiny($0) } ?? "")"
        ) else { return }

        withLock { storage._flags.rasterizesSubtree = true }
        for subnode in subnodes {
            subnode.enterHierarchyState(.rasterized)
        }
    }

    /// Whether subtree rasterization is enabled.
    nonisolated public var rasterizesSubtree: Bool {
        withLock { storage._flags.rasterizesSubtree }
    }

    /// Whether this node is drawn by a rasterizing ancestor (`.rasterized` hierarchy state).
    nonisolated package var isRasterizedByAncestor: Bool {
        withLock { storage._hierarchyState.contains(.rasterized) }
    }

    // MARK: Placeholders

    /// Whether `placeholderImage()` is shown while contents display. Default false.
    nonisolated public var placeholderEnabled: Bool {
        get { withLock { storage._flags.placeholderEnabled } }
        set { withLock { storage._flags.placeholderEnabled = newValue } }
    }

    /// Fade-out duration of the placeholder. Default 0.
    nonisolated public var placeholderFadeDuration: TimeInterval {
        get { withLock { storage._placeholderFadeDuration } }
        set { withLock { storage._placeholderFadeDuration = newValue } }
    }

    /// Creates or updates the placeholder layer. Main thread.
    @MainActor package func setupPlaceholderLayerIfNeeded() {
        let (existingLayer, needsImage) = withLock { (storage._placeholderLayer, storage._placeholderImage == nil) }
        let placeholderLayer: CALayer
        if let existingLayer {
            placeholderLayer = existingLayer
        } else {
            placeholderLayer = CALayer()
            placeholderLayer.zPosition = 9999
            withLock { storage._placeholderLayer = placeholderLayer }
        }
        guard placeholderLayer.contents == nil else { return }
        let newImage = needsImage ? placeholderImage() : nil
        let image = withLock { () -> UIImage? in
            if storage._placeholderImage == nil {
                storage._placeholderImage = newImage
            }
            return storage._placeholderImage
        }
        guard let image else { return }
        if image.capInsets != .zero {
            CoreAnimationExtras.setResizableContents(image, on: placeholderLayer)
        } else {
            placeholderLayer.contentsScale = contentsScale
            placeholderLayer.contents = image.cgImage
        }
    }

    /// Sets the placeholder up if needed and keeps its frame equal to the node's bounds.
    @MainActor package func layoutPlaceholderIfNecessary() {
        if shouldHavePlaceholderLayer {
            setupPlaceholderLayerIfNeeded()
        }
        let (placeholderLayer, bounds) = withLock { (storage._placeholderLayer, storage._threadSafeBounds) }
        placeholderLayer?.frame = bounds
    }

    /// Shows a placeholder when a node enters the hierarchy without contents.
    @MainActor package func showPlaceholderOnEnteringHierarchy(in layer: CALayer) {
        guard shouldHavePlaceholderLayer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        setupPlaceholderLayerIfNeeded()
        let placeholderLayer = placeholderLayer
        placeholderLayer?.opacity = 1
        CATransaction.commit()
        if let placeholderLayer {
            layer.addSublayer(placeholderLayer)
        }
    }

    /// Prepares the placeholder during measurement so it is ready when the node appears.
    @MainActor package func preparePlaceholderImageIfNeeded() {
        let (needsImage, layoutSize) = withLock {
            (
                storage._flags.placeholderEnabled && storage._placeholderImage == nil
                    && !isSynchronous && storage._flags.displaysAsynchronously,
                storage._calculatedDisplayNodeLayout.layoutSize ?? .zero
            )
        }
        guard needsImage, layoutSize.width * layoutSize.height > 0, contents == nil else { return }
        let image = placeholderImage()
        withLock {
            if storage._placeholderImage == nil {
                storage._placeholderImage = image
            }
        }
    }

    /// Whether the placeholder should be visible now.
    nonisolated package var shouldHavePlaceholderLayer: Bool {
        withLock { storage._flags.placeholderEnabled && lockedImplementsDisplay }
    }

    /// The placeholder layer, if shown.
    @MainActor package var placeholderLayer: CALayer? {
        withLock { storage._placeholderLayer }
    }

    // MARK: Corner rounding

    /// How corners are rounded. Default `.defaultSlowCALayer`.
    nonisolated public var cornerRoundingType: CornerRoundingType {
        get { withLock { storage._cornerRoundingType } }
        set {
            let (radius, corners) = withLock { (storage._cornerRadius, storage._maskedCorners) }
            updateCornerRounding(type: newValue, cornerRadius: radius, maskedCorners: corners)
        }
    }

    /// Corner radius applied with `cornerRoundingType`. Default 0.
    nonisolated public var cornerRadius: CGFloat {
        get { withLock { storage._cornerRadius } }
        set {
            let (type, corners) = withLock { (storage._cornerRoundingType, storage._maskedCorners) }
            updateCornerRounding(type: type, cornerRadius: newValue, maskedCorners: corners)
        }
    }

    /// Which corners are rounded. Default all.
    nonisolated public var maskedCorners: CACornerMask {
        get { withLock { storage._maskedCorners } }
        set {
            let (type, radius) = withLock { (storage._cornerRoundingType, storage._cornerRadius) }
            updateCornerRounding(type: type, cornerRadius: radius, maskedCorners: newValue)
        }
    }

    /// Redraws clip-corner layers with the current radius and background colour. Main thread.
    @MainActor package func updateClipCornerLayers() {
        let (radius, backgroundColor) = withLock { (storage._cornerRadius, storage._backgroundColor) }
        updateClipCornerLayerContents(radius: radius, backgroundColor: backgroundColor)
    }

    /// The clip-corner overlay layers (nil entries when absent).
    @MainActor package var clipCornerLayers: [CALayer?] {
        let layers = withLock { storage._clipCornerLayers }
        return layers.isEmpty ? [nil, nil, nil, nil] : layers
    }

    /// Updates the rounding mode, corner radius, and masked corners together.
    nonisolated public func updateCornerRounding(
        type: CornerRoundingType,
        cornerRadius: CGFloat,
        maskedCorners: CACornerMask = CornerRoundingType.allCorners
    ) {
        let (oldType, oldRadius, oldCorners) = withLock {
            let old = (storage._cornerRoundingType, storage._cornerRadius, storage._maskedCorners)
            storage._cornerRoundingType = type
            storage._cornerRadius = cornerRadius
            storage._maskedCorners = maskedCorners
            return old
        }
        guard oldType != type || oldRadius != cornerRadius || oldCorners != maskedCorners else { return }
        MainThread.perform {
            self.applyCornerRoundingChange(
                from: oldType,
                oldRadius: oldRadius,
                to: type,
                radius: cornerRadius,
                maskedCorners: maskedCorners
            )
        }
    }

    @MainActor private func applyCornerRoundingChange(
        from oldType: CornerRoundingType, oldRadius: CGFloat,
        to newType: CornerRoundingType, radius: CGFloat, maskedCorners: CACornerMask
    ) {
        switch (oldType, newType) {
        case (.defaultSlowCALayer, .precomposited):
            setBridgedValue(0, for: .cornerRadius)
            if oldRadius > 0 {
                displayImmediately()
            } else {
                setNeedsDisplay()
            }
        case (.defaultSlowCALayer, .clipping):
            setBridgedValue(0, for: .cornerRadius)
            setClipCornerLayersVisible(maskedCorners)
        case (.defaultSlowCALayer, .defaultSlowCALayer):
            setBridgedValue(radius, for: .cornerRadius)
            setBridgedValue(maskedCorners, for: .maskedCorners)
        case (.precomposited, .defaultSlowCALayer):
            setBridgedValue(radius, for: .cornerRadius)
            setBridgedValue(maskedCorners, for: .maskedCorners)
            setNeedsDisplay()
        case (.precomposited, .precomposited):
            setNeedsDisplay()
        case (.precomposited, .clipping):
            setClipCornerLayersVisible(maskedCorners)
            setNeedsDisplay()
        case (.clipping, .defaultSlowCALayer):
            setBridgedValue(radius, for: .cornerRadius)
            setClipCornerLayersVisible([])
        case (.clipping, .precomposited):
            setClipCornerLayersVisible([])
            displayImmediately()
        case (.clipping, .clipping):
            setClipCornerLayersVisible(maskedCorners)
        }
    }

    @MainActor private func displayImmediately() {
        assert(!isSynchronous, "this method is designed for asynchronous mode only")
        asyncLayer?.displayImmediately()
    }

    @MainActor private func setClipCornerLayersVisible(_ visibleCorners: CACornerMask) {
        var removed: [CALayer] = []
        withLock {
            if storage._clipCornerLayers.isEmpty {
                storage._clipCornerLayers = [nil, nil, nil, nil]
            }
            for index in 0..<4 {
                let visible = visibleCorners.contains(CACornerMask(rawValue: 1 << UInt(index)))
                if visible == (storage._clipCornerLayers[index] != nil) {
                    continue
                } else if visible {
                    let cornerLayer = CALayer()
                    cornerLayer.zPosition = 99999
                    cornerLayer.delegate = CornerLayerDelegate.shared
                    storage._clipCornerLayers[index] = cornerLayer
                } else if let cornerLayer = storage._clipCornerLayers[index] {
                    removed.append(cornerLayer)
                    storage._clipCornerLayers[index] = nil
                }
            }
        }
        for cornerLayer in removed {
            cornerLayer.removeFromSuperlayer()
        }
        updateClipCornerLayers()
    }

    @MainActor private func updateClipCornerLayerContents(radius: CGFloat, backgroundColor: UIColor?) {
        let (cornerLayers, traits, scale) = withLock {
            (storage._clipCornerLayers, storage._traitCollection, storage._contentsScaleForDisplay)
        }
        for (index, cornerLayer) in cornerLayers.enumerated() {
            guard let cornerLayer else { continue }
            let isTop = index == 0 || index == 1
            let isRight = index == 1 || index == 3
            let size = CGSize(width: radius + 1, height: radius + 1)
            let newContents = NodeGraphics
                .makeImage(traitCollection: traits, size: size, opaque: false, scale: scale) { context in
                    if isRight {
                        context.translateBy(x: -radius + 1, y: 0)
                    }
                    if !isTop {
                        context.translateBy(x: 0, y: -radius + 1)
                    }
                    let roundedRect = UIBezierPath(
                        roundedRect: CGRect(x: 0, y: 0, width: radius * 2, height: radius * 2),
                        cornerRadius: radius
                    )
                    roundedRect.usesEvenOddFillRule = true
                    roundedRect.append(UIBezierPath(rect: CGRect(
                        x: -1, y: -1, width: radius * 2 + 1, height: radius * 2 + 1
                    )))
                    backgroundColor?.setFill()
                    roundedRect.fill()
                }
            cornerLayer.contents = newContents?.cgImage
            cornerLayer.bounds = CGRect(origin: .zero, size: size)
            cornerLayer.anchorPoint = CGPoint(x: isRight ? 1 : 0, y: isTop ? 0 : 1)
        }
        layoutClipCornersIfNeeded()
    }

    /// Positions corner layers at the node's corners and adds them to its layer. Main thread.
    @MainActor package func layoutClipCornersIfNeeded() {
        let (cornerLayers, layer, boundsSize) = withLock {
            (storage._clipCornerLayers, storage._layer, storage._threadSafeBounds.size)
        }
        guard cornerLayers.contains(where: { $0 != nil }) else { return }
        for (index, cornerLayer) in cornerLayers.enumerated() {
            guard let cornerLayer else { continue }
            let isTop = index == 0 || index == 1
            let isRight = index == 1 || index == 3
            cornerLayer.position = CGPoint(x: isRight ? boundsSize.width : 0, y: isTop ? 0 : boundsSize.height)
            layer?.addSublayer(cornerLayer)
        }
    }
}

/// Captured display state run off the main thread.
struct NodeDrawing: Sendable {
    let displayFunction: DisplayFunction
    let bounds: CGRect
    var parameters: (any Sendable)?
    let opaque: Bool
    let backgroundColor: UIColor?
    var borderWidth: CGFloat
    var borderColor: UIColor?
    let contentsScale: CGFloat
    let traits: TraitCollection
    let cornerRoundingType: CornerRoundingType
    let cornerRadius: CGFloat
    let maskedCorners: CACornerMask
    let willDisplay: ContextModifier?
    let didDisplay: ContextModifier?

    private var precomposites: Bool {
        cornerRoundingType == .precomposited && cornerRadius > 0
    }

    func drawRect(in context: CGContext, isRasterizing: Bool, isCancelled: @escaping @Sendable () -> Bool) {
        guard case .draw(let draw) = displayFunction else { return }
        willDisplay?(context, parameters)
        draw(DrawingContext(
            cgContext: context,
            bounds: bounds,
            parameters: parameters,
            isRasterizing: isRasterizing,
            isCancelled: isCancelled
        ))
        didDisplay?(context, parameters)
        if precomposites, !isRasterizing {
            punchCorners(in: context, rect: CGRect(origin: .zero, size: bounds.size))
        }
    }

    func makeImage(isCancelled: @escaping @Sendable () -> Bool, precomposite: Bool) -> UIImage? {
        guard case .image(let makeImage) = displayFunction else { return nil }
        guard let image = makeImage(parameters, isCancelled) else { return nil }
        guard precomposite, precomposites, !bounds.isEmpty else { return image }
        let rect = CGRect(origin: .zero, size: bounds.size)
        let backgroundAlpha = backgroundColor?.resolvedColor(with: traits.uiTraitCollection).cgColor.alpha ?? 0
        return NodeGraphics.makeImage(
            traitCollection: traits,
            size: bounds.size,
            opaque: backgroundAlpha == 1,
            scale: contentsScale,
            isCancelled: isCancelled
        ) { context in
            image.draw(in: rect)
            punchCorners(in: context, rect: rect)
        } ?? image
    }

    private func punchCorners(in context: CGContext, rect: CGRect) {
        let radii = CGSize(width: cornerRadius, height: cornerRadius)
        let roundedHole = UIBezierPath(rect: rect)
        roundedHole.append(UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: UIRectCorner(maskedCorners),
            cornerRadii: radii
        ))
        roundedHole.usesEvenOddFillRule = true

        (backgroundColor ?? .clear).setFill()
        roundedHole.fill(with: .copy, alpha: 1)

        if borderWidth > 0, let borderColor {
            let strokeInset = ((borderWidth + 1) / 2) - 1
            let roundedPath = UIBezierPath(
                roundedRect: rect.insetBy(dx: strokeInset, dy: strokeInset),
                cornerRadius: cornerRadius
            )
            roundedPath.lineWidth = borderWidth
            borderColor.setStroke()
            roundedPath.stroke()
        }
    }
}

extension UIRectCorner {
    /// UIKit corners matching `mask` (`CACornerMask`'s min-Y corners are UIKit's top corners).
    init(_ mask: CACornerMask) {
        let pairs: [(CACornerMask, UIRectCorner)] = [
            (.layerMinXMinYCorner, .topLeft),
            (.layerMaxXMinYCorner, .topRight),
            (.layerMinXMaxYCorner, .bottomLeft),
            (.layerMaxXMaxYCorner, .bottomRight),
        ]
        self = pairs.reduce(into: []) { corners, pair in
            if mask.contains(pair.0) {
                corners.insert(pair.1)
            }
        }
    }
}
