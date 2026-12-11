extension InlineParser {
    func makeInlines() -> [MarkdownInline] {
        convert(rootFirst, depth: 0, inLink: false)
    }

    /// The content of display math (`$$…$$`, `\[…\]`) that is the only inline, if it is.
    func soleDisplayMath() -> String? {
        var found: Int?
        var i = rootFirst
        while i >= 0 {
            let node = nodes[i]
            switch node.kind {
            case .removed: break
            case .math where node.payload == 1 && found == nil: found = i
            default: return nil
            }
            i = node.next
        }
        return found.map(trimmedString(of:))
    }

    func convert(_ first: Int, depth: Int, inLink: Bool) -> [MarkdownInline] {
        var out: [MarkdownInline] = []
        var text: [UInt8] = []
        var i = first
        while i >= 0 {
            let node = nodes[i]
            switch node.kind {
            case .text: appendBytes(of: i, into: &text)
            case .removed: break
            default:
                flush(&text, into: &out, inLink: inLink)
                if depth >= maxInlineNesting, node.first >= 0 || node.kind.isContainer {
                    out.append(contentsOf: flatten(i))
                } else {
                    out.append(convertNode(i, depth: depth, inLink: inLink))
                }
            }
            i = node.next
        }
        flush(&text, into: &out, inLink: inLink)
        return out
    }

    func convertNode(_ i: Int, depth: Int, inLink: Bool) -> MarkdownInline {
        let node = nodes[i]
        func children(inLink: Bool = inLink) -> [MarkdownInline] {
            convert(node.first, depth: depth + 1, inLink: inLink)
        }
        switch node.kind {
        case .softBreak: return .softBreak
        case .lineBreak: return .lineBreak
        case .code: return .code(string(of: i))
        case .html: return .html(string(of: i))
        case .math: return .math(string(of: i))
        case .emphasis: return .emphasis(children())
        case .strong: return .strong(children())
        case .strikethrough: return .strikethrough(children())
        case .span: return .span(MarkdownSpan.allCases[node.payload], children())
        case .link:
            let target = targets[node.payload]
            return .link(MarkdownLink(
                destination: target.destination,
                title: target.title,
                content: children(inLink: true)
            ))
        case .image:
            let target = targets[node.payload]
            return .image(MarkdownImage(source: target.destination, title: target.title, alternative: children()))
        case .text, .removed:
            return .text(string(of: i))
        }
    }

    /// The leaves under `index`, in order, without any of the formatting around them.
    func flatten(_ index: Int) -> [MarkdownInline] {
        var text: [UInt8] = []
        var stack: [Int] = nodes[index].first >= 0 ? [nodes[index].first] : []
        while let top = stack.popLast() {
            let node = nodes[top]
            if node.next >= 0 {
                stack.append(node.next)
            }
            switch node.kind {
            case .text, .code, .math: appendBytes(of: top, into: &text)
            case .softBreak: text.append(.space)
            case .lineBreak: text.append(.newline)
            case .removed, .html: break
            default:
                if node.first >= 0 {
                    stack.append(node.first)
                }
            }
        }
        return text.isEmpty ? [] : [.text(String(markdownBytes: text))]
    }

    func flush(_ text: inout [UInt8], into out: inout [MarkdownInline], inLink: Bool) {
        guard !text.isEmpty else { return }
        if options.autolinks, !inLink, text.contains(UInt8(ascii: "@")) {
            out.append(contentsOf: EmailAutolinks.split(text))
        } else {
            out.append(.text(String(markdownBytes: text)))
        }
        text.removeAll(keepingCapacity: true)
    }
}

extension InlineNode.Kind {
    var isContainer: Bool {
        switch self {
        case .emphasis, .strong, .strikethrough, .link, .image, .span: true
        default: false
        }
    }
}

/// GitHub's extended e-mail autolinks (and `mailto:` / `xmpp:` ones), found in text after inline
/// parsing, as cmark-gfm's autolink extension does.
enum EmailAutolinks {
    static func split(_ data: [UInt8]) -> [MarkdownInline] {
        var out: [MarkdownInline] = []
        var segmentStart = 0
        var offset = 0
        let size = data.count

        func matchesProtocol(_ proto: StaticString, at colon: Int) -> Bool {
            let length = proto.utf8CodeUnitCount
            let protoStart = colon + 1 - length
            guard protoStart >= offset, protoStart == offset || !data[protoStart - 1].isASCIIAlphanumeric else {
                return false
            }
            return proto.withUTF8Buffer { lit in
                (0..<length).allSatisfy { data[protoStart + $0] == lit[$0] }
            }
        }

        while offset < size {
            guard let at = data[offset...].firstIndex(of: UInt8(ascii: "@")) else { break }
            var autoMailto = true
            var isXMPP = false
            var rewind = 0
            while rewind < at - offset {
                let c = data[at - rewind - 1]
                if c.isASCIIAlphanumeric || c == UInt8(ascii: ".") || c == UInt8(ascii: "+")
                    || c == UInt8(ascii: "-") || c == UInt8(ascii: "_") {
                    rewind += 1
                    continue
                }
                if c == UInt8(ascii: ":"), rewind > 0 {
                    if matchesProtocol("mailto:", at: at - rewind - 1) {
                        autoMailto = false
                        rewind += 7
                    } else if matchesProtocol("xmpp:", at: at - rewind - 1) {
                        autoMailto = false
                        isXMPP = true
                        rewind += 5
                    }
                }
                break
            }
            guard rewind > 0 else {
                offset = at + 1
                continue
            }
            var linkEnd = 1
            var dots = 0
            var hasSecondAt = false
            while at + linkEnd < size {
                let c = data[at + linkEnd]
                if c == UInt8(ascii: "@") {
                    hasSecondAt = true
                    break
                } else if c == UInt8(ascii: "."), at + linkEnd + 1 < size, data[at + linkEnd + 1].isASCIIAlphanumeric {
                    dots += 1
                } else if !(c.isASCIIAlphanumeric || (c == UInt8(ascii: "/") && isXMPP)
                    || c == UInt8(ascii: "-") || c == UInt8(ascii: "_")) {
                    break
                }
                linkEnd += 1
            }
            let lastChar = data[at + linkEnd - 1]
            if hasSecondAt || linkEnd < 2 || dots == 0 || (!lastChar.isASCIILetter && lastChar != UInt8(ascii: ".")) {
                offset = at + linkEnd
                continue
            }
            linkEnd = data.withBytes { Scan.autolinkDelimiter($0, at, at + linkEnd) } - at
            guard linkEnd > 0 else {
                offset = at + 1
                continue
            }
            let linkStart = at - rewind
            if linkStart > segmentStart {
                out.append(.text(String(markdownBytes: data[segmentStart..<linkStart])))
            }
            let text = String(markdownBytes: data[linkStart..<(at + linkEnd)])
            out.append(.link(MarkdownLink(destination: autoMailto ? "mailto:" + text : text, content: [.text(text)])))
            segmentStart = at + linkEnd
            offset = segmentStart
        }
        if segmentStart < size {
            out.append(.text(String(markdownBytes: data[segmentStart...])))
        }
        return out
    }
}
