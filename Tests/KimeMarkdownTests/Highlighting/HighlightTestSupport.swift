import KimeMarkdown
import Testing

/// Highlights `code` once and answers questions about substrings of it.
struct Highlighted: CustomStringConvertible {
    let code: String
    let units: [UInt16]
    let tokens: [CodeToken]

    init(_ code: String, _ language: String) {
        self.code = code
        units = Array(code.utf16)
        tokens = BuiltInCodeHighlighter().tokens(code: code, language: language) ?? []
    }

    /// The UTF-16 range of the `occurrence`th (0-based) appearance of `text`.
    func range(of text: String, _ occurrence: Int = 0) -> Range<Int>? {
        let needle = Array(text.utf16)
        guard !needle.isEmpty, needle.count <= units.count else { return nil }
        var seen = 0
        var i = 0
        while i + needle.count <= units.count {
            if units[i] == needle[0], Array(units[i..<(i + needle.count)]) == needle {
                if seen == occurrence {
                    return i..<(i + needle.count)
                }
                seen += 1
            }
            i += 1
        }
        return nil
    }

    /// The kind of the token whose range is exactly `text`, or `nil`.
    subscript(_ text: String, _ occurrence: Int = 0) -> CodeTokenKind? {
        guard let range = range(of: text, occurrence) else { return nil }
        return tokens.first { $0.range == range }?.kind
    }

    /// The kind of the token that is exactly the first `part` inside the first `context`, or `nil`.
    func kind(_ part: String, in context: String) -> CodeTokenKind? {
        guard let outer = range(of: context) else { return nil }
        let needle = Array(part.utf16)
        var i = outer.lowerBound
        while i + needle.count <= outer.upperBound {
            if Array(units[i..<(i + needle.count)]) == needle {
                let range = i..<(i + needle.count)
                return tokens.first { $0.range == range }?.kind
            }
            i += 1
        }
        return nil
    }

    /// The kind of the one token that covers all of `text`, or `nil`.
    func within(_ text: String, _ occurrence: Int = 0) -> CodeTokenKind? {
        guard let range = range(of: text, occurrence) else { return nil }
        return tokens.first { $0.range.lowerBound <= range.lowerBound && range.upperBound <= $0.range.upperBound }?.kind
    }

    /// Whether no token touches `text`.
    func plain(_ text: String, _ occurrence: Int = 0) -> Bool {
        guard let range = range(of: text, occurrence) else { return false }
        return !tokens.contains { $0.range.overlaps(range) }
    }

    var description: String {
        tokens.map { token in
            let text = String(decoding: units[token.range], as: UTF16.self)
            return "\(token.kind)(\(text.debugDescription))"
        }.joined(separator: " ")
    }
}

/// The first violation of the token invariants, or `nil` when the tokens are well formed.
func tokenInvariantViolation(_ tokens: [CodeToken], units: [UInt16]) -> String? {
    var previousEnd = 0
    for (index, token) in tokens.enumerated() {
        let range = token.range
        if range.isEmpty {
            return "token \(index) is empty: \(range)"
        }
        if range.lowerBound < previousEnd {
            return "token \(index) \(range) overlaps or precedes the previous one"
        }
        if range.upperBound > units.count {
            return "token \(index) \(range) ends past \(units.count)"
        }
        for edge in [range.lowerBound, range.upperBound] where edge > 0 && edge < units.count {
            if UTF16.isLeadSurrogate(units[edge - 1]), UTF16.isTrailSurrogate(units[edge]) {
                return "token \(index) \(range) splits a surrogate pair at \(edge)"
            }
        }
        previousEnd = range.upperBound
    }
    return nil
}

/// One canonical name per supported language, used to sweep every lexer.
let canonicalLanguages = [
    "swift", "objc", "c", "cpp", "csharp", "java", "kotlin", "go", "rust", "javascript", "typescript",
    "python", "ruby", "php", "shell", "console", "sql", "json", "yaml", "toml", "html", "xml", "css",
    "scss", "markdown", "diff", "dockerfile", "makefile",
]
