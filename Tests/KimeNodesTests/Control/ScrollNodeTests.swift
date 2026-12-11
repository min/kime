import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeText
import KimeUITestSupport
import Testing
import UIKit

// Group: C (controls).
// Upstream: Tests/ASScrollNodeTests.mm.
//
// Upstream `ASScrollDirectionVerticalDirections` / `HorizontalDirections` are
// `ScrollNode.Directions.vertical` / `.horizontal`. Upstream's CGFLOAT_MAX is
// `CGFloat.greatestFiniteMagnitude` (ASScrollNode sets the unconstrained max to CGFLOAT_MAX, not
// infinity).

@Suite @MainActor struct ScrollNodeTests {
    let scrollNode: ScrollNode
    let subnode: Node

    /// Upstream `setUp`.
    init() {
        let subnode = Node()
        self.subnode = subnode

        scrollNode = ScrollNode()
        scrollNode.scrollableDirections = .vertical
        scrollNode.managesContentSize = true
        scrollNode.managesSubnodes = true
        scrollNode.layoutProvider = { _, _ in
            WrapperLayout(element: subnode)
        }
        _ = scrollNode.view
    }

    // upstream: ASScrollNodeTests.testSubnodeLayoutCalculatedWithUnconstrainedMaxSizeInScrollableDirection
    @Test func subnodeLayoutCalculatedWithUnconstrainedMaxSizeInScrollableDirection() {
        let parentSize = CGSize(width: 100, height: 100)
        let sizeRange = SizeRange(size: parentSize)

        _ = scrollNode.measure(sizeRange: sizeRange, parentSize: parentSize)

        var subnodeSizeRange = sizeRange
        subnodeSizeRange.max.height = .greatestFiniteMagnitude
        #expect(scrollNode.scrollableDirections == .vertical)
        #expect(subnode.measuredSizeRange == subnodeSizeRange)

        // Same test for horizontal scrollable directions
        scrollNode.scrollableDirections = .horizontal
        _ = scrollNode.measure(sizeRange: sizeRange, parentSize: parentSize)

        subnodeSizeRange = sizeRange
        subnodeSizeRange.max.width = .greatestFiniteMagnitude

        #expect(subnode.measuredSizeRange == subnodeSizeRange)
    }

    // upstream: ASScrollNodeTests.testAutomaticallyManagesContentSizeUnderflow
    @Test func automaticallyManagesContentSizeUnderflow() {
        let subnodeSize = CGSize(width: 100, height: 100)
        let parentSize = CGSize(width: 100, height: 200)
        let sizeRange = SizeRange.unconstrained

        subnode.style.preferredSize = subnodeSize

        _ = scrollNode.measure(sizeRange: sizeRange, parentSize: parentSize)
        scrollNode.layout()

        #expect(scrollNode.measuredSize == parentSize)
        #expect(scrollNode.scrollView.contentSize == subnodeSize)
    }

    // upstream: ASScrollNodeTests.testAutomaticallyManagesContentSizeOverflow
    @Test func automaticallyManagesContentSizeOverflow() {
        let subnodeSize = CGSize(width: 100, height: 500)
        let parentSize = CGSize(width: 100, height: 200)
        let sizeRange = SizeRange.unconstrained

        subnode.style.preferredSize = subnodeSize

        _ = scrollNode.measure(sizeRange: sizeRange, parentSize: parentSize)
        scrollNode.layout()

        #expect(scrollNode.measuredSize == parentSize)
        #expect(scrollNode.scrollView.contentSize == subnodeSize)
    }

    // upstream: ASScrollNodeTests.testAutomaticallyManagesContentSizeWithSizeRangeSmallerThanParentSize
    @Test func automaticallyManagesContentSizeWithSizeRangeSmallerThanParentSize() {
        let subnodeSize = CGSize(width: 100, height: 100)
        let parentSize = CGSize(width: 100, height: 500)
        let sizeRange = SizeRange(min: CGSize(width: 100, height: 100), max: CGSize(width: 100, height: 200))

        subnode.style.preferredSize = subnodeSize

        _ = scrollNode.measure(sizeRange: sizeRange, parentSize: parentSize)
        scrollNode.layout()

        #expect(scrollNode.measuredSize == sizeRange.max)
        #expect(scrollNode.scrollView.contentSize == subnodeSize)
    }

    // upstream: ASScrollNodeTests.testAutomaticallyManagesContentSizeWithSizeRangeSmallerThanParentSizeFillContainer
    @Test func automaticallyManagesContentSizeWithSizeRangeSmallerThanParentSizeFillContainer() {
        let subnodeSize = CGSize(width: 100, height: 200)
        let parentSize = CGSize(width: 100, height: 500)
        let sizeRange = SizeRange(min: CGSize(width: 100, height: 200), max: CGSize(width: 100, height: 200))

        subnode.style.flexGrow = 1.0
        subnode.style.minHeight = Dimension(points: 50.0)
        subnode.style.width = Dimension(points: 100.0)
        _ = scrollNode.measure(sizeRange: sizeRange, parentSize: parentSize)
        scrollNode.layout()

        #expect(scrollNode.measuredSize == sizeRange.max)
        #expect(scrollNode.scrollView.contentSize == subnodeSize)
    }

    // upstream: ASScrollNodeTests.disable_testAutomaticallyManagesContentSizeWithSizeRangeSmallerThanParentSizeKeepChildSize
    @Test(
        .disabled(
            "upstream disabled: the content size should be 100x100 for 100x200 bounds; true with Yoga but not with layout specs"
        )
    ) func automaticallyManagesContentSizeWithSizeRangeSmallerThanParentSizeKeepChildSize() {
        let subnodeSize = CGSize(width: 100, height: 100)
        let parentSize = CGSize(width: 100, height: 200)
        let sizeRange = SizeRange(min: CGSize(width: 100, height: 200), max: CGSize(width: 100, height: 200))

        subnode.style.width = Dimension(points: 100.0)
        subnode.style.height = Dimension(points: 100.0)

        _ = scrollNode.measure(sizeRange: sizeRange, parentSize: parentSize)
        scrollNode.layout()

        #expect(scrollNode.measuredSize == sizeRange.max)
        #expect(scrollNode.scrollView.contentSize == subnodeSize)
    }

    // upstream: ASScrollNodeTests.testAutomaticallyManagesContentSizeWithSizeRangeBiggerThanParentSize
    @Test func automaticallyManagesContentSizeWithSizeRangeBiggerThanParentSize() {
        let subnodeSize = CGSize(width: 100, height: 200)
        let parentSize = CGSize(width: 100, height: 100)
        let sizeRange = SizeRange(size: CGSize(width: 100, height: 150))

        subnode.style.preferredSize = subnodeSize

        _ = scrollNode.measure(sizeRange: sizeRange, parentSize: parentSize)
        scrollNode.layout()

        #expect(scrollNode.measuredSize == sizeRange.min)
        #expect(scrollNode.scrollView.contentSize == subnodeSize)
    }

    // upstream: ASScrollNodeTests.testAutomaticallyManagesContentSizeWithInvalidCalculatedSizeForLayout
    @Test func automaticallyManagesContentSizeWithInvalidCalculatedSizeForLayout() {
        let subnodeSize = CGSize(width: 100, height: 200)
        let parentSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        let sizeRange = SizeRange.unconstrained

        subnode.style.preferredSize = subnodeSize

        _ = scrollNode.measure(sizeRange: sizeRange, parentSize: parentSize)
        scrollNode.layout()

        #expect(scrollNode.measuredSize == subnodeSize)
        #expect(scrollNode.scrollView.contentSize == subnodeSize)
    }

    // upstream: ASScrollNodeTests.testASScrollNodeAccessibility
    @Test func scrollNodeAccessibility() {
        // Upstream used a plain ASDisplayNode named `scrollNode` here, not an ASScrollNode.
        let scrollNode = Node()
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 560))
        window.add(subnode: scrollNode)
        window.makeKeyAndVisible()

        let node = Node()
        node.isAccessibilityContainer = true
        node.accessibilityLabel = "node"
        scrollNode.add(subnode: node)
        node.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let text = TextNode()
        text.attributedText = AttributedText(string: "text")
        node.add(subnode: text)

        let text2 = TextNode()
        text2.attributedText = AttributedText(string: "text2")
        node.add(subnode: text2)
        _ = scrollNode.view
        #expect(node.view.accessibilityElements?.first != nil, "node")

        // Upstream left the remaining assertions commented out: they only pass with accessibility
        // enabled (https://github.com/TextureGroup/Texture/pull/1188).
    }
}
