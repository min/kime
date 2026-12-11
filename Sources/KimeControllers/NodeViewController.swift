import KimeCore
import KimeData
import KimeDisplay
import KimeLayout
import KimeLists
import UIKit

/// A view controller whose root view is a node's view. It propagates traits into the node, manages visibility
/// depth and adjusts the range mode of collection and table nodes while it is off screen.
@MainActor open class NodeViewController<ManagedNode: Node>: VisibilityViewController {
    /// The node that provides the controller's root view.
    nonisolated public let node: ManagedNode

    /// Customizes the display traits propagated to the node.
    public var overrideDisplayTraits: (@MainActor (UITraitCollection) -> TraitCollection)?

    /// When true, the first layout after appearing blocks until the node tree has displayed.
    public var hidesPlaceholders = false

    var needsEnsureDisplay = false
    var automaticRangeModeOverride: Bool?

    /// Creates a controller whose root view is `node`'s view. The node must not be layer backed.
    public init(node: ManagedNode) {
        self.node = node
        super.init(nibName: nil, bundle: nil)

        node.isViewControllerRoot = true
        registerForTraitChanges(Self.propagatedUITraits) { (controller: Self, _: UITraitCollection) in
            controller.traitsDidChange()
        }

        if node.isLoaded {
            loadViewIfNeeded()
        } else {
            node.whenLoaded { [weak self] _ in
                guard let self, !self.isViewLoaded else { return }
                loadViewIfNeeded()
            }
        }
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

    @available(*, unavailable, message: "NodeViewController is created with init(node:)")
    public required init?(coder: NSCoder) {
        fatalError("NodeViewController is created with init(node:)")
    }

    public var rootNode: Node {
        node
    }

    public var interfaceState: InterfaceState {
        node.interfaceState
    }

    /// Whether changes in visibility depth update the range mode of `rangeModeUpdaters`.
    public var adjustsRangeModeOnViewEvents: Bool {
        get { automaticRangeModeOverride ?? !rangeModeUpdaters.isEmpty }
        set {
            if newValue, rangeModeUpdaters.isEmpty {
                print(
                    "Warning: adjustsRangeModeOnViewEvents set to true in \(self), but range mode updating is not possible because neither the view controller nor its node \(node) adopt RangeModeUpdating."
                )
            }
            automaticRangeModeOverride = newValue
        }
    }

    /// The objects whose range mode follows this controller's visibility depth.
    open var rangeModeUpdaters: [any RangeModeUpdating] {
        [self as? any RangeModeUpdating, node as? any RangeModeUpdating].compactMap { $0 }
    }

    func updateCurrentRangeModeIfPossible(_ rangeMode: LayoutRangeMode) {
        guard adjustsRangeModeOnViewEvents else { return }
        for updater in rangeModeUpdaters {
            updater.update(rangeMode: rangeMode)
        }
    }

    open override func visibilityDepthDidChange() {
        updateCurrentRangeModeIfPossible(LayoutRangeMode(visibilityDepth: visibilityDepth))
    }

    open var nodeConstrainedSize: SizeRange {
        SizeRange(size: view.bounds.size)
    }

    open override func loadView() {
        super.loadView()
        assert(!node.isLayerBacked, "The node of a NodeViewController must not be layer backed")

        let frame = view.frame
        let autoresizingMask = view.autoresizingMask
        let nodeView = node.view
        node.frame = frame
        node.autoresizingMask = autoresizingMask
        view = nodeView

        propagateTraitCollection(displayTraits(traitCollection: traitCollection))
    }

    open override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()

        let boundsSize = view.bounds.size
        if node.traitCollection.containerSize != boundsSize {
            UIView.performWithoutAnimation {
                var traits = displayTraits(traitCollection: traitCollection)
                traits.containerSize = boundsSize
                propagateTraitCollection(traits)
            }
        } else {
            _ = node.measure(sizeRange: nodeConstrainedSize)
        }
    }

    open override func viewDidLayoutSubviews() {
        if needsEnsureDisplay, hidesPlaceholders {
            needsEnsureDisplay = false
            node.ensureDisplay(synchronously: true)
        }
        super.viewDidLayoutSubviews()
    }

    open override func viewWillAppear(_ animated: Bool) {
        needsEnsureDisplay = true
        node.view.layoutIfNeeded()

        let depthBefore = visibilityDepthState.ownDepth
        super.viewWillAppear(animated)

        if !parentManagesVisibilityDepth, depthBefore == 0 {
            visibilityDepthDidChange()
        }
    }

    open func displayTraits(traitCollection: UITraitCollection) -> TraitCollection {
        if let overrideDisplayTraits {
            return overrideDisplayTraits(traitCollection)
        }
        var traits = TraitCollection(uiTraitCollection: traitCollection)
        traits.containerSize = view.frame.size
        return traits
    }

    func propagateTraitCollection(_ traitCollection: TraitCollection) {
        guard traitCollection != node.traitCollection else { return }
        node.propagateTraitCollection(traitCollection)
        _ = node.measure(sizeRange: nodeConstrainedSize)
    }

    func traitsDidChange() {
        guard isViewLoaded else { return }
        var traits = displayTraits(traitCollection: traitCollection)
        traits.containerSize = view.bounds.size
        propagateTraitCollection(traits)
    }

    /// Prepares the controller for presentation at `size` without placeholders.
    public func prepareForPresentation(size: CGSize) async throws {
        try Task.checkCancellation()

        loadViewIfNeeded()
        view.frame = CGRect(origin: view.frame.origin, size: size)
        var traits = displayTraits(traitCollection: traitCollection)
        traits.containerSize = size
        if traits != node.traitCollection {
            node.propagateTraitCollection(traits)
        }

        _ = await node.measureAsync(sizeRange: SizeRange(size: size))
        try Task.checkCancellation()

        view.setNeedsLayout()
        view.layoutIfNeeded()

        try await node.ensureDisplay()
    }
}
