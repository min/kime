/// Inline content of a paragraph, heading, table cell, link, …
public indirect enum MarkdownInline: Sendable, Hashable {
    case text(String)
    /// A line ending inside a paragraph; shown as a space.
    case softBreak
    /// A hard line break (two trailing spaces, a trailing backslash, or `<br>`).
    case lineBreak
    case code(String)
    case emphasis([MarkdownInline])
    case strong([MarkdownInline])
    case strikethrough([MarkdownInline])
    case link(MarkdownLink)
    case image(MarkdownImage)
    /// Inline math: the LaTeX between `$` and `$`, without the delimiters.
    case math(String)
    /// One of the supported inline HTML elements around its content.
    case span(MarkdownSpan, [MarkdownInline])
    /// Any other inline HTML, verbatim.
    case html(String)
}

public extension MarkdownInline {
    /// The content as plain text: formatting dropped, an image replaced by its description, line breaks
    /// by a space or a newline.
    var plainText: String {
        switch self {
        case .text(let string), .code(let string), .math(let string): string
        case .softBreak: " "
        case .lineBreak: "\n"
        case .emphasis(let content), .strong(let content), .strikethrough(let content), .span(_, let content):
            content.plainText
        case .link(let link): link.content.plainText
        case .image(let image): image.alternative.plainText
        case .html: ""
        }
    }
}

public extension [MarkdownInline] {
    var plainText: String {
        map(\.plainText).joined()
    }
}
