import KimeDisplay
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeUITestSupport
import Testing
import UIKit

/// How a new document is applied: nodes are kept by block identifier, unchanged blocks are not
/// measured again, changed blocks update in place, and only a change of kind replaces a node.
@Suite struct MarkdownUpdateTests {
    func computations(_ nodes: [MarkdownBlockNode]) -> [Int] {
        nodes.map { $0.layoutComputations.load(ordering: .relaxed) }
    }

    // new: the streaming case — appending to the last paragraph of 50 blocks keeps the other 49 nodes and
    // their layouts
    @Test func appendingToTheLastParagraphKeepsTheOtherBlocks() {
        let node = MarkdownNode(document: paragraphs(50))
        layOut(node, width: 320)
        let before = node.blockNodes
        let countsBefore = computations(before)
        #expect(before.count == 50)
        #expect(countsBefore.allSatisfy { $0 >= 1 })

        var blocks = paragraphs(50).blocks
        blocks[49] = paragraph(
            50,
            "Paragraph 50 with some words to wrap across a line or two, and more streamed words."
        )
        node.document = MarkdownDocument(blocks: blocks)
        let height = layOut(node, width: 320)

        let after = node.blockNodes
        let countsAfter = computations(after)
        #expect(zip(before, after).allSatisfy { $0 === $1 })
        #expect(Array(countsAfter.prefix(49)) == Array(countsBefore.prefix(49)))
        #expect(countsAfter[49] > countsBefore[49])
        #expect(attributedText(after[49]).string.hasSuffix("more streamed words."))
        #expect(height.height > 0)
    }

    // new: an identical document is a no-op — no invalidation, no layout
    @Test func equalDocumentDoesNothing() {
        let node = MarkdownNode(document: paragraphs(5))
        layOut(node, width: 320)
        let counts = computations(node.blockNodes)
        node.document = paragraphs(5)
        layOut(node, width: 320)
        #expect(computations(node.blockNodes) == counts)
    }

    // new: same identifier and kind updates in place; a different kind replaces the node; new identifiers
    // get new nodes and removed ones are dropped
    @Test func identityRules() {
        let node = MarkdownNode(document: doc(paragraph(1, "a"), heading(2, level: 2, "b"), paragraph(3, "c")))
        let old = node.blockNodes
        node.document = doc(
            paragraph(1, "a changed"),
            heading(2, level: 3, "b"),
            code(3, "c"),
            paragraph(4, "d")
        )
        let new = node.blockNodes
        #expect(new[0] === old[0])
        #expect(new[1] === old[1])
        #expect(new[2] !== old[2])
        #expect(new[2] is MarkdownCodeBlockNode)
        #expect(new.count == 4)
        #expect(attributedText(new[0]).string == "a changed")

        node.document = doc(paragraph(4, "d"), paragraph(1, "a changed"))
        #expect(node.blockNodes[0] === new[3])
        #expect(node.blockNodes[1] === new[0])
    }

    // new: nested blocks keep their nodes too — a list canvas, a quote's paragraph
    @Test func nestedIdentity() throws {
        let node = MarkdownNode(document: doc(
            list(1, item(10, paragraph(11, "one")), item(20, paragraph(21, "two"))),
            quote(2, paragraph(30, "quoted"), paragraph(31, "more"))
        ))
        layOut(node, width: 320)
        let listNode = try #require(node.blockNodes[0] as? MarkdownListBlockNode)
        let quoteNode = try #require(node.blockNodes[1] as? MarkdownQuoteBlockNode)
        let initialCanvas = try #require(listNode.canvasNode)
        let quoted = quoteNode.children
        let quotedCounts = computations(quoted)

        node.document = doc(
            MarkdownBlock(id: id(1), content: .list(MarkdownList(isOrdered: false, start: 1, isTight: true, items: [
                item(10, paragraph(11, "one")),
                item(20, paragraph(21, "two, longer")),
                item(40, paragraph(41, "three")),
            ]))),
            quote(2, paragraph(30, "quoted"), paragraph(31, "more"))
        )
        layOut(node, width: 320)
        #expect(node.blockNodes[0] === listNode)
        #expect(listNode.canvasNode === initialCanvas)
        #expect(initialCanvas.rows.count == 3)
        #expect(node.blockNodes[1] === quoteNode)
        #expect(computations(quoteNode.children) == quotedCounts)
        #expect(zip(quoteNode.children, quoted).allSatisfy { $0 === $1 })
    }

    // new: `MarkdownBlockNode` shows one block standalone and updates in place
    @Test func standaloneBlockNode() {
        let environment = MarkdownEnvironment()
        let node = MarkdownBlockNode.node(block: paragraph(1, "first"), reusing: nil, environment: environment)
        let small = layOut(node, width: 200)
        #expect(node.canUpdate(block: paragraph(1, "second")))
        #expect(!node.canUpdate(block: code(1, "x")))
        #expect(node.update(block: paragraph(1, "second, which is long enough to wrap onto a few more lines here")))
        let large = layOut(node, width: 200)
        #expect(large.height > small.height)
        let reused = MarkdownBlockNode.node(block: paragraph(1, "third"), reusing: node, environment: environment)
        #expect(reused === node)
        let replaced = MarkdownBlockNode.node(block: rule(1), reusing: node, environment: environment)
        #expect(replaced !== node)
    }

    // new: setting the document from a background thread, before the node is loaded
    @Test func backgroundUpdateBeforeLoad() async {
        let node = MarkdownNode()
        await Task.detached {
            node.document = paragraphs(20)
            layOut(node, width: 320)
        }.value
        #expect(node.blockNodes.count == 20)
        #expect(node.measuredSize.height > 0)
    }

    // new: setting the document from background threads after the node is loaded and on screen, while the
    // main thread lays it out
    @Test @MainActor func backgroundUpdatesAfterLoad() async {
        let node = MarkdownNode(document: paragraphs(3))
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 800))
        node.frame = CGRect(x: 0, y: 0, width: 320, height: 800)
        window.addSubview(node.view)
        node.layoutIfNeeded()
        await withTaskGroup(of: Void.self) { group in
            for step in 4...24 {
                group.addTask {
                    node.document = paragraphs(step)
                }
            }
            for _ in 0..<5 {
                node.setNeedsLayout()
                node.layoutIfNeeded()
                await Task.yield()
            }
        }
        node.document = paragraphs(24)
        node.setNeedsLayout()
        node.layoutIfNeeded()
        #expect(node.blockNodes.count == 24)
        #expect(node.subnodes.count == 24)
        #expect(node.subnodes.allSatisfy { $0.isLoaded })
        node.view.removeFromSuperview()
    }

    // new: a hand-built stream of growing documents, as a parser would emit while an LLM writes
    @Test func streamingSequence() {
        let node = MarkdownNode()
        let words = "The quick brown fox jumps over the lazy dog again and again".split(separator: " ")
        var reused = 0
        var previousFirst: MarkdownBlockNode?
        var headingComputations: Int?
        for count in 1...words.count {
            let text = words.prefix(count).joined(separator: " ")
            node.document = doc(heading(1, level: 1, "Title"), paragraph(2, text))
            layOut(node, width: 300)
            if let previousFirst, previousFirst === node.blockNodes[0] {
                reused += 1
            }
            previousFirst = node.blockNodes[0]
            headingComputations = headingComputations ?? node.blockNodes[0].layoutComputations.load(ordering: .relaxed)
        }
        #expect(reused == words.count - 1)
        #expect(node.blockNodes[0].layoutComputations.load(ordering: .relaxed) == headingComputations)
    }

    // new: the parser-backed entry points (enabled when the parser lands)
    @Test func markdownString() {
        let node = MarkdownNode(markdown: "# Title\n\nSome *text*.")
        #expect(node.blockNodes.count == 2)
        #expect(node.blockNodes[0].block.content.isHeading)
    }

    @Test func appendStreamsIntoTheLastBlock() {
        let node = MarkdownNode()
        node.append(markdown: "# Title\n\nFirst para")
        layOut(node, width: 320)
        let first = node.blockNodes
        node.append(markdown: "graph continues")
        layOut(node, width: 320)
        #expect(node.blockNodes.count == 2)
        #expect(node.blockNodes[0] === first[0])
        #expect(node.blockNodes[1] === first[1])
        #expect(attributedText(node.blockNodes[1]).string == "First paragraph continues")
    }

    @Test func setMarkdownResetsTheStream() {
        let node = MarkdownNode()
        node.append(markdown: "one")
        node.set(markdown: "- a\n- b")
        #expect(node.blockNodes.count == 1)
        #expect(node.blockNodes[0] is MarkdownListBlockNode)
    }
}

extension MarkdownBlock.Content {
    var isHeading: Bool {
        if case .heading = self {
            return true
        }
        return false
    }
}
