@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Testing
import UIKit

// Upstream: Tests/ASDisplayNodeLayoutTests.mm.
// Group: L.

/// Stand-in for upstream's `ASButtonNode`, which the tests use only because it implements
/// `layoutSpecThatFits:` (KimeDisplay has no button node; it lives in KimeNodes).
private final class LayoutSpecProvidingNode: Node {
    override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        StackLayout(direction: .horizontal, children: [])
    }
}

/// Stand-in for upstream's `ASTextNode` in the "created in layoutSpecThatFits" test: a leaf node
/// with an intrinsic size, created anew on every layout spec evaluation.
private func makeLeafNode() -> Node {
    let node = Node()
    node.style.preferredSize = CGSize(width: 200, height: 20)
    return node
}

@Suite @MainActor struct DisplayNodeLayoutTests {
    // upstream: ASDisplayNodeLayoutTests.testMeasureOnLayoutIfNotHappenedBefore
    @Test func measureOnLayoutIfNotHappenedBefore() {
        let nodeSize = CGSize(width: 100, height: 100)

        let displayNode = Node()
        displayNode.style.width = Dimension(points: 100)
        displayNode.style.height = Dimension(points: 100)

        // A node that uses layoutSpecThatFits (upstream: ASButtonNode).
        let buttonNode = LayoutSpecProvidingNode()
        displayNode.add(subnode: buttonNode)

        displayNode.frame = CGRect(origin: .zero, size: nodeSize)
        buttonNode.frame = CGRect(origin: .zero, size: nodeSize)

        #expect(displayNode.measuredSize == .zero, "Calculated size before measurement and layout should be 0")
        #expect(buttonNode.measuredSize == .zero, "Calculated size before measurement and layout should be 0")

        // Trigger view creation and layout pass without a manual layoutThatFits call before, so the
        // automatic measurement pass will trigger in the layout pass.
        displayNode.view.layoutIfNeeded()

        #expect(
            displayNode.measuredSize == nodeSize,
            "Automatic measurement pass should have happened in layout pass"
        )
        #expect(buttonNode.measuredSize == nodeSize, "Automatic measurement pass should have happened in layout pass")
    }

    // upstream: ASDisplayNodeLayoutTests.testNotAllowAddingSubnodesInLayoutSpecThatFits
    // Dropped: upstream asserted (ASDisplayNodeAssert, DEBUG only) that the subnodes did not change
    // while evaluating the layout spec; the assertion traps; untestable without exit tests.

    // upstream: ASDisplayNodeLayoutTests.testNotAllowModifyingSubnodesInLayoutSpecThatFits
    // Dropped: same assertion as above; traps; untestable without exit tests.

    // upstream: ASDisplayNodeLayoutTests.testMeasureOnLayoutIfNotHappenedBeforeNoRemeasureForSameBounds
    @Test func measureOnLayoutIfNotHappenedBeforeNoRemeasureForSameBounds() {
        let nodeSize = CGSize(width: 100, height: 100)

        let displayNode = Node()
        displayNode.style.width = Dimension(points: nodeSize.width)
        displayNode.style.height = Dimension(points: nodeSize.height)

        let buttonNode = LayoutSpecProvidingNode()
        displayNode.add(subnode: buttonNode)

        let numberOfLayoutSpecThatFitsCalls = Counter()
        displayNode.layoutProvider = { _, _ in
            numberOfLayoutSpecThatFitsCalls.increment()
            return InsetLayout(insets: .zero, child: buttonNode)
        }

        displayNode.frame = CGRect(origin: .zero, size: nodeSize)

        // Trigger initial layout pass without a measurement pass before
        displayNode.view.layoutIfNeeded()
        #expect(numberOfLayoutSpecThatFitsCalls.count == 1, "Should measure during layout if not measured")

        _ = displayNode.measure(sizeRange: SizeRange(size: nodeSize))
        #expect(numberOfLayoutSpecThatFitsCalls.count == 1, "Should not remeasure with same bounds")
    }

    // upstream: ASDisplayNodeLayoutTests.testThatLayoutWithInvalidSizeCausesException
    // Dropped: measuring with an infinite exact height creates a Layout with an invalid size, which
    // asserts in `Layout.init`; traps; untestable without exit tests.

    // upstream: ASDisplayNodeLayoutTests.testThatLayoutCreatedWithInvalidSizeCausesException
    // Dropped: `Layout.init` with FLT_MAX / CGFLOAT_MAX / infinite sizes asserts; traps; untestable
    // without exit tests.

    // upstream: ASDisplayNodeLayoutTests.testThatLayoutElementCreatedInLayoutSpecThatFitsDoNotGetDeallocated
    @Test func layoutElementCreatedInLayoutSpecThatFitsDoNotGetDeallocated() async {
        let size = CGSize(width: 300, height: 300)

        let subNode = Node()
        subNode.managesSubnodes = true
        subNode.layoutProvider = { _, _ in
            let textNode = makeLeafNode()
            let insetSpec = InsetLayout(insets: .zero, child: textNode)
            return InsetLayout(insets: .zero, child: insetSpec)
        }

        let rootNode = Node()
        rootNode.managesSubnodes = true
        rootNode.layoutProvider = { _, _ in
            let textNode = makeLeafNode()
            let insetSpec = InsetLayout(insets: .zero, child: textNode)
            return StackLayout(
                direction: .vertical, spacing: 0, justifyContent: .start, alignItems: .stretch,
                children: [insetSpec, subNode]
            )
        }

        rootNode.frame = CGRect(origin: .zero, size: size)
        _ = rootNode.view

        // Measure off the main thread, then lay out on main.
        await Task.detached {
            _ = rootNode.measure(sizeRange: SizeRange(size: size))
        }.value

        // Upstream: XCTAssertNoThrow. The elements created in the spec blocks are still alive when
        // the layout is applied.
        rootNode.view.layoutIfNeeded()
        #expect(rootNode.subnodes.count == 2)
    }

    @Test func shouldAnimateSizeChangesDefaultsTrueAndRoundTripsOffMainThread() async {
        let node = Node()
        #expect(node.animatesSizeChanges == true)

        node.animatesSizeChanges = false
        #expect(node.animatesSizeChanges == false)

        let offMain = await Task.detached {
            let before = node.animatesSizeChanges
            node.animatesSizeChanges = true
            return (before, node.animatesSizeChanges)
        }.value
        #expect(offMain.0 == false)
        #expect(offMain.1 == true)
    }
}
