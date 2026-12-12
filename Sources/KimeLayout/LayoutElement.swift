import CoreGraphics
import KimeCore

/// The kind of object that produced a layout.
public enum LayoutElementType: Sendable, Equatable {
    case layoutContainer
    case node
}

/// An element that can be measured within a size range.
///
/// A parent measures each child, then assigns the child's position in the resulting `ComputedLayout`.
/// Both layout containers and nodes conform. Measurement can run concurrently on any task.
public protocol LayoutElement: AnyObject, Sendable {
    /// Whether this is a layout container or a node.
    var layoutElementType: LayoutElementType { get }

    /// The thread-safe style object holding this element's size constraints and layout options.
    var style: LayoutStyle { get }

    /// The element's children that take part in layout.
    var sublayoutElements: [any LayoutElement] { get }

    /// The display traits in effect for this element.
    var traitCollection: TraitCollection { get set }

    /// Sets `traitCollection` on this element and every element below it. Nodes skip a subtree that already
    /// has the traits from an earlier propagation.
    func propagate(traitCollection: TraitCollection)

    /// Measures the element within `sizeRange`, using `sizeRange.max` as parent size.
    ///
    /// Do not override in layout containers; it is the entry point parents call.
    nonisolated func measure(sizeRange: SizeRange) -> ComputedLayout

    /// Measures the element within `sizeRange`. `parentSize` is the parent's size, used to
    /// resolve fractional dimensions; pass `ParentSize.undefinedDimension` in an axis where the
    /// parent's size depends on the child.
    ///
    /// The default resolves the style size and calls `computeLayout(sizeRange:)`. `Node`
    /// implements it to cache results.
    nonisolated func measure(sizeRange: SizeRange, parentSize: CGSize) -> ComputedLayout

    /// Advanced hook receiving the element's size and parent size; rarely implemented
    /// (background, overlay and inset containers do).
    ///
    /// The default intersects `sizeRange` with `style.size` resolved against `parentSize`
    /// (if they do not intersect, `sizeRange` wins) and calls `computeLayout(sizeRange:)`.
    nonisolated func computeLayout(
        sizeRange: SizeRange,
        size: ElementSize,
        parentSize: CGSize
    ) -> ComputedLayout

    /// Computes the element's layout. The returned layout's size must lie within `sizeRange`.
    nonisolated func computeLayout(sizeRange: SizeRange) -> ComputedLayout

    /// Whether the element provides its own layout. Default `true`.
    var implementsLayoutMethod: Bool { get }

    /// An ascii-art box of this element and its children (debugging).
    var asciiArtString: String { get }

    /// The name shown in ascii art; usually the type name.
    var asciiArtName: String { get }
}

public extension LayoutElement {
    nonisolated func measure(sizeRange: SizeRange) -> ComputedLayout {
        measure(sizeRange: sizeRange, parentSize: sizeRange.max)
    }

    nonisolated func measure(sizeRange: SizeRange, parentSize: CGSize) -> ComputedLayout {
        computeLayout(sizeRange: sizeRange, size: style.size, parentSize: parentSize)
    }

    nonisolated func computeLayout(
        sizeRange: SizeRange,
        size: ElementSize,
        parentSize: CGSize
    ) -> ComputedLayout {
        // Resolve the size stored on the element’s style.
        let resolvedRange = sizeRange.intersection(other: style.size.resolve(parentSize: parentSize))
        return computeLayout(sizeRange: resolvedRange)
    }

    var implementsLayoutMethod: Bool {
        true
    }

    var asciiArtName: String {
        String(describing: type(of: self))
    }

    var asciiArtString: String {
        asciiArtName
    }

    /// Runs `configure` with the element's style and returns the element.
    @discardableResult func styled(configure: (LayoutStyle) -> Void) -> Self {
        configure(style)
        return self
    }

    /// Sets `traitCollection` on this element and every element below it.
    func propagate(traitCollection: TraitCollection) {
        self.traitCollection = traitCollection
        for subelement in sublayoutElements {
            subelement.propagate(traitCollection: traitCollection)
        }
    }
}

public extension LayoutElement {
    /// Measure synchronously on the calling thread.
    nonisolated func measure(in range: SizeRange, parentSize: CGSize? = nil) -> ComputedLayout {
        measure(sizeRange: range, parentSize: parentSize ?? range.max)
    }

    /// Measure on the concurrent executor, including when called from the main actor.
    @concurrent nonisolated func measure(in range: SizeRange, parentSize: CGSize? = nil) async -> ComputedLayout {
        measure(sizeRange: range, parentSize: parentSize ?? range.max)
    }
}
