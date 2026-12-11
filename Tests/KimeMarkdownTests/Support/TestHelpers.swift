@testable import KimeMarkdown

/// A small deterministic random number generator (SplitMix64), so property tests are reproducible.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

extension MarkdownDocument {
    /// The document with every block identifier set to 0, to compare structure and content only.
    var withoutIDs: MarkdownDocument {
        MarkdownDocument(blocks: blocks.map(\.withoutIDs))
    }

    /// Every block and list item identifier with its parent's identifier (0 for the document) and its
    /// start offset.
    var identities: [(id: MarkdownBlockID, parent: UInt64, start: Int?)] {
        var result: [(MarkdownBlockID, UInt64, Int?)] = []
        func visit(_ blocks: [MarkdownBlock], parent: UInt64) {
            for block in blocks {
                result.append((block.id, parent, block.sourceRange?.lowerBound))
                switch block.content {
                case .blockQuote(let children): visit(children, parent: block.id.rawValue)
                case .details(let details): visit(details.blocks, parent: block.id.rawValue)
                case .list(let list):
                    for item in list.items {
                        result.append((item.id, block.id.rawValue, item.sourceRange?.lowerBound))
                        visit(item.blocks, parent: item.id.rawValue)
                    }
                default: break
                }
            }
        }
        visit(blocks, parent: 0)
        return result
    }
}

extension MarkdownBlock {
    var withoutIDs: MarkdownBlock {
        var copy = self
        copy.id = MarkdownBlockID(0)
        switch content {
        case .blockQuote(let children): copy.content = .blockQuote(children.map(\.withoutIDs))
        case .details(var details):
            details.blocks = details.blocks.map(\.withoutIDs)
            copy.content = .details(details)
        case .list(var list):
            list.items = list.items.map { item in
                var item = item
                item.id = MarkdownBlockID(0)
                item.blocks = item.blocks.map(\.withoutIDs)
                return item
            }
            copy.content = .list(list)
        default: break
        }
        return copy
    }
}

enum Chunking {
    /// Cuts `source` into pieces of 1 to `maxScalars` Unicode scalars, so a cut can fall inside a
    /// grapheme cluster or between `\r` and `\n`.
    static func random(_ source: String, maxScalars: Int, seed: UInt64) -> [String] {
        var random = SeededRandom(seed: seed)
        let scalars = Array(source.unicodeScalars)
        var pieces: [String] = []
        var i = 0
        while i < scalars.count {
            let n = Int.random(in: 1...maxScalars, using: &random)
            var piece = String.UnicodeScalarView()
            piece.append(contentsOf: scalars[i..<min(i + n, scalars.count)])
            pieces.append(String(piece))
            i += n
        }
        return pieces
    }

    /// One piece per Unicode scalar.
    static func scalars(_ source: String) -> [String] {
        source.unicodeScalars.map { String($0) }
    }
}

/// Builds long, realistic Markdown in the style of a chat assistant's reply.
enum SampleDocuments {
    static let words = [
        "the",
        "parser",
        "streams",
        "Markdown",
        "quickly",
        "while",
        "keeping",
        "identifiers",
        "stable",
        "for",
        "every",
        "block",
        "and",
        "renders",
        "only",
        "what",
        "changed",
        "in",
        "a",
        "reply",
        "with",
        "lists",
        "tables",
        "code",
        "math",
        "naïve",
        "café",
        "日本語",
        "emoji 👩‍👩‍👧",
        "e\u{301}",
    ]

    static func sentence(_ random: inout SeededRandom) -> String {
        var parts: [String] = []
        for _ in 0..<Int.random(in: 4...14, using: &random) {
            let word = words.randomElement(using: &random) ?? "word"
            switch Int.random(in: 0..<20, using: &random) {
            case 0: parts.append("**\(word)**")
            case 1: parts.append("*\(word)*")
            case 2: parts.append("`\(word)`")
            case 3: parts.append("[\(word)](https://example.com/\(word.count))")
            case 4: parts.append("[\(word)][ref\(Int.random(in: 0..<6, using: &random))]")
            case 5: parts.append("$x_\(word.count)$")
            case 6: parts.append("~~\(word)~~")
            case 7: parts.append("https://example.org/\(word.count)")
            case 8: parts.append("costs $\(word.count)")
            default: parts.append(word)
            }
        }
        return parts.joined(separator: " ") + "."
    }

    static func paragraph(_ random: inout SeededRandom) -> String {
        (0..<Int.random(in: 1...4, using: &random)).map { _ in sentence(&random) }.joined(separator: "\n")
    }

    static func block(_ random: inout SeededRandom) -> String {
        switch Int.random(in: 0..<14, using: &random) {
        case 0: return "## " + sentence(&random)
        case 1, 2:
            let ordered = Bool.random(using: &random)
            return (1...Int.random(in: 2...5, using: &random)).map { n in
                let marker = ordered ? "\(n)." : "-"
                var item = "\(marker) \(sentence(&random))"
                if Int.random(in: 0..<3, using: &random) == 0 {
                    item += "\n   - nested \(sentence(&random))\n   - [ ] task \(sentence(&random))"
                }
                return item
            }.joined(separator: "\n")
        case 3: return "```swift\nlet x = \(Int.random(in: 0..<100, using: &random))\nprint(x) // `quoted`\n```"
        case 4: return "> " + paragraph(&random).replacingOccurrences(of: "\n", with: "\n> ")
        case 5: return "| a | b |\n| :- | -: |\n| \(sentence(&random)) | 1 |\n| x | \\| pipe |"
        case 6: return "$$\n\\int_0^1 x^2\\,dx = \\frac{1}{3}\n$$"
        case 7: return "---"
        case 8: return "Setext \(sentence(&random))\n======"
        case 9: return "<details>\n<summary>More</summary>\n\n\(paragraph(&random))\n</details>"
        case 10: return "Line one  \nline two\\\nline <br> three\r\nwith CRLF"
        default: return paragraph(&random)
        }
    }

    /// A document of about `size` bytes; `definitions` adds link reference definitions at the end, so
    /// earlier references resolve late in a stream.
    static func document(size: Int, seed: UInt64, definitions: Bool = true) -> String {
        var random = SeededRandom(seed: seed)
        var text = ""
        while text.utf8.count < size {
            text += block(&random)
            text += "\n\n"
        }
        if definitions {
            for n in 0..<6 {
                text += "[ref\(n)]: https://example.com/ref/\(n) \"Ref \(n)\"\n"
            }
        }
        return text
    }
}
