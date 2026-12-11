import CoreGraphics

// MARK: - Alignment

/// Vertical alignment of the children in a row. Defaults to `.center`.
public enum RowAlignment: Sendable, Equatable {
    case top
    case center
    case bottom
    case stretch
    case firstBaseline
    case lastBaseline

    @inlinable public var alignItems: AlignItems {
        switch self {
        case .top: .start
        case .center: .center
        case .bottom: .end
        case .stretch: .stretch
        case .firstBaseline: .baselineFirst
        case .lastBaseline: .baselineLast
        }
    }
}

/// Horizontal alignment of the children in a column. Defaults to `.center`.
public enum ColumnAlignment: Sendable, Equatable {
    case leading
    case center
    case trailing
    case stretch

    @inlinable public var alignItems: AlignItems {
        switch self {
        case .leading: .start
        case .center: .center
        case .trailing: .end
        case .stretch: .stretch
        }
    }
}

// MARK: - Stacks

/// Arranges its children left to right: a horizontal `StackLayout` (centred vertically by default).
@inlinable public func Row(
    alignment: RowAlignment = .center,
    spacing: CGFloat = 0,
    justify: JustifyContent = .start,
    @LayoutBuilder content: () -> [any LayoutElement]
) -> StackLayout {
    StackLayout(
        direction: .horizontal, spacing: spacing, justifyContent: justify,
        alignItems: alignment.alignItems, children: content()
    )
}

/// Arranges its children top to bottom: a vertical `StackLayout` (centred horizontally by default).
@inlinable public func Column(
    alignment: ColumnAlignment = .center,
    spacing: CGFloat = 0,
    justify: JustifyContent = .start,
    @LayoutBuilder content: () -> [any LayoutElement]
) -> StackLayout {
    StackLayout(
        direction: .vertical, spacing: spacing, justifyContent: justify,
        alignItems: alignment.alignItems, children: content()
    )
}

/// A `StackLayout` with every option, defaults as in `StackLayout.init`.
@inlinable public func Stack(
    direction: Axis = .horizontal,
    spacing: CGFloat = 0,
    justifyContent: JustifyContent = .start,
    alignItems: AlignItems = .stretch,
    flexWrap: FlexWrap = .noWrap,
    alignContent: AlignContent = .start,
    lineSpacing: CGFloat = 0,
    @LayoutBuilder content: () -> [any LayoutElement]
) -> StackLayout {
    StackLayout(
        direction: direction, spacing: spacing, justifyContent: justifyContent, alignItems: alignItems,
        flexWrap: flexWrap, alignContent: alignContent, lineSpacing: lineSpacing, children: content()
    )
}

/// Arranges its children in wrapping rows: a horizontal `StackLayout` with `flexWrap: .wrap`.
@inlinable public func FlowRow(
    itemAlignment: RowAlignment = .center,
    lineAlignment: AlignContent = .start,
    justify: JustifyContent = .start,
    itemSpacing: CGFloat = 0,
    lineSpacing: CGFloat = 0,
    @LayoutBuilder content: () -> [any LayoutElement]
) -> StackLayout {
    StackLayout(
        direction: .horizontal, spacing: itemSpacing, justifyContent: justify,
        alignItems: itemAlignment.alignItems, flexWrap: .wrap, alignContent: lineAlignment,
        lineSpacing: lineSpacing, children: content()
    )
}

/// Arranges its children in wrapping columns: a vertical `StackLayout` with `flexWrap: .wrap`.
@inlinable public func FlowColumn(
    itemAlignment: ColumnAlignment = .center,
    lineAlignment: AlignContent = .start,
    justify: JustifyContent = .start,
    itemSpacing: CGFloat = 0,
    lineSpacing: CGFloat = 0,
    @LayoutBuilder content: () -> [any LayoutElement]
) -> StackLayout {
    StackLayout(
        direction: .vertical, spacing: itemSpacing, justifyContent: justify,
        alignItems: itemAlignment.alignItems, flexWrap: .wrap, alignContent: lineAlignment,
        lineSpacing: lineSpacing, children: content()
    )
}

// MARK: - Layering and positioning

/// Draws its children on top of each other, back to front: a `WrapperLayout`.
@inlinable public func Layers(@LayoutBuilder content: () -> [any LayoutElement]) -> WrapperLayout {
    WrapperLayout(elements: content())
}

/// Draws its children on top of each other, back to front, aligned inside a `LayersLayout`.
@inlinable public func Layers(
    alignment: LayoutAlignment,
    @LayoutBuilder content: () -> [any LayoutElement]
) -> LayersLayout {
    LayersLayout(alignment: alignment, children: content())
}

public extension AbsoluteLayout {
    @inlinable convenience init(
        sizing: AbsoluteLayout.Sizing = .default,
        @LayoutBuilder content: () -> [any LayoutElement]
    ) {
        self.init(sizing: sizing, children: content())
    }
}

// MARK: - Space

@inlinable public func Space() -> EmptyLayout {
    let space = EmptyLayout()
    space.style.flexGrow = 1
    return space
}

@inlinable public func Space(length: CGFloat) -> EmptyLayout {
    let space = EmptyLayout()
    space.style.flexBasis = Dimension(points: length)
    return space
}

@inlinable public func Space(minLength: CGFloat) -> EmptyLayout {
    let space = EmptyLayout()
    space.style.flexBasis = Dimension(points: minLength)
    space.style.flexGrow = 1
    return space
}
