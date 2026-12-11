import Foundation
@testable import KimeMarkdown
import Testing

@Suite struct MarkdownModelTests {
    @Test func plainTextDropsFormatting() {
        let inlines: [MarkdownInline] = [
            .text("Read "),
            .strong([.text("this")]),
            .softBreak,
            .link(MarkdownLink(destination: "https://example.com", content: [.code("now")])),
            .lineBreak,
            .image(MarkdownImage(source: "a.png", alternative: [.text("A picture")])),
        ]
        #expect(inlines.plainText == "Read this now\nA picture")
    }

    @Test func languageIsTheFirstWordOfTheInfoString() {
        #expect(MarkdownCodeBlock(info: "Swift title=\"x\"", code: "").language == "swift")
        #expect(MarkdownCodeBlock(info: "", code: "").language == nil)
    }

    @Test func specFixturesAreBundled() throws {
        let url = try #require(Bundle.module.url(
            forResource: "commonmark-0.31.2-spec",
            withExtension: "json",
            subdirectory: "Fixtures"
        ))
        let data = try Data(contentsOf: url)
        let examples = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        #expect(examples.count == 652)
    }
}
