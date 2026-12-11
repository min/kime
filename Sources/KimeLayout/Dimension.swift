import CoreGraphics
import Foundation
import KimeCore
import QuartzCore

// MARK: - Validity

package extension CGFloat {
    var isValidForLayout: Bool {
        (isNormal || self == 0) && self >= 0 && self < CGFloat.greatestFiniteMagnitude / 2
    }

    var isValidForSize: Bool {
        (isNormal || self == 0) && self >= 0 && self < 10_000_000
    }

    var isValidForPosition: Bool {
        (isNormal || self == 0) && self < 10_000_000
    }
}

package extension CGSize {
    var isValidForLayout: Bool {
        width.isValidForLayout && height.isValidForLayout
    }

    var isValidForSize: Bool {
        width.isValidForSize && height.isValidForSize
    }
}

package extension CGPoint {
    var isValidForLayout: Bool {
        x.isValidForPosition && y.isValidForPosition
    }
}

package extension CGRect {
    var isValidForLayout: Bool {
        origin.isValidForLayout && size.isValidForLayout
    }
}

package extension CATransform3D {
    var isValidForLayout: Bool {
        ![m11, m12, m13, m14, m21, m22, m23, m24, m31, m32, m33, m34, m41, m42, m43, m44].contains { $0.isNaN }
    }
}

// MARK: - Dimension

/// A dimension relative to constraints to be provided in the future.
public struct Dimension: Sendable, Equatable, CustomStringConvertible {
    public enum Unit: Sendable, Equatable {
        case auto
        case points
        case fraction
    }

    public let unit: Unit
    public let value: CGFloat

    public init(unit: Unit, value: CGFloat) {
        switch unit {
        case .auto: assert(value == 0, "Dimension auto value must be 0.")
        case .points: assert(value >= 0 && value.isFinite, "Points (\(value)) must be a positive real number.")
        case .fraction: assert(
                value >= 0 && value <= 1,
                "Dimension fraction value (\(value)) must be between 0 and 1."
            )
        }
        self.unit = unit
        self.value = value
    }

    /// Creates a dimension in points.
    public init(points: CGFloat) {
        self.init(unit: .points, value: points)
    }

    /// Creates a fractional dimension (`0...1` of parent size).
    public init(fraction: CGFloat) {
        self.init(unit: .fraction, value: fraction)
    }

    /// Parses `"auto"`, `"<n>pt"` or `"<n>%"`; anything else is `auto`.
    public init(string: String) {
        if string.hasSuffix("pt") {
            self.init(unit: .points, value: CGFloat((string as NSString).doubleValue))
        } else if string.hasSuffix("%") {
            self.init(unit: .fraction, value: CGFloat((string as NSString).doubleValue) / 100.0)
        } else {
            self = .auto
        }
    }

    public static let auto = Dimension(unit: .auto, value: 0)

    public func resolve(parentSize: CGFloat, autoSize: CGFloat) -> CGFloat {
        switch unit {
        case .auto: autoSize
        case .points: value
        case .fraction: value * parentSize
        }
    }

    public var description: String {
        switch unit {
        case .points: String(format: "%.0fpt", Double(value))
        case .fraction: String(format: "%.0f%%", Double(value * 100.0))
        case .auto: "Auto"
        }
    }
}

extension Dimension: ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral {
    public init(integerLiteral value: Int) {
        self.init(unit: .points, value: CGFloat(value))
    }

    public init(floatLiteral value: Double) {
        self.init(unit: .points, value: CGFloat(value))
    }
}

// MARK: - LayoutSize

/// A size with relative dimensions.
public struct LayoutSize: Sendable, Equatable, CustomStringConvertible {
    public var width: Dimension
    public var height: Dimension

    public init(width: Dimension, height: Dimension) {
        self.width = width
        self.height = height
    }

    public static let auto = LayoutSize(width: .auto, height: .auto)

    public func resolve(parentSize: CGSize, autoSize: CGSize) -> CGSize {
        CGSize(
            width: width.resolve(parentSize: parentSize.width, autoSize: autoSize.width),
            height: height.resolve(parentSize: parentSize.height, autoSize: autoSize.height)
        )
    }

    public var description: String {
        "{\(width), \(height)}"
    }
}

// MARK: - SizeRange

/// An inclusive range of sizes, used as the constraint of a layout pass.
public struct SizeRange: Sendable, Equatable, CustomStringConvertible {
    public var min: CGSize
    public var max: CGSize

    public init(min: CGSize, max: CGSize) {
        assert(min.width >= 0 && min.width.isFinite, "Range min width must be a positive real number.")
        assert(min.height >= 0 && min.height.isFinite, "Range min height must be a positive real number.")
        assert(max.width >= 0 && !max.width.isNaN, "Range max width must be infinite or a positive real number.")
        assert(max.height >= 0 && !max.height.isNaN, "Range max height must be infinite or a positive real number.")
        assert(
            min.width <= max.width,
            "Range min width (\(min.width)) must not be larger than max width (\(max.width))."
        )
        assert(
            min.height <= max.height,
            "Range min height (\(min.height)) must not be larger than max height (\(max.height))."
        )
        self.min = min
        self.max = max
    }

    public init(size: CGSize) {
        self.init(min: size, max: size)
    }

    package init(uncheckedMin min: CGSize, max: CGSize) {
        self.min = min
        self.max = max
    }

    public static let zero = SizeRange(uncheckedMin: .zero, max: .zero)
    public static let unconstrained = SizeRange(
        uncheckedMin: .zero, max: CGSize(width: CGFloat.infinity, height: CGFloat.infinity)
    )

    public var hasSignificantArea: Bool {
        max.width > 0.1 && max.height > 0.1
    }

    public func clamp(size: CGSize) -> CGSize {
        CGSize(
            width: Swift.max(min.width, Swift.min(max.width, size.width)),
            height: Swift.max(min.height, Swift.min(max.height, size.height))
        )
    }

    public func intersection(other: SizeRange) -> SizeRange {
        let w = Self.intersect(min.width, max.width, other.min.width, other.max.width)
        let h = Self.intersect(min.height, max.height, other.min.height, other.max.height)
        return SizeRange(uncheckedMin: CGSize(width: w.min, height: h.min), max: CGSize(width: w.max, height: h.max))
    }

    private static func intersect(
        _ min: CGFloat, _ max: CGFloat, _ otherMin: CGFloat, _ otherMax: CGFloat
    ) -> (min: CGFloat, max: CGFloat) {
        let newMin = Swift.max(min, otherMin)
        let newMax = Swift.min(max, otherMax)
        if newMin <= newMax {
            return (newMin, newMax)
        }
        return min < otherMin ? (max, max) : (min, min)
    }

    public var description: String {
        func g(_ value: CGFloat) -> String {
            String(format: "%.17g", Double(value))
        }
        if min == max {
            return "{{\(g(min.width)), \(g(min.height))}}"
        }
        return "{{\(g(min.width)), \(g(min.height))}, {\(g(max.width)), \(g(max.height))}}"
    }
}

// MARK: - Parent size

/// Sentinels for a parent size that is not yet determined.
public enum ParentSize {
    public static let undefinedDimension = CGFloat.nan
    public static let undefined = CGSize(width: CGFloat.nan, height: CGFloat.nan)
}
