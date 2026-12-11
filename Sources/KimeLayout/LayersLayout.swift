import CoreGraphics
import KimeCore
import Synchronization

/// Lays its children on top of each other, back to front, sizes itself to the largest child on each
/// axis, and aligns every child inside that size.
///
/// Measurement:
/// 1. Each child is measured with the constrained maximum size. On an axis the alignment positions
///    (leading, centre, trailing / top, centre, bottom) its minimum is zero, so that it keeps its own
///    size and can be aligned; on a stretched axis its minimum is the constrained minimum.
/// 2. The container's size is the largest child width and the largest child height, clamped to the
///    constrained range (an empty container takes the minimum size).
/// 3. A child on a stretched axis that is not already that size is measured again at exactly the
///    container's size on that axis.
/// 4. Each child is placed by the alignment; offsets are rounded to pixels as in
///    `RelativeLayout`.
///
/// Sublayouts are in child order, so the first child is drawn at the back. Unlike
/// `WrapperLayout` (what `Layers` without an alignment builds), children are not given the
/// constrained minimum on positioned axes. Positions are physical (left-to-right), as in every Kime
/// container.
public final class LayersLayout: LayoutContainer {
    public let core = LayoutContainerCore()
    let configuration: Mutex<LayoutAlignment>

    /// - Parameters:
    ///   - alignment: Where each child sits inside the container. Default `.center`.
    ///   - children: The layers, back to front.
    public init(alignment: LayoutAlignment = .center, children: [any LayoutElement] = []) {
        configuration = Mutex(alignment)
        self.children = children
    }

    /// Where each child sits inside the container.
    public var alignment: LayoutAlignment {
        get { configuration.withLock { $0 } }
        set {
            assert(isMutable, "Cannot set properties when layout spec is not mutable")
            configuration.withLock { $0 = newValue }
        }
    }

    /// Lays the children out as described in the type's documentation.
    public func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        let children = children
        guard !children.isEmpty else {
            return ComputedLayout(element: self, size: sizeRange.min)
        }
        let alignment = configuration.withLock { $0 }
        let stretchesWidth = alignment.horizontal == .stretch
        let stretchesHeight = alignment.vertical == .stretch
        let parentSize = CGSize(
            width: sizeRange.max.width.isValidForSize ? sizeRange.max.width : ParentSize.undefinedDimension,
            height: sizeRange.max.height.isValidForSize ? sizeRange.max.height : ParentSize
                .undefinedDimension
        )
        let childRange = SizeRange(
            uncheckedMin: CGSize(
                width: stretchesWidth ? sizeRange.min.width : 0,
                height: stretchesHeight ? sizeRange.min.height : 0
            ),
            max: sizeRange.max
        )

        var largest = CGSize.zero
        var sublayouts = children.map { child -> ComputedLayout in
            let sublayout = child.measure(sizeRange: childRange, parentSize: parentSize)
            largest.width = max(largest.width, sublayout.size.width)
            largest.height = max(largest.height, sublayout.size.height)
            return sublayout
        }
        let size = sizeRange.clamp(size: largest)

        for index in sublayouts.indices {
            var sublayout = sublayouts[index]
            if (stretchesWidth && sublayout.size.width != size.width) ||
                (stretchesHeight && sublayout.size.height != size.height) {
                let exact = SizeRange(
                    uncheckedMin: CGSize(
                        width: stretchesWidth ? size.width : 0,
                        height: stretchesHeight ? size.height : 0
                    ),
                    max: CGSize(
                        width: stretchesWidth ? size.width : sizeRange.max.width,
                        height: stretchesHeight ? size.height : sizeRange.max.height
                    )
                )
                sublayout = children[index].measure(sizeRange: exact, parentSize: size)
            }
            sublayout.position = CGPoint(
                x: ((size.width - sublayout.size.width) * alignment.horizontal.proportion).roundedToPixel(),
                y: ((size.height - sublayout.size.height) * alignment.vertical.proportion).roundedToPixel()
            )
            sublayouts[index] = sublayout
        }
        return ComputedLayout(element: self, size: size, sublayouts: sublayouts)
    }
}
