/// A parsed Markdown document: its top-level blocks, in order.
///
/// The model is plain data (`Sendable`, `Hashable`), so it can be parsed on any thread, compared to find
/// what changed, and handed to the main actor for display.
public struct MarkdownDocument: Sendable, Hashable {
    public var blocks: [MarkdownBlock]

    public init(blocks: [MarkdownBlock] = []) {
        self.blocks = blocks
    }
}
