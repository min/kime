import CoreGraphics
@testable import KimeLayout
import KimeTestSupport
import Testing

@Suite struct CenterLayoutSnapshotTests {
    static let suite = "ASCenterLayoutSpecSnapshotTests"
    static let kSize = SizeRange(min: size(100, 120), max: size(320, 160))

    /// Upstream `suffixForCenteringOptions`; the empty suffix names the image after the test alone.
    private static func suffix(
        _ centering: CenterLayout.CenteringOptions,
        _ sizing: CenterLayout.SizingOptions
    ) -> String {
        var suffix = ""
        if centering.contains(.x) {
            suffix += "CenteringX"
        }
        if centering.contains(.y) {
            suffix += "CenteringY"
        }
        if sizing.contains(.minimumX) {
            suffix += "SizingMinimumX"
        }
        if sizing.contains(.minimumY) {
            suffix += "SizingMinimumY"
        }
        return suffix
    }

    /// Upstream `testWithCenteringOptions:sizingOptions:`: a red background behind a center spec
    /// holding a green 70x100 node.
    private func expectCentering(
        _ centering: CenterLayout.CenteringOptions, sizing: CenterLayout.SizingOptions, test: String,
        size expectedSize: CGSize, red: CGRect, green: CGRect, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let backgroundNode = TestNode(.red)
        let foregroundNode = TestNode(.green, size: size(70, 100))
        let layoutSpec = BackgroundLayout(
            child: CenterLayout(centeringOptions: centering, sizingOptions: sizing, child: foregroundNode),
            background: backgroundNode
        )
        expectSnapshotLayout(
            layoutSpec, sizeRange: Self.kSize, subnodes: [backgroundNode, foregroundNode],
            reference: SnapshotReference(suite: Self.suite, test: test, identifier: Self.suffix(centering, sizing)),
            size: expectedSize,
            frames: ["red": red, "green": green],
            sourceLocation: sourceLocation
        )
    }

    // upstream: ASCenterLayoutSnapshotTests.testWithOptions
    @Test func withOptions() {
        // Not centering: the child gets the minimum size {100, 120} (its 70x100 does not intersect the range).
        expectCentering(
            [],
            sizing: [],
            test: "testWithOptions",
            size: size(320, 160),
            red: rect(0, 0, 320, 160),
            green: rect(0, 0, 100, 120)
        )
        expectCentering(
            .xy,
            sizing: [],
            test: "testWithOptions",
            size: size(320, 160),
            red: rect(0, 0, 320, 160),
            green: rect(125, 30, 70, 100)
        )
        // Centering on X only: the minimum height (120) still applies to the child.
        expectCentering(
            .x,
            sizing: [],
            test: "testWithOptions",
            size: size(320, 160),
            red: rect(0, 0, 320, 160),
            green: rect(125, 0, 70, 120)
        )
        expectCentering(
            .y,
            sizing: [],
            test: "testWithOptions",
            size: size(320, 160),
            red: rect(0, 0, 320, 160),
            green: rect(0, 30, 100, 100)
        )
    }

    // upstream: ASCenterLayoutSnapshotTests.testWithSizingOptions
    @Test func withSizingOptions() {
        expectCentering(
            [],
            sizing: [],
            test: "testWithSizingOptions",
            size: size(320, 160),
            red: rect(0, 0, 320, 160),
            green: rect(0, 0, 100, 120)
        )
        expectCentering(
            [],
            sizing: .minimumX,
            test: "testWithSizingOptions",
            size: size(100, 160),
            red: rect(0, 0, 100, 160),
            green: rect(0, 0, 100, 120)
        )
        expectCentering(
            [],
            sizing: .minimumY,
            test: "testWithSizingOptions",
            size: size(320, 120),
            red: rect(0, 0, 320, 120),
            green: rect(0, 0, 100, 120)
        )
        // unconfirmed (red): fully covered by green; background semantics give it the content size.
        expectCentering(
            [],
            sizing: .minimumXY,
            test: "testWithSizingOptions",
            size: size(100, 120),
            red: rect(0, 0, 100, 120),
            green: rect(0, 0, 100, 120)
        )
    }

    // upstream: ASCenterLayoutSnapshotTests.testMinimumSizeRangeIsGivenToChildWhenNotCentering
    @Test func minimumSizeRangeIsGivenToChildWhenNotCentering() {
        let backgroundNode = TestNode(.red, name: "background")
        let foregroundNode = TestNode(.red, size: size(10, 10), name: "foreground")
        foregroundNode.style.flexGrow = 1

        let layoutSpec = CenterLayout(
            centeringOptions: [], sizingOptions: [],
            child: BackgroundLayout(
                child: StackLayout(
                    direction: .vertical, spacing: 0, justifyContent: .start, alignItems: .start,
                    children: [foregroundNode]
                ),
                background: backgroundNode
            )
        )

        expectSnapshotLayout(
            layoutSpec, sizeRange: Self.kSize, subnodes: [backgroundNode, foregroundNode],
            reference: SnapshotReference(suite: Self.suite, test: "testMinimumSizeRangeIsGivenToChildWhenNotCentering"),
            size: size(320, 160),
            frames: [
                // The single red region is 100x120: the stack received the minimum size.
                "background": rect(0, 0, 100, 120),
                // unconfirmed: same colour as the background; flexGrow stretches the 10pt node to the
                // stack's minimum height 120, alignItems .start keeps its 10pt width.
                "foreground": rect(0, 0, 10, 120),
            ]
        )
    }
}
