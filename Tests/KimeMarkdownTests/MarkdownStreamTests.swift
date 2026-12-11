@testable import KimeMarkdown
import Testing

/// `MarkdownStream`: the same document as a whole parse after every append, stable identifiers, and
/// work proportional to the part of the source that can still change.
@Suite struct MarkdownStreamTests {
    /// Streams `pieces` and checks, after the last one, that the document equals a whole parse (ignoring
    /// identifiers); after every append, that identifiers are unique and follow the identity rule.
    static func check(_ pieces: [String], options: MarkdownOptions, label: String) {
        var stream = MarkdownStream(options: options)
        var previous = MarkdownDocument()
        var source = ""
        for piece in pieces {
            stream.append(piece)
            source += piece
            let identities = stream.document.identities
            let ids = identities.map(\.id)
            if Set(ids).count != ids.count {
                Issue.record("duplicate identifiers after appending to \(label): \(source.debugDescription)")
                return
            }
            var before: [String: MarkdownBlockID] = [:]
            for entry in previous.identities {
                if let start = entry.start {
                    before["\(entry.parent)/\(start)"] = entry.id
                }
            }
            for entry in identities {
                guard let start = entry.start, let old = before["\(entry.parent)/\(start)"] else { continue }
                if old != entry.id {
                    Issue.record("identifier changed (\(old) → \(entry.id)) in \(label) at \(source.debugDescription)")
                    return
                }
            }
            previous = stream.document
        }
        let expected = MarkdownParser(options: options).parse(source)
        if stream.document.withoutIDs != expected.withoutIDs {
            Issue
                .record(
                    "stream differs from a whole parse for \(label): \(source.debugDescription)\nstream: \(stream.document.html())\nparse:  \(expected.html())"
                )
        }
        if stream.source != source {
            Issue.record("source differs for \(label)")
        }
    }

    static let optionSets: [(String, MarkdownOptions)] = [("commonMark", .commonMark), ("default", .default)]

    // new: every CommonMark example, streamed one scalar at a time and in random pieces
    @Test(arguments: SpecFixtures.commonMark) func commonMarkExampleStreams(_ example: SpecExample) {
        for (name, options) in Self.optionSets {
            Self.check(
                Chunking.scalars(example.markdown),
                options: options,
                label: "\(example.testDescription) [\(name), scalars]"
            )
            for seed in 1...3 as ClosedRange<UInt64> {
                let pieces = Chunking.random(
                    example.markdown,
                    maxScalars: 7,
                    seed: seed &* 7919 &+ UInt64(example.example)
                )
                Self.check(pieces, options: options, label: "\(example.testDescription) [\(name), seed \(seed)]")
            }
        }
    }

    // new: every GFM extension example streams too
    @Test func gitHubExamplesStream() {
        let examples = SpecFixtures.gfmSpec.filter { !$0.extensionName.isEmpty } + SpecFixtures.gfmExtensions
        for example in examples {
            Self.check(Chunking.scalars(example.markdown), options: .default, label: example.testDescription)
            Self.check(
                Chunking.random(example.markdown, maxScalars: 9, seed: UInt64(example.example)),
                options: .gitHub,
                label: example.testDescription
            )
        }
    }

    // new: long realistic documents (with late link reference definitions) in random pieces
    @Test(arguments: [1, 2, 3, 4] as [UInt64]) func realisticDocumentsStream(_ seed: UInt64) {
        let source = SampleDocuments.document(size: 12000, seed: seed)
        Self.check(Chunking.random(source, maxScalars: 40, seed: seed), options: .default, label: "document \(seed)")
        Self.check(
            Chunking.random(source, maxScalars: 3, seed: seed + 100),
            options: .default,
            label: "document \(seed) small"
        )
        Self.check(
            Chunking.random(source, maxScalars: 200, seed: seed + 200),
            options: .gitHub,
            label: "document \(seed) gfm"
        )
    }

    // new: two-piece splits at every position of sources with fragile constructs
    @Test func everySplitPoint() {
        let sources = [
            "a | b\n--|--\n| c | d |\n",
            "```js\ncode\n```\nafter\n",
            "[x]: /url \"title\"\n\n[x] and [y]\n\n[y]: /y\n",
            "foo\r\nbar\r\n===\r\n\r\n- a\r\n- b",
            "e\u{301} 👩‍👩‍👧 🇯🇵\n\n> quote\ncontinued",
            "$$\nx^2\n$$\n\\[a\\] $b$ \\(c\\)",
            "<details>\n<summary>S</summary>\n\ntext\n</details>\n",
            "Title\n---\n\n***\n- [ ] task\n  - [x] done\n",
            "    code\n\n    more\nnot code",
            "1. one\n\n2. two\n3) three",
        ]
        for source in sources {
            let scalars = Array(source.unicodeScalars)
            for cut in 0...scalars.count {
                var first = String.UnicodeScalarView()
                first.append(contentsOf: scalars[..<cut])
                var second = String.UnicodeScalarView()
                second.append(contentsOf: scalars[cut...])
                Self.check([String(first), String(second)], options: .default, label: "split \(cut)")
            }
        }
    }

    // new: a block keeps its identifier while it grows and when a paragraph becomes a setext heading
    @Test func identifiersSurviveGrowthAndKindChange() throws {
        var stream = MarkdownStream()
        stream.append("Hello")
        let id = try #require(stream.document.blocks.first?.id)
        stream.append(" world")
        #expect(stream.document.blocks.first?.id == id)
        #expect(stream.document.blocks.first?.content == .paragraph([.text("Hello world")]))
        stream.append("\n===")
        #expect(stream.document.blocks.first?.id == id)
        #expect(stream.document.blocks.first?.content == .heading(level: 1, content: [.text("Hello world")]))
        stream.append("\n\nNext")
        #expect(stream.document.blocks.first?.id == id)
        #expect(stream.document.blocks.count == 2)
        #expect(stream.document.blocks[1].id != id)
    }

    // new: lists, items and the blocks inside them keep their identifiers
    @Test func nestedIdentifiers() throws {
        var stream = MarkdownStream()
        stream.append("- a\n")
        guard case .list(let list) = try #require(stream.document.blocks.first).content else {
            Issue.record("expected a list")
            return
        }
        let listID = stream.document.blocks[0].id
        let itemID = list.items[0].id
        let paragraphID = try #require(list.items[0].blocks.first?.id)
        stream.append("  more\n- b\n  - c")
        guard case .list(let grown) = stream.document.blocks[0].content else {
            Issue.record("expected a list")
            return
        }
        #expect(stream.document.blocks[0].id == listID)
        #expect(grown.items[0].id == itemID)
        #expect(grown.items[0].blocks.first?.id == paragraphID)
        #expect(grown.items.count == 2)
        #expect(Set(stream.document.identities.map(\.id)).count == stream.document.identities.count)
    }

    // new: a whole parse numbers blocks 1, 2, 3, … in document order, the same way every time
    @Test func parseAssignsDeterministicIdentifiers() {
        let source = "# A\n\n> b\n\n- c\n  - d\n"
        let first = MarkdownParser().parse(source)
        #expect(first == MarkdownParser().parse(source))
        #expect(first.identities.map(\.id.rawValue) == [1, 2, 3, 4, 5, 6, 7, 8, 9])
        var stream = MarkdownStream()
        stream.append(source)
        #expect(stream.document == first)
    }

    // new: the stream reports which top-level blocks changed and which disappeared
    @Test func changeReport() {
        var stream = MarkdownStream()
        stream.append("one\n\ntwo")
        #expect(stream.changedBlockIndexes == [0, 1])
        stream.append(" more")
        #expect(stream.changedBlockIndexes == [1])
        stream.append("\n\n")
        #expect(stream.changedBlockIndexes == [])
        stream.append("- x")
        #expect(stream.changedBlockIndexes == [2])
        stream.append("x\n")
        #expect(stream.changedBlockIndexes == [2])
        stream.reset()
        #expect(stream.document.blocks.isEmpty)
        #expect(stream.source.isEmpty)
        stream.append("***")
        let breakID = stream.document.blocks[0].id
        stream.append("x")
        #expect(stream.removedBlockIDs.isEmpty)
        #expect(stream.document.blocks[0].id == breakID)
    }

    // new: a definition that arrives late turns earlier text into a link
    @Test func lateDefinition() {
        var stream = MarkdownStream()
        stream.append("See [docs].\n\n")
        for n in 0..<50 {
            stream.append("Paragraph \(n).\n\n")
        }
        #expect(stream.document.blocks[0].content == .paragraph([.text("See [docs].")]))
        stream.append("[docs]: https://example.com\n")
        #expect(stream.document.blocks[0].content ==
            .paragraph([
                .text("See "),
                .link(MarkdownLink(destination: "https://example.com", content: [.text("docs")])),
                .text("."),
            ]))
        #expect(stream.changedBlockIndexes.contains(0))
        // A definition that stops being one (its title is not closed) takes the link back.
        var other = MarkdownStream()
        other.append("[a]\n\npara\n\n[a]: /u")
        #expect(other.document.withoutIDs == MarkdownParser().parse("[a]\n\npara\n\n[a]: /u").withoutIDs)
        other.append(" \"open")
        #expect(other.document.withoutIDs == MarkdownParser().parse("[a]\n\npara\n\n[a]: /u \"open").withoutIDs)
    }

    // new: an append parses only the part of the source that can still change
    @Test func appendCostIsBoundedByTheOpenBlock() {
        let source = SampleDocuments.document(size: 300_000, seed: 42, definitions: false)
        var stream = MarkdownStream()
        var maxParsed = 0
        var total = 0
        let clock = ContinuousClock()
        let utf8 = Array(source.utf8)
        let elapsed = clock.measure {
            var i = 0
            while i < utf8.count {
                var j = min(i + 30, utf8.count)
                while j < utf8.count, utf8[j] & 0xC0 == 0x80 {
                    j += 1
                }
                stream.append(String(repairingUTF8: utf8[i..<j]))
                maxParsed = max(maxParsed, stream.lastParsedByteCount)
                total += stream.lastParsedByteCount
                i = j
            }
        }
        // The largest block of the sample is well under 2 KB; an append parses that block and the new text.
        #expect(maxParsed < 4000, "an append parsed \(maxParsed) bytes")
        #expect(total < utf8.count * 40, "the stream parsed \(total) bytes for a \(utf8.count)-byte source")
        #expect(elapsed < .seconds(60))
        #expect(stream.document.withoutIDs == MarkdownParser().parse(source).withoutIDs)
    }
}
