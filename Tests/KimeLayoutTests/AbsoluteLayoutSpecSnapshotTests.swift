import CoreGraphics
@testable import KimeLayout
import KimeTestSupport
import Testing

@Suite struct AbsoluteLayoutSnapshotTests {
    static let suite = "ASAbsoluteLayoutSpecSnapshotTests"

    /// Upstream `testWithChildren:sizeRange:identifier:`: a white background behind an absolute spec;
    /// subnodes are the background followed by the children.
    private func spec(children: [TestNode]) -> (BackgroundLayout, [TestNode]) {
        let backgroundNode = TestNode(.white)
        let layoutSpec = BackgroundLayout(child: AbsoluteLayout(children: children), background: backgroundNode)
        return (layoutSpec, [backgroundNode] + children)
    }

    /// Upstream `testWithSizeRange:identifier:`: red 50x50 at (0, 0), blue 100x100 at (0, 50).
    private func sizingChildren() -> [TestNode] {
        let firstChild = TestNode(.red, size: size(50, 50))
        firstChild.style.layoutPosition = CGPoint(x: 0, y: 0)
        let secondChild = TestNode(.blue, size: size(100, 100))
        secondChild.style.layoutPosition = CGPoint(x: 0, y: 50)
        return [firstChild, secondChild]
    }

    // upstream: ASAbsoluteLayoutSnapshotTests.testSizingBehaviour
    @Test func sizingBehaviour() {
        do {
            let (layoutSpec, subnodes) = spec(children: sizingChildren())
            expectSnapshotLayout(
                layoutSpec, sizeRange: SizeRange(min: size(150, 200), max: size(.infinity, .infinity)),
                subnodes: subnodes,
                reference: SnapshotReference(
                    suite: Self.suite,
                    test: "testSizingBehaviour",
                    identifier: "underflowChildren"
                ),
                size: size(150, 200),
                frames: [
                    "white": rect(0, 0, 150, 200),
                    "red": rect(0, 0, 50, 50),
                    "blue": rect(0, 50, 100, 100),
                ]
            )
        }
        do {
            let (layoutSpec, subnodes) = spec(children: sizingChildren())
            expectSnapshotLayout(
                layoutSpec, sizeRange: SizeRange(min: .zero, max: size(50, 100)), subnodes: subnodes,
                reference: SnapshotReference(
                    suite: Self.suite,
                    test: "testSizingBehaviour",
                    identifier: "overflowChildren"
                ),
                size: size(50, 100),
                frames: [
                    // unconfirmed: fully covered by red and blue; background semantics give the content size.
                    "white": rect(0, 0, 50, 100),
                    "red": rect(0, 0, 50, 50),
                    // unconfirmed: the image shows 50x50 inside the 50x100 host, which would also be the
                    // visible part of a clipped 100x100 box; 50x50 follows from the auto max size
                    // (max - layoutPosition = {50, 50}) the spec measures children with.
                    "blue": rect(0, 50, 50, 50),
                ]
            )
        }
        do {
            // Expect the spec to wrap its content because children sizes are between constrained size.
            let (layoutSpec, subnodes) = spec(children: sizingChildren())
            expectSnapshotLayout(
                layoutSpec, sizeRange: SizeRange(min: .zero, max: size(.infinity / 2, .infinity / 2)),
                subnodes: subnodes,
                reference: SnapshotReference(
                    suite: Self.suite,
                    test: "testSizingBehaviour",
                    identifier: "wrappedChildren"
                ),
                size: size(100, 150),
                frames: [
                    // Only the top-right 50x50 is visible; the rest is covered by red and blue.
                    "white": rect(0, 0, 100, 150),
                    "red": rect(0, 0, 50, 50),
                    "blue": rect(0, 50, 100, 100),
                ]
            )
        }
    }

    // upstream: ASAbsoluteLayoutSnapshotTests.testChildrenMeasuredWithAutoMaxSize
    @Test func childrenMeasuredWithAutoMaxSize() {
        let firstChild = TestNode(.red, size: size(50, 50))
        firstChild.style.layoutPosition = CGPoint(x: 0, y: 0)
        let secondChild = TestNode(.blue, size: size(100, 100))
        secondChild.style.layoutPosition = CGPoint(x: 10, y: 60)

        let (layoutSpec, subnodes) = spec(children: [firstChild, secondChild])
        expectSnapshotLayout(
            layoutSpec, sizeRange: SizeRange(min: size(10, 10), max: size(110, 160)), subnodes: subnodes,
            reference: SnapshotReference(suite: Self.suite, test: "testChildrenMeasuredWithAutoMaxSize"),
            size: size(110, 160),
            frames: [
                "white": rect(0, 0, 110, 160),
                "red": rect(0, 0, 50, 50),
                "blue": rect(10, 60, 100, 100),
            ]
        )
    }
}
