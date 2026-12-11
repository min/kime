import CoreGraphics
import KimeCore

/// Lays out a child, then lays out a background element behind it stretched to its size. The background's
/// sublayout comes first.
public final class BackgroundLayout: LayoutContainer {
    static let foregroundIndex = 0
    static let backgroundIndex = 1

    public let core = LayoutContainerCore()

    /// - Parameters:
    ///   - child: Laid out to determine the size of this container.
    ///   - background: Laid out behind the child at the child's size.
    public init(child: any LayoutElement, background: any LayoutElement) {
        self.child = child
        self.background = background
    }

    /// The element that determines the container's size.
    public var child: any LayoutElement {
        get { child(index: Self.foregroundIndex)! }
        set { set(child: newValue, index: Self.foregroundIndex) }
    }

    /// The element laid out behind the child.
    public var background: any LayoutElement {
        get { child(index: Self.backgroundIndex)! }
        set { set(child: newValue, index: Self.backgroundIndex) }
    }

    /// Lays out the child, then the background at exactly the child's size.
    public func computeLayout(
        sizeRange: SizeRange,
        size: ElementSize,
        parentSize: CGSize
    ) -> ComputedLayout {
        var contentsLayout = child.measure(sizeRange: sizeRange, parentSize: parentSize)
        // Size background to exactly the same size.
        var backgroundLayout = background.measure(
            sizeRange: SizeRange(size: contentsLayout.size),
            parentSize: parentSize
        )
        backgroundLayout.position = .zero
        contentsLayout.position = .zero
        return ComputedLayout(element: self, size: contentsLayout.size, sublayouts: [backgroundLayout, contentsLayout])
    }

    /// Returns an empty layout at the minimum size. Normal measurement uses the overload that receives the
    /// element size and parent size.
    public func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        ComputedLayout(element: self, size: sizeRange.min)
    }
}
