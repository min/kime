import CoreGraphics
import KimeCore

/// The size constraints of a layout element: exact, min and max per axis.
///
/// Follows CSS: min overrides max, which overrides the exact value.
public struct ElementSize: Sendable, Equatable, CustomStringConvertible {
    public var width: Dimension
    public var height: Dimension
    public var minWidth: Dimension
    public var maxWidth: Dimension
    public var minHeight: Dimension
    public var maxHeight: Dimension

    /// All dimensions `auto`.
    public init(
        width: Dimension = .auto, height: Dimension = .auto,
        minWidth: Dimension = .auto, maxWidth: Dimension = .auto,
        minHeight: Dimension = .auto, maxHeight: Dimension = .auto
    ) {
        self.width = width
        self.height = height
        self.minWidth = minWidth
        self.maxWidth = maxWidth
        self.minHeight = minHeight
        self.maxHeight = maxHeight
    }

    /// Exact width and height in points, everything else `auto`.
    public init(size: CGSize) {
        self.init(width: Dimension(points: size.width), height: Dimension(points: size.height))
    }

    /// Resolves exact / min / max against `parentSize` into a size range; `auto` min and max take the values
    /// of `autoSizeRange`.
    public func resolve(parentSize: CGSize, autoSizeRange: SizeRange) -> SizeRange {
        let resolvedExact = LayoutSize(width: width, height: height)
            .resolve(parentSize: parentSize, autoSize: CGSize(width: CGFloat.nan, height: CGFloat.nan))
        let resolvedMin = LayoutSize(width: minWidth, height: minHeight)
            .resolve(parentSize: parentSize, autoSize: autoSizeRange.min)
        let resolvedMax = LayoutSize(width: maxWidth, height: maxHeight)
            .resolve(parentSize: parentSize, autoSize: autoSizeRange.max)
        let w = constrainAxis(min: resolvedMin.width, exact: resolvedExact.width, max: resolvedMax.width)
        let h = constrainAxis(min: resolvedMin.height, exact: resolvedExact.height, max: resolvedMax.height)
        return SizeRange(uncheckedMin: CGSize(width: w.min, height: h.min), max: CGSize(width: w.max, height: h.max))
    }

    /// `resolve(parentSize:autoSizeRange:)` with `{0, 0}`–`{∞, ∞}` as the auto range.
    public func resolve(parentSize: CGSize) -> SizeRange {
        resolve(parentSize: parentSize, autoSizeRange: .unconstrained)
    }

    /// `"<ElementSize: exact={…}, min={…}, max={…}>"`.
    public var description: String {
        "<ElementSize: exact=\(LayoutSize(width: width, height: height)), "
            + "min=\(LayoutSize(width: minWidth, height: minHeight)), "
            + "max=\(LayoutSize(width: maxWidth, height: maxHeight))>"
    }
}

/// Constrains one axis: min overrides max overrides exact; a NaN exact value leaves the min/max range.
func constrainAxis(min minVal: CGFloat, exact exactVal: CGFloat, max maxVal: CGFloat) -> (min: CGFloat, max: CGFloat) {
    assert(!minVal.isNaN, "minVal must not be NaN")
    assert(!maxVal.isNaN, "maxVal must not be NaN")
    // Avoid min/max primitives: they are harder to reason about with NaN (in exactVal).
    // Follow CSS: min overrides max overrides exact.
    if maxVal <= minVal {
        // min overrides max and exactVal is irrelevant
        return (minVal, minVal)
    }
    if exactVal.isNaN {
        // no exact value, so leave as a min/max range
        return (minVal, maxVal)
    }
    if exactVal > maxVal {
        return (maxVal, maxVal) // clip to max value
    } else if exactVal < minVal {
        return (minVal, minVal) // clip to min value
    }
    return (exactVal, exactVal)
}
