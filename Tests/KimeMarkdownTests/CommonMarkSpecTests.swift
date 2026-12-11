@testable import KimeMarkdown
import Testing

/// Conformance to CommonMark 0.31.2: every example of the spec, parsed with no extensions and rendered
/// as HTML, must give exactly the spec's HTML.
@Suite struct CommonMarkSpecTests {
    // new: CommonMark 0.31.2 conformance, one case per spec example
    @Test(arguments: SpecFixtures.commonMark) func example(_ example: SpecExample) {
        let document = MarkdownParser(options: .commonMark).parse(example.markdown)
        let html = document.html()
        #expect(html == example.html, "\(example.testDescription)\n--- markdown\n\(example.markdown)")
    }

    // new: the fixture holds the whole spec
    @Test func allExamplesAreLoaded() {
        #expect(SpecFixtures.commonMark.count == 652)
        #expect(SpecFixtures.commonMark.count(where: { !$0.html.isEmpty }) >= 650)
    }

    // new: the harness compares real output (guards against a renderer that returns the input)
    @Test func rendererProducesHTML() {
        let html = MarkdownParser(options: .commonMark).parse("# Hi *there*\n\n- a\n- b\n").html()
        #expect(html == "<h1>Hi <em>there</em></h1>\n<ul>\n<li>a</li>\n<li>b</li>\n</ul>\n")
    }
}
