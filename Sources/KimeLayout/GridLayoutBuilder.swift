import CoreGraphics

/// One row of a `GridLayout`: its cells, left to right.
public struct CellRow: Sendable {
    public let cells: [any LayoutElement]

    @inlinable public init(@LayoutBuilder content: () -> [any LayoutElement]) {
        cells = content()
    }

    @inlinable public init(cells: [any LayoutElement]) {
        self.cells = cells
    }
}

/// Builds the content of a `GridLayout`: `CellRow`s and loose elements.
@resultBuilder public enum GridLayoutBuilder {
    public struct Component: Sendable {
        public var cells: [any LayoutElement]
        public var rowStarts: [Int]

        @inlinable public init(cells: [any LayoutElement] = [], rowStarts: [Int] = []) {
            self.cells = cells
            self.rowStarts = rowStarts
        }
    }

    @inlinable public static func buildExpression(_ element: any LayoutElement) -> Component {
        Component(cells: [element])
    }

    @inlinable public static func buildExpression(_ element: (any LayoutElement)?) -> Component {
        element.map { Component(cells: [$0]) } ?? Component()
    }

    @inlinable public static func buildExpression(_ elements: [any LayoutElement]) -> Component {
        Component(cells: elements)
    }

    @inlinable public static func buildExpression(_ row: CellRow) -> Component {
        row.cells.isEmpty ? Component() : Component(cells: row.cells, rowStarts: [0, row.cells.count])
    }

    @inlinable public static func buildExpression(_ rows: [CellRow]) -> Component {
        buildArray(rows.map(buildExpression))
    }

    @inlinable public static func buildBlock(_ components: Component...) -> Component {
        buildArray(components)
    }

    @inlinable public static func buildOptional(_ component: Component?) -> Component {
        component ?? Component()
    }

    @inlinable public static func buildEither(first component: Component) -> Component {
        component
    }

    @inlinable public static func buildEither(second component: Component) -> Component {
        component
    }

    @inlinable public static func buildLimitedAvailability(_ component: Component) -> Component {
        component
    }

    @inlinable public static func buildArray(_ components: [Component]) -> Component {
        if components.count == 1 {
            return components[0]
        }
        var result = Component()
        result.cells.reserveCapacity(components.reduce(0) { $0 + $1.cells.count })
        for component in components {
            let offset = result.cells.count
            for start in component.rowStarts where result.rowStarts.last != offset + start {
                result.rowStarts.append(offset + start)
            }
            result.cells.append(contentsOf: component.cells)
        }
        return result
    }
}

public extension GridLayout {
    @inlinable convenience init(
        columns: [GridTrack],
        spacing: CGFloat = 0,
        rowSpacing: CGFloat? = nil,
        columnSpacing: CGFloat? = nil,
        alignment: LayoutAlignment = .center,
        @GridLayoutBuilder content: () -> GridLayoutBuilder.Component
    ) {
        var component = content()
        if component.rowStarts.last == component.cells.count {
            component.rowStarts.removeLast()
        }
        self.init(
            columns: columns, rowSpacing: rowSpacing ?? spacing, columnSpacing: columnSpacing ?? spacing,
            alignment: alignment, children: component.cells, rowStarts: component.rowStarts
        )
    }

    @inlinable convenience init(
        columnCount: Int,
        spacing: CGFloat = 0,
        rowSpacing: CGFloat? = nil,
        columnSpacing: CGFloat? = nil,
        alignment: LayoutAlignment = .center,
        @GridLayoutBuilder content: () -> GridLayoutBuilder.Component
    ) {
        self.init(
            columns: Array(repeating: .flexible(), count: max(columnCount, 1)), spacing: spacing,
            rowSpacing: rowSpacing, columnSpacing: columnSpacing, alignment: alignment, content: content
        )
    }
}

public extension LayoutElement {
    @inlinable @discardableResult func gridCell(alignment: LayoutAlignment) -> Self {
        style.gridCell.alignment = alignment
        return self
    }

    @inlinable @discardableResult func grid(columnSpan: Int) -> Self {
        style.gridCell.columnSpan = max(columnSpan, 1)
        return self
    }
}
