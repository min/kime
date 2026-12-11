import KimeMarkdown
@testable import KimeMarkdownUI
import Testing
import UIKit

/// What a reply shows while it streams: unfinished constructs at the open tail are held back instead of
/// flashing as raw text or empty shells, and everything is shown once the stream is finished.
@Suite(.serialized) @MainActor struct MarkdownStreamingTailTests {
    static let reply = """
    Here is the plan:

    ## What gets rebuilt

    | Change | Work done |
    |---|---|
    | Text added | that paragraph |
    | A new item | one new row |

    - First step
    - [ ] Second step
    - [x] Third step
      1. nested

    > A quote.

    | Not a table, just a pipe
    """

    /// A problem a shown document has while streaming, or nil.
    static func problem(_ blocks: [MarkdownBlock], isTail: Bool = true) -> String? {
        guard isTail, let last = blocks.last else { return nil }
        switch last.content {
        case .paragraph(let inlines):
            if MarkdownStreamingTail.lines(inlines).first?.hasPrefix("|") == true {
                return "a paragraph that starts with |"
            }
        case .heading(_, let content) where MarkdownStreamingTail.isEmpty(content):
            return "a heading without text"
        case .list(let list):
            guard let item = list.items.last else { return "a list without items" }
            if item.blocks.isEmpty {
                return "an empty list item"
            }
            if MarkdownStreamingTail.isTaskBoxInProgress(item.blocks) {
                return "a half-typed task box"
            }
            return problem(item.blocks)
        case .blockQuote(let children):
            return children.isEmpty ? "an empty quote" : problem(children)
        case .table(let table):
            if let row = table.rows.last, row.allSatisfy({ MarkdownStreamingTail.isEmpty($0.content) }) {
                return "an empty table row"
            }
        default:
            break
        }
        return nil
    }

    @Test(arguments: [1, 3, 24]) func nothingUnfinishedIsShownAfterAnyPiece(pieceLength: Int) {
        let node = MarkdownNode()
        let characters = Array(Self.reply)
        var start = 0
        while start < characters.count {
            let end = min(start + pieceLength, characters.count)
            node.append(markdown: String(characters[start..<end]))
            start = end
            let shown = node.blockNodes.map(\.block)
            let document = node.document.blocks
            if let problem = Self.problem(shown) {
                Issue
                    .record(
                        "after \(end) characters the reply shows \(problem): \(shown.last.map(String.init(describing:)) ?? "")"
                    )
            }
            // Only the open tail may differ from the document.
            #expect(shown.count >= document.count - 1)
            #expect(Array(shown.prefix(document.count - 1)) == Array(document.prefix(document.count - 1)))
        }
        node.finishStreaming()
        #expect(node.blockNodes.map(\.block) == node.document.blocks)
        if case .paragraph = node.blockNodes.last?.block.content {} else {
            Issue.record("the last line is not shown after finishStreaming")
        }
    }

    @Test func aHeaderRowBecomesATableWithoutShowingAsAParagraph() {
        let node = MarkdownNode()
        node.append(markdown: "Intro.\n\n| Change | Work done |\n")
        #expect(node.blockNodes.count == 1)
        node.append(markdown: "|---")
        #expect(node.blockNodes.count == 1)
        node.append(markdown: "|---|\n")
        #expect(node.blockNodes.count == 2)
        #expect(node.blockNodes.last is MarkdownTableBlockNode)
    }

    @Test func settingTheSourceShowsEverything() {
        let node = MarkdownNode()
        node.append(markdown: "Text.\n\n## ")
        #expect(node.blockNodes.count == 1)
        node.set(markdown: "Text.\n\n## ")
        #expect(node.blockNodes.count == 2)
        node.document = MarkdownDocument(parsing: "Text.\n\n- ")
        #expect(node.blockNodes.count == 2)
    }

    @Test func theDocumentNodeHoldsBackTheSameTail() async {
        let node = MarkdownDocumentNode()
        let host = DocumentHost(node)
        node.append(markdown: "Intro.\n\n| Change | Work done |\n")
        await host.update()
        #expect(host.view.numberOfItems(inSection: 0) == 1)
        node.append(markdown: "|---|---|\n| a | b |\n")
        await host.update()
        #expect(host.view.numberOfItems(inSection: 0) == 2)
        node.append(markdown: "\n## ")
        await host.update()
        #expect(host.view.numberOfItems(inSection: 0) == 2)
        node.finishStreaming()
        await host.update()
        #expect(host.view.numberOfItems(inSection: 0) == 3)
    }
}
