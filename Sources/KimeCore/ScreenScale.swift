import CoreGraphics
import Synchronization
#if canImport(UIKit)
    import UIKit
#endif

/// The scale used to snap layout values to device pixels.
///
/// Defaults to the device's display scale (1 on hosts without UIKit). Tests pin it with
/// `ScreenScale.withValue(3) { … }`, which is task-local and therefore safe under parallel testing.
package enum ScreenScale {
    @TaskLocal private static var override: CGFloat?

    /// How many `withValue` scopes are running, process-wide. While none is, no task can have an
    /// override, so `current` skips the task-local lookup (a hash-free but non-trivial walk of the
    /// task's local storage, which showed up in layout profiles: every pixel rounding reads it).
    /// When any scope is running, every read takes the task-local path, so overrides stay exact
    /// for the scope and its child tasks. (An unstructured `Task` created inside a scope that
    /// outlives it reads the device scale once every scope has ended.)
    private static let activeOverrides = Atomic<Int>(0)

    private static let device: CGFloat = {
        #if canImport(UIKit)
            let scale = UITraitCollection.current.displayScale
            return scale > 0 ? scale : 1
        #else
            return 1
        #endif
    }()

    /// The scale in effect for the current task.
    package static var current: CGFloat {
        // A scope's increment happens before its operation starts (sequenced in that task), so a
        // read inside the scope always sees a non-zero count.
        if activeOverrides.load(ordering: .relaxed) == 0 {
            return device
        }
        return override ?? device
    }

    /// Runs `operation` with `scale` as the current scale.
    package static func withValue<T>(_ scale: CGFloat, operation: () throws -> T) rethrows -> T {
        activeOverrides.wrappingAdd(1, ordering: .relaxed)
        defer { activeOverrides.wrappingSubtract(1, ordering: .relaxed) }
        return try $override.withValue(scale, operation: operation)
    }

    /// Runs the asynchronous `operation` with `scale` as the current scale.
    package nonisolated(nonsending) static func withValue<T>(
        _ scale: CGFloat,
        operation: nonisolated(nonsending) () async throws -> T
    ) async rethrows -> T {
        activeOverrides.wrappingAdd(1, ordering: .relaxed)
        defer { activeOverrides.wrappingSubtract(1, ordering: .relaxed) }
        return try await $override.withValue(scale, operation: operation)
    }
}

// Pixel snapping, matching upstream ASFloorPixelValue / ASCeilPixelValue / ASRoundPixelValue.
//
// The epsilon absorbs float garbage on 3x screens: 100.66666666663 * 3 = 301.99999999988995,
// which must floor to 302 pixels rather than 301, and symmetrically for ceil. The epsilon is
// `Float.ulpOfOne`.

/// The `scale:` variants let a layout pass read `ScreenScale.current` once and pass it down.
package extension CGFloat {
    /// Largest pixel-aligned value not greater than `self`.
    func flooredToPixel() -> CGFloat {
        flooredToPixel(scale: ScreenScale.current)
    }

    /// Smallest pixel-aligned value not less than `self`.
    func ceiledToPixel() -> CGFloat {
        ceiledToPixel(scale: ScreenScale.current)
    }

    /// Nearest pixel-aligned value.
    func roundedToPixel() -> CGFloat {
        roundedToPixel(scale: ScreenScale.current)
    }

    /// Largest value aligned to pixels of `scale` not greater than `self`.
    @inlinable func flooredToPixel(scale: CGFloat) -> CGFloat {
        ((self + CGFloat(Float.ulpOfOne)) * scale).rounded(.down) / scale
    }

    /// Smallest value aligned to pixels of `scale` not less than `self`.
    @inlinable func ceiledToPixel(scale: CGFloat) -> CGFloat {
        ((self - CGFloat(Float.ulpOfOne)) * scale).rounded(.up) / scale
    }

    /// Nearest value aligned to pixels of `scale`.
    @inlinable func roundedToPixel(scale: CGFloat) -> CGFloat {
        (self * scale).rounded() / scale
    }
}

package extension CGSize {
    func flooredToPixel() -> CGSize {
        CGSize(width: width.flooredToPixel(), height: height.flooredToPixel())
    }

    func ceiledToPixel() -> CGSize {
        CGSize(width: width.ceiledToPixel(), height: height.ceiledToPixel())
    }

    func roundedToPixel() -> CGSize {
        CGSize(width: width.roundedToPixel(), height: height.roundedToPixel())
    }
}

package extension CGPoint {
    func ceiledToPixel() -> CGPoint {
        CGPoint(x: x.ceiledToPixel(), y: y.ceiledToPixel())
    }
}
