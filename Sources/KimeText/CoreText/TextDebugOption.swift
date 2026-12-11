import KimeCore
import Synchronization
import UIKit

/// Colors for debug drawing of a text layout. A color left `nil` is not drawn.
public struct TextDebugOption: Sendable, Hashable {
    public var baselineColor: UIColor?
    public var ctFrameBorderColor: UIColor?
    public var ctFrameFillColor: UIColor?
    public var ctLineBorderColor: UIColor?
    public var ctLineFillColor: UIColor?
    public var ctLineNumberColor: UIColor?
    public var ctRunBorderColor: UIColor?
    public var ctRunFillColor: UIColor?
    public var ctRunNumberColor: UIColor?
    public var cgGlyphBorderColor: UIColor?
    public var cgGlyphFillColor: UIColor?

    public init() {}

    /// Whether at least one color is set and visible (alpha > 0).
    public var needsDrawDebug: Bool {
        let colors = [
            baselineColor, ctFrameBorderColor, ctFrameFillColor, ctLineBorderColor, ctLineFillColor, ctLineNumberColor,
            ctRunBorderColor, ctRunFillColor, ctRunNumberColor, cgGlyphBorderColor, cgGlyphFillColor,
        ]
        return colors.contains { $0.map(Self.isVisible) ?? false }
    }

    /// Whether `color` is non-nil with alpha > 0 (nil colors are not drawn).
    static func isVisible(_ color: UIColor?) -> Bool {
        guard let color else { return false }
        return color.cgColor.alpha > 0
    }

    /// Clears all colors.
    public mutating func clear() {
        self = TextDebugOption()
    }

    // MARK: Shared option

    private static let sharedStorage = Mutex<TextDebugOption?>(nil)

    /// The shared option, readable from any thread (text nodes read it while drawing).
    public static var shared: TextDebugOption? {
        sharedStorage.withLock { $0 }
    }

    /// Sets the shared option and notifies every registered target.
    @MainActor public static func set(shared: TextDebugOption?) {
        sharedStorage.withLock { $0 = shared }
        DebugTargets.prune()
        for target in DebugTargets.all.compactMap(\.target) {
            target.set(debugOption: shared)
        }
    }

    /// Registers `debugTarget` for shared-option changes. Held weakly.
    @MainActor public static func add(debugTarget: any TextDebugTarget) {
        DebugTargets.prune()
        guard !DebugTargets.all.contains(where: { $0.target === debugTarget }) else { return }
        DebugTargets.all.append(WeakDebugTarget(target: debugTarget))
    }

    /// Unregisters `debugTarget`.
    @MainActor public static func remove(debugTarget: any TextDebugTarget) {
        DebugTargets.all.removeAll { $0.target == nil || $0.target === debugTarget }
    }
}

/// Debug targets registered on the main actor.
@MainActor private enum DebugTargets {
    static var all: [WeakDebugTarget] = []

    static func prune() {
        all.removeAll { $0.target == nil }
    }
}

@MainActor private struct WeakDebugTarget {
    weak var target: (any TextDebugTarget)?
}

/// Receives shared debug option changes on the main actor.
@MainActor public protocol TextDebugTarget: AnyObject {
    /// Called when the shared option changes. Should return quickly.
    func set(debugOption: TextDebugOption?)
}
