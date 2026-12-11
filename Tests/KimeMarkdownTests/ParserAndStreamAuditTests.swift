@testable import KimeMarkdown
import Testing

/// Regression tests for the parser, stream, and HTML renderer correctness and performance audit fixes.
@Suite struct ParserAndStreamAuditTests {
    func blocks(_ source: String, options: MarkdownOptions = .default) -> [MarkdownBlock] {
        MarkdownParser(options: options).parse(source).blocks
    }

    func inlines(_ source: String, options: MarkdownOptions = .default) -> [MarkdownInline] {
        guard case .paragraph(let inlines)? = blocks(source, options: options).first?.content else { return [] }
        return inlines
    }

    func html(_ source: String, options: MarkdownOptions = .default, filterRawHTML: Bool = false) -> String {
        MarkdownParser(options: options).parse(source).html(filtersDisallowedRawHTML: filterRawHTML)
    }

    // MARK: 1. <br>\n leading space handling

    @Test func brConsumesFollowingNewlineAndIndent() {
        #expect(inlines("line 1<br>\nline 2") == [.text("line 1"), .lineBreak, .text("line 2")])
        #expect(inlines("line 1<br>  \n  line 2") == [.text("line 1"), .lineBreak, .text("line 2")])
        #expect(inlines("line 1<br/>\t\n\tline 2") == [.text("line 1"), .lineBreak, .text("line 2")])
        #expect(inlines("line 1<BR /> \n   line 2") == [.text("line 1"), .lineBreak, .text("line 2")])
        #expect(html("line 1<br>\nline 2") == "<p>line 1<br />\nline 2</p>\n")
        // Spaces without a following newline are preserved.
        #expect(inlines("line 1<br> line 2") == [.text("line 1"), .lineBreak, .text(" line 2")])
    }

    // MARK: 2. Extended autolink checkDomain

    @Test func extendedAutolinkDomainValidation() {
        let gfm = MarkdownOptions.gitHub
        // Invalid domains starting with space, newline, underscore, punctuation, or dot must be rejected.
        #expect(inlines("http:// a", options: gfm) == [.text("http:// a")])
        #expect(inlines("http://\nfoo", options: gfm) == [.text("http://"), .softBreak, .text("foo")])
        #expect(inlines("http://_foo", options: gfm) == [.text("http://_foo")])
        #expect(inlines("http://!foo", options: gfm) == [.text("http://!foo")])
        #expect(inlines("http://.", options: gfm) == [.text("http://.")])
        #expect(inlines("www.", options: gfm) == [.text("www.")])
        #expect(inlines("www. foo", options: gfm) == [.text("www. foo")])
        #expect(inlines("www.xxx._yyy.zzz.", options: gfm) == [.text("www.xxx._yyy.zzz.")])

        // UTF-8 IDNs work end-to-end.
        #expect(inlines("www.münchen.de", options: gfm) == [
            .link(MarkdownLink(destination: "http://www.münchen.de", content: [.text("www.münchen.de")])),
        ])
        #expect(html("www.münchen.de", options: gfm) ==
            "<p><a href=\"http://www.m%C3%BCnchen.de\">www.münchen.de</a></p>\n")
        #expect(inlines("https://münchen.de/straße", options: gfm) == [
            .link(MarkdownLink(
                destination: "https://münchen.de/straße",
                content: [.text("https://münchen.de/straße")]
            )),
        ])
        #expect(inlines("www.日本語.jp", options: gfm) == [
            .link(MarkdownLink(destination: "http://www.日本語.jp", content: [.text("www.日本語.jp")])),
        ])
    }

    // MARK: 3. Mixed ~ / ~~ GFM strikethrough

    @Test func mixedTildeStrikethrough() {
        let gfm = MarkdownOptions.gitHub
        #expect(inlines("~~foo ~bar~~", options: gfm) == [.strikethrough([.text("foo ~bar")])])
        #expect(inlines("~foo ~~bar~", options: gfm) == [.strikethrough([.text("foo ~~bar")])])
        #expect(inlines("~~foo ~bar~ baz~~", options: gfm) == [
            .strikethrough([.text("foo "), .strikethrough([.text("bar")]), .text(" baz")]),
        ])
        #expect(html("~~foo ~bar~~", options: gfm) == "<p><del>foo ~bar</del></p>\n")
        #expect(html("~foo ~~bar~", options: gfm) == "<p><del>foo ~~bar</del></p>\n")
    }

    // MARK: 4. <details> parsing

    @Test func detailsInBlockquoteAndIndentationRules() {
        // Closing inside a blockquote.
        let quoted = blocks("> <details>\n> <summary>S</summary>\n> body\n> </details>\n> after")
        guard case .blockQuote(let children)? = quoted.first?.content else {
            Issue.record("expected blockquote")
            return
        }
        #expect(children.count == 2)
        guard case .details(let details) = children[0].content else {
            Issue.record("expected details inside blockquote")
            return
        }
        #expect(details.summary == [.text("S")])
        #expect(details.blocks.map(\.content) == [.paragraph([.text("body")])])
        #expect(children[1].content == .paragraph([.text("after")]))

        // 4-space indented </details> does not close <details>; 0..3 spaces does.
        let indentedClose = blocks("<details>\n<summary>S</summary>\n\n    </details>\n</details>\nafter")
        #expect(indentedClose.count == 2)
        guard case .details(let indentedDetails) = indentedClose[0].content else {
            Issue.record("expected details")
            return
        }
        #expect(indentedDetails.blocks.map(\.content) == [
            .codeBlock(MarkdownCodeBlock(code: "</details>\n", isFenced: false)),
        ])
        #expect(indentedClose[1].content == .paragraph([.text("after")]))

        // An indented code block followed by a non-indented </details> still closes <details>.
        let afterIndentedCode =
            blocks("<details>\n<summary>S</summary>\n\n    line1\n    </details>\n</details>\nafter")
        #expect(afterIndentedCode.count == 2)
        guard case .details(let codeDetails) = afterIndentedCode[0].content else {
            Issue.record("expected details")
            return
        }
        #expect(codeDetails.blocks.map(\.content) == [
            .codeBlock(MarkdownCodeBlock(code: "line1\n</details>\n", isFenced: false)),
        ])
        #expect(afterIndentedCode[1].content == .paragraph([.text("after")]))

        // 3-space indented </details> closes <details>.
        let threeSpaces = blocks("<details>\nbody\n   </details>\nafter")
        #expect(threeSpaces.count == 2)
        #expect(threeSpaces[1].content == .paragraph([.text("after")]))
    }

    @Test func detailsOpenAttributeWhitespaceAroundEquals() throws {
        func isOpen(_ source: String) throws -> Bool {
            guard case .details(let details)? = blocks(source).first?.content else {
                Issue.record("expected details for \(source)")
                return false
            }
            return details.isOpen
        }

        #expect(try !isOpen("<details data-x = open>\nbody\n</details>"))
        #expect(try !isOpen("<details data-x= open>\nbody\n</details>"))
        #expect(try !isOpen("<details data-x = \"open\">\nbody\n</details>"))
        #expect(try !isOpen("<details data-x = 'open'>\nbody\n</details>"))
        #expect(try isOpen("<details data-x = foo open>\nbody\n</details>"))
        #expect(try isOpen("<details open = \"true\">\nbody\n</details>"))
        #expect(try isOpen("<details OPEN>\nbody\n</details>"))
    }

    // MARK: 5. CommonMark [foo][ ]

    @Test func blankSecondBracketFallsBackToShortcutWithoutConsumingIt() {
        #expect(html("[foo][ ]\n\n[foo]: /url", options: .commonMark) == "<p><a href=\"/url\">foo</a>[ ]</p>\n")
        #expect(html("[foo][\t\n ]\n\n[foo]: /url", options: .commonMark) == "<p><a href=\"/url\">foo</a>[\n]</p>\n")
        // Collapsed [] still consumes [].
        #expect(html("[foo][]\n\n[foo]: /url", options: .commonMark) == "<p><a href=\"/url\">foo</a></p>\n")
        // Full reference that fails to resolve still does not fall back to shortcut.
        #expect(html("[foo][bar]\n\n[foo]: /url", options: .commonMark) == "<p>[foo][bar]</p>\n")
    }

    // MARK: 6. Pointy link <...> escaped newline

    @Test func pointyLinkDestinationRejectsEscapedNewline() {
        #expect(html("[a](<foo\\\nbar>)", options: .commonMark) == "<p>[a](&lt;foo<br />\nbar&gt;)</p>\n")
        #expect(html("[a](<foo\\\rbar>)", options: .commonMark) == "<p>[a](&lt;foo<br />\nbar&gt;)</p>\n")
        // Escaped ASCII punctuation inside <...> still works.
        #expect(html("[a](<foo\\>bar>)", options: .commonMark) == "<p><a href=\"foo%3Ebar\">a</a></p>\n")
        #expect(html("[a](<foo\\\\>)", options: .commonMark) == "<p><a href=\"foo%5C\">a</a></p>\n")
    }

    // MARK: 7. Email autolinks

    @Test func emailAutolinkEdgeCases() {
        let gfm = MarkdownOptions.gitHub
        #expect(inlines("a@b@c", options: gfm) == [.text("a@b@c")])
        #expect(inlines("a@b@c.com", options: gfm) == [.text("a@b@c.com")])
        #expect(inlines("foo@bar.com@baz.com", options: gfm) == [.text("foo@bar.com@baz.com")])
        #expect(inlines("mailto:@b.com", options: gfm) == [.text("mailto:@b.com")])

        // Prefixed protocol does not over-rewind into preceding text.
        #expect(html("x-mailto:a@b.com", options: gfm) == "<p>x-<a href=\"mailto:a@b.com\">mailto:a@b.com</a></p>\n")
        #expect(html("x-xmpp:a@b.com/res", options: gfm) ==
            "<p>x-<a href=\"xmpp:a@b.com/res\">xmpp:a@b.com/res</a></p>\n")
        #expect(html("a@b@c.com d@e.com", options: gfm) ==
            "<p>a@b@c.com <a href=\"mailto:d@e.com\">d@e.com</a></p>\n")
    }

    // MARK: 8. Self-closing inline span tags

    @Test func selfClosingSpanTagsStayRawHTML() {
        #expect(inlines("<sub/>foo</sub>") == [.html("<sub/>"), .text("foo"), .html("</sub>")])
        #expect(inlines("<sub />foo</sub>") == [.html("<sub />"), .text("foo"), .html("</sub>")])
        #expect(inlines("<sup class=\"x\"/>foo</sup>") == [.html("<sup class=\"x\"/>"), .text("foo"), .html("</sup>")])
        #expect(inlines("<kbd/>x</kbd>") == [.html("<kbd/>"), .text("x"), .html("</kbd>")])
        #expect(inlines("<mark/>x</mark>") == [.html("<mark/>"), .text("x"), .html("</mark>")])
        #expect(inlines("<u/>x</u>") == [.html("<u/>"), .text("x"), .html("</u>")])
        #expect(inlines("<ins/>x</ins>") == [.html("<ins/>"), .text("x"), .html("</ins>")])
        // Nested self-closing tag inside a real span stays raw while the outer span still matches.
        #expect(inlines("<sub><sub/>foo</sub>") == [.span(.subscript, [.html("<sub/>"), .text("foo")])])
    }

    // MARK: 9. Math edge cases

    @Test func mathEdgeCases() {
        let math = MarkdownOptions(extensions: .math)
        // Inline $ must not close inside $$.
        #expect(inlines("$5 $10 $$x$$", options: math) == [.text("$5 $10 "), .math("x")])
        #expect(inlines("$5 $$x$$ $a$", options: math) == [.text("$5 "), .math("x"), .text(" "), .math("a")])
        #expect(inlines("$a\\$$", options: math) == [.math("a\\$")])

        // Escaped trailing space closes inline math, while an unescaped space after \\ does not.
        #expect(inlines("$\\ $", options: math) == [.math("\\ ")])
        #expect(inlines("$a\\ $", options: math) == [.math("a\\ ")])
        #expect(inlines("$a\\\\ $", options: math) == [.text("$a\\ $")])

        // Escaped closing delimiters inside fenced math blocks do not close the block prematurely.
        #expect(blocks("$$\nx = \\$$\ny\n$$", options: math).map(\.content) == [.mathBlock("x = \\$$\ny")])
        #expect(blocks("$$\nx = 1 \\\\$$\nafter", options: math).map(\.content) == [
            .mathBlock("x = 1 \\\\"),
            .paragraph([.text("after")]),
        ])
        #expect(blocks("\\[\n[a, b\\\\]\ny\n\\]", options: math).map(\.content) == [.mathBlock("[a, b\\\\]\ny")])
        #expect(blocks("\\[\na \\\\\\]\nafter", options: math).map(\.content) == [
            .mathBlock("a \\\\"),
            .paragraph([.text("after")]),
        ])
    }

    // MARK: 10. HTML renderer tag filter & code language fast paths

    @Test func htmlRendererFastPathEquivalence() {
        let doc = MarkdownParser(options: .gitHub).parse("""
        ```swift title="demo"
        let x = 1 < 2
        ```

        <div>safe</div>

        <script>alert(1)</script>

        <IFRAME src="x"/>
        """)
        let filtered = doc.html(filtersDisallowedRawHTML: true)
        #expect(filtered.contains("<pre><code class=\"language-swift\">let x = 1 &lt; 2\n</code></pre>"))
        #expect(filtered.contains("<div>safe</div>"))
        #expect(filtered.contains("&lt;script>alert(1)&lt;/script>"))
        #expect(filtered.contains("&lt;IFRAME src=\"x\"/>"))

        // Leading spaces/tabs in info string and empty info string.
        #expect(html("```   \t  \ncode\n```") == "<pre><code>code\n</code></pre>\n")
        #expect(html("```  python\tmeta\ncode\n```") == "<pre><code class=\"language-python\">code\n</code></pre>\n")
    }

    // MARK: 11. MarkdownStream fenced code block O(chunk) fast path & equivalence

    /// Streams `pieces` and checks AFTER EVERY SINGLE APPEND that:
    /// 1. `stream.document.withoutIDs` equals `MarkdownParser.parse(soFar).withoutIDs` (including sourceRanges)
    /// 2. `changedBlockIndexes` accurately reports every block that changed and no unchanged block
    /// 3. Block IDs are preserved across growth
    static func checkStrictStreaming(_ pieces: [String], options: MarkdownOptions = .default, label: String) {
        var stream = MarkdownStream(options: options)
        var source = ""
        var previousBlocks: [MarkdownBlock] = []
        for (step, piece) in pieces.enumerated() {
            stream.append(piece)
            source += piece
            let expected = MarkdownParser(options: options).parse(source)
            if stream.document.withoutIDs != expected.withoutIDs {
                Issue.record(
                    """
                    stream mismatch at step \(step) (\(label)), source=\(source.debugDescription)
                    stream:   \(stream.document.withoutIDs)
                    expected: \(expected.withoutIDs)
                    """
                )
                return
            }
            let currentBlocks = stream.document.blocks
            let changedSet = Set(stream.changedBlockIndexes)
            if stream.changedBlockIndexes != changedSet.sorted() {
                Issue.record("changedBlockIndexes not sorted/unique at step \(step) (\(label))")
                return
            }
            var previousByID: [MarkdownBlockID: MarkdownBlock] = [:]
            for block in previousBlocks {
                previousByID[block.id] = block
            }
            for (index, block) in currentBlocks.enumerated() {
                let actuallyChanged = previousByID[block.id] != block
                if actuallyChanged != changedSet.contains(index) {
                    Issue.record(
                        "changedBlockIndexes mismatch at step \(step) index \(index) (\(label)): expected \(actuallyChanged), got \(changedSet.contains(index))"
                    )
                    return
                }
            }
            previousBlocks = currentBlocks
        }
    }

    @Test func fencedCodeStreamingEquivalenceAllEdgeCases() {
        let cases: [(String, String)] = [
            ("basic backtick fence", "```swift\nlet a = 1\nlet b = 2\n```\nafter\n"),
            ("tilde fence", "~~~~python extra\nprint('hi')\n~~~~\n"),
            (
                "indented 1..3 opening fence with spaces and tabs",
                "  ```js\n  line1\n line2\n\tline3\n \tline4\n  ```\n"
            ),
            ("3-space opening fence", "   ```\n   a\n  b\n c\nd\n   ```\n"),
            ("indented closing fence 0..3 spaces", "```\ncode\n   ```   \t\nafter\n"),
            ("4-space indented fence does NOT close", "```\ncode\n    ```\n\t```\n```\n"),
            ("trailing chars after fence do NOT close", "```\ncode\n```notclose\n~~~notclose\n```\n"),
            ("shorter fence does NOT close", "````\ncode\n```\n````\n"),
            ("longer fence closes", "```\ncode\n`````\nafter\n"),
            ("CRLF line endings", "```swift\r\nline 1\r\nline 2\r\n\r\n```\r\nafter\r\n"),
            ("CR only line endings", "```swift\rline 1\r\rline 2\r```\rafter"),
            ("preceded by paragraphs and defs", "[a]: /u\n\nPara [a].\n\n```rust\nfn main() {}\n```\n\nEnd."),
            ("UTF-8 multi-byte in code block", "```txt\nこんにちは\n🚀 café\n```\n"),
            ("NUL byte in code block", "```\na\0b\nc\0\n```\n"),
            ("blank lines inside fence", "```\n\n\nline\n\n```\n"),
            ("fence inside blockquote does not break", "> ```\n> line1\n> ```\n> after\n"),
        ]

        for (name, source) in cases {
            // 1. One scalar at a time (splits CRLF, closing fences, indentation, UTF-8 lines).
            Self.checkStrictStreaming(Chunking.scalars(source), label: "\(name) [scalars]")
            // 2. Every two-piece split point.
            let scalars = Array(source.unicodeScalars)
            for cut in 0...scalars.count {
                var first = String.UnicodeScalarView()
                first.append(contentsOf: scalars[..<cut])
                var second = String.UnicodeScalarView()
                second.append(contentsOf: scalars[cut...])
                Self.checkStrictStreaming([String(first), String(second)], label: "\(name) [cut \(cut)]")
            }
            // 3. Random chunks.
            for seed in 1...3 as ClosedRange<UInt64> {
                Self.checkStrictStreaming(
                    Chunking.random(source, maxScalars: 5, seed: seed &* 131),
                    label: "\(name) [random \(seed)]"
                )
            }
        }
    }

    @Test func fencedCodeSplitClosingFenceThenExtendedToNonClosing() {
        // Closing fence arrives without newline (closes), then next chunk extends it into non-closing text!
        Self.checkStrictStreaming(
            ["```swift\n", "let x = 1\n", "``", "`", "not_a_closer\n", "let y = 2\n", "```\n"],
            label: "tentative closing fence revoked"
        )
        // CRLF split right between \r and \n after opening fence and after body lines.
        Self.checkStrictStreaming(
            ["```swift\r", "\n", "line 1\r", "\n", "line 2\r", "\r", "\n", "```\r", "\n"],
            label: "split CRLF"
        )
    }

    @Test func openFencedCodeFastPathIsOChunk() throws {
        var stream = MarkdownStream()
        stream.append("Intro paragraph.\n\n```swift\n")
        let codeBlockID = try #require(stream.document.blocks.last?.id)
        #expect(stream.document.blocks.count == 2)

        let line = "let value = computeSomething(with: 42) // comment\n"
        var expectedCode = ""
        for iteration in 0..<1000 {
            let chunk = iteration % 2 == 0 ? line : String(line.dropLast()) + "\n"
            stream.append(chunk)
            expectedCode += chunk
            #expect(stream.lastParsedByteCount == chunk.utf8.count)
            #expect(stream.changedBlockIndexes == [1])
            #expect(stream.removedBlockIDs.isEmpty)
            #expect(stream.document.blocks[1].id == codeBlockID)
        }
        stream.append("```\n\nDone.")
        let expected = MarkdownParser().parse("Intro paragraph.\n\n```swift\n" + expectedCode + "```\n\nDone.")
        #expect(stream.document.withoutIDs == expected.withoutIDs)
        #expect(stream.document.blocks[1].id == codeBlockID)
    }
}
