typealias Bytes = UnsafeBufferPointer<UInt8>

enum Scan {
    @inline(__always) static func at(_ b: Bytes, _ i: Int, _ end: Int) -> UInt8 {
        i < end ? b[i] : 0
    }

    @inline(__always) static func advance(_ b: Bytes, _ i: Int, _ end: Int, while match: (UInt8) -> Bool) -> Int {
        var p = i
        while p < end, match(b[p]) {
            p += 1
        }
        return p
    }

    @inline(__always) static func skipSpaces(_ b: Bytes, _ i: Int, _ end: Int) -> Int {
        var p = i
        while p < end, b[p].isSpaceOrTab {
            p += 1
        }
        return p
    }

    @inline(__always) static func trimRightSpaces(_ b: Bytes, _ start: Int, _ end: Int) -> Int {
        var n = end
        while n > start, b[n - 1].isSpaceOrTab {
            n -= 1
        }
        return n
    }

    @inline(__always) static func skipWhitespace(_ b: Bytes, _ i: Int, _ end: Int) -> Int {
        var p = i
        while p < end, b[p].isASCIIWhitespace {
            p += 1
        }
        return p
    }

    @inline(__always) static func trimWhitespace(_ b: Bytes, _ range: Range<Int>) -> Range<Int> {
        let lo = skipWhitespace(b, range.lowerBound, range.upperBound)
        var hi = range.upperBound
        while hi > lo, b[hi - 1].isASCIIWhitespace {
            hi -= 1
        }
        return lo..<hi
    }

    @inline(__always) static func lineEnd(_ b: Bytes, from i: Int, end: Int) -> Int {
        var p = i
        while p < end, !b[p].isLineEnd {
            p += 1
        }
        return p
    }

    @inline(__always) static func nextLineStart(_ b: Bytes, eol: Int, end: Int) -> Int {
        guard eol < end else { return end }
        let next = eol + 1
        return (b[eol] == .carriageReturn && next < end && b[next] == .newline) ? next + 1 : next
    }

    @inline(__always) static func countByte(_ b: Bytes, _ i: Int, _ end: Int, _ byte: UInt8) -> Int {
        var p = i
        while p < end, b[p] == byte {
            p += 1
        }
        return p
    }

    /// Case-insensitive ASCII comparison of `bytes[i...]` with a lowercase literal.
    static func hasPrefix(_ b: Bytes, _ i: Int, _ end: Int, _ literal: StaticString) -> Bool {
        let count = literal.utf8CodeUnitCount
        guard end - i >= count else { return false }
        return literal.withUTF8Buffer { lit in
            (0..<count).allSatisfy { b[i + $0].asciiLowercased == lit[$0] }
        }
    }

    /// Finds `literal` at or after `i` (exact, or case-insensitive against lowercase literal); returns index after it.
    static func find(
        _ b: Bytes,
        _ i: Int,
        _ end: Int,
        _ literal: StaticString,
        caseInsensitive: Bool = false
    ) -> Int? {
        let count = literal.utf8CodeUnitCount
        guard count > 0, end - i >= count else { return nil }
        return literal.withUTF8Buffer { lit -> Int? in
            let first = lit[0]
            var p = i
            while p + count <= end {
                if (caseInsensitive ? b[p].asciiLowercased : b[p]) == first {
                    var k = 1
                    while k < count, (caseInsensitive ? b[p + k].asciiLowercased : b[p + k]) == lit[k] {
                        k += 1
                    }
                    if k == count {
                        return p + count
                    }
                }
                p += 1
            }
            return nil
        }
    }

    // MARK: HTML

    /// The tag name starting at `i` (letter, then letters, digits, `-`); returns its end.
    static func tagName(_ b: Bytes, _ i: Int, _ end: Int) -> Int? {
        guard i < end, b[i].isASCIILetter else { return nil }
        return advance(b, i + 1, end) { $0.isASCIIAlphanumeric || $0 == UInt8(ascii: "-") }
    }

    /// An open tag after its `<`: name, attributes, optional `/`, `>`. Returns the index after `>` and whether an
    /// `open` attribute was present.
    static func openTag(_ b: Bytes, _ i: Int, _ end: Int) -> (end: Int, hasOpen: Bool)? {
        guard var p = tagName(b, i, end) else { return nil }
        var hasOpen = false
        while true {
            let afterSpace = skipWhitespace(b, p, end)
            guard afterSpace > p, afterSpace < end else { p = afterSpace; break }
            let c = b[afterSpace]
            guard c.isASCIILetter || c == UInt8(ascii: "_") || c == UInt8(ascii: ":") else { p = afterSpace; break }
            var q = advance(b, afterSpace + 1, end) { d in
                d.isASCIIAlphanumeric || d == UInt8(ascii: "_") || d == UInt8(ascii: ".")
                    || d == UInt8(ascii: ":") || d == UInt8(ascii: "-")
            }
            if q - afterSpace == 4, hasPrefix(b, afterSpace, q, "open") {
                hasOpen = true
            }
            let beforeEquals = skipWhitespace(b, q, end)
            if beforeEquals < end, b[beforeEquals] == UInt8(ascii: "=") {
                let v = skipWhitespace(b, beforeEquals + 1, end)
                guard v < end else { return nil }
                let quote = b[v]
                if quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
                    let r = advance(b, v + 1, end) { $0 != quote }
                    guard r < end else { return nil }
                    q = r + 1
                } else {
                    let r = advance(b, v, end) { d in
                        !(d.isASCIIWhitespace || d == UInt8(ascii: "\"") || d == UInt8(ascii: "'")
                            || d == UInt8(ascii: "=") || d == UInt8(ascii: "<") || d == UInt8(ascii: ">")
                            || d == UInt8(ascii: "`"))
                    }
                    guard r > v else { return nil }
                    q = r
                }
            }
            p = q
        }
        if p < end, b[p] == UInt8(ascii: "/") {
            p += 1
        }
        guard p < end, b[p] == UInt8(ascii: ">") else { return nil }
        return (p + 1, hasOpen)
    }

    /// A closing tag after its `<`: `/`, name, whitespace, `>`.
    static func closingTag(_ b: Bytes, _ i: Int, _ end: Int) -> Int? {
        guard i < end, b[i] == UInt8(ascii: "/"), let p = tagName(b, i + 1, end) else { return nil }
        let q = skipWhitespace(b, p, end)
        return (q < end && b[q] == UInt8(ascii: ">")) ? q + 1 : nil
    }

    // MARK: Autolinks

    /// `scheme:…>` after the `<` of an autolink; returns the index after `>`.
    static func autolinkURI(_ b: Bytes, _ i: Int, _ end: Int) -> Int? {
        guard i < end, b[i].isASCIILetter else { return nil }
        var p = advance(b, i + 1, min(end, i + 33)) { c in
            c.isASCIIAlphanumeric || c == UInt8(ascii: "+") || c == UInt8(ascii: ".") || c == UInt8(ascii: "-")
        }
        guard (2...32).contains(p - i), p < end, b[p] == UInt8(ascii: ":") else { return nil }
        p = advance(b, p + 1, end) { $0 > 0x20 && $0 != UInt8(ascii: "<") && $0 != UInt8(ascii: ">") }
        return (p < end && b[p] == UInt8(ascii: ">")) ? p + 1 : nil
    }

    private static let emailLocalTable: [Bool] = {
        var table = [Bool](repeating: false, count: 256)
        for c in 0..<128 where UInt8(c).isASCIIAlphanumeric {
            table[c] = true
        }
        for c in ".!#$%&'*+/=?^_`{|}~-".utf8 {
            table[Int(c)] = true
        }
        return table
    }()

    /// `user@domain>` after the `<` of an autolink; returns the index after `>`.
    static func autolinkEmail(_ b: Bytes, _ i: Int, _ end: Int) -> Int? {
        var p = advance(b, i, end) { emailLocalTable[Int($0)] }
        guard p > i, p < end, b[p] == UInt8(ascii: "@") else { return nil }
        p += 1
        while true {
            let start = p
            p = advance(b, p, end) { $0.isASCIIAlphanumeric || $0 == UInt8(ascii: "-") }
            guard (1...63).contains(p - start), b[start].isASCIIAlphanumeric, b[p - 1].isASCIIAlphanumeric,
                  p < end else { return nil }
            if b[p] == UInt8(ascii: ">") {
                return p + 1
            }
            guard b[p] == UInt8(ascii: ".") else { return nil }
            p += 1
        }
    }

    /// Trims trailing punctuation from an extended autolink (cmark-gfm's `autolink_delim`).
    static func autolinkDelimiter(_ b: Bytes, _ start: Int, _ end: Int) -> Int {
        var balance = 0
        for i in start..<end {
            if b[i] == UInt8(ascii: "(") {
                balance -= 1
            } else if b[i] == UInt8(ascii: ")") {
                balance += 1
            }
        }
        var linkEnd = end
        while linkEnd > start {
            switch b[linkEnd - 1] {
            case UInt8(ascii: ")"):
                if balance <= 0 {
                    return linkEnd
                }
                balance -= 1
                linkEnd -= 1
            case UInt8(ascii: "?"), UInt8(ascii: "!"), UInt8(ascii: "."), UInt8(ascii: ","), UInt8(ascii: ":"),
                 UInt8(ascii: "*"), UInt8(ascii: "_"), UInt8(ascii: "~"), UInt8(ascii: "'"), UInt8(ascii: "\""):
                linkEnd -= 1
            case UInt8(ascii: ";"):
                var newEnd = linkEnd - 2
                while newEnd > start, b[newEnd].isASCIIAlphanumeric {
                    newEnd -= 1
                }
                linkEnd = (newEnd < linkEnd - 2 && b[newEnd] == UInt8(ascii: "&")) ? newEnd : linkEnd - 1
            default:
                return linkEnd
            }
        }
        return linkEnd
    }

    // MARK: Links

    /// A link destination at `i`. Returns the range of its content (without `<` `>`) and the index after it.
    static func linkDestination(_ b: Bytes, _ i: Int, _ end: Int) -> (content: Range<Int>, end: Int)? {
        var p = i
        if p < end, b[p] == UInt8(ascii: "<") {
            p += 1
            while p < end {
                let c = b[p]
                if c == UInt8(ascii: ">") {
                    return (i + 1..<p, p + 1)
                }
                if c.isLineEnd || c == UInt8(ascii: "<") {
                    return nil
                }
                p += (c == UInt8(ascii: "\\") && p + 1 < end && b[p + 1].isASCIIPunctuation) ? 2 : 1
            }
            return nil
        }
        var depth = 0
        while p < end {
            let c = b[p]
            if c == UInt8(ascii: "\\"), p + 1 < end, b[p + 1].isASCIIPunctuation {
                p += 2
            } else if c == UInt8(ascii: "(") {
                depth += 1
                if depth > 32 {
                    return nil
                }
                p += 1
            } else if c == UInt8(ascii: ")") {
                if depth == 0 {
                    break
                }
                depth -= 1
                p += 1
            } else if c.isASCIIWhitespace || c.isASCIIControl {
                break
            } else {
                p += 1
            }
        }
        return (p > i && depth == 0) ? (i..<p, p) : nil
    }

    /// A link title at `i` (`"…"`, `'…'` or `(…)`); returns the index after its closing delimiter.
    static func linkTitle(_ b: Bytes, _ i: Int, _ end: Int) -> Int? {
        guard i < end else { return nil }
        let open = b[i]
        let close: UInt8 = open == UInt8(ascii: "(") ? UInt8(ascii: ")") :
            (open == UInt8(ascii: "\"") || open == UInt8(ascii: "'") ? open : 0)
        guard close != 0 else { return nil }
        var p = i + 1
        while p < end {
            let c = b[p]
            if c == close {
                return p + 1
            }
            if open == UInt8(ascii: "("), c == UInt8(ascii: "(") {
                return nil
            }
            p += (c == UInt8(ascii: "\\") && p + 1 < end && b[p + 1].isASCIIPunctuation) ? 2 : 1
        }
        return nil
    }

    /// A link label `[…]` at `i`: at most 999 characters, no unescaped brackets.
    static func linkLabel(_ b: Bytes, _ i: Int, _ end: Int) -> (content: Range<Int>, end: Int)? {
        guard i < end, b[i] == UInt8(ascii: "[") else { return nil }
        var p = i + 1
        while p < end {
            let c = b[p]
            if c == UInt8(ascii: "[") {
                return nil
            }
            if c == UInt8(ascii: "]") {
                return (i + 1..<p, p + 1)
            }
            p += (c == UInt8(ascii: "\\") && p + 1 < end && b[p + 1].isASCIIPunctuation) ? 2 : 1
            if p - (i + 1) > 999 {
                return nil
            }
        }
        return nil
    }

    // MARK: Blocks (on one line; `end` is the end of the line's content)

    /// `#{1,6}` followed by a space, a tab or the end of the line.
    static func atxHeadingStart(_ b: Bytes, _ i: Int, _ end: Int) -> (level: Int, end: Int)? {
        let p = countByte(b, i, min(end, i + 7), UInt8(ascii: "#"))
        let level = p - i
        guard (1...6).contains(level), p == end || b[p].isSpaceOrTab else { return nil }
        return (level, skipSpaces(b, p, end))
    }

    /// An opening code fence: returns the fence character and its length.
    static func openCodeFence(_ b: Bytes, _ i: Int, _ end: Int) -> (char: UInt8, length: Int)? {
        guard i < end else { return nil }
        let c = b[i]
        guard c == UInt8(ascii: "`") || c == UInt8(ascii: "~") else { return nil }
        let p = countByte(b, i, end, c)
        guard p - i >= 3, !(c == UInt8(ascii: "`") && (p..<end).contains { b[$0] == UInt8(ascii: "`") }) else {
            return nil
        }
        return (c, p - i)
    }

    /// A closing code fence of `char`: returns its length when only spaces or tabs follow.
    static func closeCodeFence(_ b: Bytes, _ i: Int, _ end: Int, char: UInt8) -> Int {
        let p = countByte(b, i, end, char)
        return (p - i >= 3 && skipSpaces(b, p, end) == end) ? p - i : 0
    }

    /// `=+` or `-+` followed by spaces or tabs only: 1 or 2, else 0.
    static func setextHeadingLine(_ b: Bytes, _ i: Int, _ end: Int) -> Int {
        guard i < end else { return 0 }
        let c = b[i]
        guard c == UInt8(ascii: "=") || c == UInt8(ascii: "-"),
              skipSpaces(b, countByte(b, i, end, c), end) == end else { return 0 }
        return c == UInt8(ascii: "=") ? 1 : 2
    }

    static let blockTagNames: Set<[UInt8]> = Set(
        """
        address article aside base basefont blockquote body caption center col colgroup dd details dialog dir div dl \
        dt fieldset figcaption figure footer form frame frameset h1 h2 h3 h4 h5 h6 head header hr html iframe legend \
        li link main menu menuitem nav noframes ol optgroup option p param search section summary table tbody td tfoot \
        th thead title tr track ul
        """.split(separator: " ").map { Array($0.utf8) }
    )

    /// The HTML block type (1–7) a line starting at `i` opens, or 0.
    static func htmlBlockStart(_ b: Bytes, _ i: Int, _ end: Int, canBeType7: Bool) -> Int {
        guard i < end, b[i] == UInt8(ascii: "<") else { return 0 }
        let p = i + 1
        for name in ["script", "pre", "style", "textarea"] as [StaticString] where hasPrefix(b, p, end, name) {
            let q = p + name.utf8CodeUnitCount
            if q == end || b[q].isSpaceOrTab || b[q] == UInt8(ascii: ">") {
                return 1
            }
        }
        switch at(b, p, end) {
        case UInt8(ascii: "?") where p < end: return 3
        case UInt8(ascii: "!"):
            if hasPrefix(b, p, end, "!--") {
                return 2
            }
            if at(b, p + 1, end).isASCIILetter {
                return 4
            }
            if hasPrefix(b, p, end, "![cdata[") {
                return 5
            }
        default: break
        }
        let q = at(b, p, end) == UInt8(ascii: "/") ? p + 1 : p
        if let nameEnd = tagName(b, q, end), blockTagNames.contains((q..<nameEnd).map { b[$0].asciiLowercased }),
           nameEnd == end || b[nameEnd].isSpaceOrTab || b[nameEnd] == UInt8(ascii: ">")
           || (b[nameEnd] == UInt8(ascii: "/") && at(b, nameEnd + 1, end) == UInt8(ascii: ">")) {
            return 6
        }
        if canBeType7, let tagEnd = openTag(b, p, end)?.end ?? closingTag(b, p, end),
           skipSpaces(b, tagEnd, end) == end {
            return 7
        }
        return 0
    }

    /// Whether the line `b[i..<end]` meets the end condition of an HTML block of `type` (1–5).
    static func htmlBlockEnd(_ b: Bytes, _ i: Int, _ end: Int, type: Int) -> Bool {
        switch type {
        case 1:
            (["</script>", "</pre>", "</style>", "</textarea>"] as [StaticString]).contains {
                find(b, i, end, $0, caseInsensitive: true) != nil
            }
        case 2: find(b, i, end, "-->") != nil
        case 3: find(b, i, end, "?>") != nil
        case 4: find(b, i, end, ">") != nil
        case 5: find(b, i, end, "]]>") != nil
        default: false
        }
    }
}

/// Normalizes a link label for matching: Unicode case fold, internal whitespace collapsed, trimmed.
func normalizeLabel(_ b: Bytes, _ range: Range<Int>) -> String? {
    var out: [UInt8] = []
    out.reserveCapacity(range.count)
    var pendingSpace = false
    var ascii = true
    for i in range {
        let c = b[i]
        if c.isASCIIWhitespace {
            pendingSpace = !out.isEmpty
            continue
        }
        if pendingSpace {
            out.append(.space)
            pendingSpace = false
        }
        if c >= 0x80 {
            ascii = false
        }
        out.append((c >= 0x61 && c <= 0x7A) ? c - 0x20 : c)
    }
    guard !out.isEmpty else { return nil }
    let string = String(markdownBytes: out)
    // Full case folding: lowercasing then uppercasing maps ẞ, ß and SS to the same string.
    return ascii ? string : string.lowercased().uppercased()
}
