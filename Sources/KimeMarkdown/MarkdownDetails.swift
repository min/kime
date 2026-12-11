public struct MarkdownDetails: Sendable, Hashable {
    public var summary: [MarkdownInline]
    public var blocks: [MarkdownBlock]
    /// Whether the source says `<details open>`.
    public var isOpen: Bool

    public init(summary: [MarkdownInline], blocks: [MarkdownBlock], isOpen: Bool = false) {
        self.summary = summary
        self.blocks = blocks
        self.isOpen = isOpen
    }
}
