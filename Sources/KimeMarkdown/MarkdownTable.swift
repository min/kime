public struct MarkdownTable: Sendable, Hashable {
    public enum Alignment: Sendable, Hashable {
        case left
        case center
        case right
    }

    public struct Cell: Sendable, Hashable {
        public var content: [MarkdownInline]

        public init(_ content: [MarkdownInline]) {
            self.content = content
        }
    }

    /// One entry per column; `nil` where the delimiter row gives no alignment.
    public var alignments: [Alignment?]
    public var header: [Cell]
    /// Every row has exactly `header.count` cells.
    public var rows: [[Cell]]

    public init(alignments: [Alignment?], header: [Cell], rows: [[Cell]]) {
        self.alignments = alignments
        self.header = header
        self.rows = rows
    }
}
