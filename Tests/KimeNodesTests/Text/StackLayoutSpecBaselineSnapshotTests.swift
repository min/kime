import Foundation
import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeText
import KimeUITestSupport
import Testing
import UIKit

// Group: T (text). Upstream: Tests/ASStackLayoutSpecSnapshotTests.mm, the four baseline-alignment
// tests (with ASLayoutSpecSnapshotTestsHelper.mm's `testLayoutSpec:sizeRange:subnodes:identifier:`),
// compared against Fixtures/ReferenceImages_64/ASStackLayoutSpecSnapshotTests.
//
// They need real text baselines, so KimeLayout's translation dropped them and moved them here
// (Docs/Porting/KimeLayout.md). Upstream's text nodes were ASTextNode, the TextKit engine, so these
// use `TextKitNode`: with the CoreText `TextNode` the text measures 2 px (at 3x) shorter and the
// images differ in 11-12 % of their pixels.
//
// Upstream's `testStackLayoutSpec:sizeRange:subnodes:identifier:` put the stack in front of a white
// background node (`ASBackgroundLayoutSpec`); `verifyStackLayoutSpec` does the same.
//
// testBaselineAlignment: upstream's helper `testStackLayoutSpecWithBaselineAlignment:identifier:`
// built the baseline stack but then (a copy-paste slip) re-ran the horizontal/vertical alignment
// snapshots and ignored both the stack and its identifier, so the `baselineFirst` / `baselineLast`
// reference images were never compared against. This translation snapshots the stack the helper
// built, against those reference images.

private let snapshotSuite = "ASStackLayoutSpecSnapshotTests"

/// Upstream `ASTestNode` of ASLayoutSpecSnapshotTestsHelper.mm: a layer-backed node returning the
/// spec under test.
private final class BaselineSnapshotHostNode: Node {
    nonisolated let layoutSpecUnderTest: any LayoutContainer

    nonisolated init(layoutSpecUnderTest: any LayoutContainer) {
        self.layoutSpecUnderTest = layoutSpecUnderTest
        super.init()
        isLayerBacked = true
    }

    nonisolated override func layout(sizeRange constrainedSize: SizeRange) -> (any LayoutContainer)? {
        layoutSpecUnderTest
    }
}

/// Upstream `defaultTextNodes()` (ASTextNode, the TextKit engine).
private func baselineDefaultTextNodes() -> [TextKitNode] {
    let textNode1 = TextKitNode()
    textNode1.attributedText = AttributedText(string: "Hello", attributes: [.font: UIFont.systemFont(ofSize: 20)])
    textNode1.backgroundColor = .red
    textNode1.isLayerBacked = true

    let textNode2 = TextKitNode()
    textNode2.attributedText = AttributedText(
        string: "Why, hello there! How are you?",
        attributes: [.font: UIFont.systemFont(ofSize: 12)]
    )
    textNode2.backgroundColor = .blue
    textNode2.isLayerBacked = true

    return [textNode1, textNode2]
}

/// A layer-backed green node stretched across the cross axis.
private func baselineStretchedNode() -> Node {
    let node = Node()
    node.isLayerBacked = true
    node.backgroundColor = .green
    node.style.alignSelf = .stretch
    return node
}

@Suite @MainActor struct StackLayoutSpecBaselineSnapshotTests {
    /// Upstream `testStackLayoutSpec:sizeRange:subnodes:identifier:`: the stack in front of a white
    /// background node, then `testLayoutSpec:sizeRange:subnodes:identifier:`.
    private func verifyStackLayoutSpec(
        _ stackLayoutSpec: StackLayout,
        sizeRange: SizeRange,
        subnodes: [Node],
        test: String,
        identifier: String?,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let backgroundNode = Node()
        backgroundNode.isLayerBacked = true
        backgroundNode.backgroundColor = .white
        let layoutSpec = BackgroundLayout(child: stackLayoutSpec, background: backgroundNode)
        verifyLayoutSpec(
            layoutSpec,
            sizeRange: sizeRange,
            subnodes: [backgroundNode] + subnodes,
            test: test,
            identifier: identifier,
            sourceLocation: sourceLocation
        )
    }

    /// Upstream `testLayoutSpec:sizeRange:subnodes:identifier:`.
    private func verifyLayoutSpec(
        _ layoutSpec: any LayoutContainer,
        sizeRange: SizeRange,
        subnodes: [Node],
        test: String,
        identifier: String?,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let node = BaselineSnapshotHostNode(layoutSpecUnderTest: layoutSpec)
        for subnode in subnodes {
            node.add(subnode: subnode)
        }
        sizeToFit(node, sizeRange)
        expectTextSnapshot(
            node,
            suite: snapshotSuite,
            test: test,
            identifier: identifier,
            sourceLocation: sourceLocation
        )
    }

    /// Upstream `testStackLayoutSpecWithBaselineAlignment:identifier:`, snapshotting the baseline stack.
    private func verifyBaselineAlignment(
        _ baselineAlignment: AlignItems,
        identifier: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        precondition(
            baselineAlignment == .baselineFirst || baselineAlignment == .baselineLast,
            "Unexpected baseline alignment"
        )
        let textNodes = baselineDefaultTextNodes()
        textNodes[1].style.flexShrink = 1

        let stackLayoutSpec = StackLayout.horizontal()
        stackLayoutSpec.children = textNodes
        stackLayoutSpec.alignItems = baselineAlignment

        let size = SizeRange(
            min: CGSize(width: 150, height: 0),
            max: CGSize(width: 150, height: CGFloat.greatestFiniteMagnitude)
        )
        verifyStackLayoutSpec(
            stackLayoutSpec,
            sizeRange: size,
            subnodes: textNodes,
            test: "testBaselineAlignment",
            identifier: identifier,
            sourceLocation: sourceLocation
        )
    }

    // upstream: ASStackLayoutSpecSnapshotTests.testBaselineAlignment
    @Test func baselineAlignment() {
        verifyBaselineAlignment(.baselineFirst, identifier: "baselineFirst")
        verifyBaselineAlignment(.baselineLast, identifier: "baselineLast")
    }

    // upstream: ASStackLayoutSpecSnapshotTests.testNestedBaselineAlignments
    @Test func nestedBaselineAlignments() {
        let textNodes = baselineDefaultTextNodes()

        let stretchedNode = baselineStretchedNode()
        stretchedNode.style.height = Dimension(points: 100)

        let verticalStack = StackLayout.vertical()
        verticalStack.children = [stretchedNode, textNodes[1]]
        verticalStack.style.flexShrink = 1

        let horizontalStack = StackLayout.horizontal()
        horizontalStack.children = [textNodes[0], verticalStack]
        horizontalStack.alignItems = .baselineLast

        let subnodes: [Node] = [textNodes[0], textNodes[1], stretchedNode]

        let size = SizeRange(
            min: CGSize(width: 150, height: 0),
            max: CGSize(width: 150, height: CGFloat.greatestFiniteMagnitude)
        )
        verifyStackLayoutSpec(
            horizontalStack,
            sizeRange: size,
            subnodes: subnodes,
            test: "testNestedBaselineAlignments",
            identifier: nil
        )
    }

    // upstream: ASStackLayoutSpecSnapshotTests.testBaselineAlignmentWithSpaceBetween
    @Test func baselineAlignmentWithSpaceBetween() {
        let textNodes = baselineDefaultTextNodes()

        let stackLayoutSpec = StackLayout.horizontal()
        stackLayoutSpec.children = textNodes
        stackLayoutSpec.alignItems = .baselineFirst
        stackLayoutSpec.justifyContent = .spaceBetween

        let size = SizeRange(
            min: CGSize(width: 300, height: 0),
            max: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude)
        )
        verifyStackLayoutSpec(
            stackLayoutSpec,
            sizeRange: size,
            subnodes: textNodes,
            test: "testBaselineAlignmentWithSpaceBetween",
            identifier: nil
        )
    }

    // upstream: ASStackLayoutSpecSnapshotTests.testBaselineAlignmentWithStretchedItem
    @Test func baselineAlignmentWithStretchedItem() {
        let textNodes = baselineDefaultTextNodes()

        let stretchedNode = baselineStretchedNode()
        stretchedNode.style.flexShrink = 1
        stretchedNode.style.flexGrow = 1

        var children: [Node] = textNodes
        children.insert(stretchedNode, at: 1)

        let stackLayoutSpec = StackLayout.horizontal()
        stackLayoutSpec.children = children
        stackLayoutSpec.alignItems = .baselineLast
        stackLayoutSpec.justifyContent = .spaceBetween

        let size = SizeRange(
            min: CGSize(width: 300, height: 0),
            max: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude)
        )
        verifyStackLayoutSpec(
            stackLayoutSpec,
            sizeRange: size,
            subnodes: children,
            test: "testBaselineAlignmentWithStretchedItem",
            identifier: nil
        )
    }
}
