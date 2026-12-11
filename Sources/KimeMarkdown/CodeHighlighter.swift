/// Splits source code into tokens for colouring. Called off the main thread.
public protocol CodeHighlighter: Sendable {
    /// The tokens of `code`, in order and not overlapping, or `nil` if this highlighter does not know
    /// `language` (the first word of a code block's info string, lowercased; `nil` when there is none).
    func tokens(code: String, language: String?) -> [CodeToken]?
}
