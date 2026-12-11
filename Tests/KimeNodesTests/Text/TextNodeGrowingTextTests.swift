import Foundation
import KimeDisplay
@testable import KimeNodes
import KimeText
import Testing
import UIKit

// Group: T (text). New: a text node whose text grew since its last measurement (streamed text) typesets only
// the new lines, keeping the earlier lines of its last layout, and measures the same as a fresh node.

@Suite struct TextNodeGrowingTextTests {
    private static let font = UIFont.systemFont(ofSize: 15)

    private func text(_ string: String) -> AttributedText {
        AttributedText(attributedString: NSAttributedString(string: string, attributes: [.font: Self.font]))
    }

    // new: TextNode.size(fitting:) builds the grown text's layout from the last measured layout
    @Test func grownTextKeepsEarlierLines() throws {
        let base = String(repeating: "Words streamed into a reply, a piece a frame. ", count: 12)
        let node = TextNode()
        node.attributedText = text(base)
        let range = textTestRange(240, .greatestFiniteMagnitude)
        _ = node.measure(sizeRange: range)
        let first = try #require(node.textStorage.withLock { $0.lastLayout })

        node.attributedText = text(base + "And then some more words")
        let grownSize = node.measure(sizeRange: range).size
        let grown = try #require(node.textStorage.withLock { $0.lastLayout })
        #expect(grown !== first)
        #expect(grown.resumedLineCount >= first.lines.count - 2)

        let fresh = TextNode()
        fresh.attributedText = text(base + "And then some more words")
        #expect(fresh.measure(sizeRange: range).size == grownSize)
        let freshLayout = try #require(fresh.textStorage.withLock { $0.lastLayout })
        #expect(grown.lines.map(\.range) == freshLayout.lines.map(\.range))
        #expect(grown.lines.map(\.position) == freshLayout.lines.map(\.position))
    }
}
