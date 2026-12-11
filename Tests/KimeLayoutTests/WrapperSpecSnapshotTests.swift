import CoreGraphics
@testable import KimeLayout
import KimeTestSupport
import Testing

@Suite struct WrapperSpecSnapshotTests {
    static let suite = "ASWrapperSpecSnapshotTests"

    /// Upstream `testWithChildren:sizeRange:identifier:`: a white background behind a wrapper spec.
    private func spec(children: [TestNode]) -> (BackgroundLayout, [TestNode]) {
        let backgroundNode = TestNode(.white)
        let layoutSpec = BackgroundLayout(child: WrapperLayout(elements: children), background: backgroundNode)
        return (layoutSpec, [backgroundNode] + children)
    }

    // upstream: ASWrapperSpecSnapshotTests.testWrapperSpecWithOneElementShouldSizeToElement
    @Test func wrapperSpecWithOneElementShouldSizeToElement() {
        let child = TestNode(.red, size: size(50, 50))
        let (layoutSpec, subnodes) = spec(children: [child])
        expectSnapshotLayout(
            layoutSpec, sizeRange: SizeRange(min: .zero, max: size(.infinity, .infinity)), subnodes: subnodes,
            reference: SnapshotReference(suite: Self.suite, test: "testWrapperSpecWithOneElementShouldSizeToElement"),
            size: size(50, 50),
            frames: [
                // unconfirmed: fully covered by red; background semantics stretch it to the content size.
                "white": rect(0, 0, 50, 50),
                "red": rect(0, 0, 50, 50),
            ]
        )
    }

    // upstream: ASWrapperSpecSnapshotTests.testWrapperSpecWithMultipleElementsShouldSizeToLargestElement
    @Test func wrapperSpecWithMultipleElementsShouldSizeToLargestElement() {
        let firstChild = TestNode(.red, size: size(50, 50))
        let secondChild = TestNode(.green, size: size(100, 100))
        let (layoutSpec, subnodes) = spec(children: [secondChild, firstChild])
        expectSnapshotLayout(
            layoutSpec, sizeRange: SizeRange(min: .zero, max: size(.infinity, .infinity)), subnodes: subnodes,
            reference: SnapshotReference(
                suite: Self.suite,
                test: "testWrapperSpecWithMultipleElementsShouldSizeToLargestElement"
            ),
            size: size(100, 100),
            frames: [
                // unconfirmed: fully covered by green; background semantics stretch it to the content size.
                "white": rect(0, 0, 100, 100),
                // Visible as an L (fill 0.75) under red.
                "green": rect(0, 0, 100, 100),
                "red": rect(0, 0, 50, 50),
            ]
        )
    }
}
