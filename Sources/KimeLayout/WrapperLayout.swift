import CoreGraphics
import KimeCore

/// Wraps one or more elements and sizes itself to the largest of them; every child is placed at the origin.
public final class WrapperLayout: LayoutContainer {
    public let core = LayoutContainerCore()

    /// A wrapper around a single element.
    public init(element: any LayoutElement) {
        child = element
    }

    /// A wrapper around several elements.
    public init(elements: [any LayoutElement]) {
        children = elements
    }

    public func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        var size = sizeRange.min
        let sublayouts = children.map { child -> ComputedLayout in
            var sublayout = child.measure(sizeRange: sizeRange, parentSize: sizeRange.max)
            sublayout.position = .zero
            size.width = max(size.width, sublayout.size.width)
            size.height = max(size.height, sublayout.size.height)
            return sublayout
        }
        return ComputedLayout(element: self, size: size, sublayouts: sublayouts)
    }
}
