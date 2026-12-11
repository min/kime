import CoreGraphics
@testable import KimeLayout
import KimeTestSupport
import Testing

@Suite struct RatioLayoutSnapshotTests {
    static let suite = "ASRatioLayoutSpecSnapshotTests"
    static let kFixedSize = SizeRange(min: size(0, 0), max: size(100, 100))

    private func expectRatioLayout(
        ratio: CGFloat, childSize: CGSize, identifier: String, expected: CGSize,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let subnode = TestNode(.green, size: childSize)
        let layoutSpec = RatioLayout(ratio: ratio, child: subnode)
        expectSnapshotLayout(
            layoutSpec, sizeRange: Self.kFixedSize, subnodes: [subnode],
            reference: SnapshotReference(suite: Self.suite, test: "testRatioLayout", identifier: identifier),
            size: expected,
            frames: ["green": CGRect(origin: .zero, size: expected)],
            sourceLocation: sourceLocation
        )
    }

    // upstream: ASRatioLayoutSnapshotTests.testRatioLayout
    @Test func ratioLayout() {
        expectRatioLayout(ratio: 0.5, childSize: size(100, 100), identifier: "HalfRatio", expected: size(100, 50))
        expectRatioLayout(ratio: 2.0, childSize: size(100, 100), identifier: "DoubleRatio", expected: size(50, 100))
        // 100 / 7 = 14.29, floored to the pixel grid at @3x: 42 px = 14 pt.
        expectRatioLayout(ratio: 7.0, childSize: size(100, 100), identifier: "SevenTimesRatio", expected: size(14, 100))
        expectRatioLayout(
            ratio: 10.0, childSize: size(20, 200), identifier: "TenTimesRatioWithItemTooBig", expected: size(10, 100)
        )
    }
}
