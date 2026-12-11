import CoreGraphics
import KimeCore
import Synchronization

/// The width rule of one column of a `GridLayout`.
public enum GridTrack: Sendable, Hashable, CustomStringConvertible {
    case fixed(points: CGFloat)
    case flexible(weight: CGFloat = 1)
    case fraction(value: CGFloat)

    public var description: String {
        switch self {
        case .fixed(let points): "\(points)pt"
        case .flexible(let weight): "\(weight)fr"
        case .fraction(let fraction): "\(fraction * 100)%"
        }
    }

    @inlinable public var dependsOnGridWidth: Bool {
        if case .fixed = self {
            false
        } else {
            true
        }
    }
}

/// Per-element grid options, set with `gridCell(alignment:)` and `grid(columnSpan:)`.
public struct GridCellOptions: Sendable, Hashable {
    public var alignment: LayoutAlignment?
    public var columnSpan: Int

    public init(alignment: LayoutAlignment? = nil, columnSpan: Int = 1) {
        self.alignment = alignment
        self.columnSpan = columnSpan
    }
}

/// The style key under which an element's `GridCellOptions` are stored.
public enum GridCellOptionsKey: LayoutStyleKey {
    public static let defaultValue = GridCellOptions()
}

public extension LayoutStyle {
    var gridCell: GridCellOptions {
        get { self[GridCellOptionsKey.self] }
        set { self[GridCellOptionsKey.self] = newValue }
    }
}

/// Places its children in a grid of rows and columns.
public final class GridLayout: LayoutContainer {
    struct Configuration: Sendable {
        var columns: [GridTrack]
        var rowSpacing: CGFloat
        var columnSpacing: CGFloat
        var alignment: LayoutAlignment
        var rowStarts: [Int]
    }

    public let core = LayoutContainerCore()
    let configuration: Mutex<Configuration>

    public init(
        columns: [GridTrack],
        rowSpacing: CGFloat = 0,
        columnSpacing: CGFloat = 0,
        alignment: LayoutAlignment = .center,
        children: [any LayoutElement] = [],
        rowStarts: [Int] = []
    ) {
        assert(!columns.isEmpty, "A grid needs at least one column")
        configuration = Mutex(Configuration(
            columns: columns, rowSpacing: rowSpacing, columnSpacing: columnSpacing,
            alignment: alignment, rowStarts: rowStarts.sorted()
        ))
        self.children = children
    }

    public convenience init(
        columns: [GridTrack],
        rowSpacing: CGFloat = 0,
        columnSpacing: CGFloat = 0,
        alignment: LayoutAlignment = .center,
        rows: [[any LayoutElement]]
    ) {
        var children: [any LayoutElement] = []
        var rowStarts: [Int] = []
        for row in rows where !row.isEmpty {
            rowStarts.append(children.count)
            children.append(contentsOf: row)
        }
        self.init(
            columns: columns, rowSpacing: rowSpacing, columnSpacing: columnSpacing,
            alignment: alignment, children: children, rowStarts: rowStarts
        )
    }

    private func mutate(_ body: (inout Configuration) -> Void) {
        assert(isMutable, "Cannot set properties when layout spec is not mutable")
        configuration.withLock { body(&$0) }
    }

    public var columns: [GridTrack] {
        get { configuration.withLock { $0.columns } }
        set {
            assert(!newValue.isEmpty, "A grid needs at least one column")
            mutate { $0.columns = newValue }
        }
    }

    public var rowSpacing: CGFloat {
        get { configuration.withLock { $0.rowSpacing } }
        set { mutate { $0.rowSpacing = newValue } }
    }

    public var columnSpacing: CGFloat {
        get { configuration.withLock { $0.columnSpacing } }
        set { mutate { $0.columnSpacing = newValue } }
    }

    public var alignment: LayoutAlignment {
        get { configuration.withLock { $0.alignment } }
        set { mutate { $0.alignment = newValue } }
    }

    public var rowStarts: [Int] {
        get { configuration.withLock { $0.rowStarts } }
        set { mutate { $0.rowStarts = newValue.sorted() } }
    }

    struct Cell {
        var row: Int
        var column: Int
        var span: Int
        var alignment: LayoutAlignment
    }

    static func place(
        spans: [Int],
        columnCount: Int,
        rowStarts: [Int]
    ) -> (cells: [(row: Int, column: Int, span: Int)], rowCount: Int) {
        var cells: [(row: Int, column: Int, span: Int)] = []
        cells.reserveCapacity(spans.count)
        var row = 0
        var column = 0
        var nextStart = 0
        for (index, requested) in spans.enumerated() {
            let span = min(max(requested, 1), columnCount)
            while nextStart < rowStarts.count, rowStarts[nextStart] < index {
                nextStart += 1
            }
            let startsRow = nextStart < rowStarts.count && rowStarts[nextStart] == index
            if column > 0, startsRow || column + span > columnCount {
                row += 1
                column = 0
            }
            cells.append((row, column, span))
            column += span
        }
        return (cells, spans.isEmpty ? 0 : row + 1)
    }

    static func resolve(_ tracks: [GridTrack], width: CGFloat, spacing: CGFloat) -> [CGFloat] {
        let available = max(0, width - spacing * CGFloat(tracks.count - 1))
        var used: CGFloat = 0
        var totalWeight: CGFloat = 0
        for track in tracks {
            switch track {
            case .fixed(let points): used += points
            case .fraction(let fraction): used += fraction * available
            case .flexible(let weight): totalWeight += weight
            }
        }
        let remaining = max(0, available - used)
        return tracks.map { track in
            switch track {
            case .fixed(let points): points
            case .fraction(let fraction): fraction * available
            case .flexible(let weight): totalWeight > 0 ? remaining * weight / totalWeight : 0
            }
        }
    }

    private static func prefixOffsets(_ sizes: [CGFloat], spacing: CGFloat) -> [CGFloat] {
        var offsets: [CGFloat] = []
        offsets.reserveCapacity(sizes.count)
        var cursor: CGFloat = 0
        for size in sizes {
            offsets.append(cursor)
            cursor += size + spacing
        }
        return offsets
    }

    public func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        let children = children
        guard !children.isEmpty else { return ComputedLayout(element: self, size: sizeRange.min) }

        let config = configuration.withLock { $0 }
        let tracks = config.columns.isEmpty ? [GridTrack.flexible()] : config.columns
        let columnCount = tracks.count
        let columnSpacing = config.columnSpacing
        let rowSpacing = config.rowSpacing
        let totalColumnSpacing = columnSpacing * CGFloat(columnCount - 1)

        let options = children.map(\.style.gridCell)
        let placement = Self.place(
            spans: options.map(\.columnSpan),
            columnCount: columnCount,
            rowStarts: config.rowStarts
        )
        let cells = zip(placement.cells, options).map { place, option in
            Cell(
                row: place.row,
                column: place.column,
                span: place.span,
                alignment: option.alignment ?? config.alignment
            )
        }

        let maxHeight = sizeRange.max.height
        let parentHeight = maxHeight.isValidForSize ? maxHeight : ParentSize.undefinedDimension

        let fixedWidths: [CGFloat] = tracks.map {
            if case .fixed(let points) = $0 {
                points
            } else {
                0
            }
        }
        var widths: [CGFloat]
        if !tracks.contains(where: \.dependsOnGridWidth) {
            widths = fixedWidths
        } else if sizeRange.max.width.isValidForSize {
            widths = Self.resolve(tracks, width: sizeRange.max.width, spacing: columnSpacing)
        } else {
            widths = fixedWidths
            let intrinsicRange = SizeRange(uncheckedMin: .zero, max: CGSize(width: CGFloat.infinity, height: maxHeight))
            for (index, cell) in cells.enumerated() where cell.span == 1 && tracks[cell.column].dependsOnGridWidth {
                let size = children[index].measure(
                    sizeRange:
                    intrinsicRange,
                    parentSize: CGSize(width: ParentSize.undefinedDimension, height: parentHeight)
                ).size
                widths[cell.column] = max(widths[cell.column], size.width)
            }
            if sizeRange.min.width > widths.reduce(0, +) + totalColumnSpacing {
                widths = Self.resolve(tracks, width: sizeRange.min.width, spacing: columnSpacing)
            }
        }

        let columnX = Self.prefixOffsets(widths, spacing: columnSpacing)
        let contentWidth = widths.reduce(0, +) + totalColumnSpacing

        var cellWidths: [CGFloat] = []
        cellWidths.reserveCapacity(cells.count)
        var rowHeights = [CGFloat](repeating: 0, count: placement.rowCount)
        var sublayouts = zip(children, cells).map { child, cell -> ComputedLayout in
            let cellWidth = (cell.column..<(cell.column + cell.span)).reduce(columnSpacing * CGFloat(cell.span - 1)) {
                $0 + widths[$1]
            }
            cellWidths.append(cellWidth)
            let range = SizeRange(
                uncheckedMin: CGSize(width: cell.alignment.horizontal == .stretch ? cellWidth : 0, height: 0),
                max: CGSize(width: cellWidth, height: maxHeight)
            )
            let sublayout = child.measure(sizeRange: range, parentSize: CGSize(width: cellWidth, height: parentHeight))
            rowHeights[cell.row] = max(rowHeights[cell.row], sublayout.size.height)
            return sublayout
        }
        let rowY = Self.prefixOffsets(rowHeights, spacing: rowSpacing)
        let contentHeight = rowHeights.reduce(0, +) + rowSpacing * CGFloat(max(0, rowHeights.count - 1))

        for index in sublayouts.indices {
            let cell = cells[index]
            let cellWidth = cellWidths[index]
            let rowHeight = rowHeights[cell.row]
            var sublayout = sublayouts[index]
            if cell.alignment.vertical == .stretch, sublayout.size.height != rowHeight {
                let range = SizeRange(
                    uncheckedMin: CGSize(
                        width: cell.alignment.horizontal == .stretch ? cellWidth : 0,
                        height: rowHeight
                    ),
                    max: CGSize(width: cellWidth, height: rowHeight)
                )
                sublayout = children[index].measure(
                    sizeRange:
                    range,
                    parentSize: CGSize(width: cellWidth, height: rowHeight)
                )
            }
            sublayout.position = CGPoint(
                x: (columnX[cell.column] + (cellWidth - sublayout.size.width) * cell.alignment.horizontal.proportion)
                    .roundedToPixel(),
                y: (rowY[cell.row] + (rowHeight - sublayout.size.height) * cell.alignment.vertical.proportion)
                    .roundedToPixel()
            )
            sublayouts[index] = sublayout
        }

        return ComputedLayout(
            element: self,
            size: sizeRange.clamp(size: CGSize(width: contentWidth, height: contentHeight)),
            sublayouts: sublayouts
        )
    }
}
