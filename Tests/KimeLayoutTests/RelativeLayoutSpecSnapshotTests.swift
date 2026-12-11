import CoreGraphics
@testable import KimeLayout
import KimeTestSupport
import Testing

@Suite struct RelativeLayoutSnapshotTests {
    static let suite = "ASRelativeLayoutSpecSnapshotTests"
    static let kSize = SizeRange(min: size(100, 120), max: size(320, 160))

    /// Upstream `suffixForPositionOptions`; the empty suffix names the image after the test alone.
    private static func suffix(
        _ horizontal: RelativeLayout.Position, _ vertical: RelativeLayout.Position,
        _ sizing: RelativeLayout.SizingOption
    ) -> String {
        var suffix = ""
        if horizontal == .center {
            suffix += "CenterX"
        } else if horizontal == .end {
            suffix += "EndX"
        }
        if vertical == .center {
            suffix += "CenterY"
        } else if vertical == .end {
            suffix += "EndY"
        }
        if sizing.contains(.minimumWidth) {
            suffix += "SizingMinimumWidth"
        }
        if sizing.contains(.minimumHeight) {
            suffix += "SizingMinimumHeight"
        }
        return suffix
    }

    /// Upstream `testWithHorizontalPosition:verticalPosition:sizingOptions:`: a red background behind
    /// a relative spec holding a green 70x100 node.
    private func expectPosition(
        _ horizontal: RelativeLayout.Position, _ vertical: RelativeLayout.Position,
        sizing: RelativeLayout.SizingOption = [], test: String,
        size expectedSize: CGSize = size(320, 160), green: CGRect, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let backgroundNode = TestNode(.red)
        let foregroundNode = TestNode(.green, size: size(70, 100))
        let layoutSpec = BackgroundLayout(
            child: RelativeLayout(
                horizontalPosition: horizontal, verticalPosition: vertical, sizingOption: sizing,
                child: foregroundNode
            ),
            background: backgroundNode
        )
        expectSnapshotLayout(
            layoutSpec, sizeRange: Self.kSize, subnodes: [backgroundNode, foregroundNode],
            reference: SnapshotReference(
                suite: Self.suite,
                test: test,
                identifier: Self.suffix(horizontal, vertical, sizing)
            ),
            size: expectedSize,
            // The red background is visible around the green node and fills the spec.
            frames: ["red": CGRect(origin: .zero, size: expectedSize), "green": green],
            sourceLocation: sourceLocation
        )
    }

    // upstream: ASRelativeLayoutSnapshotTests.testWithOptions
    @Test func withOptions() {
        let test = "testWithOptions"
        expectPosition(.start, .start, test: test, green: rect(0, 0, 70, 100))
        expectPosition(.start, .center, test: test, green: rect(0, 30, 70, 100))
        expectPosition(.start, .end, test: test, green: rect(0, 60, 70, 100))
        expectPosition(.center, .start, test: test, green: rect(125, 0, 70, 100))
        expectPosition(.center, .center, test: test, green: rect(125, 30, 70, 100))
        expectPosition(.center, .end, test: test, green: rect(125, 60, 70, 100))
        expectPosition(.end, .start, test: test, green: rect(250, 0, 70, 100))
        expectPosition(.end, .center, test: test, green: rect(250, 30, 70, 100))
        expectPosition(.end, .end, test: test, green: rect(250, 60, 70, 100))
    }

    // upstream: ASRelativeLayoutSnapshotTests.testWithSizingOptions
    @Test func withSizingOptions() {
        let test = "testWithSizingOptions"
        expectPosition(.start, .start, sizing: [], test: test, green: rect(0, 0, 70, 100))
        // Minimum width shrinks towards the child (70) but is clamped to the range minimum (100).
        expectPosition(
            .start,
            .start,
            sizing: .minimumWidth,
            test: test,
            size: size(100, 160),
            green: rect(0, 0, 70, 100)
        )
        expectPosition(
            .start,
            .start,
            sizing: .minimumHeight,
            test: test,
            size: size(320, 120),
            green: rect(0, 0, 70, 100)
        )
        expectPosition(
            .start,
            .start,
            sizing: .minimumSize,
            test: test,
            size: size(100, 120),
            green: rect(0, 0, 70, 100)
        )
    }

    // upstream: ASRelativeLayoutSnapshotTests.testMinimumSizeRangeIsGivenToChildWhenNotPositioning
    @Test func minimumSizeRangeIsGivenToChildWhenNotPositioning() {
        let backgroundNode = TestNode(.red, name: "background")
        let foregroundNode = TestNode(.red, size: size(10, 10), name: "foreground")
        foregroundNode.style.flexGrow = 1

        let childSpec = BackgroundLayout(
            child: StackLayout(
                direction: .vertical, spacing: 0, justifyContent: .start, alignItems: .start,
                children: [foregroundNode]
            ),
            background: backgroundNode
        )
        let layoutSpec = RelativeLayout(
            horizontalPosition: .none,
            verticalPosition: .none,
            sizingOption: [],
            child: childSpec
        )

        expectSnapshotLayout(
            layoutSpec, sizeRange: Self.kSize, subnodes: [backgroundNode, foregroundNode],
            reference: SnapshotReference(
                suite: Self.suite,
                test: "testMinimumSizeRangeIsGivenToChildWhenNotPositioning"
            ),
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
