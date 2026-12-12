import CoreGraphics

/// The edges `padding(_:_:)` applies to (left-to-right: `.leading` is `.left`, `.trailing` is `.right`).
public struct PaddingEdges: OptionSet, Sendable, Hashable {
    public let rawValue: UInt8

    public init(rawValue: UInt8) {
        self.rawValue = rawValue
    }

    public static let top = PaddingEdges(rawValue: 1 << 0)
    public static let left = PaddingEdges(rawValue: 1 << 1)
    public static let bottom = PaddingEdges(rawValue: 1 << 2)
    public static let right = PaddingEdges(rawValue: 1 << 3)
    public static let leading = PaddingEdges.left
    public static let trailing = PaddingEdges.right
    public static let horizontal: PaddingEdges = [.left, .right]
    public static let vertical: PaddingEdges = [.top, .bottom]
    public static let all: PaddingEdges = [.top, .left, .bottom, .right]
}

public extension LayoutInsets {
    @inlinable init(edges: PaddingEdges, length: CGFloat) {
        self.init(
            top: edges.contains(.top) ? length : 0,
            left: edges.contains(.left) ? length : 0,
            bottom: edges.contains(.bottom) ? length : 0,
            right: edges.contains(.right) ? length : 0
        )
    }
}

// MARK: - Style modifiers

public extension LayoutElement {
    @inlinable @discardableResult func flex(grow: CGFloat) -> Self {
        style.flexGrow = grow
        return self
    }

    @inlinable @discardableResult func flex(shrink: CGFloat) -> Self {
        style.flexShrink = shrink
        return self
    }

    @inlinable @discardableResult func flex(basis: Dimension) -> Self {
        style.flexBasis = basis
        return self
    }

    @inlinable @discardableResult func alignSelf(alignment: AlignSelf) -> Self {
        style.alignSelf = alignment
        return self
    }

    @inlinable @discardableResult func spacing(before: CGFloat) -> Self {
        style.spacingBefore = before
        return self
    }

    @inlinable @discardableResult func spacing(after: CGFloat) -> Self {
        style.spacingAfter = after
        return self
    }

    @inlinable @discardableResult func position(point: CGPoint) -> Self {
        style.layoutPosition = point
        return self
    }

    @inlinable @discardableResult func position(x: CGFloat, y: CGFloat) -> Self {
        style.layoutPosition = CGPoint(x: x, y: y)
        return self
    }

    @inlinable @discardableResult func frame(size: CGSize) -> Self {
        style.preferredSize = size
        return self
    }

    /// Set only the specified dimensions. Use `scoped()` first for layout-local constraints.
    @inlinable @discardableResult func frame(
        width: Dimension? = nil, height: Dimension? = nil,
        minWidth: Dimension? = nil, maxWidth: Dimension? = nil,
        minHeight: Dimension? = nil, maxHeight: Dimension? = nil
    ) -> Self {
        if let width { style.width = width }
        if let height { style.height = height }
        if let minWidth {
            style.minWidth = minWidth
        }
        if let maxWidth {
            style.maxWidth = maxWidth
        }
        if let minHeight {
            style.minHeight = minHeight
        }
        if let maxHeight {
            style.maxHeight = maxHeight
        }
        return self
    }

    @inlinable @discardableResult func resizable() -> Self {
        style.flexGrow = 1
        style.flexShrink = 1
        style.alignSelf = .stretch
        return self
    }
}

public extension LayoutContainer {
    @inlinable @discardableResult func debug(name: String) -> Self {
        debugName = name
        return self
    }
}

// MARK: - Wrapping modifiers

public extension LayoutElement {
    @inlinable func padding(length: CGFloat) -> InsetLayout {
        InsetLayout(insets: LayoutInsets(all: length), child: self)
    }

    @inlinable func padding(edges: PaddingEdges, length: CGFloat) -> InsetLayout {
        InsetLayout(insets: LayoutInsets(edges: edges, length: length), child: self)
    }

    @inlinable func padding(insets: LayoutInsets) -> InsetLayout {
        InsetLayout(insets: insets, child: self)
    }

    @inlinable func padding(
        top: CGFloat = 0,
        left: CGFloat = 0,
        bottom: CGFloat = 0,
        right: CGFloat = 0
    ) -> InsetLayout {
        InsetLayout(insets: LayoutInsets(top: top, left: left, bottom: bottom, right: right), child: self)
    }

    @inlinable func ratio(heightOverWidth: CGFloat) -> RatioLayout {
        RatioLayout(ratio: heightOverWidth, child: self)
    }

    @inlinable func aspectRatio(widthOverHeight: CGFloat) -> RatioLayout {
        RatioLayout(
            ratio: 1 / widthOverHeight,
            child: self
        )
    }

    @inlinable func aspectRatio(size: CGSize) -> RatioLayout {
        RatioLayout(
            ratio: size.height / size.width,
            child: self
        )
    }

    @inlinable func overlay(@LayoutBuilder content: () -> any LayoutElement) -> OverlayLayout {
        OverlayLayout(
            child: self,
            overlay: content()
        )
    }

    @inlinable func background(@LayoutBuilder content: () -> any LayoutElement)
        -> BackgroundLayout {
        BackgroundLayout(
            child: self,
            background: content()
        )
    }

    @inlinable func centered(
        options: CenterLayout.CenteringOptions = .xy, sizing: CenterLayout.SizingOptions = []
    ) -> CenterLayout {
        CenterLayout(centeringOptions: options, sizingOptions: sizing, child: self)
    }

    @inlinable func aligned(
        horizontal: RelativeLayout.Position, vertical: RelativeLayout.Position,
        sizing: RelativeLayout.SizingOption = []
    ) -> RelativeLayout {
        RelativeLayout(horizontalPosition: horizontal, verticalPosition: vertical, sizingOption: sizing, child: self)
    }

    @inlinable func corner(
        location: CornerLayout.Location, offset: CGPoint = .zero, wrapsCorner: Bool = false,
        @LayoutBuilder content: () -> any LayoutElement
    ) -> CornerLayout {
        let spec = CornerLayout(child: self, corner: content(), location: location)
        if offset != .zero {
            spec.offset = offset
        }
        if wrapsCorner {
            spec.wrapsCorner = true
        }
        return spec
    }
}

public extension LayoutElement {
    /// Give this occurrence its own style without changing the underlying node or its identity.
    /// Apply frame, spacing and flex modifiers to the wrapper returned here.
    func scoped() -> WrapperLayout {
        WrapperLayout(element: self)
    }

    @discardableResult func flex(grow: CGFloat, shrink: CGFloat, basis: Dimension? = nil) -> Self {
        style.flexGrow = grow
        style.flexShrink = shrink
        if let basis { style.flexBasis = basis }
        return self
    }

    @discardableResult func alignSelf(_ alignment: AlignSelf) -> Self {
        alignSelf(alignment: alignment)
    }

    func padding(_ length: CGFloat) -> InsetLayout {
        padding(length: length)
    }

    func padding(_ edges: PaddingEdges, _ length: CGFloat) -> InsetLayout {
        padding(edges: edges, length: length)
    }

    func padding(_ insets: LayoutInsets) -> InsetLayout {
        padding(insets: insets)
    }

    func aspectRatio(_ widthOverHeight: CGFloat) -> RatioLayout {
        aspectRatio(widthOverHeight: widthOverHeight)
    }
}
