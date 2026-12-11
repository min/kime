import CoreGraphics
import KimeCore
@testable import KimeLayout
import KimeTestSupport
import Testing

// new: pixel-free snapshot fixtures for the new specs, in the style of the translated layout-spec
// snapshot suites: a background node behind the spec in a test host at @3x, and the host size plus
// every subnode's frame compared with a recorded frame tree. There is no upstream reference image
// for these specs, so the fixture is the text below, worked out by hand from the documented rules
// (the arithmetic is in the comments).

private let suite = "GridLayoutSnapshotTests"

/// Lays `spec` out over a white background and returns the frame tree's text.
private func frameTree(
    _ spec: any LayoutContainer,
    _ range: SizeRange,
    _ subnodes: [TestNode],
    test: String
) -> String {
    let background = TestNode(.white, name: "background")
    let tree = ScreenScale.withValue(3) {
        LayoutSnapshot.layout(
            BackgroundLayout(child: spec, background: background), sizeRange: range,
            subnodes: [background] + subnodes, reference: SnapshotReference(suite: suite, test: test)
        )
    }
    // The flattened layout ceils 0 to -0.0 (`ceiledToPixel` subtracts an ulp); -0.0 == 0.0 as a
    // value, so the text spells both the same.
    return tree.description.replacingOccurrences(of: "-0.0", with: "0.0")
}

@Suite struct GridLayoutSnapshotTests {
    // new: a form: a fixed label column and a flexible field column, a stretched field and a
    // full-width row.
    @Test func form() {
        let label1 = TestNode(.red, size: size(40, 20), name: "label1")
        let field1 = TestNode(.green, size: size(100, 30), name: "field1")
        let label2 = TestNode(.red, size: size(50, 20), name: "label2")
        let field2 = TestNode(.blue, name: "field2")
        let notes = TestNode(.yellow, size: size(120, 40), name: "notes")
        let spec = GridLayout(columns: [.fixed(points: 60), .flexible()], spacing: 8, alignment: .leading) {
            CellRow { label1; field1 }
            CellRow { label2; field2.gridCell(alignment: .stretch) }
            notes.grid(columnSpan: 2)
        }
        // Columns 60 and 240 - 8 - 60 = 172, at x 0 and 68. Rows 30, 20 (label2; field2 stretches
        // to it) and 40, at y 0, 38 and 66.
        #expect(frameTree(
            spec,
            SizeRange(min: .zero, max: size(240, .infinity)),
            [label1, field1, label2, field2, notes],
            test: "testForm"
        ) == """
        GridLayoutSnapshotTests/testForm size=(240.0, 106.0)
          background: (0.0, 0.0, 240.0, 106.0)
          label1: (0.0, 5.0, 40.0, 20.0)
          field1: (68.0, 0.0, 100.0, 30.0)
          label2: (0.0, 38.0, 50.0, 20.0)
          field2: (68.0, 38.0, 172.0, 20.0)
          notes: (0.0, 66.0, 120.0, 40.0)
        """)
    }

    // new: a photo grid: three equal columns, square cells, a ragged last row.
    @Test func photoGrid() {
        let photos = (0..<5).map { TestNode(.green, name: "photo\($0)") }
        let spec = GridLayout(columnCount: 3, spacing: 2, alignment: .stretch) {
            for photo in photos {
                photo.ratio(heightOverWidth: 1)
            }
        }
        // (322 - 2 × 2) / 3 = 106 per column, at x 0, 108, 216; rows 106 tall at y 0 and 108.
        #expect(frameTree(spec, SizeRange(min: .zero, max: size(322, .infinity)), photos, test: "testPhotoGrid") == """
        GridLayoutSnapshotTests/testPhotoGrid size=(322.0, 214.0)
          background: (0.0, 0.0, 322.0, 214.0)
          photo0: (0.0, 0.0, 106.0, 106.0)
          photo1: (108.0, 0.0, 106.0, 106.0)
          photo2: (216.0, 0.0, 106.0, 106.0)
          photo3: (0.0, 108.0, 106.0, 106.0)
          photo4: (108.0, 108.0, 106.0, 106.0)
        """)
    }

    // new: a badge pinned to the bottom-right corner of a photo with Layers(alignment:).
    @Test func badgedPhoto() {
        let photo = TestNode(.green, size: size(80, 60), name: "photo")
        let badge = TestNode(.red, size: size(16, 16), name: "badge")
        let spec = Layers(alignment: .bottomTrailing) { photo; badge }
        // The container is the photo's 80 × 60; the badge sits at (80 - 16, 60 - 16).
        #expect(frameTree(spec, SizeRange(min: .zero, max: size(300, 300)), [photo, badge], test: "testBadgedPhoto") ==
            """
            GridLayoutSnapshotTests/testBadgedPhoto size=(80.0, 60.0)
              background: (0.0, 0.0, 80.0, 60.0)
              photo: (0.0, 0.0, 80.0, 60.0)
              badge: (64.0, 44.0, 16.0, 16.0)
            """)
    }
}
