import CoreGraphics
@testable import KimeLayout
import KimeTestSupport
import Testing

// Frames marked "clipped" lie partly or wholly outside the host bounds, so the image only shows the
// part inside the host (or nothing). Their full frame follows from the corner spec's documented
// placement (centered on the child's corner, plus `offset`) and the corner's 20x20 size.

@Suite struct CornerLayoutSnapshotTests {
    static let suite = "ASCornerLayoutSpecSnapshotTests"

    static let baseSize = size(60, 60)
    static let cornerSize = size(20, 20)
    static let contextSize = size(120, 120)
    static let contextSizeRange = SizeRange(min: .zero, max: contextSize)

    /// Upstream `ASCornerLayoutSnapshotTestsOffsetOption`.
    enum OffsetOption: String {
        case center, inner, outer
    }

    /// Upstream `offsetForOption:location:delta:`.
    private static func offset(
        _ option: OffsetOption,
        _ location: CornerLayout.Location,
        delta: CGPoint
    ) -> CGPoint {
        let x = delta.x, y = delta.y
        switch (option, location) {
        case (.center, _): return .zero
        case (.inner, .topLeft): return CGPoint(x: x, y: y)
        case (.inner, .topRight): return CGPoint(x: -x, y: y)
        case (.inner, .bottomLeft): return CGPoint(x: x, y: -y)
        case (.inner, .bottomRight): return CGPoint(x: -x, y: -y)
        case (.outer, .topLeft): return CGPoint(x: -x, y: -y)
        case (.outer, .topRight): return CGPoint(x: x, y: -y)
        case (.outer, .bottomLeft): return CGPoint(x: -x, y: y)
        case (.outer, .bottomRight): return CGPoint(x: x, y: y)
        }
    }

    /// Upstream `suffixWithLocation:option:wrapsCorner:`.
    private static func suffix(
        _ location: CornerLayout.Location,
        _ option: OffsetOption,
        wrapsCorner: Bool
    ) -> String {
        let name = switch location {
        case .topLeft: "topLeft"
        case .topRight: "topRight"
        case .bottomLeft: "bottomLeft"
        case .bottomRight: "bottomRight"
        }
        return "\(name)_\(option.rawValue)_\(wrapsCorner ? "fullSize" : "childSize")"
    }

    /// Upstream `testCornerSpecWithLocation:offsetOption:wrapsCorner:`: a green debug box behind a
    /// corner spec of a blue 60x60 base and an orange 20x20 corner; subnodes [green, blue, orange].
    private func expectCorner(
        _ location: CornerLayout.Location, _ option: OffsetOption, wrapsCorner: Bool, test: String,
        size expectedSize: CGSize, base: CGRect, corner: CGRect, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let baseNode = TestNode(.blue, size: Self.baseSize)
        let cornerNode = TestNode(.orange, size: Self.cornerSize)
        let debugBoxNode = TestNode(.green)

        baseNode.style.layoutPosition = CGPoint(
            x: (Self.contextSize.width - Self.baseSize.width) / 2,
            y: (Self.contextSize.height - Self.baseSize.height) / 2
        )

        let cornerSpec = CornerLayout(child: baseNode, corner: cornerNode, location: location)
        let delta = CGPoint(x: Self.cornerSize.width / 2, y: Self.cornerSize.height / 2)
        cornerSpec.offset = Self.offset(option, location, delta: delta)
        cornerSpec.wrapsCorner = wrapsCorner

        let backgroundSpec = BackgroundLayout(child: cornerSpec, background: debugBoxNode)

        expectSnapshotLayout(
            backgroundSpec, sizeRange: Self.contextSizeRange, subnodes: [debugBoxNode, baseNode, cornerNode],
            reference: SnapshotReference(
                suite: Self.suite,
                test: test,
                identifier: Self.suffix(location, option, wrapsCorner: wrapsCorner)
            ),
            size: expectedSize,
            frames: [
                // The debug box takes the spec's size; it is only visible when wrapping makes the
                // spec larger than the base (otherwise unconfirmed: fully covered by blue).
                "green": CGRect(origin: .zero, size: expectedSize),
                "blue": base,
                "orange": corner,
            ],
            sourceLocation: sourceLocation
        )
    }

    // upstream: ASCornerLayoutSnapshotTests.testCornerSpecForAllLocations
    @Test func cornerSpecForAllLocations() {
        let test = "testCornerSpecForAllLocations"
        // clipped: only the 10x10 inside the host is visible.
        expectCorner(
            .topLeft,
            .center,
            wrapsCorner: false,
            test: test,
            size: size(60, 60),
            base: rect(0, 0, 60, 60),
            corner: rect(-10, -10, 20, 20)
        )
        expectCorner(
            .topLeft,
            .center,
            wrapsCorner: true,
            test: test,
            size: size(70, 70),
            base: rect(10, 10, 60, 60),
            corner: rect(0, 0, 20, 20)
        )
        // clipped
        expectCorner(
            .topRight,
            .center,
            wrapsCorner: false,
            test: test,
            size: size(60, 60),
            base: rect(0, 0, 60, 60),
            corner: rect(50, -10, 20, 20)
        )
        expectCorner(
            .topRight,
            .center,
            wrapsCorner: true,
            test: test,
            size: size(70, 70),
            base: rect(0, 10, 60, 60),
            corner: rect(50, 0, 20, 20)
        )
        // clipped
        expectCorner(
            .bottomLeft,
            .center,
            wrapsCorner: false,
            test: test,
            size: size(60, 60),
            base: rect(0, 0, 60, 60),
            corner: rect(-10, 50, 20, 20)
        )
        expectCorner(
            .bottomLeft,
            .center,
            wrapsCorner: true,
            test: test,
            size: size(70, 70),
            base: rect(10, 0, 60, 60),
            corner: rect(0, 50, 20, 20)
        )
        // clipped
        expectCorner(
            .bottomRight,
            .center,
            wrapsCorner: false,
            test: test,
            size: size(60, 60),
            base: rect(0, 0, 60, 60),
            corner: rect(50, 50, 20, 20)
        )
        expectCorner(
            .bottomRight,
            .center,
            wrapsCorner: true,
            test: test,
            size: size(70, 70),
            base: rect(0, 0, 60, 60),
            corner: rect(50, 50, 20, 20)
        )
    }

    // upstream: ASCornerLayoutSnapshotTests.testCornerSpecForAllLocationsWithInnerOffset
    @Test func cornerSpecForAllLocationsWithInnerOffset() {
        let test = "testCornerSpecForAllLocationsWithInnerOffset"
        // Inner offsets keep the corner inside the base, so wrapping does not change the size.
        for wraps in [false, true] {
            expectCorner(
                .topLeft,
                .inner,
                wrapsCorner: wraps,
                test: test,
                size: size(60, 60),
                base: rect(0, 0, 60, 60),
                corner: rect(0, 0, 20, 20)
            )
            expectCorner(
                .topRight,
                .inner,
                wrapsCorner: wraps,
                test: test,
                size: size(60, 60),
                base: rect(0, 0, 60, 60),
                corner: rect(40, 0, 20, 20)
            )
            expectCorner(
                .bottomLeft,
                .inner,
                wrapsCorner: wraps,
                test: test,
                size: size(60, 60),
                base: rect(0, 0, 60, 60),
                corner: rect(0, 40, 20, 20)
            )
            expectCorner(
                .bottomRight,
                .inner,
                wrapsCorner: wraps,
                test: test,
                size: size(60, 60),
                base: rect(0, 0, 60, 60),
                corner: rect(40, 40, 20, 20)
            )
        }
    }

    // upstream: ASCornerLayoutSnapshotTests.testCornerSpecForAllLocationsWithOuterOffset
    @Test func cornerSpecForAllLocationsWithOuterOffset() {
        let test = "testCornerSpecForAllLocationsWithOuterOffset"
        // unconfirmed (clipped): without wrapping the corner lies entirely outside the host and is not
        // in the image.
        expectCorner(
            .topLeft,
            .outer,
            wrapsCorner: false,
            test: test,
            size: size(60, 60),
            base: rect(0, 0, 60, 60),
            corner: rect(-20, -20, 20, 20)
        )
        expectCorner(
            .topLeft,
            .outer,
            wrapsCorner: true,
            test: test,
            size: size(80, 80),
            base: rect(20, 20, 60, 60),
            corner: rect(0, 0, 20, 20)
        )
        // unconfirmed (clipped)
        expectCorner(
            .topRight,
            .outer,
            wrapsCorner: false,
            test: test,
            size: size(60, 60),
            base: rect(0, 0, 60, 60),
            corner: rect(60, -20, 20, 20)
        )
        expectCorner(
            .topRight,
            .outer,
            wrapsCorner: true,
            test: test,
            size: size(80, 80),
            base: rect(0, 20, 60, 60),
            corner: rect(60, 0, 20, 20)
        )
        // unconfirmed (clipped)
        expectCorner(
            .bottomLeft,
            .outer,
            wrapsCorner: false,
            test: test,
            size: size(60, 60),
            base: rect(0, 0, 60, 60),
            corner: rect(-20, 60, 20, 20)
        )
        expectCorner(
            .bottomLeft,
            .outer,
            wrapsCorner: true,
            test: test,
            size: size(80, 80),
            base: rect(20, 0, 60, 60),
            corner: rect(0, 60, 20, 20)
        )
        // unconfirmed (clipped)
        expectCorner(
            .bottomRight,
            .outer,
            wrapsCorner: false,
            test: test,
            size: size(60, 60),
            base: rect(0, 0, 60, 60),
            corner: rect(60, 60, 20, 20)
        )
        expectCorner(
            .bottomRight,
            .outer,
            wrapsCorner: true,
            test: test,
            size: size(80, 80),
            base: rect(0, 0, 60, 60),
            corner: rect(60, 60, 20, 20)
        )
    }
}
