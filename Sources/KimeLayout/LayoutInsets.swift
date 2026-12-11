import CoreGraphics

/// Insets for each edge of a rectangle; a UIKit-free stand-in for `UIEdgeInsets`.
///
/// An infinite inset is meaningful to `InsetLayout` (see there).
public struct LayoutInsets: Sendable, Equatable, CustomStringConvertible {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public init(top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    /// The same inset on every edge.
    public init(all: CGFloat) {
        self.init(top: all, left: all, bottom: all, right: all)
    }

    public static let zero = LayoutInsets()

    public var description: String {
        "{\(top), \(left), \(bottom), \(right)}"
    }

    public static func + (lhs: LayoutInsets, rhs: LayoutInsets) -> LayoutInsets {
        LayoutInsets(
            top: lhs.top + rhs.top,
            left: lhs.left + rhs.left,
            bottom: lhs.bottom + rhs.bottom,
            right: lhs.right + rhs.right
        )
    }

    public static func - (lhs: LayoutInsets, rhs: LayoutInsets) -> LayoutInsets {
        LayoutInsets(
            top: lhs.top - rhs.top,
            left: lhs.left - rhs.left,
            bottom: lhs.bottom - rhs.bottom,
            right: lhs.right - rhs.right
        )
    }

    /// Component-wise product.
    public static func * (lhs: LayoutInsets, rhs: LayoutInsets) -> LayoutInsets {
        LayoutInsets(
            top: lhs.top * rhs.top,
            left: lhs.left * rhs.left,
            bottom: lhs.bottom * rhs.bottom,
            right: lhs.right * rhs.right
        )
    }

    public static prefix func - (insets: LayoutInsets) -> LayoutInsets {
        LayoutInsets(top: -insets.top, left: -insets.left, bottom: -insets.bottom, right: -insets.right)
    }
}
