import KimeCore
import KimeData
import KimeDisplay
import KimeLayout
import KimeLists
import SwiftUI
import UIKit

/// The UIKit container view used by `KimeView` to host a Kime `Node` inside SwiftUI.
///
/// It forwards UIKit trait changes into the node's `TraitCollection`, synchronizes layout bounds,
/// manages range mode for `RangeModeUpdating` nodes across window transitions, and notifies SwiftUI
/// whenever the hosted node invalidates its layout or size.
@MainActor public final class KimeHostView<ManagedNode: Node>: UIView, NodeLayoutInvalidationObserver {
    /// The hosted Kime node.
    public private(set) var hostedNode: ManagedNode
    /// How SwiftUI proposals are mapped to `SizeRange` constraints.
    public var sizing: KimeSizing
    /// When true, the first layout after entering a window blocks until the node tree has displayed.
    public var hidesPlaceholders = false
    /// Whether entering and leaving a window updates the range mode of a `RangeModeUpdating` node.
    public var adjustsRangeModeOnWindowEvents = true
    /// Optional hook to customize the `TraitCollection` propagated to the hosted node.
    public var overrideDisplayTraits: (@MainActor (UITraitCollection) -> TraitCollection)? {
        didSet {
            if overrideDisplayTraits != nil || oldValue != nil {
                lastSyncedBaseTraits = nil
            }
        }
    }

    package private(set) var intrinsicSizeInvalidationCount = 0
    package private(set) var measureCallCount = 0
    package private(set) var traitPropagationCount = 0

    private var hasMeasured = false
    private var isNodeDetached = false
    private var isSyncingTraits = false
    private var isUpdatingFromSwiftUI = false
    private var lastMeasuredLayoutVersion: UInt = 0
    private var lastMeasuredProposal: ProposedViewSize?
    private var lastMeasuredSize: CGSize = .zero
    private var lastMeasuredSizing: KimeSizing?
    private var lastSyncedBaseTraits: TraitCollection?
    private var needsEnsureDisplay = false

    /// Creates a host view for `node`. The node must not be layer-backed.
    public init(node: ManagedNode, sizing: KimeSizing = .fit) {
        hostedNode = node
        self.sizing = sizing
        super.init(frame: .zero)
        backgroundColor = .clear

        registerForTraitChanges(Self.propagatedUITraits) { (hostView: Self, _: UITraitCollection) in
            hostView.traitsDidChange()
        }

        attach(node: node)
    }

    @available(*, unavailable, message: "KimeHostView is created with init(node:sizing:)")
    public required init?(coder: NSCoder) {
        fatalError("KimeHostView is created with init(node:sizing:)")
    }

    private static var propagatedUITraits: [UITrait] {
        var traits: [UITrait] = [
            UITraitHorizontalSizeClass.self, UITraitVerticalSizeClass.self, UITraitDisplayScale.self,
            UITraitDisplayGamut.self, UITraitUserInterfaceIdiom.self, UITraitLayoutDirection.self,
            UITraitUserInterfaceStyle.self, UITraitPreferredContentSizeCategory.self,
            UITraitAccessibilityContrast.self, UITraitLegibilityWeight.self,
        ]
        #if !os(tvOS)
            traits.append(UITraitUserInterfaceLevel.self)
        #endif
        return traits
    }

    public override var intrinsicContentSize: CGSize {
        if hasMeasured {
            return lastMeasuredSize
        }
        return CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric)
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        guard !isNodeDetached else { return }

        if window != nil {
            needsEnsureDisplay = true
            lastSyncedBaseTraits = nil
            syncTraits(containerSize: bounds.size)
            updateRangeMode(.full)
        } else {
            updateRangeMode(.lowMemory)
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        guard !isNodeDetached else { return }

        let boundsSize = bounds.size
        syncTraits(containerSize: boundsSize)

        let frameChanged = hostedNode.frame != bounds
        if frameChanged {
            hostedNode.frame = bounds
        }

        if boundsSize.width > 0 || boundsSize.height > 0 {
            let ceiledBounds = boundsSize.ceiledToPixel()
            let needsMeasure = hostedNode.measuredLayout == nil || hostedNode.measuredSize != ceiledBounds
            if needsMeasure {
                _ = hostedNode.measure(sizeRange: SizeRange(size: boundsSize))
            }
            if frameChanged || needsMeasure || hostedNode.view.layer.needsLayout() {
                hostedNode.view.layoutIfNeeded()
            }
        }

        if needsEnsureDisplay, hidesPlaceholders, window != nil {
            needsEnsureDisplay = false
            hostedNode.ensureDisplay(synchronously: true)
        }
    }

    /// Measures the hosted node for a SwiftUI proposal and caches the resulting layout for the next layout pass.
    public func measure(proposal: ProposedViewSize) -> CGSize {
        guard !isNodeDetached else { return .zero }

        syncBaseTraitsIfNeeded()

        let currentVersion = hostedNode.layoutVersion.load(ordering: .relaxed)
        if hasMeasured,
           lastMeasuredProposal == proposal,
           lastMeasuredSizing == sizing,
           lastMeasuredLayoutVersion == currentVersion {
            return lastMeasuredSize
        }

        let sizeRange = sizing.sizeRange(proposal: proposal)
        measureCallCount += 1
        let computed = hostedNode.measure(sizeRange: sizeRange)
        let width = computed.size.width.isFinite ? max(0, computed.size.width) : 0
        let height = computed.size.height.isFinite ? max(0, computed.size.height) : 0
        let result = CGSize(width: width, height: height)

        lastMeasuredLayoutVersion = hostedNode.layoutVersion.load(ordering: .relaxed)
        lastMeasuredProposal = proposal
        lastMeasuredSizing = sizing
        lastMeasuredSize = result
        hasMeasured = true
        return result
    }

    /// Replaces the hosted node when an externally-owned node identity changes.
    package func replace(node newNode: ManagedNode) {
        guard newNode !== hostedNode else { return }
        detachNode()
        hostedNode = newNode
        resetMeasurementCache()
        lastSyncedBaseTraits = nil
        needsEnsureDisplay = window != nil
        attach(node: newNode)
        invalidateIntrinsicSizeNow()
        setNeedsLayout()
    }

    /// Detaches the hosted node and clears layout invalidation observation.
    package func detachNode() {
        guard !isNodeDetached else { return }
        isNodeDetached = true
        if hostedNode.layoutInvalidationObserver === self {
            hostedNode.layoutInvalidationObserver = nil
        }
        updateRangeMode(.lowMemory)
        if hostedNode.isLoaded, hostedNode.view.superview === self {
            hostedNode.view.removeFromSuperview()
        }
    }

    /// Runs a SwiftUI update pass and invalidates intrinsic size if the node's layout changed.
    package func performSwiftUIUpdate(_ body: () -> Void) {
        isUpdatingFromSwiftUI = true
        body()
        isUpdatingFromSwiftUI = false

        guard !isNodeDetached else { return }
        let currentVersion = hostedNode.layoutVersion.load(ordering: .relaxed)
        if hasMeasured, currentVersion != lastMeasuredLayoutVersion {
            lastMeasuredProposal = nil
            invalidateIntrinsicSizeNow()
            setNeedsLayout()
        }
    }

    /// Requests a SwiftUI re-measurement when `sizing` changes after the first layout pass.
    package func update(sizing newSizing: KimeSizing) {
        guard sizing != newSizing else { return }
        sizing = newSizing
        lastMeasuredProposal = nil
        if hasMeasured {
            invalidateIntrinsicSizeNow()
            setNeedsLayout()
        }
    }

    package func nodeDidInvalidateLayout(_ invalidatedNode: Node) {
        guard !isNodeDetached, invalidatedNode === hostedNode, !isUpdatingFromSwiftUI, !isSyncingTraits else { return }
        let currentVersion = hostedNode.layoutVersion.load(ordering: .relaxed)
        guard !hasMeasured
            || currentVersion != lastMeasuredLayoutVersion
            || hostedNode.measuredSize != lastMeasuredSize else { return }
        lastMeasuredProposal = nil
        invalidateIntrinsicSizeNow()
        setNeedsLayout()
    }

    private func attach(node: ManagedNode) {
        precondition(!node.isLayerBacked, "KimeView cannot host a layer-backed node.")
        isNodeDetached = false
        let nodeView = node.view
        nodeView.translatesAutoresizingMaskIntoConstraints = true
        nodeView.frame = bounds
        addSubview(nodeView)
        node.layoutInvalidationObserver = self
        syncTraits(containerSize: bounds.size)
        if window != nil {
            needsEnsureDisplay = true
            updateRangeMode(.full)
        }
    }

    private func resetMeasurementCache() {
        hasMeasured = false
        lastMeasuredLayoutVersion = 0
        lastMeasuredProposal = nil
        lastMeasuredSizing = nil
        lastMeasuredSize = .zero
    }

    private func invalidateIntrinsicSizeNow() {
        intrinsicSizeInvalidationCount += 1
        invalidateIntrinsicContentSize()
    }

    private func displayTraits(containerSize: CGSize) -> TraitCollection {
        var traits: TraitCollection = if let overrideDisplayTraits {
            overrideDisplayTraits(traitCollection)
        } else {
            TraitCollection(uiTraitCollection: traitCollection)
        }
        traits.containerSize = containerSize
        return traits
    }

    private func syncBaseTraitsIfNeeded() {
        guard lastSyncedBaseTraits == nil else { return }
        let currentContainerSize = hostedNode.traitCollection.containerSize
        syncTraits(containerSize: currentContainerSize)
    }

    private func syncTraits(containerSize: CGSize) {
        let baseTraits = displayTraits(containerSize: .zero)
        var traits = baseTraits
        traits.containerSize = containerSize
        lastSyncedBaseTraits = baseTraits
        guard traits != hostedNode.traitCollection else { return }
        isSyncingTraits = true
        traitPropagationCount += 1
        UIView.performWithoutAnimation {
            hostedNode.propagate(traitCollection: traits)
        }
        isSyncingTraits = false
    }

    private func traitsDidChange() {
        guard !isNodeDetached else { return }
        lastSyncedBaseTraits = nil
        syncTraits(containerSize: bounds.size)
        lastMeasuredProposal = nil
        if hasMeasured {
            invalidateIntrinsicSizeNow()
            setNeedsLayout()
        }
    }

    private func updateRangeMode(_ rangeMode: LayoutRangeMode) {
        guard adjustsRangeModeOnWindowEvents, let updater = hostedNode as? any RangeModeUpdating else { return }
        updater.update(rangeMode: rangeMode)
    }
}
