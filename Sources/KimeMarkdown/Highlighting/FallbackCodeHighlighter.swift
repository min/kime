public extension CodeHighlighter {
    /// A highlighter that asks this one first and `fallback` for the languages this one does not know.
    func fallingBack<Fallback: CodeHighlighter>(to fallback: Fallback) -> FallbackCodeHighlighter<Self, Fallback> {
        FallbackCodeHighlighter(primary: self, fallback: fallback)
    }
}

/// Asks `primary` first and `fallback` when `primary` returns `nil`.
public struct FallbackCodeHighlighter<Primary: CodeHighlighter, Fallback: CodeHighlighter>: CodeHighlighter {
    public var primary: Primary
    public var fallback: Fallback

    public init(primary: Primary, fallback: Fallback) {
        self.primary = primary
        self.fallback = fallback
    }

    public func tokens(code: String, language: String?) -> [CodeToken]? {
        primary.tokens(code: code, language: language) ?? fallback.tokens(code: code, language: language)
    }
}
