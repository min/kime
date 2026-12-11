import CoreGraphics

// The alignment of an element inside a box that may be larger than it: a cell of a `GridLayout`
// or the bounds of a `LayersLayout`. Named `LayoutAlignment` (like `LayoutDimension`) so that it
// does not collide with SwiftUI's `Alignment`, `HorizontalAlignment` and `VerticalAlignment`.

/// Where an element sits inside a larger box, per axis: one of nine positions, or stretched to the
/// box on either axis.
///
/// Kime layout is left-to-right and does not mirror for right-to-left layout (as
/// `StackLayout`): `.leading` is the left edge.
public struct LayoutAlignment: Sendable, Hashable, CustomStringConvertible {
    /// Horizontal placement inside the box.
    public enum Horizontal: Sendable, Hashable {
        /// Against the left edge.
        case leading
        /// Centred horizontally.
        case center
        /// Against the right edge.
        case trailing
        /// As wide as the box: the element is measured with the box's width as its minimum and
        /// maximum width.
        case stretch
    }

    /// Vertical placement inside the box.
    public enum Vertical: Sendable, Hashable {
        /// Against the top edge.
        case top
        /// Centred vertically.
        case center
        /// Against the bottom edge.
        case bottom
        /// As tall as the box: the element is measured again with the box's height as its minimum
        /// and maximum height.
        case stretch
    }

    /// The horizontal placement.
    public var horizontal: Horizontal
    /// The vertical placement.
    public var vertical: Vertical

    /// An alignment from its two axes.
    @inlinable public init(horizontal: Horizontal, vertical: Vertical) {
        self.horizontal = horizontal
        self.vertical = vertical
    }

    /// Top-left.
    public static let topLeading = LayoutAlignment(horizontal: .leading, vertical: .top)
    /// Top edge, centred horizontally.
    public static let top = LayoutAlignment(horizontal: .center, vertical: .top)
    /// Top-right.
    public static let topTrailing = LayoutAlignment(horizontal: .trailing, vertical: .top)
    /// Left edge, centred vertically.
    public static let leading = LayoutAlignment(horizontal: .leading, vertical: .center)
    /// Centred on both axes.
    public static let center = LayoutAlignment(horizontal: .center, vertical: .center)
    /// Right edge, centred vertically.
    public static let trailing = LayoutAlignment(horizontal: .trailing, vertical: .center)
    /// Bottom-left.
    public static let bottomLeading = LayoutAlignment(horizontal: .leading, vertical: .bottom)
    /// Bottom edge, centred horizontally.
    public static let bottom = LayoutAlignment(horizontal: .center, vertical: .bottom)
    /// Bottom-right.
    public static let bottomTrailing = LayoutAlignment(horizontal: .trailing, vertical: .bottom)
    /// Stretched to the box on both axes.
    public static let stretch = LayoutAlignment(horizontal: .stretch, vertical: .stretch)

    /// `"(leading, top)"` and so on.
    public var description: String {
        "(\(horizontal), \(vertical))"
    }
}

public extension LayoutAlignment.Horizontal {
    /// The fraction of the free space placed before the element (0 for leading and stretch, 0.5 for
    /// centre, 1 for trailing).
    @inlinable var proportion: CGFloat {
        switch self {
        case .leading, .stretch: 0
        case .center: 0.5
        case .trailing: 1
        }
    }
}

public extension LayoutAlignment.Vertical {
    /// The fraction of the free space placed above the element (0 for top and stretch, 0.5 for
    /// centre, 1 for bottom).
    @inlinable var proportion: CGFloat {
        switch self {
        case .top, .stretch: 0
        case .center: 0.5
        case .bottom: 1
        }
    }
}
