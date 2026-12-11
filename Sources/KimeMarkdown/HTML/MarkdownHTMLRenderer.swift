/// Renders a document as HTML, the way the CommonMark reference implementation (cmark, and cmark-gfm
/// for GitHub's extensions) does.
///
/// Raw HTML in the document is written as it is. Set `filtersDisallowedRawHTML` to apply GitHub's
/// "disallowed raw HTML" rule (the tagfilter extension), which neutralizes `<title>`, `<textarea>`,
/// `<style>`, `<xmp>`, `<iframe>`, `<noembed>`, `<noframes>`, `<script>` and `<plaintext>` by writing
/// their `<` as `&lt;`. The renderer does not sanitize anything else; do not show untrusted input in a
/// web view on the strength of it.
///
/// Elements beyond CommonMark and GitHub: inline math becomes `<span class="math inline">\(…\)</span>`,
/// display math `<div class="math display">\[…\]</div>` (the delimiters KaTeX and MathJax look for),
/// spans their HTML element, and details `<details>` with a `<summary>`.
public struct MarkdownHTMLRenderer: Sendable {
    public var filtersDisallowedRawHTML: Bool

    public init(filtersDisallowedRawHTML: Bool = false) {
        self.filtersDisallowedRawHTML = filtersDisallowedRawHTML
    }

    public func render(_ document: MarkdownDocument) -> String {
        render(document.blocks)
    }

    public func render(_ blocks: [MarkdownBlock]) -> String {
        var output = Output()
        render(blocks, tight: false, into: &output)
        return output.text
    }

    public func render(_ inlines: [MarkdownInline]) -> String {
        var output = Output()
        render(inlines, into: &output)
        return output.text
    }

    struct Output {
        private static let hexDigits = Array("0123456789ABCDEF".utf8)
        private static let hrefSafeTable: [Bool] = {
            var table = [Bool](repeating: false, count: 256)
            for c in 0..<128 where UInt8(c).isASCIIAlphanumeric {
                table[c] = true
            }
            for c in "-_.+!*(),%#@?=;:/$~".utf8 {
                table[Int(c)] = true
            }
            return table
        }()

        var text = ""

        mutating func cr() {
            if let last = text.utf8.last, last != .newline {
                text += "\n"
            }
        }

        mutating func write(_ string: String) {
            text += string
        }

        mutating func escaped(_ string: String) {
            escaped(string[...])
        }

        mutating func escaped(_ string: Substring) {
            let utf8 = string.utf8
            var start = utf8.startIndex
            var i = start
            while i < utf8.endIndex {
                let replacement: String? = switch utf8[i] {
                case UInt8(ascii: "&"): "&amp;"
                case UInt8(ascii: "<"): "&lt;"
                case UInt8(ascii: ">"): "&gt;"
                case UInt8(ascii: "\""): "&quot;"
                default: nil
                }
                if let replacement {
                    text += string[start..<i]
                    text += replacement
                    start = utf8.index(after: i)
                }
                i = utf8.index(after: i)
            }
            text += string[start..<utf8.endIndex]
        }

        mutating func escapedTag(_ open: String, _ content: String, _ close: String) {
            text += open
            escaped(content)
            text += close
        }

        mutating func titleAttribute(_ title: String?) {
            guard let title, !title.isEmpty else { return }
            escapedTag(" title=\"", title, "\"")
        }

        mutating func href(_ string: String) {
            for byte in string.utf8 {
                if byte == UInt8(ascii: "&") {
                    text += "&amp;"
                } else if byte == UInt8(ascii: "'") {
                    text += "&#x27;"
                } else if Self.hrefSafeTable[Int(byte)] {
                    text.unicodeScalars.append(Unicode.Scalar(byte))
                } else {
                    text.unicodeScalars.append("%")
                    text.unicodeScalars.append(Unicode.Scalar(Self.hexDigits[Int(byte >> 4)]))
                    text.unicodeScalars.append(Unicode.Scalar(Self.hexDigits[Int(byte & 0xF)]))
                }
            }
        }
    }

    // MARK: Blocks

    func rawHTML(_ html: String) -> String {
        filtersDisallowedRawHTML ? Self.filterDisallowedTags(html) : html
    }

    func render(_ blocks: [MarkdownBlock], tight: Bool, into out: inout Output) {
        for block in blocks {
            render(block, tight: tight, into: &out)
        }
    }

    func render(_ block: MarkdownBlock, tight: Bool, into out: inout Output) {
        switch block.content {
        case .paragraph(let inlines):
            if tight {
                render(inlines, into: &out)
            } else {
                out.cr()
                wrap("p", inlines, suffix: "\n", into: &out)
            }
        case .heading(let level, let inlines):
            out.cr()
            wrap("h\(level)", inlines, suffix: "\n", into: &out)
        case .blockQuote(let blocks):
            out.cr()
            out.write("<blockquote>\n")
            render(blocks, tight: false, into: &out)
            out.cr()
            out.write("</blockquote>\n")
        case .list(let list):
            out.cr()
            out.write(list.isOrdered ? (list.start == 1 ? "<ol>\n" : "<ol start=\"\(list.start)\">\n") : "<ul>\n")
            for item in list.items {
                out.cr()
                out.write("<li>")
                if let task = item.task {
                    out.write(task == .checked
                        ? "<input type=\"checkbox\" checked=\"\" disabled=\"\" /> "
                        : "<input type=\"checkbox\" disabled=\"\" /> ")
                }
                render(item.blocks, tight: list.isTight, into: &out)
                out.write("</li>\n")
            }
            out.write(list.isOrdered ? "</ol>\n" : "</ul>\n")
        case .codeBlock(let code):
            out.cr()
            if let language = Self.codeLanguage(from: code.info) {
                out.write("<pre><code class=\"language-")
                out.escaped(language)
                out.write("\">")
            } else {
                out.write("<pre><code>")
            }
            out.escaped(code.code)
            out.write("</code></pre>\n")
        case .table(let table):
            renderTable(table, into: &out)
        case .thematicBreak:
            out.cr()
            out.write("<hr />\n")
        case .mathBlock(let math):
            out.cr()
            out.escapedTag("<div class=\"math display\">\\[", math, "\\]</div>\n")
        case .details(let details):
            out.cr()
            out.write(details.isOpen ? "<details open>\n" : "<details>\n")
            if !details.summary.isEmpty {
                wrap("summary", details.summary, suffix: "\n", into: &out)
            }
            render(details.blocks, tight: false, into: &out)
            out.cr()
            out.write("</details>\n")
        case .html(let html):
            out.cr()
            out.write(rawHTML(html))
            out.cr()
        }
    }

    func renderTable(_ table: MarkdownTable, into out: inout Output) {
        func renderRow(_ cells: [MarkdownTable.Cell], tag: String) {
            out.write("<tr>\n")
            for (column, cell) in cells.enumerated() {
                let attr = switch column < table.alignments.count ? table.alignments[column] : nil {
                case .left?: " align=\"left\""
                case .center?: " align=\"center\""
                case .right?: " align=\"right\""
                case nil: ""
                }
                out.write("<\(tag)\(attr)>")
                render(cell.content, into: &out)
                out.write("</\(tag)>\n")
            }
            out.write("</tr>\n")
        }
        out.cr()
        out.write("<table>\n<thead>\n")
        renderRow(table.header, tag: "th")
        out.write("</thead>\n")
        if !table.rows.isEmpty {
            out.write("<tbody>\n")
            for row in table.rows {
                renderRow(row, tag: "td")
            }
            out.write("</tbody>\n")
        }
        out.write("</table>\n")
    }

    // MARK: Inlines

    func wrap(_ tag: String, _ inlines: [MarkdownInline], suffix: String = "", into out: inout Output) {
        out.write("<\(tag)>")
        render(inlines, into: &out)
        out.write("</\(tag)>\(suffix)")
    }

    func render(_ inlines: [MarkdownInline], into out: inout Output) {
        for inline in inlines {
            render(inline, into: &out)
        }
    }

    func render(_ inline: MarkdownInline, into out: inout Output) {
        switch inline {
        case .text(let text): out.escaped(text)
        case .softBreak: out.write("\n")
        case .lineBreak: out.write("<br />\n")
        case .code(let code): out.escapedTag("<code>", code, "</code>")
        case .emphasis(let content): wrap("em", content, into: &out)
        case .strong(let content): wrap("strong", content, into: &out)
        case .strikethrough(let content): wrap("del", content, into: &out)
        case .span(let span, let content): wrap(span.rawValue, content, into: &out)
        case .math(let math): out.escapedTag("<span class=\"math inline\">\\(", math, "\\)</span>")
        case .html(let html): out.write(rawHTML(html))
        case .link(let link):
            out.write("<a href=\"")
            out.href(link.destination)
            out.write("\"")
            out.titleAttribute(link.title)
            out.write(">")
            render(link.content, into: &out)
            out.write("</a>")
        case .image(let image):
            out.write("<img src=\"")
            out.href(image.source)
            out.write("\" alt=\"")
            renderAlternative(image.alternative, into: &out)
            out.write("\"")
            out.titleAttribute(image.title)
            out.write(" />")
        }
    }

    /// An image description as plain text: the text of everything inside, line breaks as spaces.
    func renderAlternative(_ inlines: [MarkdownInline], into out: inout Output) {
        for inline in inlines {
            switch inline {
            case .text(let text), .code(let text), .html(let text), .math(let text): out.escaped(text)
            case .softBreak, .lineBreak: out.write(" ")
            case .emphasis(let content), .strong(let content), .strikethrough(let content), .span(_, let content):
                renderAlternative(content, into: &out)
            case .link(let link): renderAlternative(link.content, into: &out)
            case .image(let image): renderAlternative(image.alternative, into: &out)
            }
        }
    }

    static func codeLanguage(from info: String) -> Substring? {
        let utf8 = info.utf8
        let isSep: (UInt8) -> Bool = { $0 == .space || $0 == .tab || $0 == .newline }
        guard let start = utf8.firstIndex(where: { !isSep($0) }) else { return nil }
        return info[start..<(utf8[start...].firstIndex(where: isSep) ?? utf8.endIndex)]
    }

    // MARK: Tag filter

    static let disallowedTags: [[UInt8]] =
        "title textarea style xmp iframe noembed noframes script plaintext"
            .split(separator: " ").map { Array($0.utf8) }

    /// Replaces the `<` of disallowed tags (opening or closing) with `&lt;`.
    static func filterDisallowedTags(_ html: String) -> String {
        let utf8 = html.utf8
        var i = utf8.startIndex
        var out: String?
        var copyStart = i
        while i < utf8.endIndex {
            let next = utf8.index(after: i)
            if utf8[i] == UInt8(ascii: "<"), isDisallowedTag(utf8, from: next) {
                if out == nil {
                    out = String(); out?.reserveCapacity(utf8.count + 8)
                }
                out?.append(contentsOf: html[copyStart..<i])
                out?.append("&lt;")
                copyStart = next
            }
            i = next
        }
        guard var result = out else { return html }
        result.append(contentsOf: html[copyStart..<utf8.endIndex])
        return result
    }

    static func isDisallowedTag(_ utf8: String.UTF8View, from start: String.UTF8View.Index) -> Bool {
        var p = start
        if p < utf8.endIndex, utf8[p] == UInt8(ascii: "/") {
            p = utf8.index(after: p)
        }
        for tag in disallowedTags {
            var q = p
            var matched = true
            for byte in tag {
                guard q < utf8.endIndex, utf8[q].asciiLowercased == byte else { matched = false; break }
                q = utf8.index(after: q)
            }
            guard matched else { continue }
            if q == utf8.endIndex || utf8[q].isASCIIWhitespace || utf8[q] == UInt8(ascii: ">") {
                return true
            }
            if utf8[q] == UInt8(ascii: "/") {
                let afterSlash = utf8.index(after: q)
                if afterSlash < utf8.endIndex, utf8[afterSlash] == UInt8(ascii: ">") {
                    return true
                }
            }
        }
        return false
    }
}

public extension MarkdownDocument {
    /// The document as HTML, written by `MarkdownHTMLRenderer`.
    func html(filtersDisallowedRawHTML: Bool = false) -> String {
        MarkdownHTMLRenderer(filtersDisallowedRawHTML: filtersDisallowedRawHTML).render(self)
    }
}
