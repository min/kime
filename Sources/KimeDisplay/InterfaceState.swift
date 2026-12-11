import KimeCore
import Synchronization

private func formatOptionSet<S: OptionSet>(_ value: S, empty: String, names: [(S, String)]) -> String
    where S.Element == S {
    let active = value.isEmpty ? [empty] : names.compactMap { value.contains($0.0) ? $0.1 : nil }
    return "{ \(active.joined(separator: " | ")) }"
}

private func formatOptionSetChanges<S: OptionSet>(from old: S, to new: S, names: [(S, String)]) -> String
    where S.Element == S {
    guard old != new else { return "{ }" }
    var result = "{ "
    for (state, name) in names where old.contains(state) != new.contains(state) {
        result += "\(new.contains(state) ? "+" : "-")\(name) "
    }
    return result + "}"
}

/// Whether a node is in an interface situation where measurement, data loading, display, or
/// visibility-dependent work is prudent.
public struct InterfaceState: OptionSet, Sendable, Hashable, CustomStringConvertible {
    public let rawValue: UInt8
    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    /// The node may be added to a view soon: measure its layout.
    public static let measureLayout = InterfaceState(rawValue: 1 << 0)
    /// Data required for display should be fetched.
    public static let preload = InterfaceState(rawValue: 1 << 1)
    /// Concurrent rendering should run for any `setNeedsDisplay`.
    public static let display = InterfaceState(rawValue: 1 << 2)
    /// The node is physically onscreen by at least one pixel.
    public static let visible = InterfaceState(rawValue: 1 << 3)
    /// All states combined for non-range-managed nodes in a window.
    public static let inHierarchy: InterfaceState = [.measureLayout, .preload, .display, .visible]

    /// A description of active interface states, such as `{ MeasureLayout | Preload }`.
    public var description: String {
        formatOptionSet(
            self,
            empty: "No state",
            names: [
                (.measureLayout, "MeasureLayout"),
                (.preload, "Preload"),
                (.display, "Display"),
                (.visible, "Visible"),
            ]
        )
    }

    /// Describes added and removed interface states, such as `{ +Preload -Visible }`.
    public static func changeDescription(oldState: InterfaceState, newState: InterfaceState) -> String {
        formatOptionSetChanges(
            from: oldState,
            to: newState,
            names: [(.preload, "Preload"), (.display, "Display"), (.visible, "Visible")]
        )
    }
}

/// State propagated from a node to its whole subtree.
public struct HierarchyState: OptionSet, Sendable, Hashable, CustomStringConvertible {
    public let rawValue: UInt8
    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    /// A supernode rasterizes its subtree.
    public static let rasterized = HierarchyState(rawValue: 1 << 0)
    /// The node or a supernode is managed by a range controller.
    public static let rangeManaged = HierarchyState(rawValue: 1 << 1)
    /// Down-propagated visibility-notification suppression.
    public static let transitioningSupernodes = HierarchyState(rawValue: 1 << 2)
    /// A supernode is performing a layout transition: layouts calculated now stay pending.
    public static let layoutPending = HierarchyState(rawValue: 1 << 3)

    /// A description of the active hierarchy states, such as `{ RangeManaged | Rasterized }`.
    public var description: String {
        formatOptionSet(
            self,
            empty: "Normal",
            names: [
                (.rangeManaged, "RangeManaged"), (.layoutPending, "LayoutPending"),
                (.rasterized, "Rasterized"), (.transitioningSupernodes, "TransitioningSupernodes"),
            ]
        )
    }

    /// Describes added and removed hierarchy states.
    public static func changeDescription(oldState: HierarchyState, newState: HierarchyState) -> String {
        formatOptionSetChanges(
            from: oldState,
            to: newState,
            names: [
                (.rasterized, "Rasterized"), (.rangeManaged, "RangeManaged"),
                (.transitioningSupernodes, "TransitioningSupernodes"), (.layoutPending, "LayoutPending"),
            ]
        )
    }
}

/// Cancels an active observation when `cancel()` is called or when the token is deallocated.
public final class ObservationToken: Sendable {
    private let onCancel: Mutex<(@Sendable () -> Void)?>

    package init(onCancel: @escaping @Sendable () -> Void) {
        self.onCancel = Mutex(onCancel)
    }

    deinit {
        cancel()
    }

    /// Stops the observation. Calling more than once has no effect.
    public func cancel() {
        let cancelHandler = onCancel.withLock { handler -> (@Sendable () -> Void)? in
            defer { handler = nil }
            return handler
        }
        cancelHandler?()
    }
}

/// Internal observer protocol used by `NodeController`.
package protocol InterfaceStateObserver: AnyObject {
    @MainActor func interfaceStateDidChange(newState: InterfaceState, oldState: InterfaceState)
    @MainActor func didEnterVisible()
    @MainActor func didExitVisible()
    @MainActor func didEnterDisplay()
    @MainActor func didExitDisplay()
    @MainActor func didEnterPreload()
    @MainActor func didExitPreload()
    @MainActor func nodeDidLayout()
    @MainActor func nodeDidLoad()
    @MainActor func hierarchyDisplayDidFinish()
    @MainActor func didEnterHierarchy()
    @MainActor func didExitHierarchy()
}
