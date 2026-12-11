/// The inline HTML elements Kime shows as formatting rather than as text.
public enum MarkdownSpan: String, Sendable, Hashable, CaseIterable {
    /// `<sub>`
    case `subscript` = "sub"
    /// `<sup>`
    case superscript = "sup"
    /// `<kbd>`
    case keyboard = "kbd"
    /// `<mark>`
    case highlight = "mark"
    /// `<u>` and `<ins>`
    case underline = "u"
}
