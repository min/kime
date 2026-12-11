public struct MarkdownCodeBlock: Sendable, Hashable {
    /// The info string after the opening fence, unescaped and trimmed; empty for an indented block.
    public var info: String
    /// The code, with a trailing newline when it has any lines.
    public var code: String
    public var isFenced: Bool

    public init(info: String = "", code: String, isFenced: Bool = true) {
        self.info = info
        self.code = code
        self.isFenced = isFenced
    }

    /// The first word of the info string, lowercased: the language to highlight as.
    public var language: String? {
        let word = info.prefix { !$0.isWhitespace }
        return word.isEmpty ? nil : word.lowercased()
    }
}
