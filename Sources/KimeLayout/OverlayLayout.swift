import CoreGraphics
import KimeCore

/// Lays out a child, then lays out an overlay element on top of it stretched to its size. The child's
/// sublayout comes first.
public final class OverlayLayout: LayoutContainer {
    static let underlayIndex = 0
    static let overlayIndex = 1

    public let core = LayoutContainerCore()

    /// - Parameters:
    ///   - child: Laid out to determine the size of this container.
    ///   - overlay: Laid out over the child at the child's size.
    public init(child: any LayoutElement, overlay: any LayoutElement) {
        self.child = child
        self.overlay = overlay
    }

    /// The element that determines the container's size.
    public var child: any LayoutElement {
        get { child(index: Self.underlayIndex)! }
        set { set(child: newValue, index: Self.underlayIndex) }
    }

    /// The element laid out over the child.
    public var overlay: any LayoutElement {
        get { child(index: Self.overlayIndex)! }
        set { set(child: newValue, index: Self.overlayIndex) }
    }

    /// Lays out the child, then the overlay at exactly the child's size (parent size = child size).
    public func computeLayout(
        sizeRange: SizeRange,
        size: ElementSize,
        parentSize: CGSize
    ) -> ComputedLayout {
        var contentsLayout = child.measure(sizeRange: sizeRange, parentSize: parentSize)
        contentsLayout.position = .zero
        var overlayLayout = overlay.measure(
            sizeRange: SizeRange(size: contentsLayout.size),
            parentSize: contentsLayout.size
        )
        overlayLayout.position = .zero
        return ComputedLayout(element: self, size: contentsLayout.size, sublayouts: [contentsLayout, overlayLayout])
    }

    /// Returns an empty layout at the minimum size. Normal measurement uses the overload that receives the
    /// element size and parent size.
    public func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        ComputedLayout(element: self, size: sizeRange.min)
    }
}
