@testable import KimeMarkdown
import Testing

/// `<br>`, the inline spans and `<details>` with `Extensions.htmlElements`.
@Suite struct HTMLElementTests {
    static let options = MarkdownOptions(extensions: .htmlElements)

    func blocks(_ source: String, options: MarkdownOptions = HTMLElementTests.options) -> [MarkdownBlock] {
        MarkdownParser(options: options).parse(source).blocks
    }

    func inlines(_ source: String, options: MarkdownOptions = HTMLElementTests.options) -> [MarkdownInline] {
        guard case .paragraph(let inlines)? = blocks(source, options: options).first?.content else { return [] }
        return inlines
    }

    // new: <br> in its spellings is a line break
    @Test func lineBreaks() {
        #expect(inlines("a<br>b<br/>c<BR />d") ==
            [.text("a"), .lineBreak, .text("b"), .lineBreak, .text("c"), .lineBreak, .text("d")])
    }

    // new: the supported spans, with their content parsed as inlines
    @Test func spans() {
        #expect(inlines("H<sub>2</sub>O") == [.text("H"), .span(.subscript, [.text("2")]), .text("O")])
        #expect(inlines("x<sup>*n*</sup>") == [.text("x"), .span(.superscript, [.emphasis([.text("n")])])])
        #expect(inlines("<kbd>Ctrl</kbd>+<kbd>C</kbd>") ==
            [.span(.keyboard, [.text("Ctrl")]), .text("+"), .span(.keyboard, [.text("C")])])
        #expect(inlines("<mark>hi</mark> <u>u</u> <ins>i</ins>") ==
            [
                .span(.highlight, [.text("hi")]),
                .text(" "),
                .span(.underline, [.text("u")]),
                .text(" "),
                .span(.underline, [.text("i")]),
            ])
        #expect(inlines("<sub class=\"x\"><sup>a</sup></sub>") == [.span(
            .subscript,
            [.span(.superscript, [.text("a")])]
        )])
    }

    // new: unmatched and other tags stay raw HTML
    @Test func otherHTMLStaysRaw() {
        #expect(inlines("<sub>x") == [.html("<sub>"), .text("x")])
        #expect(inlines("a</sub>") == [.text("a"), .html("</sub>")])
        #expect(inlines("<sub>a</sup>") == [.html("<sub>"), .text("a"), .html("</sup>")])
        #expect(inlines("<span>x</span>") == [.html("<span>"), .text("x"), .html("</span>")])
    }

    // new: spans and links do not cross
    @Test func spansAndLinks() {
        #expect(inlines("<sub>[a</sub>](b)") == [.span(.subscript, [.text("[a")]), .text("](b)")])
        #expect(inlines("[a <sub>b](c) d</sub>") ==
            [
                .link(MarkdownLink(destination: "c", content: [.text("a "), .html("<sub>"), .text("b")])),
                .text(" d"),
                .html("</sub>"),
            ])
        #expect(inlines("<sub>*a</sub>*") == [.span(.subscript, [.text("*a")]), .text("*")])
    }

    // new: without the option, the elements are raw HTML (CommonMark)
    @Test func optionOff() {
        #expect(inlines("a<br>b <sub>c</sub>", options: .commonMark) ==
            [.text("a"), .html("<br>"), .text("b "), .html("<sub>"), .text("c"), .html("</sub>")])
        #expect(blocks("<details>\n<summary>S</summary>\n\nx\n</details>", options: .commonMark).map(\.content) ==
            [.html("<details>\n<summary>S</summary>\n"), .paragraph([.text("x")]), .html("</details>\n")])
    }

    func details(_ source: String) -> MarkdownDetails? {
        guard case .details(let details)? = blocks(source).first?.content else { return nil }
        return details
    }

    // new: <details> with a summary on the next line; the body is Markdown
    @Test func detailsBlock() throws {
        let source = "<details>\n<summary>Sum *it*</summary>\n\nBody **bold**\n\n- item\n</details>\nafter\n"
        let parsed = blocks(source)
        #expect(parsed.count == 2)
        let d = try #require(details(source))
        #expect(d.summary == [.text("Sum "), .emphasis([.text("it")])])
        #expect(d.isOpen == false)
        #expect(d.blocks.map(\.content).first == .paragraph([.text("Body "), .strong([.text("bold")])]))
        #expect(d.blocks.count == 2)
        #expect(parsed.last?.content == .paragraph([.text("after")]))
    }

    // new: <details open>, a summary on the same line, no summary, no blank line before the body
    @Test func detailsVariants() throws {
        let open = try #require(details("<details open><summary>S</summary>\nbody\n</details>"))
        #expect(open.isOpen)
        #expect(open.summary == [.text("S")])
        #expect(open.blocks.map(\.content) == [.paragraph([.text("body")])])
        let bare = try #require(details("<details>\n# Title\n</details>"))
        #expect(bare.summary.isEmpty)
        #expect(bare.blocks.map(\.content) == [.heading(level: 1, content: [.text("Title")])])
    }

    // new: nested details, and an unclosed one that runs to the end
    @Test func nestedAndUnclosedDetails() throws {
        let outer =
            try #require(
                details(
                    "<details>\n<summary>A</summary>\n<details>\n<summary>B</summary>\nb\n</details>\na\n</details>"
                )
            )
        #expect(outer.blocks.count == 2)
        guard case .details(let inner)? = outer.blocks.first?.content else {
            Issue.record("expected nested details")
            return
        }
        #expect(inner.summary == [.text("B")])
        #expect(inner.blocks.map(\.content) == [.paragraph([.text("b")])])
        #expect(outer.blocks.last?.content == .paragraph([.text("a")]))
        let unclosed = try #require(details("<details>\n<summary>S</summary>\n\ntext"))
        #expect(unclosed.blocks.map(\.content) == [.paragraph([.text("text")])])
    }

    // new: </details> inside a fenced code block is code
    @Test func closingTagInCode() throws {
        let d = try #require(details("<details>\n```\n</details>\n```\n</details>"))
        #expect(d.blocks.map(\.content) == [.codeBlock(MarkdownCodeBlock(code: "</details>\n"))])
    }

    // new: anything else on the <details> line makes it an ordinary HTML block
    @Test func otherDetailsLinesStayHTML() {
        #expect(blocks("<details>text</details>").map(\.content) == [.html("<details>text</details>\n")])
    }

    // new: HTML of the elements
    @Test func html() {
        let html = MarkdownParser(options: Self.options)
            .parse("H<sub>2</sub>O<br>\n\n<details open>\n<summary>S</summary>\n\nx\n</details>\n").html()
        #expect(html == "<p>H<sub>2</sub>O<br />\n</p>\n<details open>\n<summary>S</summary>\n<p>x</p>\n</details>\n")
    }
}
