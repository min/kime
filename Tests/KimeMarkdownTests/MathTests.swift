import Darwin
@testable import KimeMarkdown
import Testing

/// `$…$`, `$$…$$`, `\(…\)` and `\[…\]` with `Extensions.math`.
@Suite struct MathTests {
    static let options = MarkdownOptions(extensions: .math)

    func blocks(_ source: String, options: MarkdownOptions = MathTests.options) -> [MarkdownBlock.Content] {
        MarkdownParser(options: options).parse(source).blocks.map(\.content)
    }

    func inlines(_ source: String, options: MarkdownOptions = MathTests.options) -> [MarkdownInline] {
        guard case .paragraph(let inlines)? = blocks(source, options: options).first else { return [] }
        return inlines
    }

    // new: inline math
    @Test func inlineDollars() {
        #expect(inlines("Euler: $e^{i\\pi} + 1 = 0$.") == [.text("Euler: "), .math("e^{i\\pi} + 1 = 0"), .text(".")])
        #expect(inlines("$x$") == [.math("x")])
    }

    // new: pandoc's tex_math_dollars rules keep prices as text
    @Test func pricesAreNotMath() {
        #expect(inlines("It costs $5 and $10.") == [.text("It costs $5 and $10.")])
        #expect(inlines("From $5 to $10 a day") == [.text("From $5 to $10 a day")])
        #expect(inlines("A $ sign and another $") == [.text("A $ sign and another $")])
        #expect(inlines("$x $ is not closed") == [.text("$x $ is not closed")])
        #expect(inlines("$a$5") == [.text("$a$5")])
        #expect(inlines("US$5 or US$6") == [.text("US$5 or US$6")])
    }

    // new: an escaped dollar is literal, also inside math
    @Test func escapedDollars() {
        #expect(inlines("\\$x\\$") == [.text("$x$")])
        #expect(inlines("$a\\$b$") == [.math("a\\$b")])
        #expect(inlines("$$a\\$b$$ c") == [.math("a\\$b"), .text(" c")])
    }

    // new: math content is not parsed
    @Test func contentIsVerbatim() {
        #expect(inlines("$a*b*c$ and $[x](y)$") == [.math("a*b*c"), .text(" and "), .math("[x](y)")])
        #expect(inlines("$a_1 + b_2$") == [.math("a_1 + b_2")])
    }

    // new: a paragraph that is only display math becomes a math block
    @Test func displayMathAloneIsABlock() {
        #expect(blocks("$$x^2$$") == [.mathBlock("x^2")])
        #expect(blocks("$$ x^2 $$\n") == [.mathBlock("x^2")])
        #expect(blocks("\\[x^2\\]") == [.mathBlock("x^2")])
        #expect(blocks("$$a\nb$$") == [.mathBlock("a\nb")])
    }

    // new: display math inside a paragraph stays inline
    @Test func displayMathInText() {
        #expect(inlines("where $$x$$ is") == [.text("where "), .math("x"), .text(" is")])
        #expect(inlines("$$a$$ $$b$$") == [.math("a"), .text(" "), .math("b")])
    }

    // new: the fence form: `$$` or `\[` alone on a line opens a block that ends at a line ending in `$$` or `\]`
    @Test func fencedDisplayMath() {
        #expect(blocks("$$\nb^2\n- 4ac\n$$\n") == [.mathBlock("b^2\n- 4ac")])
        #expect(blocks("\\[\n\\begin{aligned}\na &= b \\\\\n\\end{aligned}\n\\]") ==
            [.mathBlock("\\begin{aligned}\na &= b \\\\\n\\end{aligned}")])
        #expect(blocks("$$\nx = 1 $$\nafter") == [.mathBlock("x = 1"), .paragraph([.text("after")])])
        #expect(blocks("Text\n$$\nx\n$$") == [.paragraph([.text("Text")]), .mathBlock("x")])
    }

    // new: an unclosed fence runs to the end of its container, like a fenced code block
    @Test func unclosedFence() {
        #expect(blocks("$$\nx^2\n\ny") == [.mathBlock("x^2\n\ny")])
        #expect(blocks("> $$\n> x\n\nafter") == [
            .blockQuote([MarkdownBlock(
                id: MarkdownBlockID(2),
                content: .mathBlock("x"),
                sourceRange: 2..<8
            )]),
            .paragraph([.text("after")]),
        ])
    }

    // new: math in a list item
    @Test func mathInListItem() {
        guard case .list(let list)? = blocks("- $$\n  x\n  $$\n- $y$").first else {
            Issue.record("expected a list")
            return
        }
        #expect(list.items.map { $0.blocks.map(\.content) } == [[.mathBlock("x")], [.paragraph([.math("y")])]])
    }

    // new: \( \) and \[ \] in text
    @Test func backslashDelimiters() {
        #expect(inlines("so \\(a+b\\) holds") == [.text("so "), .math("a+b"), .text(" holds")])
        #expect(inlines("see \\[x\\] here") == [.text("see "), .math("x"), .text(" here")])
        // Without a closer they stay escapes.
        #expect(inlines("\\(not math") == [.text("(not math")])
        #expect(inlines("\\[not a link]") == [.text("[not a link]")])
    }

    // new: code spans and code blocks win over math
    @Test func codeWins() {
        #expect(inlines("`$x$`") == [.code("$x$")])
        #expect(inlines("$a `b$` c") == [.text("$a "), .code("b$"), .text(" c")])
        #expect(blocks("```\n$$\nx\n$$\n```") == [.codeBlock(MarkdownCodeBlock(code: "$$\nx\n$$\n"))])
        #expect(blocks("    $$x$$") == [.codeBlock(MarkdownCodeBlock(code: "$$x$$\n", isFenced: false))])
    }

    // new: without the option, dollars and backslash escapes are CommonMark
    @Test func mathOff() {
        #expect(inlines("$x$ \\(y\\)", options: .commonMark) == [.text("$x$ (y)")])
        #expect(blocks("$$\nx\n$$", options: .commonMark) == [.paragraph([
            .text("$$"),
            .softBreak,
            .text("x"),
            .softBreak,
            .text("$$"),
        ])])
    }

    // new: HTML for math
    @Test func html() {
        let document = MarkdownParser(options: Self.options).parse("$a<b$\n\n$$\nx\n$$\n")
        #expect(document.html() ==
            "<p><span class=\"math inline\">\\(a&lt;b\\)</span></p>\n<div class=\"math display\">\\[x\\]</div>\n")
    }

    // new: many unclosed dollars stay linear
    @Test(.timeLimit(.minutes(1))) func manyOpeners() {
        let source = String(repeating: "$a ", count: 50000) + String(repeating: "$$b ", count: 50000)
            + String(repeating: "\\(c ", count: 50000)
        // The parser is synchronous. Exclude time preempted by concurrent suites while
        // retaining the test's wall-clock timeout for stalls.
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        _ = MarkdownParser(options: Self.options).parse(source)
        let elapsed = Duration.nanoseconds(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start)
        #expect(elapsed < .seconds(2), "Parsing used \(elapsed) of CPU time")
    }
}
