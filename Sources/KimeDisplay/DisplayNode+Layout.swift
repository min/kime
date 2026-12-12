import KimeCore
import KimeLayout
import QuartzCore
import UIKit

/// Measurement holds the parent node's lock while measuring its children (parent-to-child lock order).
public extension Node {
    // MARK: LayoutElement

    /// `.displayNode`.
    nonisolated var layoutElementType: LayoutElementType {
        .node
    }

    /// The node's subnodes.
    nonisolated var sublayoutElements: [any LayoutElement] {
        subnodes
    }

    /// Measures the node, returning a valid cached layout or computing, flattening, and caching a pending layout.
    nonisolated func measure(sizeRange: SizeRange, parentSize: CGSize) -> ComputedLayout {
        withLock {
            if isLayoutTransitionInvalid(LayoutElementContext.transitionID) {
                return computeLayout(
                    sizeRange: sizeRange,
                    size: style.size,
                    parentSize: parentSize
                )
            }

            let version = layoutVersion.load(ordering: .relaxed)
            if storage._calculatedDisplayNodeLayout.isValid(
                for: sizeRange,
                parentSize: parentSize,
                version: version
            ), let layout = storage._calculatedDisplayNodeLayout.layout {
                // This request matched the applied layout, so any same-version pending layout for another
                // constrained size is superseded and must not appear newer than the applied layout.
                storage._pendingDisplayNodeLayout.layout = nil
                return layout
            }
            if storage._pendingDisplayNodeLayout.isValid(
                for: sizeRange,
                parentSize: parentSize,
                version: version
            ), let layout = storage._pendingDisplayNodeLayout.layout {
                return layout
            }
            let layout = computeLayout(
                sizeRange: sizeRange,
                size: style.size,
                parentSize: parentSize
            )
            storage._pendingDisplayNodeLayout = DisplayNodeLayout(
                layout: layout, constrainedSize: sizeRange, parentSize: parentSize, version: version
            )
            return layout
        }
    }

    /// Measures with `sizeRange.max` as the parent size.
    nonisolated func measure(sizeRange: SizeRange) -> ComputedLayout {
        measure(sizeRange: sizeRange, parentSize: sizeRange.max)
    }

    /// Async sibling of `measure(sizeRange:)`; runs on the global concurrent executor.
    nonisolated func measureAsync(
        sizeRange: SizeRange,
        parentSize: CGSize? = nil
    ) async -> ComputedLayout {
        measure(sizeRange: sizeRange, parentSize: parentSize ?? sizeRange.max)
    }

    internal nonisolated func baseComputeLayout(sizeRange: SizeRange) -> ComputedLayout {
        withLock {
            let options = storage._measurementOptions
            let measureLayoutProvider = options.contains(.layoutProvider)
            let specStart = measureLayoutProvider ? CACurrentMediaTime() : 0

            let spec: (any LayoutContainer)? = if let layoutProvider = storage._layoutSpecBlock {
                layoutProvider(self, sizeRange)
            } else {
                layout(sizeRange: sizeRange)
            }
            guard let spec else {
                let size = size(fitting: sizeRange.max)
                return ComputedLayout(element: self, size: sizeRange.clamp(size: size))
            }

            assert(
                spec.isMutable,
                "Node \(self) returned layout container \(spec) that has already been used. Layout containers should always be regenerated."
            )
            spec.isMutable = false
            spec.propagate(traitCollection: storage._traitCollection)
            if measureLayoutProvider {
                storage._performanceMeasurements.layoutProviderPassCount += 1
                storage._performanceMeasurements.layoutProviderTotalTime += CACurrentMediaTime() - specStart
            }

            let measureLayoutComputation = options.contains(.layoutComputation)
            let computationStart = measureLayoutComputation ? CACurrentMediaTime() : 0
            var layout = spec.measure(sizeRange: sizeRange)
            if measureLayoutComputation {
                storage._performanceMeasurements.layoutComputationPassCount += 1
                storage._performanceMeasurements.layoutComputationTotalTime += CACurrentMediaTime() - computationStart
            }

            if layout.element !== self {
                layout.position = .zero
                layout = ComputedLayout(element: self, size: layout.size, sublayouts: [layout])
            }
            if Node.storesUnflattenedLayouts {
                storage._unflattenedLayout = layout
            }
            layout = layout.filteredNodeLayoutTree()

            // Mirror the final node positions once, including leading and trailing padding.
            if Self.isRightToLeft(storage._semanticContentAttribute, traits: storage._traitCollection) {
                let flipped = layout.sublayouts.map { sublayout -> ComputedLayout in
                    var sublayout = sublayout
                    if let position = sublayout.position {
                        sublayout.position = CGPoint(
                            x: layout.size.width - sublayout.frame.width - position.x,
                            y: position.y
                        )
                    }
                    return sublayout
                }
                layout = ComputedLayout(
                    element: self,
                    size: layout.size,
                    position: layout.position,
                    sublayouts: flipped
                )
            }
            return layout
        }
    }

    nonisolated internal static func isRightToLeft(
        _ attribute: UISemanticContentAttribute,
        traits: TraitCollection
    ) -> Bool {
        switch attribute {
        case .forceRightToLeft: true
        case .unspecified: traits.layoutDirection == .unspecified ? applicationIsRightToLeft : traits
            .layoutDirection == .rightToLeft
        default: false
        }
    }

    /// Cached once at launch to avoid repeated `CFBundle` / `Locale.Language` lookups on every layout pass.
    nonisolated private static let applicationIsRightToLeft: Bool = {
        let language = Locale.Language(identifier: Bundle.main.preferredLocalizations.first ?? "en")
        return language.characterDirection == .rightToLeft
    }()

    // MARK: Cached layout

    nonisolated private func withLockedCurrentLayout<R>(_ body: (DisplayNodeLayout) -> R) -> R {
        withLock {
            let version = layoutVersion.load(ordering: .relaxed)
            return storage._pendingDisplayNodeLayout.isValid(version: version)
                ? body(storage._pendingDisplayNodeLayout)
                : body(storage._calculatedDisplayNodeLayout)
        }
    }

    /// The size of the last calculated layout. Any thread.
    nonisolated var measuredSize: CGSize {
        withLockedCurrentLayout { $0.layoutSize ?? .zero }
    }

    /// The constraints of the last calculated layout.
    nonisolated var measuredSizeRange: SizeRange {
        withLockedCurrentLayout { $0.constrainedSize }
    }

    /// The last calculated layout (pending while valid at the current layout version, else applied).
    nonisolated var measuredLayout: ComputedLayout? {
        withLockedCurrentLayout { $0.layout }
    }

    /// The last layout before flattening, kept only when `Node.storesUnflattenedLayouts`.
    nonisolated var unflattenedMeasuredLayout: ComputedLayout? {
        withLock { storage._unflattenedLayout }
    }

    /// Provides the layout container instead of overriding `layoutSpecThatFits(_:)`. Calls `setNeedsLayout()`.
    nonisolated var layoutProvider: LayoutProvider? {
        get { withLock { storage._layoutSpecBlock } }
        set {
            withLock { storage._layoutSpecBlock = newValue }
            setNeedsLayout()
        }
    }

    internal nonisolated func baseRootNodeDidInvalidateSize() {
        assertThreadAffinity()
        let (boundsSizeForLayout, constrainedSize) = withLock { () -> (CGSize, SizeRange) in
            let boundsSizeForLayout = bounds.size.ceiledToPixel()
            let constrainedSize: SizeRange = if storage._pendingDisplayNodeLayout.hasLayout {
                storage._pendingDisplayNodeLayout.constrainedSize
            } else if storage._calculatedDisplayNodeLayout.hasLayout {
                storage._calculatedDisplayNodeLayout.constrainedSize
            } else {
                SizeRange(size: boundsSizeForLayout)
            }
            return (boundsSizeForLayout, constrainedSize)
        }
        let layout = measure(sizeRange: constrainedSize)
        if boundsSizeForLayout != layout.size {
            displayNodeDidInvalidateSize(newSize: layout.size)
            notifyLayoutInvalidationObserver()
        }
    }

    /// Observer notified on the main actor when this node invalidates its layout or size.
    nonisolated package var layoutInvalidationObserver: (any NodeLayoutInvalidationObserver)? {
        get { withLock { storage._layoutInvalidationObserver } }
        set { withLock { storage._layoutInvalidationObserver = newValue } }
    }

    nonisolated package func notifyLayoutInvalidationObserver() {
        guard let observer = withLock({ storage._layoutInvalidationObserver }) else { return }
        if MainThread.isCurrent {
            MainActor.assumeIsolated {
                observer.nodeDidInvalidateLayout(self)
            }
        } else {
            MainThread.perform {
                observer.nodeDidInvalidateLayout(self)
            }
        }
    }

    /// Invalidation started by a supernode's layout pass.
    nonisolated package func setNeedsLayoutFromAbove() {
        assertThreadAffinity()
        setNeedsLayout()
        if let supernode {
            supernode.setNeedsLayoutFromAbove()
        } else {
            rootNodeDidInvalidateSize()
        }
    }

    /// Commits initial managed subnodes while still unloaded so accessing `view` loads the full tree in one batch.
    @MainActor package func prepareUnloadedManagedSubnodesIfNeeded() {
        let needsLayout = withLock {
            storage._layer == nil
                && storage._flags.managesSubnodes
                && storage._subnodes.isEmpty
                && storage._threadSafeBounds != .zero
                && storage._pendingDisplayNodeLayout.hasLayout
        }
        if needsLayout {
            layoutPass()
        }
    }

    /// Applies layout and its completion callbacks on the main actor.
    @MainActor package func layoutPass() {
        assertThreadAffinity()
        let (loaded, bounds) = withLock { (storage._layer != nil, storage._threadSafeBounds) }
        guard bounds != .zero else { return }
        guard transitionID.load(ordering: .relaxed) == LayoutElementContext.invalidTransitionID else { return }

        measureNodeWithBoundsIfNecessary(bounds)
        layoutPlaceholderIfNecessary()
        layoutSublayouts()

        if loaded {
            layout()
            layoutClipCornersIfNeeded()
            layoutDidFinish()
        }
    }

    /// Measures with `bounds` if the cached layout is stale and commits or schedules the resulting layout transition.
    @MainActor package func measureNodeWithBoundsIfNecessary(_ bounds: CGRect) {
        enum Outcome { case none, commitInitial([ComputedLayout]), completePending }
        let outcome = withLock { () -> Outcome in
            if isLayoutTransitionInvalid(LayoutElementContext.transitionID) {
                return .none
            }

            let version = layoutVersion.load(ordering: .relaxed)
            let boundsSizeForLayout = bounds.size.ceiledToPixel()

            // Read fields in place to avoid copying `DisplayNodeLayout` on the common early-return path.
            var pendingLayoutIsPreferred = false
            if storage._pendingDisplayNodeLayout.isValid(version: version) {
                let pendingVersion = storage._pendingDisplayNodeLayout.version
                let calculatedVersion = storage._calculatedDisplayNodeLayout.version
                if pendingVersion > calculatedVersion {
                    pendingLayoutIsPreferred = true
                } else if pendingVersion == calculatedVersion,
                          storage._pendingDisplayNodeLayout.constrainedSize
                          != storage._calculatedDisplayNodeLayout.constrainedSize {
                    pendingLayoutIsPreferred = true
                }
            }
            let calculatedLayoutIsReusable = storage._calculatedDisplayNodeLayout.isValid(version: version)
                && (storage._calculatedDisplayNodeLayout.requestedLayoutFromAbove
                    || storage._calculatedDisplayNodeLayout.layoutSize == boundsSizeForLayout)
            if !pendingLayoutIsPreferred && calculatedLayoutIsReusable {
                return .none
            }

            cancelLayoutTransition()

            let pendingApplicable = storage._pendingDisplayNodeLayout.isValid(version: version)
                && storage._pendingDisplayNodeLayout.layoutSize == boundsSizeForLayout
            var nextLayout: DisplayNodeLayout
            if pendingApplicable {
                nextLayout = storage._pendingDisplayNodeLayout
            } else {
                let constrainedSize = lockedConstrainedSizeForLayoutPass()
                let measure = {
                    self.computeLayout(
                        sizeRange: constrainedSize,
                        size: self.style.size,
                        parentSize: boundsSizeForLayout
                    )
                }
                let layout = LayoutElementContext.transitionID == LayoutElementContext.invalidTransitionID
                    ? LayoutElementContext.withTransitionID(LayoutElementContext.defaultTransitionID, measure)
                    : measure()
                nextLayout = DisplayNodeLayout(
                    layout: layout,
                    constrainedSize: constrainedSize,
                    parentSize: boundsSizeForLayout,
                    version: version
                )
                storage._pendingDisplayNodeLayout.layout = nil
            }

            if !nextLayout.requestedLayoutFromAbove && boundsSizeForLayout != nextLayout.layoutSize {
                nextLayout.requestedLayoutFromAbove = true
                instanceLock.unlock()
                setNeedsLayoutFromAbove()
                instanceLock.lock()
                storage._pendingDisplayNodeLayout.layout = nil
                nextLayout.version = layoutVersion.load(ordering: .relaxed)
            }

            assert(nextLayout.hasLayout, "nextLayout.layout should not be nil! \(self)")
            let isPendingParentTransition = storage._hierarchyState.contains(.layoutPending)
            if !isPendingParentTransition && !storage._calculatedDisplayNodeLayout.hasLayout {
                // First layout applied immediately: commit directly without allocating a `LayoutTransition`.
                let sublayouts = storage._flags
                    .managesSubnodes ? (nextLayout.layout?.sublayouts ?? []) : []
                storage._calculatedDisplayNodeLayout = nextLayout
                return .commitInitial(sublayouts)
            }
            storage._pendingLayoutTransition = LayoutTransition(
                node: self, pendingLayout: nextLayout, previousLayout: storage._calculatedDisplayNodeLayout
            )
            return isPendingParentTransition ? .none : .completePending
        }
        switch outcome {
        case .none:
            break
        case .commitInitial(let sublayouts):
            if !sublayouts.isEmpty {
                insertInitialManagedSubnodes(from: sublayouts)
            }
            pendingLayoutTransitionDidComplete()
        case .completePending:
            completePendingLayoutTransition()
        }
    }

    /// Lock held. Whether a pending layout of `boundsSize`, valid at the current version, is newer than the
    /// calculated one (what `measureNodeWithBoundsIfNecessary` would apply without computing).
    internal nonisolated func lockedHasNewerPendingLayout(boundsSize: CGSize) -> Bool {
        guard storage._pendingDisplayNodeLayout.isValid(version: layoutVersion.load(ordering: .relaxed)),
              storage._pendingDisplayNodeLayout.layoutSize == boundsSize else { return false }
        let pendingVersion = storage._pendingDisplayNodeLayout.version
        let calculatedVersion = storage._calculatedDisplayNodeLayout.version
        return pendingVersion > calculatedVersion
            || (pendingVersion == calculatedVersion
                && storage._pendingDisplayNodeLayout.constrainedSize
                != storage._calculatedDisplayNodeLayout.constrainedSize)
    }

    /// Lock held.
    internal nonisolated func lockedConstrainedSizeForLayoutPass() -> SizeRange {
        let boundsSizeForLayout = storage._threadSafeBounds.size.ceiledToPixel()
        if storage._pendingDisplayNodeLayout.requestedLayoutFromAbove
            || storage._pendingDisplayNodeLayout.layoutSize == boundsSizeForLayout {
            return storage._pendingDisplayNodeLayout.constrainedSize
        } else if storage._calculatedDisplayNodeLayout.hasLayout,
                  storage._calculatedDisplayNodeLayout.requestedLayoutFromAbove
                  || storage._calculatedDisplayNodeLayout.layoutSize == boundsSizeForLayout {
            return storage._calculatedDisplayNodeLayout.constrainedSize
        } else {
            return SizeRange(size: boundsSizeForLayout)
        }
    }

    /// Sets each subnode's frame from the calculated layout.
    @MainActor package func layoutSublayouts() {
        assertThreadAffinity()
        let sublayouts = withLock { () -> [ComputedLayout]? in
            if storage._calculatedDisplayNodeLayout.version < layoutVersion.load(ordering: .relaxed) {
                return nil
            }
            return storage._calculatedDisplayNodeLayout.layout?.sublayouts
        }
        guard let sublayouts else { return }
        for (index, node) in subnodes.enumerated() {
            let id = ObjectIdentifier(node)
            let frame: CGRect
            if index < sublayouts.count, sublayouts[index].elementID == id {
                frame = sublayouts[index].frame
            } else if let match = sublayouts.firstIndex(where: { $0.elementID == id }) {
                frame = sublayouts[match].frame
            } else {
                continue
            }
            node.setFrameOnMain(frame)
            if !frame.isEmpty {
                let shouldLayout = node.withLock { () -> Bool in
                    let storage = node.storage
                    if storage._layer == nil {
                        return storage._flags.managesSubnodes && storage._subnodes.isEmpty
                            && storage._pendingDisplayNodeLayout.hasLayout
                    }
                    // A measured layout newer than the applied one, with the size it now has: lay the subnode out
                    // in this pass, before its own subnodes. Its view is not marked when only its layout cache was
                    // invalidated (its size is unchanged), and a subnode below it would otherwise lay itself out
                    // at stale bounds, compute again and re-measure every node above it.
                    //
                    // Invoke `layoutPass()` directly instead of `layer.layoutIfNeeded()`: Core Animation's
                    // `layoutIfNeeded()` walks up the superlayer chain to the highest dirty ancestor and
                    // re-enters `layoutSublayers()` on it (for example when `completePendingLayoutTransition()`
                    // added a subview or a descendant called `setNeedsLayoutFromAbove()`), which recurses
                    // unboundedly back into this loop before the subnode applies its pending layout.
                    return node.lockedHasNewerPendingLayout(boundsSize: frame.size.ceiledToPixel())
                }
                if shouldLayout {
                    node.layoutPass()
                }
            }
        }
    }

    /// Whether the node is waiting for its supernode's layout pass (`.layoutPending`).
    nonisolated package var isLayoutPending: Bool {
        withLock { storage._hierarchyState.contains(.layoutPending) }
    }

    /// Resizes the node to `newSize` while preserving its frame origin.
    nonisolated package func displayNodeDidInvalidateSize(newSize: CGSize) {
        assertThreadAffinity()
        let oldBounds = bounds
        let oldSize = oldBounds.size
        guard oldSize != newSize else { return }
        bounds = CGRect(origin: oldBounds.origin, size: newSize)
        let anchorPoint = anchorPoint
        let oldPosition = position
        position = CGPoint(
            x: oldPosition.x + (newSize.width - oldSize.width) * anchorPoint.x,
            y: oldPosition.y + (newSize.height - oldSize.height) * anchorPoint.y
        )
    }

    // MARK: Measurement options

    /// Which phases are timed. Default none.
    nonisolated var measurementOptions: PerformanceMeasurementOptions {
        get { withLock { storage._measurementOptions } }
        set { withLock { storage._measurementOptions = newValue } }
    }

    /// Timings recorded for `measurementOptions`.
    nonisolated var performanceMeasurements: PerformanceMeasurements {
        withLock {
            let options = storage._measurementOptions
            let recorded = storage._performanceMeasurements
            var measurements = PerformanceMeasurements()
            if options.contains(.layoutProvider) {
                measurements.layoutProviderPassCount = recorded.layoutProviderPassCount
                measurements.layoutProviderTotalTime = recorded.layoutProviderTotalTime
            }
            if options.contains(.layoutComputation) {
                measurements.layoutComputationPassCount = recorded.layoutComputationPassCount
                measurements.layoutComputationTotalTime = recorded.layoutComputationTotalTime
            }
            return measurements
        }
    }

    // MARK: Automatic subnode management

    /// When true, subnodes are added and removed to match the layout container's elements. Default false.
    nonisolated var managesSubnodes: Bool {
        get { withLock { storage._flags.managesSubnodes } }
        set { withLock { storage._flags.managesSubnodes = newValue } }
    }

    /// Whether size changes of this node are animated by its owning collection view. Default true.
    nonisolated var animatesSizeChanges: Bool {
        get { withLock { storage._flags.animatesSizeChanges } }
        set { withLock { storage._flags.animatesSizeChanges = newValue } }
    }

    // MARK: Trait collection

    internal nonisolated func baseAsyncTraitCollectionDidChange(previous previousTraitCollection: TraitCollection) {
        let (loaded, traitCollection, semantic) = withLock {
            (storage._layer != nil, storage._traitCollection, storage._semanticContentAttribute)
        }
        if Self.isRightToLeft(semantic, traits: traitCollection) != Self.isRightToLeft(
            semantic,
            traits: previousTraitCollection
        ) {
            invalidateLayout()
        }
        guard traitCollection.userInterfaceStyle != previousTraitCollection.userInterfaceStyle, loaded else { return }
        MainThread.perform {
            let (layer, backgroundColor, traits) = self.withLock {
                (self.storage._layer, self.storage._backgroundColor, self.storage._traitCollection)
            }
            if let layer {
                let cgBackgroundColor = backgroundColor?.resolved(for: traits).cgColor
                if layer.backgroundColor != cgBackgroundColor {
                    layer.backgroundColor = cgBackgroundColor
                }
            }
            self.updateClipCornerLayers()
            self.setNeedsDisplay()
        }
    }

    /// Sets `traitCollection` on this node and its subnodes, as layout containers do on every layout pass
    /// (`ASTraitCollectionPropagateDown`). The subtree is skipped when this node and every node below it have
    /// had `traitCollection` since it was last propagated through here: any trait change on a node (which is
    /// also how inserted subnodes take their supernode's traits) clears that mark on it and its supernodes.
    nonisolated func propagate(traitCollection: TraitCollection) {
        let isUpToDate = withLock {
            storage._flags.subtreeHasTraitCollection && storage._traitCollection == traitCollection
        }
        guard !isUpToDate else { return }
        self.traitCollection = traitCollection
        let changes = Node.traitCollectionChanges.load(ordering: .acquiring)
        for subnode in subnodes {
            subnode.propagate(traitCollection: traitCollection)
        }
        withLock {
            // Mark only if no node's traits changed meanwhile (one below might have, after it was visited).
            if storage._traitCollection == traitCollection,
               Node.traitCollectionChanges.load(ordering: .acquiring) == changes {
                storage._flags.subtreeHasTraitCollection = true
            }
        }
    }

    /// Clears the propagation mark of this node and its supernodes (their subtree's traits changed).
    nonisolated package func invalidatePropagatedTraitCollection() {
        Node.traitCollectionChanges.add(1, ordering: .releasing)
        var node: Node? = self
        while let current = node {
            current.withLock { current.storage._flags.subtreeHasTraitCollection = false }
            node = current.supernode
        }
    }

    /// Sets `traitCollection` on this node and every subnode.
    nonisolated package func propagateTraitCollection(_ traitCollection: TraitCollection) {
        self.traitCollection = traitCollection
        for subnode in subnodes {
            subnode.propagateTraitCollection(traitCollection)
        }
    }
}
