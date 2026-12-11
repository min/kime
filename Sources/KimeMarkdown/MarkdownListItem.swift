public struct MarkdownListItem: Sendable, Hashable, Identifiable {
    public enum Task: Sendable, Hashable {
        case unchecked
        case checked
    }

    public var id: MarkdownBlockID
    /// Set for a task list item (`- [ ]`, `- [x]`).
    public var task: Task?
    public var blocks: [MarkdownBlock]
    /// The item's extent in the source it was parsed from, in UTF-8 offsets, from its list marker; `nil`
    /// for an item built by hand.
    public var sourceRange: Range<Int>?

    public init(id: MarkdownBlockID, task: Task? = nil, blocks: [MarkdownBlock], sourceRange: Range<Int>? = nil) {
        self.id = id
        self.task = task
        self.blocks = blocks
        self.sourceRange = sourceRange
    }
}
