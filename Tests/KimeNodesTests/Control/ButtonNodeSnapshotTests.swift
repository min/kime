import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeTestSupport
import KimeUITestSupport
import Testing
import UIKit

// Group: C (controls).
// Upstream: Tests/ASButtonNodeSnapshotTests.mm. Compared against upstream's reference images
// (Fixtures/ReferenceImages_64/ASButtonNodeSnapshotTests). Needs TextNode (group T) and ImageNode
// (group I) to render.

private let snapshotSuite = "ASButtonNodeSnapshotTests"

@Suite @MainActor struct ButtonNodeSnapshotTests {
    private func verify(
        _ node: Node,
        test: String,
        identifier: String? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let result = SnapshotSupport.verify(
            node,
            SnapshotReference(suite: snapshotSuite, test: test, identifier: identifier)
        )
        #expect(result.matches, "\(result)", sourceLocation: sourceLocation)
    }

    /// Upstream `testImage`.
    private func testImage() throws -> UIImage {
        try #require(controlTestLogoImage(), "logo-square.png fixture is missing")
    }

    // upstream: ASButtonNodeSnapshotTests.testTintColor
    @Test func tintColor() throws {
        let node = ButtonNode()
        node.tintColor = .red
        try node.set(image: testImage(), state: .normal)
        node.set(title: "Press Me", font: .systemFont(ofSize: 48), color: nil, state: .normal)
        node.imageNode.style.width = Dimension(points: 200)
        node.imageNode.style.height = Dimension(points: 200)
        sizeToFit(node, CGSize(width: 1000, height: 1000))
        verify(node, test: "testTintColor")
    }

    // upstream: ASButtonNodeSnapshotTests.testChangingTintColor
    @Test func changingTintColor() throws {
        let node = ButtonNode()
        node.tintColor = .red
        try node.set(image: testImage(), state: .normal)
        node.set(title: "Press Me", font: .systemFont(ofSize: 48), color: nil, state: .normal)
        node.imageNode.style.width = Dimension(points: 200)
        node.imageNode.style.height = Dimension(points: 200)
        sizeToFit(node, CGSize(width: 1000, height: 1000))
        verify(node, test: "testChangingTintColor")

        node.tintColor = .blue
        verify(node, test: "testChangingTintColor", identifier: "modified_tint")
    }

    // upstream: ASButtonNodeSnapshotTests.testTintColorWithForegroundColorSet
    @Test func tintColorWithForegroundColorSet() throws {
        let node = ButtonNode()
        node.tintColor = .red
        try node.set(image: testImage(), state: .normal)
        node.set(title: "Press Me", font: .systemFont(ofSize: 48), color: .blue, state: .normal)
        node.imageNode.style.width = Dimension(points: 200)
        node.imageNode.style.height = Dimension(points: 200)
        sizeToFit(node, CGSize(width: 1000, height: 1000))
        verify(node, test: "testTintColorWithForegroundColorSet")
    }

    // upstream: ASButtonNodeSnapshotTests.testTintColorWithInheritedTintColor
    @Test func tintColorWithInheritedTintColor() throws {
        let container = Node()
        container.tintColor = .red

        // Add to hierarchy, assert new tint is picked up
        let node = ButtonNode()
        container.add(subnode: node)
        try node.set(image: testImage().withRenderingMode(.alwaysTemplate), state: .normal)
        node.set(title: "Press Me", font: .systemFont(ofSize: 48), color: nil, state: .normal)
        node.imageNode.style.width = Dimension(points: 200)
        node.imageNode.style.height = Dimension(points: 200)
        container.style.preferredSize = CGSize(width: 1000, height: 1000)
        sizeToFit(node, CGSize(width: 1000, height: 1000))
        // Force load so the superview is set for the button's view
        _ = container.view
        verify(node, test: "testTintColorWithInheritedTintColor", identifier: "red_inherited_tint")

        // Change hierarchy, assert new tint is picked up
        let container2 = Node()
        container2.tintColor = .green
        container2.style.preferredSize = CGSize(width: 1000, height: 1000)
        container2.add(subnode: node)
        sizeToFit(node, CGSize(width: 1000, height: 1000))
        // Force load so the superview is set for the button's view
        _ = container2.view
        verify(node, test: "testTintColorWithInheritedTintColor", identifier: "green_inherited_tint")
    }
}
