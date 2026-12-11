import Foundation
import KimeDisplay
@testable import KimeNodes
import KimeText
import Testing
import UIKit

// Group: T (text). New (perf2-text, round 2): the draw uses the node's measured layout when it is
// the layout the shared cache would give, also after the cache dropped it.

@Suite(.serialized) struct TextNodeDrawnLayoutTests {
    private func measuredNode(_ string: String) -> (TextNode, CGSize) {
        let node = TextNode()
        node.attributedText = AttributedText(attributedString: NSAttributedString(
            string: string,
            attributes: [.font: UIFont.systemFont(ofSize: 15)]
        ))
        let size = node.measure(sizeRange: textTestRange(200, .greatestFiniteMagnitude)).size
        node.frame = CGRect(origin: .zero, size: size)
        return (node, size)
    }

    // new: ASTextNode2 drawRect: lays out with the compatible cached layout
    @Test func drawUsesTheMeasuredLayoutAfterEviction() throws {
        let (node, _) = measuredNode("A text long enough to wrap onto a second line at this width.")
        let measured = try #require(node.textStorage.withLock { $0.lastLayout })
        TextLayoutCache.shared.removeAll()
        let parameters = try #require(node.drawParameters() as? TextNode.DrawParameters)
        let drawn = try #require(TextNode.drawnLayout(parameters))
        // The bounds are the measured size: the measured layout, reused at that size.
        #expect(drawn.lines.map(\.range) == measured.lines.map(\.range))
        #expect(drawn.lines.map(\.position) == measured.lines.map(\.position))
        #expect(drawn.textBoundingSize == measured.textBoundingSize)
        // The draw did not lay the text out again through the cache. (Only this node's text is
        // checked: other suites run in parallel and fill the shared cache with their own texts.)
        let text = try #require(node.attributedText)
        #expect(!TextLayoutCache.shared.textsByRecency.contains(text))
    }

    // new: a changed text or container is laid out (through the cache) as before
    @Test func changedTextIsLaidOutAgain() throws {
        let (node, size) = measuredNode("Hello there")
        node.attributedText = AttributedText(attributedString: NSAttributedString(
            string: "Something else",
            attributes: [.font: UIFont.systemFont(ofSize: 15)]
        ))
        node.frame = CGRect(origin: .zero, size: size)
        let parameters = try #require(node.drawParameters() as? TextNode.DrawParameters)
        let drawn = try #require(TextNode.drawnLayout(parameters))
        #expect(drawn.text.string == "Something else")

        var narrow = parameters
        narrow.container.size.width = 5
        let reference = try #require(TextLayout(container: narrow.container, text: narrow.rawText))
        let drawnNarrow = try #require(TextNode.drawnLayout(narrow))
        #expect(drawnNarrow.lines.map(\.range) == reference.lines.map(\.range))
    }
}
