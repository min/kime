import KimeData
import UIKit

public extension LayoutRangeMode {
    /// The range mode for a view controller `visibilityDepth` user actions away from being visible: 0 →
    /// `.full`, 1 → `.minimum`, 2 → `.visibleOnly`, anything else → `.lowMemory`.
    init(visibilityDepth: Int) {
        switch visibilityDepth {
        case 0: self = .full
        case 1: self = .minimum
        case 2: self = .visibleOnly
        default: self = .lowMemory
        }
    }
}

/// The depth a view controller tracks for itself while no parent manages it. Conformers to `VisibilityDepth`
/// store one of these.
public struct VisibilityDepthState: Sendable, Hashable {
    /// The depth set by the controller's own appearance callbacks: 0 when it will appear, 1 when it
    /// disappeared. Initially 0.
    public var ownDepth: Int = 0

    public init() {}
}

/// "Visibility depth" is the number of user actions needed to make a view controller visible. Kime uses it to
/// shrink the ranges of collection and table nodes in view controllers the user cannot see, freeing memory.
///
/// Conform a view controller, store a `VisibilityDepthState`, and call `visibilityViewWillAppear()`,
/// `visibilityViewDidDisappear()` and `visibilityDidMoveToParent()` from the matching UIKit
/// overrides (`VisibilityViewController` does all of this). Container controllers should adopt
/// `ManagesChildVisibilityDepth`.
@MainActor public protocol VisibilityDepth: UIViewController {
    /// Storage for the depth this controller tracks while no parent manages it.
    var visibilityDepthState: VisibilityDepthState { get set }

    /// The number of user actions needed to reach this controller. The top controller of an
    /// on-screen navigation controller has depth 0; the one below it, and the root (reachable by
    /// holding the back button), have depth 1. Default: the depth the managing parent reports,
    /// else the controller's own depth.
    var visibilityDepth: Int { get }

    /// Called whenever `visibilityDepth` may have changed. Containers forward it to their children;
    /// node view controllers adjust the range mode of their lists. Default: nothing.
    func visibilityDepthDidChange()
}

/// A container view controller that decides the visibility depth of its children. A conformer must send
/// `visibilityDepthDidChange()` to its children whenever their depth changes (the default
/// `visibilityDepthDidChange()` does).
@MainActor public protocol ManagesChildVisibilityDepth: VisibilityDepth {
    /// The visibility depth of `child`, or `nil` if it is not one of this container's children. Default: this
    /// container's own depth for every child.
    func visibilityDepth(child: UIViewController) -> Int?
}

public extension VisibilityDepth {
    /// The managing parent, if the parent view controller adopts `ManagesChildVisibilityDepth`.
    var visibilityDepthManager: (any ManagesChildVisibilityDepth)? {
        parent as? any ManagesChildVisibilityDepth
    }

    /// Whether the parent view controller manages this controller's depth.
    var parentManagesVisibilityDepth: Bool {
        visibilityDepthManager != nil
    }

    /// The default `visibilityDepth`: the managing parent's answer (`Int.max` if it does not list this
    /// controller), else `visibilityDepthState.ownDepth`.
    var defaultVisibilityDepth: Int {
        if let manager = visibilityDepthManager {
            return manager.visibilityDepth(child: self) ?? Int.max
        }
        return visibilityDepthState.ownDepth
    }

    var visibilityDepth: Int {
        defaultVisibilityDepth
    }

    func visibilityDepthDidChange() {}

    /// Sets the controller's own depth and calls `visibilityDepthDidChange()` if it changed.
    func set(ownVisibilityDepth: Int) {
        guard visibilityDepthState.ownDepth != ownVisibilityDepth else { return }
        visibilityDepthState.ownDepth = ownVisibilityDepth
        visibilityDepthDidChange()
    }

    /// Call from `viewWillAppear(_:)` after `super`: depth 0 unless the parent manages it.
    func visibilityViewWillAppear() {
        if !parentManagesVisibilityDepth {
            set(ownVisibilityDepth: 0)
        }
    }

    /// Call from `viewDidDisappear(_:)` after `super`: depth 1 unless the parent manages it.
    func visibilityViewDidDisappear() {
        if !parentManagesVisibilityDepth {
            set(ownVisibilityDepth: 1)
        }
    }

    /// Call from `didMove(toParent:)` after `super`: the depth source may have changed.
    func visibilityDidMoveToParent() {
        visibilityDepthDidChange()
    }
}

public extension ManagesChildVisibilityDepth {
    func visibilityDepth(child: UIViewController) -> Int? {
        children.contains { $0 === child } ? visibilityDepth : nil
    }

    func visibilityDepthDidChange() {
        notifyChildrenOfVisibilityDepthChange()
    }

    /// Sends `visibilityDepthDidChange()` to every child that adopts `VisibilityDepth`.
    func notifyChildrenOfVisibilityDepthChange() {
        notifyVisibilityDepthChange(controllers: children)
    }

    /// Sends `visibilityDepthDidChange()` to every controller in `controllers` that adopts
    /// `VisibilityDepth`.
    func notifyVisibilityDepthChange(controllers: [UIViewController]) {
        for controller in controllers {
            (controller as? any VisibilityDepth)?.visibilityDepthDidChange()
        }
    }
}
