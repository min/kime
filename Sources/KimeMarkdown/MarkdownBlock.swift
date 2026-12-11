/// One block of a document: a paragraph, a heading, a list, a code block, …
public struct MarkdownBlock: Sendable, Hashable, Identifiable {
    public var id: MarkdownBlockID
    public var content: Content
    /// The block's extent in the source it was parsed from, in UTF-8 offsets; `nil` for a block built by hand.
    public var sourceRange: Range<Int>?

    public init(id: MarkdownBlockID, content: Content, sourceRange: Range<Int>? = nil) {
        self.id = id
        self.content = content
        self.sourceRange = sourceRange
    }

    public indirect enum Content: Sendable, Hashable {
        case paragraph([MarkdownInline])
        /// `level` is 1...6.
        case heading(level: Int, content: [MarkdownInline])
        case blockQuote([MarkdownBlock])
        case list(MarkdownList)
        case codeBlock(MarkdownCodeBlock)
        case table(MarkdownTable)
        case thematicBreak
        /// Display math: the LaTeX between `$$` and `$$`, without the delimiters.
        case mathBlock(String)
        /// `<details><summary>…</summary>…</details>`.
        case details(MarkdownDetails)
        /// Any other HTML block, verbatim.
        case html(String)
    }
}
