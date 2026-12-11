import CoreGraphics
import Foundation
@testable import KimeLayout
import KimeTestSupport
import Testing

@Suite struct InsetLayoutSnapshotTests {
    static let suite = "ASInsetLayoutSpecSnapshotTests"

    /// Upstream `ASInsetLayoutTestEdge`.
    struct Edge: OptionSet {
        let rawValue: Int
        static let top = Edge(rawValue: 1 << 0)
        static let left = Edge(rawValue: 1 << 1)
        static let bottom = Edge(rawValue: 1 << 2)
        static let right = Edge(rawValue: 1 << 3)
    }

    /// Upstream `insetsForCombination`: edges in `combination` are infinite, the others `insetValue`.
    static func insets(combination: Int, insetValue: CGFloat) -> LayoutInsets {
        let edges = Edge(rawValue: combination)
        func inset(_ edge: Edge) -> CGFloat {
            edges.contains(edge) ? .infinity : insetValue
        }
        return LayoutInsets(top: inset(.top), left: inset(.left), bottom: inset(.bottom), right: inset(.right))
    }

    /// Upstream `nameForInsets` (`%.f` prints infinity as "inf").
    static func name(_ insets: LayoutInsets) -> String {
        [insets.top, insets.left, insets.bottom, insets.right]
            .map { $0.isInfinite ? "inf" : String(format: "%.f", Double($0)) }
            .joined(separator: "_")
    }

    /// Runs the 16 combinations of one upstream test. `expected` maps the identifier to the host size
    /// and the green frame read from the image; the gray background always fills the host.
    private func expectCombinations(
        test: String, insetValue: CGFloat, sizeRange: SizeRange,
        expected: [String: (size: CGSize, green: CGRect)],
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(expected.count == 16, sourceLocation: sourceLocation)
        for combination in 0..<16 {
            let insets = Self.insets(combination: combination, insetValue: insetValue)
            let identifier = Self.name(insets)
            guard let (hostSize, green) = expected[identifier] else {
                Issue.record("no expectation for \(identifier)", sourceLocation: sourceLocation)
                continue
            }
            let backgroundNode = TestNode(.gray)
            let foregroundNode = TestNode(.green, size: size(10, 10))
            let layoutSpec = BackgroundLayout(
                child: InsetLayout(insets: insets, child: foregroundNode), background: backgroundNode
            )
            expectSnapshotLayout(
                layoutSpec, sizeRange: sizeRange, subnodes: [backgroundNode, foregroundNode],
                reference: SnapshotReference(suite: Self.suite, test: test, identifier: identifier),
                size: hostSize,
                frames: ["gray": CGRect(origin: .zero, size: hostSize), "green": green],
                sourceLocation: sourceLocation
            )
        }
    }

    // upstream: ASInsetLayoutSnapshotTests.testInsetsWithVariableSize
    @Test func insetsWithVariableSize() {
        // An infinite inset makes the spec take the max size on that axis; finite insets wrap the child.
        expectCombinations(
            test: "testInsetsWithVariableSize", insetValue: 10,
            sizeRange: SizeRange(min: size(0, 0), max: size(300, 300)),
            expected: [
                "10_10_10_10": (size(30, 30), rect(10, 10, 10, 10)),
                "10_10_10_inf": (size(300, 30), rect(10, 10, 10, 10)),
                "10_10_inf_10": (size(30, 300), rect(10, 10, 10, 10)),
                "10_10_inf_inf": (size(300, 300), rect(10, 10, 10, 10)),
                "10_inf_10_10": (size(300, 30), rect(280, 10, 10, 10)),
                "10_inf_10_inf": (size(300, 30), rect(145, 10, 10, 10)),
                "10_inf_inf_10": (size(300, 300), rect(280, 10, 10, 10)),
                "10_inf_inf_inf": (size(300, 300), rect(145, 10, 10, 10)),
                "inf_10_10_10": (size(30, 300), rect(10, 280, 10, 10)),
                "inf_10_10_inf": (size(300, 300), rect(10, 280, 10, 10)),
                "inf_10_inf_10": (size(30, 300), rect(10, 145, 10, 10)),
                "inf_10_inf_inf": (size(300, 300), rect(10, 145, 10, 10)),
                "inf_inf_10_10": (size(300, 300), rect(280, 280, 10, 10)),
                "inf_inf_10_inf": (size(300, 300), rect(145, 280, 10, 10)),
                "inf_inf_inf_10": (size(300, 300), rect(280, 145, 10, 10)),
                "inf_inf_inf_inf": (size(300, 300), rect(145, 145, 10, 10)),
            ]
        )
    }

    // upstream: ASInsetLayoutSnapshotTests.testInsetsWithFixedSize
    @Test func insetsWithFixedSize() {
        // With a fixed 300x300 range, finite insets on both sides of an axis force the child to
        // fill the remaining 280pt; an infinite inset lets the child keep its 10pt.
        expectCombinations(
            test: "testInsetsWithFixedSize", insetValue: 10,
            sizeRange: SizeRange(min: size(300, 300), max: size(300, 300)),
            expected: [
                "10_10_10_10": (size(300, 300), rect(10, 10, 280, 280)),
                "10_10_10_inf": (size(300, 300), rect(10, 10, 10, 280)),
                "10_10_inf_10": (size(300, 300), rect(10, 10, 280, 10)),
                "10_10_inf_inf": (size(300, 300), rect(10, 10, 10, 10)),
                "10_inf_10_10": (size(300, 300), rect(280, 10, 10, 280)),
                "10_inf_10_inf": (size(300, 300), rect(145, 10, 10, 280)),
                "10_inf_inf_10": (size(300, 300), rect(280, 10, 10, 10)),
                "10_inf_inf_inf": (size(300, 300), rect(145, 10, 10, 10)),
                "inf_10_10_10": (size(300, 300), rect(10, 280, 280, 10)),
                "inf_10_10_inf": (size(300, 300), rect(10, 280, 10, 10)),
                "inf_10_inf_10": (size(300, 300), rect(10, 145, 280, 10)),
                "inf_10_inf_inf": (size(300, 300), rect(10, 145, 10, 10)),
                "inf_inf_10_10": (size(300, 300), rect(280, 280, 10, 10)),
                "inf_inf_10_inf": (size(300, 300), rect(145, 280, 10, 10)),
                "inf_inf_inf_10": (size(300, 300), rect(280, 145, 10, 10)),
                "inf_inf_inf_inf": (size(300, 300), rect(145, 145, 10, 10)),
            ]
        )
    }

    // upstream: ASInsetLayoutSnapshotTests.testInsetsWithInfinityAndZeroInsetValue
    @Test func insetsWithInfinityAndZeroInsetValue() {
        // Regression test: mixing infinite and zero insets.
        // For 0_0_0_0 the green child covers the whole host, so the gray frame there is unconfirmed
        // (fully covered; background semantics give it the content size).
        expectCombinations(
            test: "testInsetsWithInfinityAndZeroInsetValue", insetValue: 0,
            sizeRange: SizeRange(min: size(300, 300), max: size(300, 300)),
            expected: [
                "0_0_0_0": (size(300, 300), rect(0, 0, 300, 300)),
                "0_0_0_inf": (size(300, 300), rect(0, 0, 10, 300)),
                "0_0_inf_0": (size(300, 300), rect(0, 0, 300, 10)),
                "0_0_inf_inf": (size(300, 300), rect(0, 0, 10, 10)),
                "0_inf_0_0": (size(300, 300), rect(290, 0, 10, 300)),
                "0_inf_0_inf": (size(300, 300), rect(145, 0, 10, 300)),
                "0_inf_inf_0": (size(300, 300), rect(290, 0, 10, 10)),
                "0_inf_inf_inf": (size(300, 300), rect(145, 0, 10, 10)),
                "inf_0_0_0": (size(300, 300), rect(0, 290, 300, 10)),
                "inf_0_0_inf": (size(300, 300), rect(0, 290, 10, 10)),
                "inf_0_inf_0": (size(300, 300), rect(0, 145, 300, 10)),
                "inf_0_inf_inf": (size(300, 300), rect(0, 145, 10, 10)),
                "inf_inf_0_0": (size(300, 300), rect(290, 290, 10, 10)),
                "inf_inf_0_inf": (size(300, 300), rect(145, 290, 10, 10)),
                "inf_inf_inf_0": (size(300, 300), rect(290, 145, 10, 10)),
                "inf_inf_inf_inf": (size(300, 300), rect(145, 145, 10, 10)),
            ]
        )
    }
}
