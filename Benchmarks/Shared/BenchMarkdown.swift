import Foundation

/// Deterministic Markdown for the Markdown scenarios: the same seed gives the same text on every run.
enum BenchMarkdown {
    /// The size of the document the parse, layout and display scenarios use.
    static let documentBytes = 200_000
    /// A streamed reply is appended in pieces of this many bytes (a few tokens of a language model).
    static let chunkBytes = 24
    /// Replies streamed per iteration in the stream-parse scenario.
    static let replyCount = 40
    /// Replies drawn per iteration in the display scenario.
    static let displayReplyCount = 50
    /// Code highlighted per iteration, split evenly over `codeLanguages`.
    static let codeBytes = 200_000
    static let codeLanguages = ["swift", "typescript", "python", "json"]

    /// A long document with every kind of block: headings, paragraphs with inline formatting, lists
    /// (nested, task items), tables, fenced code, block quotes, rules and math.
    static func document(bytes: Int = documentBytes, seed: UInt64) -> String {
        var rng = SeededGenerator(seed: seed)
        var out = "# \(title(using: &rng))\n\n"
        out.reserveCapacity(bytes + 2048)
        var section = 0
        while out.utf8.count < bytes {
            section += 1
            appendSection(number: section, to: &out, using: &rng)
        }
        return out
    }

    /// One chat-sized reply (about 2-5 KB): a short answer, a list, a code block, sometimes a table.
    static func reply(seed: UInt64) -> String {
        var rng = SeededGenerator(seed: seed)
        var out = paragraph(sentences: rng.int(1...3), using: &rng)
        out += "## \(title(using: &rng))\n\n"
        out += list(depth: 0, using: &rng)
        out += paragraph(sentences: rng.int(2...4), using: &rng)
        out += codeBlock(
            language: codeLanguages[rng.int(0...codeLanguages.count - 1)],
            lines: rng.int(8...24),
            using: &rng
        )
        if rng.chance(0.5) {
            out += table(using: &rng)
        }
        out += paragraph(sentences: rng.int(1...3), using: &rng)
        return out
    }

    /// Pieces streamed into the view in the streaming scenarios, one per display-link callback.
    static let streamedPieceCount = 500

    /// Replies (`reply(seed:)`) one after the other until there is enough text for `pieces` pieces of
    /// `chunkBytes`, cut into those pieces: one long reply, about 12 KB.
    static func streamedReply(seed: UInt64, pieces: Int = streamedPieceCount) -> [String] {
        var text = ""
        var index: UInt64 = 0
        while text.utf8.count < pieces * chunkBytes + chunkBytes {
            text += reply(seed: seed &+ index &* 0x9E37)
            text += "\n"
            index += 1
        }
        return Array(chunks(of: text).prefix(pieces))
    }

    /// The size of the long streamed reply (`longReply`).
    static let longReplyBytes = 40000

    /// One long reply of large blocks, the worst case for a block that stays open while it streams: a
    /// 2 KB paragraph, a 200-line code block, a 40-row table, a 60-item nested list, then 2 KB paragraphs
    /// until `longReplyBytes`. About 1,700 pieces of `chunkBytes`.
    static func longReply(seed: UInt64) -> String {
        var rng = SeededGenerator(seed: seed)
        var out = longParagraph(bytes: 2048, using: &rng)
        out += "## \(title(using: &rng))\n\n"
        out += codeBlock(language: "swift", lines: 200, using: &rng)
        out += longParagraph(bytes: 2048, using: &rng)
        out += table(columns: 4, rows: 40, using: &rng)
        out += longParagraph(bytes: 2048, using: &rng)
        out += nestedList(items: 60, using: &rng)
        while out.utf8.count < longReplyBytes {
            out += longParagraph(bytes: 2048, using: &rng)
        }
        return out
    }

    /// `longReply` cut into pieces of `chunkBytes`.
    static func streamedLongReply(seed: UInt64) -> [String] {
        chunks(of: longReply(seed: seed))
    }

    /// The messages above the streamed reply in the chat scenario: a user question, then an assistant
    /// reply (`reply(seed:)`), alternately.
    static func chatHistory(count: Int, seed: UInt64) -> [(isFromUser: Bool, markdown: String)] {
        var rng = SeededGenerator(seed: seed)
        return (0..<count).map { index in
            if index.isMultiple(of: 2) {
                return (true, inlineSentence(using: &rng) + " " + inlineSentence(using: &rng))
            }
            return (false, reply(seed: seed &+ UInt64(index) &* 0x1F3))
        }
    }

    /// The reply cut into pieces of `chunkBytes`, never inside a character.
    static func chunks(of text: String, bytes: Int = chunkBytes) -> [String] {
        let utf8 = Array(text.utf8)
        var pieces: [String] = []
        pieces.reserveCapacity(utf8.count / bytes + 1)
        var start = 0
        while start < utf8.count {
            var end = min(start + bytes, utf8.count)
            while end < utf8.count, utf8[end] & 0xC0 == 0x80 {
                end += 1
            }
            pieces.append(String(bytes: utf8[start..<end], encoding: .utf8) ?? "")
            start = end
        }
        return pieces
    }

    /// Source code of about `bytes` bytes in `language` (one of `codeLanguages`).
    static func code(language: String, bytes: Int, seed: UInt64) -> String {
        var rng = SeededGenerator(seed: seed)
        var out = ""
        out.reserveCapacity(bytes + 256)
        while out.utf8.count < bytes {
            out += codeLine(language: language, using: &rng)
        }
        return out
    }

    // MARK: Pieces

    private static func title(using rng: inout SeededGenerator) -> String {
        String(BenchData.sentence(words: rng.int(2...6), using: &rng).dropLast())
    }

    private static func appendSection(number: Int, to out: inout String, using rng: inout SeededGenerator) {
        out += "\(String(repeating: "#", count: rng.int(2...4))) \(number). \(title(using: &rng))\n\n"
        for _ in 0..<rng.int(1...3) {
            out += paragraph(sentences: rng.int(2...6), using: &rng)
        }
        if rng.chance(0.6) {
            out += list(depth: 0, using: &rng)
        }
        if rng.chance(0.4) {
            out += codeBlock(
                language: codeLanguages[rng.int(0...codeLanguages.count - 1)],
                lines: rng.int(5...30),
                using: &rng
            )
        }
        if rng.chance(0.25) {
            out += table(using: &rng)
        }
        if rng.chance(0.25) {
            out += "> \(inlineSentence(using: &rng))\n> \(inlineSentence(using: &rng))\n\n"
        }
        if rng.chance(0.1) {
            out += "$$\nE = mc^2 + \\sum_{i=1}^{\(rng.int(2...99))} x_i\n$$\n\n"
        }
        if rng.chance(0.1) {
            out += "---\n\n"
        }
    }

    private static func paragraph(sentences: Int, using rng: inout SeededGenerator) -> String {
        var lines: [String] = []
        for _ in 0..<sentences {
            lines.append(inlineSentence(using: &rng))
        }
        return lines.joined(separator: rng.chance(0.5) ? "\n" : " ") + "\n\n"
    }

    /// A sentence with some of its words wrapped in emphasis, code, links, strikethrough or math.
    private static func inlineSentence(using rng: inout SeededGenerator) -> String {
        let plain = BenchData.sentence(words: rng.int(6...18), using: &rng)
        var words = plain.dropLast().split(separator: " ").map(String.init)
        for index in words.indices where rng.chance(0.12) {
            let word = words[index].trimmingCharacters(in: CharacterSet(charactersIn: ","))
            switch rng.int(0...6) {
            case 0: words[index] = "*\(word)*"
            case 1: words[index] = "**\(word)**"
            case 2: words[index] = "`\(word)`"
            case 3: words[index] = "[\(word)](https://example.com/\(rng.int(1...9999)))"
            case 4: words[index] = "~~\(word)~~"
            case 5: words[index] = "$x_{\(rng.int(1...9))}$"
            default: words[index] = "https://example.org/\(word.unicodeScalars.filter(\.isASCII).count)"
            }
        }
        return words.joined(separator: " ") + "."
    }

    private static func list(depth: Int, using rng: inout SeededGenerator) -> String {
        let ordered = rng.chance(0.4)
        let tasks = !ordered && rng.chance(0.2)
        let indent = String(repeating: "   ", count: depth)
        var out = ""
        for index in 1...rng.int(2...6) {
            let marker = ordered ? "\(index)." : "-"
            let task = tasks ? (rng.chance(0.5) ? "[x] " : "[ ] ") : ""
            out += "\(indent)\(marker) \(task)\(inlineSentence(using: &rng))\n"
            if depth < 2, rng.chance(0.2) {
                out += list(depth: depth + 1, using: &rng)
            }
        }
        return depth == 0 ? out + "\n" : out
    }

    /// One paragraph of at least `bytes` bytes: sentences on one line.
    private static func longParagraph(bytes: Int, using rng: inout SeededGenerator) -> String {
        var out = inlineSentence(using: &rng)
        while out.utf8.count < bytes {
            out += " " + inlineSentence(using: &rng)
        }
        return out + "\n\n"
    }

    /// A bullet list of `items` items in all, nested up to three levels (a child list starts with
    /// probability 0.3, a nested list ends with probability 0.3), some of the top-level items tasks.
    private static func nestedList(items: Int, using rng: inout SeededGenerator) -> String {
        var out = ""
        var depth = 0
        for index in 0..<items {
            if index > 0 {
                if depth < 2, rng.chance(0.3) {
                    depth += 1
                } else if depth > 0, rng.chance(0.3) {
                    depth -= 1
                }
            }
            let task = depth == 0 && rng.chance(0.2) ? (rng.chance(0.5) ? "[x] " : "[ ] ") : ""
            out += "\(String(repeating: "   ", count: depth))- \(task)\(inlineSentence(using: &rng))\n"
        }
        return out + "\n"
    }

    private static func table(using rng: inout SeededGenerator) -> String {
        table(columns: rng.int(2...5), rows: nil, using: &rng)
    }

    /// A table with a header row and `rows` body rows (2 to 8, drawn after the header, when `nil`).
    private static func table(columns: Int, rows: Int?, using rng: inout SeededGenerator) -> String {
        func row() -> String {
            "| " + (0..<columns).map { _ in title(using: &rng) }.joined(separator: " | ") + " |\n"
        }
        var out = row()
        out += "|" + (0..<columns).map { _ in [" --- ", " :--- ", " ---: ", " :---: "][rng.int(0...3)] }
            .joined(separator: "|") + "|\n"
        for _ in 0..<(rows ?? rng.int(2...8)) {
            out += row()
        }
        return out + "\n"
    }

    private static func codeBlock(language: String, lines: Int, using rng: inout SeededGenerator) -> String {
        var out = "```\(language)\n"
        for _ in 0..<lines {
            out += codeLine(language: language, using: &rng)
        }
        return out + "```\n\n"
    }

    private static let identifiers = [
        "count", "index", "items", "result", "value", "node", "layout", "cache", "request", "handler",
        "buffer", "offset", "total", "name", "config", "state", "token", "range", "width", "height",
    ]

    private static func identifier(using rng: inout SeededGenerator) -> String {
        identifiers[rng.int(0...identifiers.count - 1)]
    }

    private static func codeLine(language: String, using rng: inout SeededGenerator) -> String {
        let a = identifier(using: &rng)
        let b = identifier(using: &rng)
        let n = rng.int(0...9999)
        switch language {
        case "swift":
            switch rng.int(0...5) {
            case 0: return "    let \(a) = \(b).map { $0 * \(n) } // \(BenchData.sentence(words: 4, using: &rng))\n"
            case 1: return "func \(a)(_ \(b): Int, label: String = \"\(a) \\(\(b))\") -> [String: Double] {\n"
            case 2: return "    guard let \(a) = \(b) as? Int, \(a) > 0x\(String(n, radix: 16)) else { return nil }\n"
            case 3: return "@MainActor final class \(a.capitalized)Controller: NodeViewController {\n"
            case 4: return "    /// \(BenchData.sentence(words: 8, using: &rng))\n"
            default: return "}\n"
            }
        case "typescript":
            switch rng.int(0...5) {
            case 0: return "  const \(a): number[] = \(b).filter((x) => x % \(n) === 0); // \(BenchData.sentence(words: 4, using: &rng))\n"
            case 1: return "export async function \(a)(\(b): string, limit = \(n)): Promise<Record<string, number>> {\n"
            case 2: return "  if (typeof \(a) !== 'undefined' && \(b)?.length > \(n)) { return `\(a): ${\(b)}`; }\n"
            case 3: return "interface \(a.capitalized)Props { readonly \(b): string | null; \(a)?: number }\n"
            case 4: return "  /* \(BenchData.sentence(words: 8, using: &rng)) */\n"
            default: return "}\n"
            }
        case "python":
            switch rng.int(0...5) {
            case 0: return "    \(a) = [x * \(n) for x in \(b) if x is not None]  # \(BenchData.sentence(words: 4, using: &rng))\n"
            case 1: return "def \(a)(self, \(b): int, *, label: str = f\"\(a) {\(b)!r}\") -> dict[str, float]:\n"
            case 2: return "    if \(a) and len(\(b)) > 0x\(String(n, radix: 16)): raise ValueError('\(a)')\n"
            case 3: return "@dataclass(frozen=True)\nclass \(a.capitalized)Config(BaseModel):\n"
            case 4: return "    \"\"\"\(BenchData.sentence(words: 8, using: &rng))\"\"\"\n"
            default: return "    return \(a)\n"
            }
        default: // json
            switch rng.int(0...3) {
            case 0: return "  \"\(a)\": { \"\(b)\": \(n), \"enabled\": \(n % 2 == 0), \"ratio\": \(Double(n) / 7.0) },\n"
            case 1: return "  \"\(a)\": [\(n), \(n + 1), null, \"\(BenchData.sentence(words: 3, using: &rng))\"],\n"
            case 2: return "  \"\(a)_\(n)\": \"https://example.com/\(b)?id=\(n)\\u0026x=1\",\n"
            default: return "  \"\(a)\": null,\n"
            }
        }
    }
}
