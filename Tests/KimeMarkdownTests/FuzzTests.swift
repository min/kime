@testable import KimeMarkdown
import Testing

/// Deterministic fuzzing: random text, and random mixes of Markdown punctuation, must parse and render
/// without crashing, and stream to the same document as a whole parse.
@Suite struct FuzzTests {
    static let punctuation: [Unicode.Scalar] = Array("*_`[]()<>!#-+=|~$\\\n\n\n  \t:/.@&;\"'0123456789abcwx{}^%?"
        .unicodeScalars)
        + ["\r", "\u{0}", "é", "\u{301}", "👩", "\u{200D}", "\u{A0}", "\u{2003}", "。", "€"]
    static let fragments = [
        "**",
        "__",
        "~~",
        "```",
        "~~~",
        "$$",
        "\\(",
        "\\)",
        "\\[",
        "\\]",
        "<br>",
        "<sub>",
        "</sub>",
        "<details>\n",
        "</details>\n",
        "<summary>s</summary>",
        "- [ ] ",
        "1. ",
        "> ",
        "# ",
        "| a | b |\n|---|:-:|\n",
        "[x]: /u \"t\"\n",
        "[x]",
        "![i](u)",
        "http://a.b/c",
        "www.x.y",
        "a@b.co",
        "&amp;",
        "&#x41;",
        "<!--",
        "-->",
        "    ",
        "\n\n",
        "\r\n",
        "===\n",
        "---\n",
    ]

    static func randomSource(_ random: inout SeededRandom, length: Int) -> String {
        var scalars = String.UnicodeScalarView()
        while scalars.count < length {
            switch Int.random(in: 0..<10, using: &random) {
            case 0..<4:
                scalars.append(contentsOf: (fragments.randomElement(using: &random) ?? "").unicodeScalars)
            case 4..<8:
                scalars.append(punctuation.randomElement(using: &random) ?? "*")
            default:
                let value = UInt32.random(in: 0x20...0x2FFF, using: &random)
                scalars.append(Unicode.Scalar(value) ?? "?")
            }
        }
        return String(scalars)
    }

    // new: random Markdown-ish sources parse, render and stream
    @Test(arguments: 0..<8) func markdownMixes(_ batch: Int) {
        var random = SeededRandom(seed: UInt64(batch) &* 0x5_DEEC_E66D &+ 11)
        for iteration in 0..<150 {
            let source = Self.randomSource(&random, length: Int.random(in: 1...400, using: &random))
            for options in [MarkdownOptions.commonMark, .gitHub, .default] {
                let document = MarkdownParser(options: options).parse(source)
                _ = document.html()
                _ = document.html(filtersDisallowedRawHTML: true)
            }
            if iteration % 3 == 0 {
                let pieces = Chunking.random(source, maxScalars: 12, seed: UInt64(iteration + batch * 1000))
                MarkdownStreamTests.check(pieces, options: .default, label: "fuzz \(batch)/\(iteration)")
            }
        }
    }

    // new: random scalars (any plane) parse and render
    @Test func randomScalars() {
        var random = SeededRandom(seed: 2026)
        for _ in 0..<300 {
            var scalars = String.UnicodeScalarView()
            for _ in 0..<Int.random(in: 0...600, using: &random) {
                let value = Int.random(in: 0..<4, using: &random) == 0
                    ? UInt32.random(in: 0...0x10FFFF, using: &random) : UInt32.random(in: 0...0x7F, using: &random)
                scalars.append(Unicode.Scalar(value) ?? "\u{FFFD}")
            }
            let source = String(scalars)
            _ = MarkdownParser().parse(source).html()
            _ = MarkdownParser(options: .commonMark).parse(source).html()
        }
    }
}
