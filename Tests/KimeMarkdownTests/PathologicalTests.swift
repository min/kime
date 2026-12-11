import Darwin
@testable import KimeMarkdown
import Testing

/// Inputs from cmark's `test/pathological_tests.py` and a few of our own: each must parse and render
/// quickly, without deep recursion, and in time linear in its size.
@Suite struct PathologicalTests {
    struct Case: Sendable, CustomTestStringConvertible {
        var name: String
        var make: @Sendable (Int) -> String
        var testDescription: String {
            name
        }
    }

    static func repeated(_ s: String, _ n: Int) -> String {
        String(repeating: s, count: n)
    }

    /// A line count for inputs whose size grows with the square of their lines (as in cmark's tests), so
    /// that four times `n` still means four times the bytes: 500 lines for 5,000, 1,000 for 20,000.
    static func lines(_ n: Int) -> Int {
        Int((Double(n) * 50).squareRoot())
    }

    static let cases: [Case] = [
        Case(name: "nested strong emphasis") { n in repeated("*a **a ", n) + "b" + repeated(" a** a*", n) },
        Case(name: "many emphasis closers with no openers") { n in repeated("a_ ", n) },
        Case(name: "many emphasis openers with no closers") { n in repeated("_a ", n) },
        Case(name: "many 3-emphasis openers") { n in repeated("a***", n) },
        Case(name: "many link closers with no openers") { n in repeated("a]", n) },
        Case(name: "many link openers with no closers") { n in repeated("[a", n) },
        Case(name: "mismatched openers and closers") { n in repeated("*a_ ", n) },
        Case(name: "openers and closers multiple of 3") { n in "a**b" + repeated("c* ", n) },
        Case(name: "link openers and emphasis closers") { n in repeated("[ a_", n) },
        Case(name: "pattern [ (](") { n in repeated("[ (](", n) },
        Case(name: "nested brackets") { n in repeated("[", n) + "a" + repeated("]", n) },
        Case(name: "nested block quotes") { n in repeated(">", n) + " a" },
        Case(name: "deeply nested lists") { n in (0..<lines(n)).map { repeated("  ", $0) + "* a\n" }.joined() },
        Case(name: "list markers on one line") { n in repeated("- ", n) + "a" },
        Case(name: "U+0000") { n in repeated("abc\u{0}de\u{0}", n) },
        Case(name: "backticks") { n in (1..<lines(n)).map { "e" + repeated("`", $0) }.joined() },
        Case(name: "unclosed links A") { n in repeated("[a](<b", n) },
        Case(name: "unclosed links B") { n in repeated("[a](b", n) },
        Case(name: "unclosed HTML comments") { n in "</" + repeated("<!--", n) },
        Case(name: "unclosed declarations and instructions") { n in repeated("<!A <? <![CDATA[ ", n) },
        Case(name: "unclosed attribute values") { n in repeated("<a href=\"", n) },
        Case(name: "many references") { n in (0..<n).map { "[\($0)]: u\n" }.joined() + repeated("[1] ", n) },
        Case(name: "nested emphasis runs") { n in repeated("*", n) + "a" + repeated("*", n) },
        Case(name: "nested images") { n in repeated("![", n) + "a" + repeated("](b)", n) },
        Case(name: "nested links") { n in repeated("[", n) + "a" + repeated("](b)", n) },
        Case(name: "table with many columns") { n in
            repeated("|a", n) + "|\n" + repeated("|-", n) + "|\n" + repeated("|\n", min(n, 2000))
        },
        Case(name: "many www and urls") { n in repeated("www.a_", n) + " " + repeated("http://x_", n) },
        Case(name: "many e-mail candidates") { n in repeated("a@b", n) },
        Case(name: "many dollars") { n in repeated("$a \\(b $$c ", n) },
        Case(name: "nested spans") { n in repeated("<sub>", n) + "a" + repeated("</sub>", n) },
        Case(name: "nested details") { n in repeated("<details>\n", min(n, 5000)) + "a" },
        Case(name: "thematic break candidates") { n in repeated("- * ", n) + "x" },
    ]

    static func run(_ source: String) -> (wall: Duration, cpu: Duration) {
        // This work is synchronous. Measure scaling on the calling thread so other suites
        // preempting one of the two samples cannot distort the ratio. Keep the wall-time cap.
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let wall = ContinuousClock().measure {
            let document = MarkdownParser(options: .default).parse(source)
            _ = document.html()
            _ = MarkdownParser(options: .commonMark).parse(source)
        }
        let elapsed = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start
        return (wall, .nanoseconds(elapsed))
    }

    // new: every case is fast, and four times the input takes far less than sixteen times the time
    @Test(.timeLimit(.minutes(2)), arguments: cases) func pathological(_ c: Case) {
        let small = c.make(5000)
        let large = c.make(20000)
        let smallTime = Self.run(small)
        let largeTime = Self.run(large)
        #expect(largeTime.wall < .seconds(8), "\(c.name): \(largeTime) for \(large.utf8.count) bytes")
        #expect(
            largeTime.cpu < smallTime.cpu * 10 + .milliseconds(100),
            "\(c.name): \(smallTime) for \(small.utf8.count) bytes but \(largeTime) for \(large.utf8.count)"
        )
    }

    func depth(_ blocks: [MarkdownBlock]) -> Int {
        blocks.map { block in
            switch block.content {
            case .blockQuote(let children): 1 + depth(children)
            case .details(let details): 1 + depth(details.blocks)
            case .list(let list): 2 + (list.items.map { depth($0.blocks) }.max() ?? 0)
            case .paragraph(let inlines), .heading(_, let inlines): inlineDepth(inlines)
            default: 1
            }
        }.max() ?? 0
    }

    func inlineDepth(_ inlines: [MarkdownInline]) -> Int {
        inlines.map { inline in
            switch inline {
            case .emphasis(let c), .strong(let c), .strikethrough(let c), .span(_, let c): 1 + inlineDepth(c)
            case .link(let link): 1 + inlineDepth(link.content)
            case .image(let image): 1 + inlineDepth(image.alternative)
            default: 1
            }
        }.max() ?? 0
    }

    // new: the model never nests deeper than the caps, whatever the input
    @Test func nestingIsCapped() {
        for source in [
            Self.repeated(">", 10000) + " a",
            Self.repeated("- ", 10000) + "a",
            Self.repeated("*", 10000) + "a" + Self.repeated("*", 10000),
            Self.repeated("![", 5000) + "a" + Self.repeated("](b)", 5000),
            Self.repeated("<details>\n", 5000) + "a",
        ] {
            let blocks = MarkdownParser().parse(source).blocks
            #expect(depth(blocks) <= maxBlockNesting + maxInlineNesting + 4)
            // Deep content is kept as text rather than dropped.
            #expect(MarkdownDocument(blocks: blocks).html().contains("a"))
        }
    }

    // new: a deeply nested quote keeps its text after the cap
    @Test func cappedQuoteKeepsMarkers() {
        let source = Self.repeated(">", maxBlockNesting + 3) + " a"
        let html = MarkdownParser().parse(source).html()
        #expect(html.contains("&gt;&gt;&gt; a"))
    }
}
