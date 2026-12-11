/// Which syntax beyond CommonMark the parser accepts.
public struct MarkdownOptions: Sendable, Hashable {
    public struct Extensions: OptionSet, Sendable, Hashable {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        /// GitHub-flavoured tables.
        public static let tables = Extensions(rawValue: 1 << 0)
        /// `~~text~~`.
        public static let strikethrough = Extensions(rawValue: 1 << 1)
        /// `- [ ]` and `- [x]` list items.
        public static let taskLists = Extensions(rawValue: 1 << 2)
        /// Bare `https://…`, `www.…` and e-mail addresses become links.
        public static let autolinks = Extensions(rawValue: 1 << 3)
        /// `$…$` and `$$…$$`.
        public static let math = Extensions(rawValue: 1 << 4)
        /// `<br>`, `<sub>`, `<sup>`, `<kbd>`, `<mark>`, `<u>`, `<ins>` and `<details>` become model
        /// elements; without this option they stay raw HTML.
        public static let htmlElements = Extensions(rawValue: 1 << 5)

        /// What GitHub adds to CommonMark.
        public static let gitHub: Extensions = [.tables, .strikethrough, .taskLists, .autolinks]
        public static let all: Extensions = [.gitHub, .math, .htmlElements]
    }

    public var extensions: Extensions

    public init(extensions: Extensions = .all) {
        self.extensions = extensions
    }

    /// CommonMark and nothing else.
    public static let commonMark = MarkdownOptions(extensions: [])
    /// CommonMark with GitHub's extensions.
    public static let gitHub = MarkdownOptions(extensions: .gitHub)
    /// Everything Kime understands.
    public static let `default` = MarkdownOptions()
}
