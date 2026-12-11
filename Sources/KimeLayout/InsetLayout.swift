import CoreGraphics
import KimeCore
import Synchronization

/// Wraps a child, applying insets around it.
///
/// A child sized as a fraction resolves against the parent size **after** insets ("box-sizing:
/// border-box"). An infinite inset takes all the space left after the other inset and the child:
/// an infinite left inset and 10pt elsewhere places the child 10pt from the right edge. When both
/// insets of an axis are infinite the child is centered (`roundedToPixel`).
public final class InsetLayout: LayoutContainer {
    public let core = LayoutContainerCore()
    private let _insets: Mutex<LayoutInsets>

    /// - Parameters:
    ///   - insets: The space to inset on each side.
    ///   - child: The wrapped child.
    public init(insets: LayoutInsets, child: any LayoutElement) {
        _insets = Mutex(insets)
        self.child = child
    }

    public var insets: LayoutInsets {
        get { _insets.withLock { $0 } }
        set {
            assert(isMutable, "Cannot set properties when layout spec is not mutable")
            _insets.withLock { $0 = newValue }
        }
    }

    /// Computes the child's constrained size after insets and positions it to respect the insets.
    public func computeLayout(
        sizeRange: SizeRange,
        size: ElementSize,
        parentSize: CGSize
    ) -> ComputedLayout {
        guard let child else {
            assertionFailure("Inset container measured without a child. The container will do nothing.")
            return ComputedLayout(element: self, size: .zero)
        }
        let insets = insets

        /// Returns `f` if it is finite, `substitute` otherwise.
        func finite(_ f: CGFloat, _ substitute: CGFloat) -> CGFloat {
            f.isInfinite ? substitute : f
        }
        /// The inset required to center `inner` in `outer`.
        func centerInset(_ outer: CGFloat, _ inner: CGFloat) -> CGFloat {
            ((outer - inner) / 2).roundedToPixel()
        }

        let insetsX = finite(insets.left, 0) + finite(insets.right, 0)
        let insetsY = finite(insets.top, 0) + finite(insets.bottom, 0)

        // If either x-axis inset is infinite, let the child be its intrinsic width.
        let minWidth = (insets.left.isInfinite || insets.right.isInfinite) ? 0 : sizeRange.min.width
        // If either y-axis inset is infinite, let the child be its intrinsic height.
        let minHeight = (insets.top.isInfinite || insets.bottom.isInfinite) ? 0 : sizeRange.min.height

        let insetConstrainedSize = SizeRange(
            uncheckedMin: CGSize(width: max(0, minWidth - insetsX), height: max(0, minHeight - insetsY)),
            max: CGSize(
                width: max(0, sizeRange.max.width - insetsX),
                height: max(0, sizeRange.max.height - insetsY)
            )
        )

        let insetParentSize = CGSize(
            width: max(0, parentSize.width - insetsX),
            height: max(0, parentSize.height - insetsY)
        )

        var sublayout = child.measure(sizeRange: insetConstrainedSize, parentSize: insetParentSize)

        let computedSize = sizeRange.clamp(size: CGSize(
            width: finite(sublayout.size.width + insets.left + insets.right, sizeRange.max.width),
            height: finite(sublayout.size.height + insets.top + insets.bottom, sizeRange.max.height)
        ))

        let x = finite(
            insets.left,
            sizeRange.max.width
                -
                (finite(insets.right, centerInset(sizeRange.max.width, sublayout.size.width)) + sublayout.size
                    .width)
        )
        let y = finite(
            insets.top,
            sizeRange.max.height
                -
                (finite(insets.bottom, centerInset(sizeRange.max.height, sublayout.size.height)) + sublayout
                    .size.height)
        )

        sublayout.position = CGPoint(x: x, y: y)
        return ComputedLayout(element: self, size: computedSize, sublayouts: [sublayout])
    }

    /// Returns an empty layout at the minimum size. Normal measurement uses the overload that receives the
    /// element size and parent size.
    public func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        ComputedLayout(element: self, size: sizeRange.min)
    }
}
