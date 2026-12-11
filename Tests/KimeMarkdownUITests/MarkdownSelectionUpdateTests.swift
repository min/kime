import Foundation
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

/// A selection while the document changes underneath it (streaming): it stays on the same text when
/// that text still exists, is clamped or cleared otherwise, and no update crashes with any selection.
@Suite(.serialized) @MainActor struct MarkdownSelectionUpdateTests {
    static let base = [
        paragraph(1, "The first paragraph stays the same."),
        paragraph(2, "So does the second one."),
        paragraph(3, "The last paragraph is still"),
    ]

    // new: appending to the last paragraph (a streamed reply) keeps a selection in earlier blocks on
    // the same text and at the same offsets
    @Test func appendKeepsSelection() {
        let harness = SelectionHarness(MarkdownDocument(blocks: Self.base))
        defer { harness.tearDown() }
        let node = harness.node
        node.selectedRange = harness.range(of: "first paragraph stays")
        let before = node.selectedRange
        for ending in [" streaming", " streaming in, word", " streaming in, word by word."] {
            var blocks = Self.base
            blocks[2] = paragraph(3, "The last paragraph is still" + ending)
            node.document = MarkdownDocument(blocks: blocks)
            harness.layOutInWindow()
            #expect(node.selectedRange == before)
            #expect(node.selectedText == "first paragraph stays")
        }
        // New blocks at the end change nothing either.
        node.document = MarkdownDocument(blocks: Self.base + [paragraph(4, "A new block.")])
        harness.layOutInWindow()
        #expect(node.selectedText == "first paragraph stays")
    }

    // new: a selection that ends inside the growing paragraph stays on its text as it grows
    @Test func selectionInGrowingParagraph() {
        let harness = SelectionHarness(MarkdownDocument(blocks: Self.base))
        defer { harness.tearDown() }
        let node = harness.node
        let lower = harness.offset(of: "second one")
        let upper = harness.range(of: "last paragraph").upperBound
        node.selectedRange = lower..<upper
        var blocks = Self.base
        blocks[2] = paragraph(3, "The last paragraph is still growing.")
        node.document = MarkdownDocument(blocks: blocks)
        harness.layOutInWindow()
        #expect(node.selectedText == "second one.\n\nThe last paragraph")
    }

    // new: a block inserted before the selection shifts its offsets but not its text
    @Test func insertionBeforeSelection() {
        let harness = SelectionHarness(MarkdownDocument(blocks: Self.base))
        defer { harness.tearDown() }
        let node = harness.node
        node.selectedRange = harness.range(of: "does the second")
        node.document = MarkdownDocument(blocks: [heading(9, level: 1, "Inserted")] + Self.base)
        harness.layOutInWindow()
        #expect(node.selectedText == "does the second")
        #expect(node.selectedRange == harness.range(of: "does the second"))
    }

    // new: when the text before an end changes, that end is clamped into its node; when a selected
    // node disappears, the selection is cleared (and the change callback fires)
    @Test func clampAndClear() {
        let harness = SelectionHarness(MarkdownDocument(blocks: Self.base))
        defer { harness.tearDown() }
        let node = harness.node
        let changes = Mutex(0)
        node.onSelectionChange = { _ in changes.withLock { $0 += 1 } }
        let lower = harness.offset(of: "stays the same")
        node.selectedRange = lower..<harness.range(of: "So does").upperBound
        var blocks = Self.base
        blocks[0] = paragraph(1, "Short.")
        node.document = MarkdownDocument(blocks: blocks)
        harness.layOutInWindow()
        // The start's text changed before it: clamped to the end of "Short."; the end's did not.
        #expect(node.selectedText == "\n\nSo does")
        // A selection inside the changed text collapses, which clears it.
        node.selectedRange = 2..<5
        blocks[0] = paragraph(1, "S")
        node.document = MarkdownDocument(blocks: blocks)
        harness.layOutInWindow()
        #expect(node.selectedRange == nil)
        node.selectedRange = 0..<1
        // The block becomes a code block: a new node, the selection goes.
        blocks[0] = code(1, "print(1)")
        node.document = MarkdownDocument(blocks: blocks)
        harness.layOutInWindow()
        #expect(node.selectedRange == nil)
        #expect(changes.withLock { $0 } >= 3)
        // Removing every block with a selection.
        node.selectedRange = 0..<3
        node.document = MarkdownDocument()
        harness.layOutInWindow()
        #expect(node.selectedRange == nil)
        #expect(node.selectableText.isEmpty)
    }

    // new: updates applied from a background thread remap the selection on the main thread
    @Test func backgroundUpdate() async {
        let harness = SelectionHarness(MarkdownDocument(blocks: Self.base))
        defer { harness.tearDown() }
        let node = harness.node
        node.selectedRange = harness.range(of: "So does")
        let blocks = [heading(9, level: 1, "Inserted")] + Self.base
        await Task.detached { node.document = MarkdownDocument(blocks: blocks) }.value
        await waitUntil { node.selectableText.hasPrefix("Inserted") }
        #expect(node.selectedRange == harness.range(of: "So does"))
        harness.layOutInWindow()
        #expect(node.selectedText == "So does")
    }

    // new: hundreds of random updates with random selections never crash and always leave the selection
    // inside the text
    @Test func randomUpdates() {
        let harness = SelectionHarness(MarkdownDocument(blocks: Self.base))
        defer { harness.tearDown() }
        let node = harness.node
        var generator = SeededGenerator(seed: 42)
        let words = ["alpha", "beta", "gamma", "delta", "epsilon", "zeta"]
        for step in 0..<300 {
            var blocks: [MarkdownBlock] = []
            for number in 0..<UInt64.random(in: 0...6, using: &generator) {
                let identifier = number + 1
                let sentence = (0..<Int.random(in: 0...8, using: &generator))
                    .map { _ in words.randomElement(using: &generator) ?? "" }.joined(separator: " ")
                let block: MarkdownBlock = switch Int.random(in: 0...5, using: &generator) {
                case 0: heading(identifier, level: 2, sentence)
                case 1: list(identifier, item(identifier * 100, paragraph(identifier * 1000, sentence)))
                case 2: code(identifier, sentence)
                case 3: table(identifier, header: [sentence, "x"], rows: [["1", sentence]])
                case 4: quote(identifier, paragraph(identifier * 10, sentence))
                default: paragraph(identifier, sentence)
                }
                blocks.append(block)
            }
            node.document = MarkdownDocument(blocks: blocks)
            if step.isMultiple(of: 3) {
                harness.layOutInWindow()
            }
            let length = (node.selectableText as NSString).length
            if Bool.random(using: &generator), length > 0 {
                let lower = Int.random(in: 0...length, using: &generator)
                node.selectedRange = lower..<Int.random(in: lower...length, using: &generator)
            }
            _ = harness.input.selectionRects(for: harness.range(0, length))
            _ = harness.input.closestPosition(to: CGPoint(x: 50, y: CGFloat(step % 200)))
            _ = node.selectedText
            _ = node.selectedMarkdown()
            if let range = node.selectedRange {
                #expect(range.lowerBound >= 0 && range.upperBound <= length)
            }
        }
    }
}
