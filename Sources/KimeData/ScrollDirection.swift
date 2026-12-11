import CoreGraphics

/// Directions a scroll view is scrolling, or can scroll.
public struct ScrollDirection: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let right = ScrollDirection(rawValue: 1 << 0)
    public static let left = ScrollDirection(rawValue: 1 << 1)
    public static let up = ScrollDirection(rawValue: 1 << 2)
    public static let down = ScrollDirection(rawValue: 1 << 3)

    /// `[.left, .right]`.
    public static let horizontal: ScrollDirection = [.left, .right]
    /// `[.up, .down]`.
    public static let vertical: ScrollDirection = [.up, .down]

    /// Whether this contains `.up` or `.down`.
    public var containsVerticalDirection: Bool {
        !intersection(.vertical).isEmpty
    }

    /// Whether this contains `.left` or `.right`.
    public var containsHorizontalDirection: Bool {
        !intersection(.horizontal).isEmpty
    }

    /// Swaps an exact `.right` and `.left`; anything else is returned unchanged.
    package var invertedHorizontally: ScrollDirection {
        switch self {
        case .right: .left
        case .left: .right
        default: self
        }
    }

    /// Swaps an exact `.up` and `.down`; anything else is returned unchanged.
    package var invertedVertically: ScrollDirection {
        switch self {
        case .up: .down
        case .down: .up
        default: self
        }
    }

    /// The direction as seen through `transform`: if `transform.a < 0` and this has a horizontal direction it
    /// is inverted horizontally; otherwise, if `transform.d < 0` and this has a vertical direction it is
    /// inverted vertically.
    public func applying(transform: CGAffineTransform) -> ScrollDirection {
        if transform.a < 0, containsHorizontalDirection {
            return invertedHorizontally
        } else if transform.d < 0, containsVerticalDirection {
            return invertedVertically
        }
        return self
    }
}
