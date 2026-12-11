import KimeDisplay
import KimeLayout
import SwiftUI
import UIKit

/// Embeds any Kime `Node` inside a SwiftUI view hierarchy with full support for SwiftUI sizing,
/// dynamic intrinsic size invalidation, UIKit trait propagation, and range-mode lifecycle updates.
///
/// Use `KimeView(make:update:)` when SwiftUI should own the node's lifetime, `KimeView(node)` when
/// your model already retains the node, or `KimeView { ... }` for inline `@LayoutBuilder`
/// compositions. Pass an `Equatable` `value:` to skip redundant update and layout passes whenever
/// unrelated SwiftUI state changes.
public struct KimeView<ManagedNode: Node>: UIViewRepresentable {
    @MainActor public final class Coordinator {
        fileprivate var hasSkippedInitialLayoutUpdate = false
        fileprivate var lastValue: (any Equatable)?
        fileprivate var hasAppliedInitialValue = false

        fileprivate func shouldApply(value: any Equatable) -> Bool {
            if hasAppliedInitialValue, let lastValue, equatableValuesMatch(lastValue, value) {
                return false
            }
            hasAppliedInitialValue = true
            lastValue = value
            return true
        }
    }

    private enum Source {
        case make(@MainActor () -> ManagedNode)
        case existing(ManagedNode)
    }

    private enum UpdateMode {
        case none
        case always(@MainActor (ManagedNode, Context) -> Void)
        case onValueChange(value: any Equatable, apply: @MainActor (ManagedNode, Context) -> Void)
        case layoutProviderAfterMount(@MainActor (ManagedNode) -> Void)
    }

    private let source: Source
    private let updateMode: UpdateMode
    private var sizingPolicy: KimeSizing
    private var hidesPlaceholdersEnabled = false
    private var adjustsRangeModeEnabled = true
    private var displayTraitsOverride: (@MainActor (UITraitCollection) -> TraitCollection)?

    /// Creates a SwiftUI view that constructs a Kime node once and never runs an update closure.
    public init(
        sizing: KimeSizing = .fit,
        make: @escaping @MainActor () -> ManagedNode
    ) {
        source = .make(make)
        sizingPolicy = sizing
        updateMode = .none
    }

    /// Creates a SwiftUI view that constructs a Kime node once and updates it on each SwiftUI pass.
    public init(
        sizing: KimeSizing = .fit,
        make: @escaping @MainActor () -> ManagedNode,
        update: @escaping @MainActor (ManagedNode) -> Void
    ) {
        source = .make(make)
        sizingPolicy = sizing
        updateMode = .always { node, _ in update(node) }
    }

    /// Creates a SwiftUI view that constructs a Kime node once and updates it with the SwiftUI `Context`.
    public init(
        sizing: KimeSizing = .fit,
        make: @escaping @MainActor () -> ManagedNode,
        updateWithContext: @escaping @MainActor (ManagedNode, Context) -> Void
    ) {
        source = .make(make)
        sizingPolicy = sizing
        updateMode = .always(updateWithContext)
    }

    /// Creates a SwiftUI view that constructs a Kime node once and runs `update` only when `value` changes.
    public init<Value: Equatable>(
        value: Value,
        sizing: KimeSizing = .fit,
        make: @escaping @MainActor () -> ManagedNode,
        update: @escaping @MainActor (ManagedNode, Value) -> Void
    ) {
        source = .make(make)
        sizingPolicy = sizing
        updateMode = .onValueChange(value: value) { node, _ in
            update(node, value)
        }
    }

    /// Creates a SwiftUI view that hosts an externally retained Kime node.
    public init(
        _ node: ManagedNode,
        sizing: KimeSizing = .fit
    ) {
        source = .existing(node)
        sizingPolicy = sizing
        updateMode = .none
    }

    /// Creates a SwiftUI view that hosts an externally retained Kime node and updates it on each SwiftUI pass.
    public init(
        _ node: ManagedNode,
        sizing: KimeSizing = .fit,
        update: @escaping @MainActor (ManagedNode) -> Void
    ) {
        source = .existing(node)
        sizingPolicy = sizing
        updateMode = .always { node, _ in update(node) }
    }

    /// Creates a SwiftUI view that hosts an externally retained Kime node and updates it with the SwiftUI `Context`.
    public init(
        _ node: ManagedNode,
        sizing: KimeSizing = .fit,
        updateWithContext: @escaping @MainActor (ManagedNode, Context) -> Void
    ) {
        source = .existing(node)
        sizingPolicy = sizing
        updateMode = .always(updateWithContext)
    }

    /// Creates a SwiftUI view that hosts an externally retained Kime node and runs `update` only when `value` changes.
    public init<Value: Equatable>(
        _ node: ManagedNode,
        value: Value,
        sizing: KimeSizing = .fit,
        update: @escaping @MainActor (ManagedNode, Value) -> Void
    ) {
        source = .existing(node)
        sizingPolicy = sizing
        updateMode = .onValueChange(value: value) { node, _ in
            update(node, value)
        }
    }

    private init(
        source: Source,
        sizing: KimeSizing,
        updateMode: UpdateMode
    ) {
        self.source = source
        sizingPolicy = sizing
        self.updateMode = updateMode
    }

    /// Sets how SwiftUI size proposals are converted to Kime `SizeRange` constraints.
    public func kimeSizing(_ sizing: KimeSizing) -> Self {
        var copy = self
        copy.sizingPolicy = sizing
        return copy
    }

    /// Sets horizontal and vertical sizing policies independently.
    public func kimeSizing(horizontal: KimeSizing.Axis, vertical: KimeSizing.Axis) -> Self {
        kimeSizing(KimeSizing(horizontal: horizontal, vertical: vertical))
    }

    /// When enabled, the first layout after entering a window blocks until the node tree has displayed.
    public func hidesPlaceholders(_ enabled: Bool = true) -> Self {
        var copy = self
        copy.hidesPlaceholdersEnabled = enabled
        return copy
    }

    /// Controls whether entering and leaving a window updates the range mode of `RangeModeUpdating` nodes.
    public func adjustsRangeMode(_ enabled: Bool = true) -> Self {
        var copy = self
        copy.adjustsRangeModeEnabled = enabled
        return copy
    }

    /// Customizes the `TraitCollection` propagated from UIKit traits into the hosted node.
    public func displayTraits(_ override: (@MainActor (UITraitCollection) -> TraitCollection)?) -> Self {
        var copy = self
        copy.displayTraitsOverride = override
        return copy
    }

    public func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    public func makeUIView(context: Context) -> KimeHostView<ManagedNode> {
        let node: ManagedNode = switch source {
        case .make(let makeNode):
            makeNode()
        case .existing(let existingNode):
            existingNode
        }
        let hostView = KimeHostView(node: node, sizing: sizingPolicy)
        applyConfiguration(to: hostView)
        if case .onValueChange(let value, let apply) = updateMode {
            _ = context.coordinator.shouldApply(value: value)
            hostView.performSwiftUIUpdate {
                apply(node, context)
            }
        }
        return hostView
    }

    public func updateUIView(_ uiView: KimeHostView<ManagedNode>, context: Context) {
        if case .existing(let existingNode) = source {
            if existingNode !== uiView.hostedNode {
                context.coordinator.hasAppliedInitialValue = false
                context.coordinator.lastValue = nil
            }
            uiView.replace(node: existingNode)
        }
        applyConfiguration(to: uiView)

        switch updateMode {
        case .none:
            break
        case .always(let handler):
            uiView.performSwiftUIUpdate {
                handler(uiView.hostedNode, context)
            }
        case .onValueChange(let value, let apply):
            guard context.coordinator.shouldApply(value: value) else { return }
            uiView.performSwiftUIUpdate {
                apply(uiView.hostedNode, context)
            }
        case .layoutProviderAfterMount(let apply):
            if !context.coordinator.hasSkippedInitialLayoutUpdate {
                context.coordinator.hasSkippedInitialLayoutUpdate = true
                return
            }
            uiView.performSwiftUIUpdate {
                apply(uiView.hostedNode)
            }
        }
    }

    public func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: KimeHostView<ManagedNode>,
        context: Context
    ) -> CGSize? {
        uiView.measure(proposal: proposal)
    }

    public static func dismantleUIView(_ uiView: KimeHostView<ManagedNode>, coordinator: Coordinator) {
        uiView.detachNode()
    }

    private func applyConfiguration(to hostView: KimeHostView<ManagedNode>) {
        hostView.update(sizing: sizingPolicy)
        if hostView.hidesPlaceholders != hidesPlaceholdersEnabled {
            hostView.hidesPlaceholders = hidesPlaceholdersEnabled
        }
        if hostView.adjustsRangeModeOnWindowEvents != adjustsRangeModeEnabled {
            hostView.adjustsRangeModeOnWindowEvents = adjustsRangeModeEnabled
        }
        if displayTraitsOverride != nil || hostView.overrideDisplayTraits != nil {
            hostView.overrideDisplayTraits = displayTraitsOverride
        }
    }
}

public extension KimeView where ManagedNode == Node {
    /// Creates a SwiftUI view backed by a `Node` whose layout is described with a `@LayoutBuilder` closure.
    ///
    /// Subnodes referenced in `layout` are managed automatically. The closure runs off the main thread during
    /// layout, so capture nodes and immutable `Sendable` values rather than main-actor state.
    init(
        sizing: KimeSizing = .fit,
        @LayoutBuilder layout: @escaping @Sendable (Node, SizeRange) -> any LayoutContainer
    ) {
        self.init(
            source: .make {
                let rootNode = Node()
                rootNode.managesSubnodes = true
                rootNode.layoutProvider = layout
                return rootNode
            },
            sizing: sizing,
            updateMode: .layoutProviderAfterMount { rootNode in
                rootNode.layoutProvider = layout
            }
        )
    }

    /// Creates a SwiftUI view backed by a `Node` whose layout is described with a parameterless `@LayoutBuilder`
    /// closure.
    init(
        sizing: KimeSizing = .fit,
        @LayoutBuilder body: @escaping @Sendable () -> any LayoutContainer
    ) {
        self.init(sizing: sizing) { _, _ in
            body()
        }
    }

    /// Creates a SwiftUI view backed by a `Node` whose `@LayoutBuilder` layout only re-invalidates when
    /// `value` changes, avoiding re-layouts on unrelated parent SwiftUI renders.
    init<Value: Equatable & Sendable>(
        value: Value,
        sizing: KimeSizing = .fit,
        @LayoutBuilder layout: @escaping @Sendable (Node, SizeRange, Value) -> any LayoutContainer
    ) {
        self.init(
            source: .make {
                let rootNode = Node()
                rootNode.managesSubnodes = true
                return rootNode
            },
            sizing: sizing,
            updateMode: .onValueChange(value: value) { rootNode, _ in
                rootNode.layoutProvider = { node, range in
                    layout(node, range, value)
                }
            }
        )
    }

    /// Creates a SwiftUI view backed by a `Node` whose parameterless `@LayoutBuilder` layout only
    /// re-invalidates when `value` changes.
    init<Value: Equatable & Sendable>(
        value: Value,
        sizing: KimeSizing = .fit,
        @LayoutBuilder body: @escaping @Sendable (Value) -> any LayoutContainer
    ) {
        self.init(value: value, sizing: sizing) { _, _, currentValue in
            body(currentValue)
        }
    }
}

private func equatableValuesMatch(_ lhs: any Equatable, _ rhs: any Equatable) -> Bool {
    openEquatableMatch(lhs, rhs)
}

private func openEquatableMatch<Value: Equatable>(_ lhs: Value, _ rhs: any Equatable) -> Bool {
    guard let typedRHS = rhs as? Value else { return false }
    return lhs == typedRHS
}
