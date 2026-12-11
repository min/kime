public struct MarkdownList: Sendable, Hashable {
    public var isOrdered: Bool
    /// The first item's number in an ordered list.
    public var start: Int
    /// A tight list's paragraphs are shown without the space between paragraphs.
    public var isTight: Bool
    public var items: [MarkdownListItem]

    public init(isOrdered: Bool, start: Int = 1, isTight: Bool = true, items: [MarkdownListItem]) {
        self.isOrdered = isOrdered
        self.start = start
        self.isTight = isTight
        self.items = items
    }
}
