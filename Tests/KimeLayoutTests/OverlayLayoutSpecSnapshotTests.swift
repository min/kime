import CoreGraphics
@testable import KimeLayout
import KimeTestSupport
import Testing

@Suite struct OverlayLayoutSnapshotTests {
    static let suite = "ASOverlayLayoutSpecSnapshotTests"
    static let kSize = SizeRange(min: size(320, 320), max: size(320, 320))

    // upstream: ASOverlayLayoutSnapshotTests.testOverlay
    @Test func overlay() {
        let backgroundNode = TestNode(.blue)
        let foregroundNode = TestNode(.black, size: size(20, 20))

        let layoutSpec = OverlayLayout(
            child: backgroundNode,
            overlay: CenterLayout(centeringOptions: .xy, sizingOptions: [], child: foregroundNode)
        )

        // Image: blue 320x320 with the black 20x20 square at (150, 150) on top of it.
        expectSnapshotLayout(
            layoutSpec, sizeRange: Self.kSize, subnodes: [backgroundNode, foregroundNode],
            reference: SnapshotReference(suite: Self.suite, test: "testOverlay"),
            size: size(320, 320),
            frames: [
                "blue": rect(0, 0, 320, 320),
                "black": rect(150, 150, 20, 20),
            ]
        )
    }
}
