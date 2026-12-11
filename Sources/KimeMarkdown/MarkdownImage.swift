public struct MarkdownImage: Sendable, Hashable {
    public var source: String
    public var title: String?
    /// The image description (`![description](source)`).
    public var alternative: [MarkdownInline]

    public init(source: String, title: String? = nil, alternative: [MarkdownInline] = []) {
        self.source = source
        self.title = title
        self.alternative = alternative
    }
}
