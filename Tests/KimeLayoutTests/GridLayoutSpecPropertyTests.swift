import CoreGraphics
import KimeCore
@testable import KimeLayout
import KimeTestSupport
import Testing

// new: GridLayout against a brute-force reference written from its documentation, over random
// grids (tracks, spacing, alignment, overrides, spans, explicit row starts, constrained sizes).
//
// The reference shares no code with the spec: it places cells by filling an occupancy matrix one
// cell at a time, measures the TestNode leaves with the leaf rule written out per axis (a fixed-size
// leaf takes its size when the range allows it, otherwise the nearest end of the range), and then
// applies the documented track, row, alignment and size rules.

/// SplitMix64, so that a failure is reproducible from its seed.
private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private struct RandomCell {
    var size: CGSize
    var span: Int
    var alignment: LayoutAlignment?
}

private struct RandomGrid: CustomStringConvertible {
    var tracks: [GridTrack]
    var rowSpacing: CGFloat
    var columnSpacing: CGFloat
    var alignment: LayoutAlignment
    var cells: [RandomCell]
    var rowStarts: [Int]
    var range: SizeRange

    var description: String {
        "tracks \(tracks) spacing \(rowSpacing)/\(columnSpacing) alignment \(alignment) rowStarts \(rowStarts) range \(range)\n"
            + cells.enumerated().map { "  \($0): \($1.size) span \($1.span) \($1.alignment.map(\.description) ?? "-")" }
            .joined(separator: "\n")
    }
}

private enum Reference {
    static let scale: CGFloat = 3

    /// The leaf rule per axis: `value` if the range allows it, else the nearest end.
    static func fit(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat {
        if value < low {
            return low
        }
        if value > high {
            return high
        }
        return value
    }

    static func measure(
        _ size: CGSize,
        minWidth: CGFloat,
        maxWidth: CGFloat,
        minHeight: CGFloat,
        maxHeight: CGFloat
    ) -> CGSize {
        CGSize(
            width: fit(size.width, minWidth, maxWidth).ceiledToPixel(scale: scale),
            height: fit(size.height, minHeight, maxHeight).ceiledToPixel(scale: scale)
        )
    }

    /// Bounded track resolution for a grid `width` wide.
    static func trackWidths(_ tracks: [GridTrack], width: CGFloat, spacing: CGFloat) -> [CGFloat] {
        let available = max(0, width - spacing * CGFloat(tracks.count - 1))
        var fixedTotal: CGFloat = 0
        var fractionTotal: CGFloat = 0
        var weightTotal: CGFloat = 0
        for track in tracks {
            if case .fixed(points: let p) = track {
                fixedTotal += p
            }
            if case .fraction(value: let f) = track {
                fractionTotal += f * available
            }
            if case .flexible(let w) = track {
                weightTotal += w
            }
        }
        let leftover = max(0, available - fixedTotal - fractionTotal)
        var widths: [CGFloat] = []
        for track in tracks {
            switch track {
            case .fixed(points: let p): widths.append(p)
            case .fraction(value: let f): widths.append(f * available)
            case .flexible(let w): widths.append(weightTotal > 0 ? leftover * w / weightTotal : 0)
            }
        }
        return widths
    }

    static func layout(_ grid: RandomGrid) -> (CGSize, [CGRect]) {
        let columnCount = grid.tracks.count
        let range = grid.range
        let boundedWidth = range.max.width < 10_000_000
        let maxHeight = range.max.height

        // Placement in an occupancy matrix, row-major, never filling a gap behind the cursor.
        var occupied: [[Bool]] = [Array(repeating: false, count: columnCount)]
        var cursorRow = 0
        var cursorColumn = 0
        var places: [(row: Int, column: Int, span: Int)] = []
        for (index, cell) in grid.cells.enumerated() {
            let span = Swift.min(Swift.max(cell.span, 1), columnCount)
            let rowIsUsed = occupied[cursorRow].contains(true)
            if (grid.rowStarts.contains(index) && rowIsUsed) || cursorColumn + span > columnCount {
                occupied.append(Array(repeating: false, count: columnCount))
                cursorRow += 1
                cursorColumn = 0
            }
            for column in cursorColumn..<(cursorColumn + span) {
                occupied[cursorRow][column] = true
            }
            places.append((cursorRow, cursorColumn, span))
            cursorColumn += span
        }
        let rowCount = grid.cells.isEmpty ? 0 : cursorRow + 1

        // Tracks.
        let allFixed = grid.tracks.allSatisfy {
            if case .fixed = $0 {
                true
            } else {
                false
            }
        }
        var widths: [CGFloat]
        if allFixed {
            widths = grid.tracks.map {
                if case .fixed(points: let p) = $0 {
                    p
                } else {
                    -1
                }
            }
        } else if boundedWidth {
            widths = trackWidths(grid.tracks, width: range.max.width, spacing: grid.columnSpacing)
        } else {
            widths = []
            for (column, track) in grid.tracks.enumerated() {
                if case .fixed(points: let p) = track {
                    widths.append(p)
                    continue
                }
                var widest: CGFloat = 0
                for (index, place) in places.enumerated() where place.column == column && place.span == 1 {
                    let size = measure(
                        grid.cells[index].size,
                        minWidth: 0,
                        maxWidth: .infinity,
                        minHeight: 0,
                        maxHeight: maxHeight
                    )
                    widest = Swift.max(widest, size.width)
                }
                widths.append(widest)
            }
            let natural = widths.reduce(0, +) + grid.columnSpacing * CGFloat(columnCount - 1)
            if range.min.width > natural {
                widths = trackWidths(grid.tracks, width: range.min.width, spacing: grid.columnSpacing)
            }
        }
        func columnOrigin(_ column: Int) -> CGFloat {
            widths.prefix(column).reduce(0, +) + grid.columnSpacing * CGFloat(column)
        }
        func cellWidth(_ place: (row: Int, column: Int, span: Int)) -> CGFloat {
            widths[place.column..<(place.column + place.span)].reduce(0, +) + grid
                .columnSpacing * CGFloat(place.span - 1)
        }

        // Cells and rows.
        var sizes: [CGSize] = []
        var rowHeights = Array(repeating: CGFloat(0), count: rowCount)
        for (index, place) in places.enumerated() {
            let alignment = grid.cells[index].alignment ?? grid.alignment
            let width = cellWidth(place)
            let size = measure(
                grid.cells[index].size, minWidth: alignment.horizontal == .stretch ? width : 0, maxWidth: width,
                minHeight: 0, maxHeight: maxHeight
            )
            sizes.append(size)
            rowHeights[place.row] = Swift.max(rowHeights[place.row], size.height)
        }
        var frames: [CGRect] = []
        for (index, place) in places.enumerated() {
            let alignment = grid.cells[index].alignment ?? grid.alignment
            let width = cellWidth(place)
            let height = rowHeights[place.row]
            var size = sizes[index]
            if alignment.vertical == .stretch {
                size = measure(
                    grid.cells[index].size, minWidth: alignment.horizontal == .stretch ? width : 0, maxWidth: width,
                    minHeight: height, maxHeight: height
                )
            }
            let rowOrigin = rowHeights.prefix(place.row).reduce(0, +) + grid.rowSpacing * CGFloat(place.row)
            let horizontalShare: CGFloat = switch alignment.horizontal {
            case .leading, .stretch: 0
            case .center: 0.5
            case .trailing: 1
            }
            let verticalShare: CGFloat = switch alignment.vertical {
            case .top, .stretch: 0
            case .center: 0.5
            case .bottom: 1
            }
            let x = (columnOrigin(place.column) + (width - size.width) * horizontalShare).roundedToPixel(scale: scale)
            let y = (rowOrigin + (height - size.height) * verticalShare).roundedToPixel(scale: scale)
            frames.append(CGRect(
                x: x.ceiledToPixel(scale: scale),
                y: y.ceiledToPixel(scale: scale),
                width: size.width,
                height: size.height
            ))
        }
        let contentWidth = widths.reduce(0, +) + grid.columnSpacing * CGFloat(columnCount - 1)
        let contentHeight = rowHeights.reduce(0, +) + grid.rowSpacing * CGFloat(Swift.max(0, rowCount - 1))
        let gridSize = grid.cells.isEmpty ? range.min : CGSize(
            width: Swift.max(range.min.width, Swift.min(range.max.width, contentWidth)),
            height: Swift.max(range.min.height, Swift.min(range.max.height, contentHeight))
        )
        return (gridSize.ceiledToPixel(scale: scale), frames)
    }
}

private extension CGSize {
    func ceiledToPixel(scale: CGFloat) -> CGSize {
        CGSize(width: width.ceiledToPixel(scale: scale), height: height.ceiledToPixel(scale: scale))
    }
}

private func randomGrid(_ rng: inout SeededGenerator) -> RandomGrid {
    let columnCount = Int.random(in: 1...4, using: &rng)
    let tracks: [GridTrack] = (0..<columnCount).map { _ in
        switch Int.random(in: 0..<3, using: &rng) {
        case 0: .fixed(points: CGFloat(Int.random(in: 0...80, using: &rng)))
        case 1: .flexible(weight: CGFloat(Int.random(in: 1...3, using: &rng)))
        default: .fraction(value: CGFloat(Int.random(in: 0...4, using: &rng)) / 8)
        }
    }
    let horizontal: [LayoutAlignment.Horizontal] = [.leading, .center, .trailing, .stretch]
    let vertical: [LayoutAlignment.Vertical] = [.top, .center, .bottom, .stretch]
    func alignment(_ rng: inout SeededGenerator) -> LayoutAlignment {
        LayoutAlignment(
            horizontal: horizontal.randomElement(using: &rng)!,
            vertical: vertical.randomElement(using: &rng)!
        )
    }
    let cellCount = Int.random(in: 0...10, using: &rng)
    let cells = (0..<cellCount).map { _ in
        RandomCell(
            size: CGSize(width: Int.random(in: 0...90, using: &rng), height: Int.random(in: 0...60, using: &rng)),
            span: Int.random(in: 0..<5, using: &rng) == 0 ? Int.random(in: 2...5, using: &rng) : 1,
            alignment: Int.random(in: 0..<3, using: &rng) == 0 ? alignment(&rng) : nil
        )
    }
    let rowStarts = cellCount == 0 ? [] : (0..<cellCount).filter { _ in Int.random(in: 0..<4, using: &rng) == 0 }
    let maxWidth: CGFloat = Bool.random(using: &rng) ? CGFloat(Int.random(in: 0...320, using: &rng)) : .infinity
    let minWidth: CGFloat = Int.random(in: 0..<3, using: &rng) == 0
        ? CGFloat(Int.random(in: 0...Int(min(maxWidth, 320)), using: &rng)) : 0
    let maxHeight: CGFloat = Int
        .random(in: 0..<4, using: &rng) == 0 ? CGFloat(Int.random(in: 0...200, using: &rng)) : .infinity
    let minHeight: CGFloat = Int.random(in: 0..<4, using: &rng) == 0 ? CGFloat(Int.random(
        in: 0...Int(min(maxHeight, 200)),
        using: &rng
    )) : 0
    return RandomGrid(
        tracks: tracks,
        rowSpacing: CGFloat(Int.random(in: 0...12, using: &rng)),
        columnSpacing: CGFloat(Int.random(in: 0...12, using: &rng)),
        alignment: alignment(&rng),
        cells: cells,
        rowStarts: rowStarts,
        range: SizeRange(
            min: CGSize(width: minWidth, height: minHeight),
            max: CGSize(width: maxWidth, height: maxHeight)
        )
    )
}

@Suite struct GridLayoutPropertyTests {
    // new: 600 random grids match the reference exactly (to 1e-6 pt).
    @Test(arguments: 0..<6) func matchesReference(_ batch: Int) {
        var rng = SeededGenerator(state: 0x6B69_6D65 &+ UInt64(batch))
        for iteration in 0..<100 {
            let grid = randomGrid(&rng)
            let nodes = grid.cells.enumerated().map { index, cell -> TestNode in
                let node = TestNode(.red, size: cell.size, name: "c\(index)")
                if let alignment = cell.alignment {
                    node.gridCell(alignment: alignment)
                }
                if cell.span != 1 {
                    node.grid(columnSpan: cell.span)
                }
                return node
            }
            let spec = GridLayout(
                columns: grid.tracks, rowSpacing: grid.rowSpacing, columnSpacing: grid.columnSpacing,
                alignment: grid.alignment, children: nodes, rowStarts: grid.rowStarts
            )
            let (actualSize, actualFrames) = gridFrames(spec, grid.range, nodes)
            let (expectedSize, expectedFrames) = Reference.layout(grid)
            let framesMatch = actualFrames.count == expectedFrames.count
                && zip(actualFrames, expectedFrames).allSatisfy { actual, expected in
                    guard let actual else { return false }
                    return abs(actual.minX - expected.minX) < 1e-6 && abs(actual.minY - expected.minY) < 1e-6
                        && abs(actual.width - expected.width) < 1e-6 && abs(actual.height - expected.height) < 1e-6
                }
            let sizeMatches = abs(actualSize.width - expectedSize.width) < 1e-6 &&
                abs(actualSize.height - expectedSize.height) < 1e-6
            #expect(
                sizeMatches && framesMatch,
                "batch \(batch) iteration \(iteration)\n\(grid)\nexpected \(expectedSize) \(expectedFrames)\nactual \(actualSize) \(actualFrames)"
            )
            if !(sizeMatches && framesMatch) {
                return
            }
        }
    }
}
