public struct MarkdownLink: Sendable, Hashable {
    /// The destination as written, unescaped; not validated as a URL.
    public var destination: String
    public var title: String?
    public var content: [MarkdownInline]

    public init(destination: String, title: String? = nil, content: [MarkdownInline]) {
        self.destination = destination
        self.title = title
        self.content = content
    }
}
