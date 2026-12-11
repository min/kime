import CoreGraphics
import KimeLayout
import Synchronization

/// The background colours upstream's layout snapshot tests give their boxes (`UIColor` named colours).
public enum TestColor: String, Sendable, CaseIterable {
    case red, green, blue, yellow, purple, orange, cyan, magenta, brown, black, white, gray, lightGray, darkGray, clear
}

/// A host-safe stand-in for upstream's `ASDisplayNodeWithBackgroundColor(color, size)`: a display-node
/// typed leaf with a colour tag and a name, measured the way a plain `ASDisplayNode` is.
///
/// Like upstream, the initializer always sets `style.width` / `style.height` to points, even for
/// the default `.zero` size. Measuring follows `-[ASDisplayNode calculateLayoutThatFits:]` for a node
/// without a layout spec: `calculateSizeThatFits(max)` (the max size when it is valid for a size,
/// otherwise zero), clamped to the constrained range.
public final class TestNode: LayoutElement, CustomStringConvertible {
    public let name: String
    public let color: TestColor
    public let style = LayoutStyle()
    private let traits = Mutex(TraitCollection.default)

    /// - Parameters:
    ///   - color: The box colour in the upstream reference image.
    ///   - size: Upstream's `size` argument, set as exact point width/height. Default zero.
    ///   - name: Name used in frame assertions; defaults to the colour's name.
    public init(_ color: TestColor, size: CGSize = .zero, name: String? = nil) {
        self.color = color
        self.name = name ?? color.rawValue
        style.width = Dimension(points: size.width)
        style.height = Dimension(points: size.height)
    }

    public var layoutElementType: LayoutElementType {
        .node
    }

    public var sublayoutElements: [any LayoutElement] {
        []
    }

    public var traitCollection: TraitCollection {
        get { traits.withLock { $0 } }
        set { traits.withLock { $0 = newValue } }
    }

    public func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        let fitting = sizeRange.max.isValidForSize ? sizeRange.max : .zero
        return ComputedLayout(element: self, size: sizeRange.clamp(size: fitting))
    }

    public var description: String {
        "<TestNode \(name)>"
    }
}

/// A node-typed host whose layout comes from a layout container.
public final class TestHost: LayoutElement {
    public let spec: any LayoutContainer
    public let style = LayoutStyle()
    private let traits = Mutex(TraitCollection.default)

    public init(spec: any LayoutContainer) {
        self.spec = spec
    }

    public var layoutElementType: LayoutElementType {
        .node
    }

    public var sublayoutElements: [any LayoutElement] {
        [spec]
    }

    public var traitCollection: TraitCollection {
        get { traits.withLock { $0 } }
        set { traits.withLock { $0 = newValue } }
    }

    public func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        spec.isMutable = false
        spec.propagate(traitCollection: traitCollection)
        var layout = spec.measure(sizeRange: sizeRange)
        if layout.elementID != ObjectIdentifier(self) {
            layout.position = .zero
            layout = ComputedLayout(element: self, size: layout.size, sublayouts: [layout])
        }
        return layout.filteredNodeLayoutTree()
    }
}
