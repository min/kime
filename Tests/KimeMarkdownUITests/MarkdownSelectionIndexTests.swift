import Foundation
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeUITestSupport
import Testing
import UIKit

/// The document-wide character index behind selection: offsets ↔ text nodes, the selectable string and
/// the copied text for every kind of block. Expected strings follow the rules in
/// Docs/Markdown/Selection.md (one separator character per node boundary in the index; `\n\n` between
/// blocks, `\n` between items and rows, `\t` between cells and after markers in copied text).
@Suite @MainActor struct MarkdownSelectionIndexTests {
    static let allKinds = doc(
        heading(1, level: 2, "Title"),
        paragraph(2, inlines: [text("Run "), .code("ls"), text(" now")]),
        list(3, item(31, paragraph(311, "milk")), item(32, paragraph(321, "eggs"))),
        quote(4, paragraph(41, "Quoted")),
        table(5, header: ["A", "B"], rows: [["1", "2"]]),
        code(6, "let x = 1\n", language: "swift"),
        details(7, summary: "More", open: true, paragraph(71, "Hidden body")),
        math(8, "x^2"),
        paragraph(9, "End")
    )

    func index(_ document: MarkdownDocument, environment: MarkdownEnvironment? = nil) -> MarkdownSelectionIndex {
        let node = environment.map { MarkdownNode(document: document, environment: $0) }
            ?? MarkdownNode(document: document)
        return MarkdownSelectionIndex(blocks: node.selectionBlocks())
    }

    func all(_ index: MarkdownSelectionIndex) -> NSRange {
        NSRange(location: 0, length: index.length)
    }

    func range(of substring: String, in index: MarkdownSelectionIndex) -> NSRange {
        (index.string as NSString).range(of: substring)
    }

    /// From the start of `first` to the end of `last`.
    func range(from first: String, to last: String, in index: MarkdownSelectionIndex) -> NSRange {
        let lower = range(of: first, in: index).location
        let upper = NSMaxRange(range(of: last, in: index))
        return NSRange(location: lower, length: upper - lower)
    }

    // new: the selectable string has every content node once, one separator between nodes, no markers
    // and no code header
    @Test func selectableString() {
        let index = index(Self.allKinds)
        let string = index.string
            .replacingOccurrences(of: "\u{200A}", with: "")
            .replacingOccurrences(of: "\u{FFFC} ", with: "")
        #expect(string == "Title\nRun ls now\nmilk\neggs\nQuoted\nA\tB\n1\t2\nlet x = 1\nMore\nHidden body\nx^2\nEnd")
        #expect((index.string as NSString).length == index.length)
        #expect(!index.string.contains("swift"))
        #expect(!index.string.contains("•"))
        #expect(index.blocks.count == 9)
    }

    // new: copying everything gives readable plain text for every block kind
    @Test func copyEverything() {
        let index = index(Self.allKinds)
        #expect(index.copyText(in: all(index)) == """
        Title

        Run ls now

        •\tmilk
        •\teggs

        Quoted

        A\tB
        1\t2

        let x = 1

        More

        Hidden body

        x^2

        End
        """)
    }

    // new: offsets map to (node, offset) and back; a separator belongs to the end of the node before it
    @Test func offsetMapping() throws {
        let index = index(doc(paragraph(1, "abc"), paragraph(2, "de"), paragraph(3, "")))
        #expect(index.length == 3 + 1 + 2 + 1 + 0)
        #expect(index.entries.map(\.start) == [0, 4, 7])
        #expect(try #require(index.location(of: 0)) == (0, 0))
        #expect(try #require(index.location(of: 2)) == (0, 2))
        #expect(try #require(index.location(of: 3)) == (0, 3))
        #expect(try #require(index.location(of: 4)) == (1, 0))
        #expect(try #require(index.location(of: 6)) == (1, 2))
        #expect(try #require(index.location(of: 7)) == (2, 0))
        #expect(try #require(index.location(of: 99)) == (2, 0))
        #expect(try #require(index.location(of: -5)) == (0, 0))
        #expect(index.entries(overlapping: NSRange(location: 2, length: 3)) == 0..<2)
        #expect(index.text(in: NSRange(location: 1, length: 5)) == "bc\nde")
        #expect(index.range(ofBlock: 1) == NSRange(location: 4, length: 2))
        #expect(MarkdownSelectionIndex.empty.location(of: 0) == nil)
        #expect(MarkdownSelectionIndex.empty.copyText(in: NSRange(location: 0, length: 4)).isEmpty)
    }

    // new: a word inside one list item copies without its marker; across items the markers come along
    @Test func listMarkers() {
        let index = index(doc(
            paragraph(1, "Shopping"),
            list(2, item(21, paragraph(211, "milk")), item(22, paragraph(221, "eggs")))
        ))
        #expect(index.copyText(in: range(of: "milk", in: index)) == "milk")
        #expect(index.copyText(in: range(from: "ilk", to: "eg", in: index)) == "ilk\n•\teg")
        #expect(index.copyText(in: range(from: "ping", to: "mi", in: index)) == "ping\n\n•\tmi")
        // Starting exactly at an item's start, across items: its marker is copied.
        #expect(index.copyText(in: range(from: "milk", to: "eggs", in: index)) == "•\tmilk\n•\teggs")
    }

    // new: ordered markers count from `start`; task checkboxes copy as [x] / [ ]
    @Test func orderedAndTaskMarkers() {
        let ordered = index(doc(list(
            1,
            ordered: true,
            start: 3,
            item(11, paragraph(111, "three")),
            item(12, paragraph(121, "four"))
        )))
        #expect(ordered.copyText(in: all(ordered)) == "3.\tthree\n4.\tfour")
        let tasks = index(doc(list(
            1,
            item(11, task: .checked, paragraph(111, "done")),
            item(12, task: .unchecked, paragraph(121, "todo"))
        )))
        #expect(tasks.copyText(in: all(tasks)) == "[x]\tdone\n[ ]\ttodo")
    }

    // new: nested lists keep a newline between items at every depth
    @Test func nestedList() {
        let index = index(doc(list(
            1,
            item(
                11,
                paragraph(111, "outer"),
                list(112, item(1121, paragraph(11211, "inner")))
            ),
            item(12, paragraph(121, "next"))
        )))
        #expect(index.copyText(in: all(index)) == "•\touter\n◦\tinner\n•\tnext")
    }

    // new: table cells are joined by tabs, rows by newlines, also for a selection inside the table
    @Test func tableCells() {
        let index = index(doc(table(1, header: ["Name", "Qty"], rows: [["Apple", "3"], ["Pear", ""]])))
        #expect(index.copyText(in: all(index)) == "Name\tQty\nApple\t3\nPear\t")
        #expect(index.copyText(in: range(from: "Qty", to: "Apple", in: index)) == "Qty\nApple")
    }

    // new: a code block copies its code only, never the header's language or Copy button
    @Test func codeOnly() {
        let index = index(doc(paragraph(1, "Before"), code(2, "print(1)\nprint(2)\n", language: "swift")))
        #expect(index.copyText(in: all(index)) == "Before\n\nprint(1)\nprint(2)")
        #expect(index.copyText(in: range(from: "(1)", to: "print(2", in: index)) == "(1)\nprint(2")
    }

    // new: closed details contribute their summary only; open ones their body too
    @Test func detailsBody() {
        let closed = index(doc(details(1, summary: "Sum", paragraph(11, "Body")), paragraph(2, "After")))
        #expect(closed.copyText(in: all(closed)) == "Sum\n\nAfter")
        let open = index(doc(details(1, summary: "Sum", open: true, paragraph(11, "Body")), paragraph(2, "After")))
        #expect(open.copyText(in: all(open)) == "Sum\n\nBody\n\nAfter")
    }

    // new: quotes, nested quotes and HTML blocks are plain blocks of text
    @Test func quotesAndHTML() {
        let index = index(doc(quote(1, paragraph(11, "One"), quote(12, paragraph(121, "Two"))), html(2, "<b>x</b>")))
        #expect(index.copyText(in: all(index)) == "One\n\nTwo\n\n<b>x</b>")
    }

    // new: inline code padding copies as nothing; a hard break copies as a newline; an inline image
    // that has not loaded copies as its description
    @Test func inlineContent() {
        let index = index(doc(paragraph(1, inlines: [
            text("a "), .code("b"), text(" c"), .lineBreak, text("d "),
            .image(MarkdownImage(source: "https://example.com/i.png", alternative: [text("pic")])),
        ])), environment: MarkdownEnvironment(imageLoader: FakeImageLoader(), imageCache: nil))
        #expect(index.copyText(in: all(index)) == "a b c\nd pic")
    }

    // new: blocks drawn as images (block image, display formula) are not selectable but are copied with
    // a selection that spans them
    @Test func copyOnlyBlocks() async {
        let environment = MarkdownEnvironment(imageLoader: FakeImageLoader(), imageCache: nil)
        environment.mathRenderer = BoxMathRenderer()
        let document = doc(
            image(1, source: "https://example.com/a.png", alt: "A diagram"),
            paragraph(2, "Middle"),
            math(3, "E = mc^2"),
            paragraph(4, "After"),
            math(5, "x")
        )
        let node = MarkdownNode(document: document, environment: environment)
        await environment.waitForPendingWork()
        let index = MarkdownSelectionIndex(blocks: node.selectionBlocks())
        #expect(index.string == "Middle\nAfter")
        #expect(index.copyText(in: all(index)) == "A diagram\n\nMiddle\n\n$$E = mc^2$$\n\nAfter\n\n$$x$$")
        #expect(index.copyText(in: range(of: "Middle", in: index)) == "Middle")
        #expect(index.copyText(in: range(from: "ddle", to: "Aft", in: index)) == "ddle\n\n$$E = mc^2$$\n\nAft")
        #expect(index.blocks.map(\.anchor) == [0, 0, 7, 7, 12])
    }

    // new: building the index for 2,000 blocks takes a few milliseconds
    @Test func buildCost() {
        let blocks = (1...2000).map { number -> MarkdownBlock in
            switch number % 4 {
            case 0: heading(UInt64(number), level: 3, "Heading \(number)")
            case 1: list(UInt64(number), item(UInt64(100_000 + number), paragraph(UInt64(200_000 + number), "Item")))
            default: paragraph(UInt64(number), "Paragraph \(number) with a sentence or two of ordinary text in it.")
            }
        }
        let node = MarkdownNode(document: MarkdownDocument(blocks: blocks))
        var best = Double.infinity
        var index = MarkdownSelectionIndex.empty
        for _ in 0..<5 {
            let start = ContinuousClock.now
            index = MarkdownSelectionIndex(blocks: node.selectionBlocks())
            let elapsed = ContinuousClock.now - start
            best = min(best, Double(elapsed.components.attoseconds) / 1e15 + Double(elapsed.components.seconds) * 1000)
        }
        print("PERF selection index, 2000 blocks: \(String(format: "%.2f", best)) ms (best of 5)")
        #expect(index.blocks.count == 2000)
        #expect(index.entries.count == 2000)
        #expect(best < 50, "building the index took \(best) ms")
    }
}
