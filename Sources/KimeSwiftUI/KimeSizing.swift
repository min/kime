import CoreGraphics
import KimeLayout
import SwiftUI

/// Controls how `KimeView` translates SwiftUI's `ProposedViewSize` into a Kime `SizeRange`.
public struct KimeSizing: Sendable, Hashable {
    /// How a single axis responds to a finite proposal from SwiftUI.
    public enum Axis: Sendable, Hashable {
        /// Measures from `0` up to the proposed dimension, letting the node choose its intrinsic size.
        case fit
        /// Pins both `min` and `max` to the proposed dimension when finite.
        case fill
    }

    /// Fits the node's intrinsic size along both axes, up to SwiftUI's proposed bounds.
    public static let fit = KimeSizing(horizontal: .fit, vertical: .fit)
    /// Fills the proposed width while fitting the node's intrinsic height.
    public static let fillWidth = KimeSizing(horizontal: .fill, vertical: .fit)
    /// Fits the node's intrinsic width while filling the proposed height.
    public static let fillHeight = KimeSizing(horizontal: .fit, vertical: .fill)
    /// Fills both proposed dimensions when finite.
    public static let fill = KimeSizing(horizontal: .fill, vertical: .fill)

    /// Sizing policy along the horizontal axis.
    public var horizontal: Axis
    /// Sizing policy along the vertical axis.
    public var vertical: Axis

    /// Creates a sizing policy for each axis.
    public init(horizontal: Axis = .fit, vertical: Axis = .fit) {
        self.horizontal = horizontal
        self.vertical = vertical
    }

    /// Converts a SwiftUI `ProposedViewSize` into a valid Kime `SizeRange`.
    public func sizeRange(proposal: ProposedViewSize) -> SizeRange {
        let horizontalRange = Self.resolve(proposed: proposal.width, axis: horizontal)
        let verticalRange = Self.resolve(proposed: proposal.height, axis: vertical)
        return SizeRange(
            min: CGSize(width: horizontalRange.min, height: verticalRange.min),
            max: CGSize(width: horizontalRange.max, height: verticalRange.max)
        )
    }

    private static func resolve(proposed: CGFloat?, axis: Axis) -> (min: CGFloat, max: CGFloat) {
        guard let proposed, proposed.isFinite else {
            return (0, .infinity)
        }
        let clamped = max(0, proposed)
        switch axis {
        case .fit:
            return (0, clamped)
        case .fill:
            return (clamped, clamped)
        }
    }
}
