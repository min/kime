import CoreGraphics
import KimeCore
@testable import KimeLayout
import KimeTestSupport
import Testing

// new: GridLayout (no upstream equivalent). Every expected frame below is worked out by hand from
// the rules documented on `GridLayout`; the arithmetic is in the comments.

/// The four cells used by the matrix: three columns, so `d` is alone on a ragged second row.
/// Row 0 is 30 tall (c), row 1 is 10 tall (d).
private func matrixCells() -> [TestNode] {
    [
        TestNode(.red, size: size(20, 10), name: "a"),
        TestNode(.green, size: size(30, 20), name: "b"),
        TestNode(.blue, size: size(10, 30), name: "c"),
        TestNode(.yellow, size: size(40, 10), name: "d"),
    ]
}

/// Lays `spec` out at @3x in a test host and returns its size and the frames of `nodes`.
func gridFrames(_ spec: any LayoutContainer, _ range: SizeRange, _ nodes: [TestNode]) -> (CGSize, [CGRect?]) {
    ScreenScale.withValue(3) {
        let layout = TestHost(spec: spec).measure(sizeRange: range)
        return (layout.size, nodes.map { layout.frame(element: $0) })
    }
}

struct GridMatrixCase: Sendable, CustomTestStringConvertible {
    let name: String
    let columns: [GridTrack]
    let rowSpacing: CGFloat
    let columnSpacing: CGFloat
    let alignment: LayoutAlignment
    let range: SizeRange
    let size: CGSize
    let frames: [CGRect]

    var testDescription: String {
        name
    }
}

private let inf = CGFloat.infinity
private func range(
    minW: CGFloat = 0,
    minH: CGFloat = 0,
    maxW: CGFloat = .infinity,
    maxH: CGFloat = .infinity
) -> SizeRange {
    SizeRange(min: size(minW, minH), max: size(maxW, maxH))
}

private let fixed: [GridTrack] = [.fixed(points: 50), .fixed(points: 40), .fixed(points: 60)]
private let flexible: [GridTrack] = [.flexible(), .flexible(weight: 2), .flexible()]
private let fractions: [GridTrack] = [.fraction(value: 0.25), .fraction(value: 0.5), .fraction(value: 0.25)]
private let mixed: [GridTrack] = [.fixed(points: 50), .flexible(), .fraction(value: 0.25)]

/// Track kinds × spacing × alignment × constrained sizes (bounded, unbounded, too small, minimum).
let gridMatrix: [GridMatrixCase] = [
    // Fixed: widths 50 40 60, x 0 50 90, content 150 × 40.
    GridMatrixCase(
        name: "fixed, no spacing, top-leading, bounded",
        columns: fixed,
        rowSpacing: 0,
        columnSpacing: 0,
        alignment: .topLeading,
        range: range(maxW: 220),
        size: size(150, 40),
        frames: [rect(0, 0, 20, 10), rect(50, 0, 30, 20), rect(90, 0, 10, 30), rect(0, 30, 40, 10)]
    ),
    // x 0 60 110, rows at 0 and 34; centred: a (50-20)/2, (30-10)/2 …
    GridMatrixCase(
        name: "fixed, spacing, center, bounded",
        columns: fixed,
        rowSpacing: 4,
        columnSpacing: 10,
        alignment: .center,
        range: range(maxW: 220),
        size: size(170, 44),
        frames: [rect(15, 10, 20, 10), rect(65, 5, 30, 20), rect(135, 0, 10, 30), rect(5, 34, 40, 10)]
    ),
    // Fixed tracks never shrink: content 150 overflows a 100 grid; stretch fills each cell.
    GridMatrixCase(
        name: "fixed, no spacing, stretch, too small",
        columns: fixed,
        rowSpacing: 0,
        columnSpacing: 0,
        alignment: .stretch,
        range: range(maxW: 100),
        size: size(100, 40),
        frames: [rect(0, 0, 50, 30), rect(50, 0, 40, 30), rect(90, 0, 60, 30), rect(0, 30, 50, 10)]
    ),
    // Flexible 1:2:1 of 220: 55 110 55, x 0 55 165.
    GridMatrixCase(
        name: "flexible, no spacing, top-leading, bounded",
        columns: flexible,
        rowSpacing: 0,
        columnSpacing: 0,
        alignment: .topLeading,
        range: range(maxW: 220),
        size: size(220, 40),
        frames: [rect(0, 0, 20, 10), rect(55, 0, 30, 20), rect(165, 0, 10, 30), rect(0, 30, 40, 10)]
    ),
    // 220 - 20 spacing = 200: 50 100 50, x 0 60 170; bottom-trailing.
    GridMatrixCase(
        name: "flexible, spacing, bottom-trailing, bounded",
        columns: flexible,
        rowSpacing: 4,
        columnSpacing: 10,
        alignment: .bottomTrailing,
        range: range(maxW: 220),
        size: size(220, 44),
        frames: [rect(30, 20, 20, 10), rect(130, 10, 30, 20), rect(210, 0, 10, 30), rect(10, 34, 40, 10)]
    ),
    // Unbounded: widest cell per column: 40 (d) 30 (b) 10 (c), x 0 40 70.
    GridMatrixCase(
        name: "flexible, no spacing, center, unbounded",
        columns: flexible,
        rowSpacing: 0,
        columnSpacing: 0,
        alignment: .center,
        range: range(),
        size: size(80, 40),
        frames: [rect(10, 10, 20, 10), rect(40, 5, 30, 20), rect(70, 0, 10, 30), rect(0, 30, 40, 10)]
    ),
    // Unbounded but minimum 300 > 80 + 20: resolved at 300: 280 by 1:2:1 = 70 140 70, x 0 80 230.
    GridMatrixCase(
        name: "flexible, spacing, top-leading, unbounded with minimum",
        columns: flexible,
        rowSpacing: 4,
        columnSpacing: 10,
        alignment: .topLeading,
        range: range(minW: 300),
        size: size(300, 44),
        frames: [rect(0, 0, 20, 10), rect(80, 0, 30, 20), rect(230, 0, 10, 30), rect(0, 34, 40, 10)]
    ),
    // 40 - 20 = 20 by 1:2:1 = 5 10 5, x 0 15 35; stretch clamps the cells to those widths.
    GridMatrixCase(
        name: "flexible, spacing, stretch, too small",
        columns: flexible,
        rowSpacing: 4,
        columnSpacing: 10,
        alignment: .stretch,
        range: range(maxW: 40),
        size: size(40, 44),
        frames: [rect(0, 0, 5, 30), rect(15, 0, 10, 30), rect(35, 0, 5, 30), rect(0, 34, 5, 10)]
    ),
    // Fractions of 200: 50 100 50, x 0 50 150.
    GridMatrixCase(
        name: "fraction, no spacing, center, bounded",
        columns: fractions,
        rowSpacing: 0,
        columnSpacing: 0,
        alignment: .center,
        range: range(maxW: 200),
        size: size(200, 40),
        frames: [rect(15, 10, 20, 10), rect(85, 5, 30, 20), rect(170, 0, 10, 30), rect(5, 30, 40, 10)]
    ),
    // Fractions of 220 - 20 = 200: 50 100 50, x 0 60 170.
    GridMatrixCase(
        name: "fraction, spacing, top-leading, bounded",
        columns: fractions,
        rowSpacing: 4,
        columnSpacing: 10,
        alignment: .topLeading,
        range: range(maxW: 220),
        size: size(220, 44),
        frames: [rect(0, 0, 20, 10), rect(60, 0, 30, 20), rect(170, 0, 10, 30), rect(0, 34, 40, 10)]
    ),
    // Unbounded fractions behave like flexible: 40 30 10.
    GridMatrixCase(
        name: "fraction, no spacing, stretch, unbounded",
        columns: fractions,
        rowSpacing: 0,
        columnSpacing: 0,
        alignment: .stretch,
        range: range(),
        size: size(80, 40),
        frames: [rect(0, 0, 40, 30), rect(40, 0, 30, 30), rect(70, 0, 10, 30), rect(0, 30, 40, 10)]
    ),
    // 200 available: fixed 50, fraction 50, flexible gets the remaining 100; x 0 60 170.
    GridMatrixCase(
        name: "mixed, spacing, center, bounded",
        columns: mixed,
        rowSpacing: 4,
        columnSpacing: 10,
        alignment: .center,
        range: range(maxW: 220),
        size: size(220, 44),
        frames: [rect(15, 10, 20, 10), rect(95, 5, 30, 20), rect(190, 0, 10, 30), rect(5, 34, 40, 10)]
    ),
    // 80: fixed 50, fraction 20, flexible 10 (b clamped to 10); x 0 50 60.
    GridMatrixCase(
        name: "mixed, no spacing, top-leading, narrow",
        columns: mixed,
        rowSpacing: 0,
        columnSpacing: 0,
        alignment: .topLeading,
        range: range(maxW: 80),
        size: size(80, 40),
        frames: [rect(0, 0, 20, 10), rect(50, 0, 10, 20), rect(60, 0, 10, 30), rect(0, 30, 40, 10)]
    ),
    // 60: fixed 50 + fraction 15 > 60, so flexible gets 0; content 65 overflows; x 0 50 50.
    GridMatrixCase(
        name: "mixed, no spacing, top-leading, too small",
        columns: mixed,
        rowSpacing: 0,
        columnSpacing: 0,
        alignment: .topLeading,
        range: range(maxW: 60),
        size: size(60, 40),
        frames: [rect(0, 0, 20, 10), rect(50, 0, 0, 20), rect(50, 0, 10, 30), rect(0, 30, 40, 10)]
    ),
    // Unbounded: fixed 50, flexible b 30, fraction c 10; x 0 50 80.
    GridMatrixCase(
        name: "mixed, no spacing, bottom-trailing, unbounded",
        columns: mixed,
        rowSpacing: 0,
        columnSpacing: 0,
        alignment: .bottomTrailing,
        range: range(),
        size: size(90, 40),
        frames: [rect(30, 20, 20, 10), rect(50, 10, 30, 20), rect(80, 0, 10, 30), rect(10, 30, 40, 10)]
    ),
    // Height too small: content 40 is clamped to 35; frames unchanged.
    GridMatrixCase(
        name: "fixed, no spacing, top-leading, height too small",
        columns: fixed,
        rowSpacing: 0,
        columnSpacing: 0,
        alignment: .topLeading,
        range: range(maxW: 220, maxH: 35),
        size: size(150, 35),
        frames: [rect(0, 0, 20, 10), rect(50, 0, 30, 20), rect(90, 0, 10, 30), rect(0, 30, 40, 10)]
    ),
    // Minimum height 100: the extra space is left below the last row.
    GridMatrixCase(
        name: "fixed, no spacing, top-leading, minimum height",
        columns: fixed,
        rowSpacing: 0,
        columnSpacing: 0,
        alignment: .topLeading,
        range: range(minH: 100, maxW: 220),
        size: size(150, 100),
        frames: [rect(0, 0, 20, 10), rect(50, 0, 30, 20), rect(90, 0, 10, 30), rect(0, 30, 40, 10)]
    ),
]

@Suite struct GridLayoutTests {
    // new: exact frames for track kinds × spacing × alignment × constrained sizes.
    @Test(arguments: gridMatrix) func matrix(_ testCase: GridMatrixCase) {
        let cells = matrixCells()
        let spec = GridLayout(
            columns: testCase.columns, rowSpacing: testCase.rowSpacing, columnSpacing: testCase.columnSpacing,
            alignment: testCase.alignment, children: cells
        )
        let (gridSize, frames) = gridFrames(spec, testCase.range, cells)
        #expect(gridSize == testCase.size)
        #expect(frames == testCase.frames.map(Optional.some))
    }

    // new: the builder form builds the same grid as the spec initialiser.
    @Test(arguments: gridMatrix) func matrixWithBuilder(_ testCase: GridMatrixCase) {
        let cells = matrixCells()
        let spec = GridLayout(
            columns: testCase.columns, rowSpacing: testCase.rowSpacing, columnSpacing: testCase.columnSpacing,
            alignment: testCase.alignment
        ) {
            CellRow { cells[0]; cells[1]; cells[2] }
            CellRow { cells[3] }
        }
        #expect(spec.rowStarts == [0, 3])
        let (gridSize, frames) = gridFrames(spec, testCase.range, cells)
        #expect(gridSize == testCase.size)
        #expect(frames == testCase.frames.map(Optional.some))
    }

    // new: an empty grid takes the minimum size and has no sublayouts.
    @Test func emptyGrid() {
        let spec = GridLayout(columns: [.flexible(), .fixed(points: 30)], rowSpacing: 5, columnSpacing: 5)
        let layout = spec.measure(sizeRange: range(minW: 10, minH: 20, maxW: 100, maxH: 100))
        #expect(layout.size == size(10, 20))
        #expect(layout.sublayouts.isEmpty)
        let built = GridLayout(columnCount: 3) {}
        #expect(built.children.isEmpty && built.rowStarts.isEmpty)
        #expect(built.measure(sizeRange: range(maxW: 100)).size == .zero)
    }

    // new: one flexible column: one cell per row, as wide as the grid.
    @Test func singleColumn() {
        let cells = matrixCells().prefix(3).map(\.self)
        let spec = GridLayout(columnCount: 1, rowSpacing: 5, alignment: .leading) { for cell in cells {
            cell
        } }
        let (gridSize, frames) = gridFrames(spec, range(maxW: 100), cells)
        // Rows 10, 20, 30 tall, 5 apart: y 0, 15, 40.
        #expect(gridSize == size(100, 70))
        #expect(frames == [rect(0, 0, 20, 10), rect(0, 15, 30, 20), rect(0, 40, 10, 30)])
    }

    // new: placement: loose cells wrap at the column count, rows begin new lines, spans wrap.
    @Test func placement() {
        func places(_ spans: [Int], _ columns: Int, _ starts: [Int] = []) -> [String] {
            GridLayout.place(spans: spans, columnCount: columns, rowStarts: starts).cells
                .map { "\($0.row),\($0.column),\($0.span)" }
        }
        #expect(places([1, 1, 1, 1, 1], 2) == ["0,0,1", "0,1,1", "1,0,1", "1,1,1", "2,0,1"])
        // A row start in the middle of a line begins a new one; at column 0 it changes nothing.
        #expect(places([1, 1, 1, 1], 3, [0, 1, 2]) == ["0,0,1", "1,0,1", "2,0,1", "2,1,1"])
        // A span that does not fit begins the next row; spans wider than the grid are clamped.
        #expect(places([2, 2, 5, 1], 3) == ["0,0,2", "1,0,2", "2,0,3", "3,0,1"])
        // Zero or negative spans count as one.
        #expect(places([0, -1], 2) == ["0,0,1", "0,1,1"])
        #expect(GridLayout.place(spans: [], columnCount: 2, rowStarts: []).rowCount == 0)
    }

    // new: CellRow and loose cells together, explicit rows shorter and longer than the column count.
    @Test func explicitRowsAndLooseCells() {
        let n = (0..<9).map { TestNode(.red, size: size(10, 10), name: "n\($0)") }
        let flag = true
        let spec = GridLayout(
            columns: [.fixed(points: 10), .fixed(points: 10), .fixed(points: 10)],
            spacing: 0,
            alignment: .topLeading
        ) {
            CellRow { n[0] } // row 0: one cell, rest empty
            n[1]; n[2]; n[3]; n[4] // loose: row 1 (3 cells) and row 2 (1 cell)
            CellRow { n[5]; n[6]; n[7]; n[8] } // begins row 3 and wraps to row 4
            if flag {
                CellRow {}
            } // empty rows contribute nothing
        }
        #expect(spec.rowStarts == [0, 1, 5])
        let (gridSize, frames) = gridFrames(spec, range(), n)
        #expect(gridSize == size(30, 50))
        #expect(frames == [
            rect(0, 0, 10, 10),
            rect(0, 10, 10, 10), rect(10, 10, 10, 10), rect(20, 10, 10, 10),
            rect(0, 20, 10, 10),
            rect(0, 30, 10, 10), rect(10, 30, 10, 10), rect(20, 30, 10, 10),
            rect(0, 40, 10, 10),
        ])
    }

    // new: the spec's explicit-rows initialiser.
    @Test func rowsInitialiser() {
        let n = (0..<3).map { TestNode(.red, size: size(10, 10), name: "n\($0)") }
        let spec = GridLayout(columns: [.fixed(points: 10), .fixed(points: 10)], rows: [[n[0]], [], [n[1], n[2]]])
        #expect(spec.rowStarts == [0, 1])
        #expect(spec.children.count == 3)
        let (_, frames) = gridFrames(spec, range(), n)
        #expect(frames == [rect(0, 0, 10, 10), rect(0, 10, 10, 10), rect(10, 10, 10, 10)])
    }

    // new: column spans, per-cell alignment overrides and stretch across spanned columns.
    @Test func spansAndOverrides() {
        let a = TestNode(.red, size: size(20, 10), name: "a").grid(columnSpan: 2).gridCell(alignment: .stretch)
        let b = TestNode(.green, size: size(20, 20), name: "b")
        let c = TestNode(.blue, size: size(20, 10), name: "c").grid(columnSpan: 3)
        let d = TestNode(.yellow, size: size(20, 10), name: "d").grid(columnSpan: 2)
            .gridCell(alignment: .bottomTrailing)
        let e = TestNode(.purple, size: size(10, 30), name: "e")
        let spec = GridLayout(
            columns: [.fixed(points: 50), .fixed(points: 50), .fixed(points: 50)],
            spacing: 10,
            alignment: .topLeading
        ) {
            a; b; c; d; e
        }
        let (gridSize, frames) = gridFrames(spec, range(), [a, b, c, d, e])
        // Rows: (a b) 20 tall, (c) 10, (d e) 30; y 0, 30, 50. a spans 50 + 10 + 50 = 110.
        #expect(gridSize == size(170, 80))
        #expect(frames == [
            rect(0, 0, 110, 20), // stretched over two columns and the row height
            rect(120, 0, 20, 20),
            rect(0, 30, 20, 10), // spans all three, top-leading
            rect(90, 70, 20, 10), // bottom-trailing in a 110 × 30 cell at (0, 50)
            rect(120, 50, 10, 30),
        ])
        #expect(a.style.gridCell == GridCellOptions(alignment: .stretch, columnSpan: 2))
        #expect(TestNode(.red).grid(columnSpan: 0).style.gridCell.columnSpan == 1)
    }

    // new: vertical stretch remeasures at the row height; horizontal stretch alone does not.
    @Test func perAxisStretch() {
        let tall = TestNode(.red, size: size(10, 40), name: "tall")
        let wide = TestNode(.green, size: size(10, 10), name: "wide").gridCell(alignment: LayoutAlignment(
            horizontal: .stretch,
            vertical: .top
        ))
        let high = TestNode(.blue, size: size(10, 10), name: "high").gridCell(alignment: LayoutAlignment(
            horizontal: .trailing,
            vertical: .stretch
        ))
        let spec = GridLayout(
            columns: [.fixed(points: 30), .fixed(points: 30), .fixed(points: 30)],
            alignment: .center
        ) { tall; wide; high }
        let (_, frames) = gridFrames(spec, range(), [tall, wide, high])
        #expect(frames == [rect(10, 0, 10, 40), rect(30, 0, 30, 10), rect(80, 0, 10, 40)])
    }

    // new: right-to-left. Like StackLayout (and Texture), the grid does not mirror: positions are
    // physical, so a right-to-left trait collection gives the left-to-right frames, as a Row does.
    @Test func rightToLeftDoesNotMirrorLikeStacks() {
        var rtl = TraitCollection.default
        rtl.layoutDirection = .rightToLeft
        func frames(_ traits: TraitCollection) -> ([CGRect?], [CGRect?]) {
            let cells = matrixCells()
            let grid = GridLayout(
                columns: flexible,
                rowSpacing: 4,
                columnSpacing: 10,
                alignment: .leading,
                children: cells
            )
            let gridHost = TestHost(spec: grid)
            gridHost.traitCollection = traits
            let rowCells = matrixCells()
            let row = Row(spacing: 10) { for cell in rowCells {
                cell
            } }
            let rowHost = TestHost(spec: row)
            rowHost.traitCollection = traits
            return ScreenScale.withValue(3) {
                let gridLayout = gridHost.measure(sizeRange: range(maxW: 220))
                let rowLayout = rowHost.measure(sizeRange: range(maxW: 220))
                return (cells.map { gridLayout.frame(element: $0) }, rowCells.map { rowLayout.frame(element: $0) })
            }
        }
        let ltr = frames(.default)
        let mirrored = frames(rtl)
        #expect(mirrored.0 == ltr.0)
        #expect(mirrored.1 == ltr.1)
        #expect(ltr.0.first == rect(0, 10, 20, 10))
    }

    // new: a grid nested in a grid cell resolves its flexible tracks against the cell's width.
    @Test func nestedGrids() {
        let a = TestNode(.red, size: size(10, 10), name: "a")
        let b = TestNode(.green, size: size(10, 10), name: "b")
        let c = TestNode(.blue, size: size(10, 20), name: "c")
        let d = TestNode(.yellow, size: size(30, 30), name: "d")
        let spec = GridLayout(columns: [.flexible(), .flexible()], spacing: 20, alignment: .topLeading) {
            GridLayout(columnCount: 3, alignment: .center) { a; b; c }
            d
        }
        let (gridSize, frames) = gridFrames(spec, range(maxW: 220), [a, b, c, d])
        // Outer: (220 - 20) / 2 = 100 per column, x 0 and 120. Inner grid in [0, 100]: 3 columns of
        // 100 / 3; its row is 20 tall (c). The outer row is 30 tall (d).
        let third: CGFloat = 100.0 / 3
        #expect(gridSize == size(220, 30))
        #expect(frames == [
            rect(((third - 10) / 2).roundedToPixel(scale: 3), 5, 10, 10),
            rect((third + (third - 10) / 2).roundedToPixel(scale: 3), 5, 10, 10),
            rect((2 * third + (third - 10) / 2).roundedToPixel(scale: 3), 0, 10, 20),
            rect(120, 0, 30, 30),
        ])
    }

    // new: a grid inside a Column, grown by flexGrow to fill the column's minimum height.
    @Test func gridInColumnWithFlex() {
        let header = TestNode(.red, size: size(50, 20), name: "header")
        let footer = TestNode(.blue, size: size(50, 20), name: "footer")
        let cells = (0..<4).map { TestNode(.green, size: size(10, 10), name: "cell\($0)") }
        let spec = Column(alignment: .leading) {
            header
            GridLayout(columnCount: 2, spacing: 10, alignment: .topLeading) { for cell in cells {
                cell
            } }
            .flex(grow: 1)
            footer
        }
        let (columnSize, frames) = gridFrames(
            spec,
            range(minW: 200, minH: 300, maxW: 200, maxH: 300),
            cells + [header, footer]
        )
        // The grid grows to 300 - 40 = 260 and keeps its rows at the top: columns (200 - 10) / 2 = 95.
        #expect(columnSize == size(200, 300))
        #expect(frames == [
            rect(0, 20, 10, 10), rect(105, 20, 10, 10),
            rect(0, 40, 10, 10), rect(105, 40, 10, 10),
            rect(0, 0, 50, 20), rect(0, 280, 50, 20),
        ])
    }

    // new: a grid of three flexible columns lays out exactly like the equivalent nest of stacks
    // (the comparison LayoutBuilderBenchmarkTests times).
    @Test func gridMatchesTheEquivalentStackNest() {
        let grid = gridFrames(
            GridBenchmarkFixture.grid(LeafBag(sizes: GridBenchmarkFixture.sizes)),
            GridBenchmarkFixture.range,
            []
        )
        let gridLeaves = ScreenScale.withValue(3) { leafFrames(
            GridBenchmarkFixture.grid(LeafBag(sizes: GridBenchmarkFixture.sizes)),
            in: GridBenchmarkFixture.range
        ) }
        let stackLeaves = ScreenScale.withValue(3) { leafFrames(
            GridBenchmarkFixture.stacks(LeafBag(sizes: GridBenchmarkFixture.sizes)),
            in: GridBenchmarkFixture.range
        ) }
        #expect(grid.0 == stackLeaves.0)
        #expect(gridLeaves.0 == stackLeaves.0)
        /// -0.0 (from the flattened layout's ceil) and 0.0 are the same position.
        func normalized(_ frames: [String]) -> [String] {
            frames
                .map { $0.replacingOccurrences(of: "-0.0", with: "0.0") }.sorted()
        }
        #expect(normalized(gridLeaves.1) == normalized(stackLeaves.1))
        #expect(gridLeaves.1.count == 12)
    }

    // new: the spec's configuration accessors.
    @Test func configuration() {
        let spec = GridLayout(columns: [.fixed(points: 1)])
        spec.columns = [.flexible(weight: 2), .fraction(value: 0.5)]
        spec.rowSpacing = 3
        spec.columnSpacing = 4
        spec.alignment = .bottom
        spec.rowStarts = [4, 2]
        #expect(spec.columns == [.flexible(weight: 2), .fraction(value: 0.5)])
        #expect(spec.rowSpacing == 3 && spec.columnSpacing == 4)
        #expect(spec.alignment == .bottom)
        #expect(spec.rowStarts == [2, 4])
        #expect(spec.columns.map(\.description) == ["2.0fr", "50.0%"])
        #expect(GridLayout(columnCount: 0) {}.columns == [.flexible()])
        let spaced = GridLayout(columnCount: 2, spacing: 5, columnSpacing: 7) {}
        #expect(spaced.rowSpacing == 5 && spaced.columnSpacing == 7)
    }

    // new: grids are measured off the main thread and concurrently.
    @Test func concurrentMeasurement() async {
        await withTaskGroup(of: CGSize.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    let cells = matrixCells()
                    let spec = GridLayout(
                        columns: flexible,
                        rowSpacing: 4,
                        columnSpacing: 10,
                        alignment: .center,
                        children: cells
                    )
                    return gridFrames(spec, range(maxW: 220), cells).0
                }
            }
            for await size in group {
                #expect(size == CGSize(width: 220, height: 44))
            }
        }
    }
}

/// The grid of the micro-benchmark and its hand-built equivalent: three equal columns of 121 points
/// (375 - 2 × 6 spacing = 363 = 3 × 121) with twelve cells of varied sizes, centred.
enum GridBenchmarkFixture {
    static let range = SizeRange(min: CGSize(width: 375, height: 0), max: CGSize(width: 375, height: CGFloat.infinity))
    static let names = (0..<12).map { "cell\($0)" }
    static let sizes: [String: CGSize] = Dictionary(uniqueKeysWithValues: names.enumerated().map {
        ($1, CGSize(width: 40 + CGFloat($0 % 4) * 20, height: 30 + CGFloat($0 % 3) * 10))
    })

    static func grid(_ n: LeafBag) -> GridLayout {
        GridLayout(columnCount: 3, spacing: 6) {
            for name in names {
                n[name]
            }
        }
    }

    /// A column of rows; each cell is centred in a flexible wrapper of basis 0, so that the three
    /// wrappers share the row's width equally and stretch to its height.
    static func stacks(_ n: LeafBag) -> StackLayout {
        var rows: [any LayoutElement] = []
        for row in 0..<4 {
            let cells: [any LayoutElement] = (0..<3).map { column in
                let center = CenterLayout(
                    centeringOptions: .xy,
                    sizingOptions: [],
                    child: n[names[row * 3 + column]]
                )
                center.style.flexGrow = 1
                center.style.flexShrink = 1
                center.style.flexBasis = Dimension(points: 0)
                return center
            }
            rows.append(StackLayout(direction: .horizontal, spacing: 6, alignItems: .stretch, children: cells))
        }
        return StackLayout(direction: .vertical, spacing: 6, alignItems: .stretch, children: rows)
    }
}
