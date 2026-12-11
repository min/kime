@testable import KimeMarkdown
import Testing

/// GitHub's extensions: the extension examples of the GFM 0.29 spec and cmark-gfm's extension tests,
/// parsed with `.gitHub` options.
@Suite struct GitHubSpecTests {
    /// The GFM spec writes task list checkboxes as GitHub's site does; cmark-gfm (and this renderer)
    /// write them in its own attribute order.
    static func normalize(_ html: String) -> String {
        html.replacingOccurrences(
            of: "<input disabled=\"\" type=\"checkbox\">",
            with: "<input type=\"checkbox\" disabled=\"\" />"
        )
        .replacingOccurrences(
            of: "<input checked=\"\" disabled=\"\" type=\"checkbox\">",
            with: "<input type=\"checkbox\" checked=\"\" disabled=\"\" />"
        )
    }

    /// Examples that are not expected to pass, with the reason.
    static let exceptions: [String: String] = [
        "GFM-extensions 23": "footnotes are out of scope",
        "GFM-extensions 24": "footnotes are out of scope",
        "GFM-extensions 25": "footnotes are out of scope",
    ]

    static let gfmExtensionExamples = SpecFixtures.gfmSpec.filter { !$0.extensionName.isEmpty }

    static func check(_ example: SpecExample) {
        let key = "\(example.fixture) \(example.example)"
        let document = MarkdownParser(options: .gitHub).parse(example.markdown)
        let html = document.html(filtersDisallowedRawHTML: example.extensionName == "tagfilter"
            || example.section == "HTML tag filter")
        if example.html == "<IGNORE>\n" {
            return
        } // only checks that parsing terminates
        if let reason = exceptions[key] {
            withKnownIssue(Comment(rawValue: reason)) {
                #expect(html == normalize(example.html))
            }
        } else {
            #expect(html == normalize(example.html), "\(example.testDescription)\n--- markdown\n\(example.markdown)")
        }
    }

    // new: GFM 0.29 extension examples (table, strikethrough, autolink, tagfilter, task list)
    @Test(arguments: gfmExtensionExamples) func gfmSpecExtension(_ example: SpecExample) {
        Self.check(example)
    }

    // new: cmark-gfm's extensions.txt
    @Test(arguments: SpecFixtures.gfmExtensions) func cmarkGFMExtension(_ example: SpecExample) {
        Self.check(example)
    }

    // new: the fixtures hold the expected number of examples
    @Test func fixturesAreLoaded() {
        #expect(Self.gfmExtensionExamples.count == 24)
        #expect(SpecFixtures.gfmExtensions.count == 30)
    }

    // new: without the extensions, GitHub syntax stays CommonMark
    @Test func extensionsAreOffInCommonMarkMode() {
        let source = "| a |\n| - |\n\n~~x~~ www.example.com\n\n- [ ] task\n"
        let html = MarkdownParser(options: .commonMark).parse(source).html()
        #expect(html == "<p>| a |\n| - |</p>\n<p>~~x~~ www.example.com</p>\n<ul>\n<li>[ ] task</li>\n</ul>\n")
    }

    // new: the model of a table and a task list
    @Test func tableAndTaskModel() {
        let document = MarkdownParser(options: .gitHub).parse("| a | b |\n|:-|-:|\n| 1 |\n\n- [x] done\n- [ ] open\n")
        guard case .table(let table) = document.blocks.first?.content else {
            Issue.record("expected a table")
            return
        }
        #expect(table.alignments == [.left, .right])
        #expect(table.header.map(\.content) == [[.text("a")], [.text("b")]])
        #expect(table.rows.map { $0.map(\.content) } == [[[.text("1")], []]])
        guard case .list(let list) = document.blocks.last?.content else {
            Issue.record("expected a list")
            return
        }
        #expect(list.items.map(\.task) == [.checked, .unchecked])
        #expect(list.items.map(\.blocks.first?.content) == [.paragraph([.text("done")]), .paragraph([.text("open")])])
    }
}
