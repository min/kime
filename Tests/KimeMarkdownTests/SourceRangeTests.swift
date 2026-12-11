@testable import KimeMarkdown
import Testing

/// Every block carries its extent in the source, in UTF-8 offsets.
@Suite struct SourceRangeTests {
    func parse(_ source: String, _ options: MarkdownOptions = .default) -> [MarkdownBlock] {
        MarkdownParser(options: options).parse(source).blocks
    }

    // new: top-level ranges run from the block's first character to the end of its last line
    @Test func topLevel() {
        let blocks = parse("# Hi\n\npara\ngraph  \n\n---\n")
        #expect(blocks.map(\.sourceRange) == [0..<4, 6..<18, 20..<23])
    }

    // new: nested blocks and list items
    @Test func nested() {
        let blocks = parse("> - a\n>   b\n")
        #expect(blocks.first?.sourceRange == 0..<11)
        guard case .blockQuote(let quote)? = blocks.first?.content, case .list(let list)? = quote.first?.content else {
            Issue.record("expected a list in a quote")
            return
        }
        #expect(quote.first?.sourceRange == 2..<11)
        #expect(list.items.first?.sourceRange == 2..<11)
        #expect(list.items.first?.blocks.first?.sourceRange == 4..<11)
    }

    // new: a fenced code block includes its closing fence; an indented one starts at its text (as in
    // cmark) and leaves out trailing blank lines
    @Test func codeBlocks() {
        #expect(parse("```\ncode\n```\n").first?.sourceRange == 0..<12)
        #expect(parse("    a\n    \n\nb").first?.sourceRange == 4..<5)
    }

    // new: offsets count UTF-8 bytes
    @Test func utf8Offsets() {
        #expect(parse("é\n\n# x").map(\.sourceRange) == [0..<2, 4..<7])
    }

    // new: a paragraph after link reference definitions starts after them; a table at its header
    @Test func definitionsAndTables() {
        #expect(parse("[a]: /u\ntext").map(\.sourceRange) == [8..<12])
        #expect(parse("intro\n| a |\n| - |\n| b |", .gitHub).map(\.sourceRange) == [0..<5, 6..<23])
    }

    func checkRanges(_ blocks: [MarkdownBlock], within outer: Range<Int>, source: String) {
        for block in blocks {
            guard let range = block.sourceRange else {
                Issue.record("block without a source range in \(source.debugDescription)")
                continue
            }
            #expect(
                range.lowerBound >= outer.lowerBound && range.upperBound <= outer.upperBound,
                "\(range) outside \(outer) in \(source.debugDescription)"
            )
            switch block.content {
            case .blockQuote(let children): checkRanges(children, within: range, source: source)
            case .details(let details): checkRanges(details.blocks, within: range, source: source)
            case .list(let list):
                for item in list.items {
                    guard let itemRange = item.sourceRange else {
                        Issue.record("item without a source range in \(source.debugDescription)")
                        continue
                    }
                    #expect(itemRange.lowerBound >= range.lowerBound && itemRange.upperBound <= range.upperBound)
                    checkRanges(item.blocks, within: itemRange, source: source)
                }
            default: break
            }
        }
    }

    // new: for every spec example, every block has a range inside its parent's and inside the source
    @Test func everyBlockHasANestedRange() {
        for example in SpecFixtures.commonMark {
            let blocks = parse(example.markdown)
            checkRanges(blocks, within: 0..<example.markdown.utf8.count, source: example.markdown)
        }
    }
}
