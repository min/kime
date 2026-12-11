import Foundation
import KimeMarkdown
@testable import KimeMarkdownUI
import Testing
import UIKit

/// `selectedMarkdown`: the source of wholly selected blocks, plain text for partly selected ones.
@Suite @MainActor struct MarkdownSelectionMarkdownTests {
    static let source = """
    # Title

    Some *emphasis* and `code`.

    - one
    - two

    ![Diagram](https://example.com/d.png)

    | A | B |
    |---|---|
    | 1 | 2 |

    Last paragraph.
    """

    func node() -> MarkdownNode {
        let environment = MarkdownEnvironment(imageLoader: FakeImageLoader(), imageCache: nil)
        let node = MarkdownNode(document: MarkdownDocument(), environment: environment)
        node.set(markdown: Self.source)
        return node
    }

    func range(of substring: String, in node: MarkdownNode) -> Range<Int> {
        let found = (node.selectableText as NSString).range(of: substring)
        return found.location..<NSMaxRange(found)
    }

    // new: selecting everything gives back the source, block by block
    @Test func everything() {
        let node = node()
        node.selectAll()
        #expect(node.selectedMarkdown() == Self.source)
    }

    // new: a block selected in part contributes its plain text; wholly selected blocks and the image
    // between them their source
    @Test func partAndWhole() {
        let node = node()
        let lower = range(of: "emphasis", in: node).lowerBound
        let upper = range(of: "Last", in: node).upperBound
        node.selectedRange = lower..<upper
        #expect(node.selectedMarkdown() == """
        emphasis and code.

        - one
        - two

        ![Diagram](https://example.com/d.png)

        | A | B |
        |---|---|
        | 1 | 2 |

        Last
        """)
        #expect(node.selectedText == "emphasis and code.\n\n•\tone\n•\ttwo\n\nDiagram\n\nA\tB\n1\t2\n\nLast")
    }

    // new: without a source (a document set directly) wholly selected blocks are plain text too; an
    // explicit source is used when given
    @Test func withoutSource() {
        let parsed = node()
        let document = parsed.document
        let node = MarkdownNode(document: document)
        node.selectedRange = range(of: "Title", in: node)
        #expect(node.selectedMarkdown() == "Title")
        #expect(node.selectedMarkdown(source: Self.source) == "# Title")
        node.clearSelection()
        #expect(node.selectedMarkdown() == nil)
        #expect(node.selectedText == nil)
    }

    // new: appending keeps the stream's source in step, so the source is still used
    @Test func streamedSource() {
        let node = node()
        node.append(markdown: "\n\nMore text.")
        node.selectedRange = range(of: "Last paragraph.\nMore text.", in: node)
        #expect(node.selectedMarkdown() == "Last paragraph.\n\nMore text.")
    }
}
