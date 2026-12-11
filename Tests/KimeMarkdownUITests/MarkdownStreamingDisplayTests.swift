import KimeDisplay
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeUITestSupport
import Testing
import UIKit

/// What a streamed update looks like on screen: a text node's previous drawing is never scaled to new
/// bounds, and small text changed by an append is drawn in the commit that resizes its node.
@Suite @MainActor struct MarkdownStreamingDisplayTests {
    private func textNodes(_ node: MarkdownNode) -> [Node] {
        node.textSegments.map { segment in
            switch segment.target {
            case .node(let textNode): textNode
            case .canvas(let canvas): canvas.owner
            }
        }
    }

    private func lastParagraph(_ node: MarkdownNode) throws -> MarkdownTextNode {
        try #require((node.blockNodes.last as? MarkdownTextBlockNode)?.textNode)
    }

    @Test func drawingsAreAnchoredAtTheTextStartNotScaled() {
        let node =
            MarkdownNode(
                markdown: "# Title\n\nSome text.\n\n- item\n\n| a | b |\n|---|---|\n| c | d |\n\n```\ncode\n```\n"
            )
        let nodes = textNodes(node)
        #expect(nodes.count >= 9)
        #expect(nodes.allSatisfy { $0.contentMode == .topLeft })

        let rightToLeft = MarkdownNode(markdown: "Some text.")
        var traits = TraitCollection()
        traits.layoutDirection = .rightToLeft
        traits.displayScale = 3
        rightToLeft.traitCollection = traits
        #expect(textNodes(rightToLeft).allSatisfy { $0.contentMode == .topRight })
    }

    @Test func appendedSmallTextDisplaysSynchronouslyOnce() throws {
        let node = MarkdownNode()
        node.append(markdown: "The node keeps a stream, so each")
        let first = try lastParagraph(node)
        #expect(!first.displaysAsynchronously)

        node.frame = CGRect(origin: .zero, size: layOut(node, width: 320))
        node.view.layoutIfNeeded()
        first.layer.displayIfNeeded()
        #expect(first.layer.contents != nil)
        #expect(first.layer.contentsScale == first.contentsScaleForDisplay)
        #expect(first.displaysAsynchronously)

        // An append that resizes the node draws in the commit that lays it out at its new size.
        node.append(markdown: " append costs time, and the text wraps onto a second line by now")
        let same = try lastParagraph(node)
        #expect(same === first)
        let sizeBefore = same.bounds.size
        node.frame = CGRect(origin: .zero, size: layOut(node, width: 320))
        node.view.layoutIfNeeded()
        #expect(same.bounds.size != sizeBefore)
        #expect(!same.displaysAsynchronously)
        same.layer.displayIfNeeded()
        #expect(same.displaysAsynchronously)

        // An append that keeps the node's size is drawn asynchronously: the old drawing still fits.
        let size = same.bounds.size
        node.append(markdown: " a")
        node.frame = CGRect(origin: .zero, size: layOut(node, width: 320))
        node.view.layoutIfNeeded()
        #expect(same.bounds.size == size)
        #expect(same.displaysAsynchronously)
    }

    @Test func settingADocumentDisplaysAsynchronously() {
        let node = MarkdownNode(markdown: "One paragraph.\n\nAnother one.")
        #expect(textNodes(node).allSatisfy { $0.displaysAsynchronously })
        node.set(markdown: "One paragraph, changed.\n\nAnother one.")
        #expect(textNodes(node).allSatisfy { $0.displaysAsynchronously })
        node.document = MarkdownDocument(parsing: "One paragraph, changed again.")
        #expect(textNodes(node).allSatisfy { $0.displaysAsynchronously })
    }

    @Test func streamedCodeIsAnchoredTopLeftAndDrawnAtItsScale() throws {
        let node = MarkdownNode()
        var traits = TraitCollection()
        traits.layoutDirection = .rightToLeft
        traits.displayScale = 3
        node.traitCollection = traits
        node.append(markdown: "```swift\nlet a = 1\n")
        let code = try #require(node.blockNodes.last as? MarkdownCodeBlockNode)
        // Code is laid out left to right in every direction, so its drawing stays at the top left.
        #expect(code.codeNode.contentMode == .topLeft)
        #expect(!code.codeNode.displaysAsynchronously)
        for line in 2...12 {
            node.append(markdown: "let value\(line) = \(line)\n")
            node.frame = CGRect(origin: .zero, size: layOut(node, width: 320))
            node.view.layoutIfNeeded()
            code.codeNode.layer.displayIfNeeded()
            #expect(code.codeNode.contentMode == .topLeft)
            #expect(code.codeNode.layer.contents != nil)
            #expect(code.codeNode.layer.contentsScale == code.codeNode.contentsScaleForDisplay)
        }
    }

    @Test func streamedTableColumnsShrinkOnlyForAWiderWord() throws {
        let source = """
        | Change | Work done |
        |---|---|
        | Text added to the last paragraph | that paragraph's text node |
        | A new list item | one new row in the list, measured on its own |
        | A closed block | nothing: same node, same layout |

        """
        let node = MarkdownNode()
        var previous: [CGFloat] = []
        var previousMinimums: [CGFloat] = []
        for character in source {
            node.append(markdown: String(character))
            layOut(node, width: 320)
            guard let table = node.blockNodes.last as? MarkdownTableBlockNode else { continue }
            let widths = table.gridNode.columnWidths
            let minimums = table.gridNode.minimumWidthsForTesting
            if widths.count == previous.count, zip(widths, previous).contains(where: { $0 < $1 }) {
                // A column gives up width only when another must grow to fit a longer word.
                #expect(
                    minimums.count == previousMinimums.count && zip(minimums, previousMinimums).contains { $0 > $1 },
                    "\(previous) -> \(widths)"
                )
            }
            previous = widths
            previousMinimums = minimums
        }
        let table = try #require(node.blockNodes.last as? MarkdownTableBlockNode)
        #expect(
            table.gridNode.columnWidths.reduce(0, +) <= 320,
            "\(table.gridNode.columnWidths) \(table.gridNode.naturalWidthsForTesting) \(table.gridNode.minimumWidthsForTesting)"
        )

        // A document set at once gets the usual widths.
        let staticNode = MarkdownNode(markdown: source)
        layOut(staticNode, width: 320)
        let fresh = try #require(staticNode.blockNodes.last as? MarkdownTableBlockNode)
        let natural = MarkdownTableGridNode.columnWidths(
            natural: fresh.gridNode.naturalWidthsForTesting,
            minimums: fresh.gridNode.minimumWidthsForTesting,
            availableWidth: 320 - fresh.gridNode.borderWidthForTesting * 3
        )
        #expect(fresh.gridNode.columnWidths == natural, "\(fresh.gridNode.columnWidths) \(natural)")
    }

    @Test func appendedLongTextDisplaysAsynchronously() throws {
        let node = MarkdownNode()
        let words = String(repeating: "word ", count: MarkdownTextNode.synchronousDisplayLength / 5 + 20)
        node.append(markdown: words)
        #expect(try lastParagraph(node).displaysAsynchronously)
    }
}
