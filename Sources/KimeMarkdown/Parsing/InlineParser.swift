/// The deepest nesting of inline containers (emphasis, links, spans, …) kept in the model; deeper
/// formatting is flattened into its text.
let maxInlineNesting = 48

struct LinkTarget: Hashable {
    var destination: String
    var title: String?
}

struct InlineOptions: Sendable {
    private static let cache: [InlineOptions] = (0..<16).map { bits in
        InlineOptions(
            strikethrough: bits & 1 != 0,
            autolinks: bits & 2 != 0,
            math: bits & 4 != 0,
            htmlElements: bits & 8 != 0
        )
    }

    let strikethrough: Bool
    let autolinks: Bool
    let math: Bool
    let htmlElements: Bool
    /// The bytes that end a run of plain text.
    let special: [Bool]

    static func cached(for extensions: MarkdownOptions.Extensions) -> InlineOptions {
        cache[(extensions.contains(.strikethrough) ? 1 : 0) | (extensions.contains(.autolinks) ? 2 : 0)
            | (extensions.contains(.math) ? 4 : 0) | (extensions.contains(.htmlElements) ? 8 : 0)]
    }

    init(strikethrough: Bool, autolinks: Bool, math: Bool, htmlElements: Bool) {
        (self.strikethrough, self.autolinks, self.math, self.htmlElements) =
            (strikethrough, autolinks, math, htmlElements)
        var special = [Bool](repeating: false, count: 256)
        for c in "\n`\\&<*_[]!".utf8 {
            special[Int(c)] = true
        }
        if strikethrough {
            special[Int(UInt8(ascii: "~"))] = true
        }
        if autolinks {
            special[Int(UInt8(ascii: ":"))] = true
            special[Int(UInt8(ascii: "w"))] = true
        }
        if math {
            special[Int(UInt8(ascii: "$"))] = true
        }
        self.special = special
    }
}

/// Looks up link reference definitions and remembers which labels were asked for.
struct ReferenceResolver {
    var definitions: [String: LinkTarget]
    var recordsLookups: Bool
    var lookups: Set<String> = []

    mutating func resolve(_ label: String) -> LinkTarget? {
        if recordsLookups {
            lookups.insert(label)
        }
        return definitions[label]
    }
}

struct InlineNode {
    enum Kind: UInt8 {
        case text, softBreak, lineBreak, code, html, emphasis, strong, strikethrough, link, image, math, span, removed
    }

    var kind: Kind
    /// For text: the byte range in the subject, unless `literal` is set.
    var start: Int = 0
    var length: Int = 0
    var literal: Int = -1
    var first: Int = -1
    var next: Int = -1
    var prev: Int = -1
    /// Link or image: index of its target; span: the `MarkdownSpan` index; math: 1 for display math.
    var payload: Int = 0
}

struct InlineParser {
    struct Delimiter {
        var char: UInt8
        var canOpen: Bool
        var canClose: Bool
        var node: Int
        var length: Int
        var position: Int
        var prev: Int
        var next: Int
    }

    struct Bracket {
        var node: Int
        var position: Int
        var isImage: Bool
        var isActive = true
        var bracketAfter = false
    }

    struct SpanOpener {
        var node: Int
        var position: Int
        var span: MarkdownSpan
        var tag: [UInt8]
    }

    let b: Bytes
    let end: Int
    let options: InlineOptions

    var nodes: [InlineNode] = []
    var literals: [[UInt8]] = []
    var targets: [LinkTarget] = []
    var rootFirst = -1
    var rootLast = -1

    var delimiters: [Delimiter] = []
    var lastDelimiter = -1
    var brackets: [Bracket] = []
    var spans: [SpanOpener] = []
    var pos = 0

    // Failure memories that keep scanning linear.
    var backtickPositions: [Int] = []
    var scannedForBackticks = false
    var noHTMLComment = false
    var noProcessingInstruction = false
    var noDeclaration = false
    var noCDATA = false
    var noInlineMathCloserBefore = -1
    var noDisplayMathCloserBefore = -1
    var noParenMathCloserBefore = -1
    var noBracketMathCloserBefore = -1
    var noURLDomainBefore = -1
    var noWWWDomainBefore = -1

    init(_ bytes: Bytes, end: Int, options: InlineOptions) {
        b = bytes
        self.end = end
        self.options = options
        nodes.reserveCapacity(16)
    }

    // MARK: Nodes

    @discardableResult mutating func append(_ node: InlineNode) -> Int {
        var node = node
        node.prev = rootLast
        let index = nodes.count
        nodes.append(node)
        if rootLast >= 0 {
            nodes[rootLast].next = index
        } else {
            rootFirst = index
        }
        rootLast = index
        return index
    }

    @discardableResult mutating func appendText(_ start: Int, _ length: Int) -> Int {
        append(InlineNode(kind: .text, start: start, length: length))
    }

    @discardableResult mutating func consumeText(_ count: Int = 1) -> Int {
        let node = appendText(pos, count)
        pos += count
        return node
    }

    @discardableResult mutating func appendLiteral(_ kind: InlineNode.Kind, _ bytes: [UInt8], payload: Int = 0) -> Int {
        literals.append(bytes)
        return append(InlineNode(kind: kind, literal: literals.count - 1, payload: payload))
    }

    func appendBytes(of index: Int, into buffer: inout [UInt8]) {
        let node = nodes[index]
        if node.literal >= 0 {
            buffer.append(contentsOf: literals[node.literal])
        } else if node.length > 0 {
            buffer.append(contentsOf: UnsafeBufferPointer(rebasing: b[node.start..<(node.start + node.length)]))
        }
    }

    func string(of index: Int) -> String {
        let node = nodes[index]
        if node.literal >= 0 {
            return String(markdownBytes: literals[node.literal])
        }
        return String(markdownBytes: UnsafeBufferPointer(rebasing: b[node.start..<(node.start + node.length)]))
    }

    func trimmedString(of index: Int) -> String {
        let node = nodes[index]
        if node.literal >= 0 {
            let literal = literals[node.literal]
            return literal.withBytes { String(markdownBytes: literal[Scan.trimWhitespace($0, 0..<$0.count)]) }
        }
        return String(markdownBytes: UnsafeBufferPointer(
            rebasing: b[Scan.trimWhitespace(b, node.start..<(node.start + node.length))]
        ))
    }

    /// Makes the nodes after `index` (to the end of the root list) its children.
    mutating func adoptFollowing(_ index: Int) {
        let first = nodes[index].next
        nodes[index].first = first
        if first >= 0 {
            nodes[first].prev = -1
        }
        nodes[index].next = -1
        rootLast = index
    }

    // MARK: Main loop

    mutating func parse(resolver: inout ReferenceResolver) {
        while pos < end {
            let c = b[pos]
            switch c {
            case .newline: handleNewline()
            case UInt8(ascii: "`"): handleBackticks()
            case UInt8(ascii: "\\"): handleBackslash()
            case UInt8(ascii: "&"): handleEntity()
            case UInt8(ascii: "<"): handlePointyBrace()
            case UInt8(ascii: "*"), UInt8(ascii: "_"): handleDelimiter(c)
            case UInt8(ascii: "~") where options.strikethrough: handleDelimiter(c)
            case UInt8(ascii: "["):
                pushBracket(node: consumeText(), isImage: false)
            case UInt8(ascii: "!"):
                if pos + 1 < end, b[pos + 1] == UInt8(ascii: "[") {
                    pushBracket(node: consumeText(2), isImage: true)
                } else {
                    consumeText()
                }
            case UInt8(ascii: "]"): handleCloseBracket(resolver: &resolver)
            case UInt8(ascii: "$") where options.math: handleDollar()
            case UInt8(ascii: ":") where options.autolinks:
                if !matchURL() {
                    consumeText()
                }
            case UInt8(ascii: "w") where options.autolinks:
                if !matchWWW() {
                    consumeText()
                }
            default:
                let special = options.special
                var p = pos + 1
                while p < end, !special[Int(b[p])] {
                    p += 1
                }
                var textEnd = p
                if p < end, b[p] == .newline {
                    while textEnd > pos, b[textEnd - 1].isASCIIWhitespace {
                        textEnd -= 1
                    }
                }
                if textEnd > pos {
                    appendText(pos, textEnd - pos)
                }
                pos = p
            }
        }
        processEmphasis(stackBottom: -1)
    }

    mutating func handleNewline() {
        let hard = pos >= 2 && b[pos - 1] == .space && b[pos - 2] == .space
        pos = Scan.skipSpaces(b, pos + 1, end)
        append(InlineNode(kind: hard ? .lineBreak : .softBreak))
    }

    mutating func handleBackslash() {
        pos += 1
        guard pos < end else {
            appendText(pos - 1, 1)
            return
        }
        let c = b[pos]
        if options.math, c == UInt8(ascii: "(") || c == UInt8(ascii: "["),
           matchBackslashMath(display: c == UInt8(ascii: "[")) {
            return
        }
        if c.isASCIIPunctuation {
            consumeText()
        } else if c == .newline {
            pos = Scan.skipSpaces(b, pos + 1, end)
            append(InlineNode(kind: .lineBreak))
        } else {
            appendText(pos - 1, 1)
        }
    }

    mutating func handleEntity() {
        if let (value, length) = Entities.decode(b, at: pos + 1, end: end) {
            appendLiteral(.text, value)
            pos += 1 + length
        } else {
            consumeText()
        }
    }

    // MARK: Code spans

    mutating func handleBackticks() {
        let start = pos
        pos = Scan.countByte(b, pos, end, UInt8(ascii: "`"))
        let count = pos - start
        guard let (closerStart, closerEnd) = closingBackticks(count) else {
            appendText(start, count)
            return
        }
        var content: [UInt8] = []
        content.reserveCapacity(closerStart - pos)
        var allSpaces = true
        for i in pos..<closerStart {
            let c = b[i] == .newline ? .space : b[i]
            content.append(c)
            if c != .space {
                allSpaces = false
            }
        }
        if !allSpaces, content.count >= 2, content.first == .space, content.last == .space {
            content.removeLast()
            content.removeFirst()
        }
        appendLiteral(.code, content)
        pos = closerEnd
    }

    func nextBacktickRun(from p: inout Int) -> (start: Int, length: Int)? {
        while p < end, b[p] != UInt8(ascii: "`") {
            p += 1
        }
        guard p < end else { return nil }
        let runStart = p
        p = Scan.countByte(b, p, end, UInt8(ascii: "`"))
        return (runStart, p - runStart)
    }

    mutating func closingBackticks(_ count: Int) -> (Int, Int)? {
        guard count <= 1000, !(scannedForBackticks && backtickPositions[count] <= pos) else { return nil }
        var p = pos
        while let (runStart, run) = nextBacktickRun(from: &p) {
            if scannedForBackticks, run <= 1000 {
                backtickPositions[run] = max(backtickPositions[run], runStart)
            }
            if run == count {
                return (runStart, p)
            }
        }
        if !scannedForBackticks {
            backtickPositions = [Int](repeating: 0, count: 1001)
            var scan = pos
            while let (runStart, run) = nextBacktickRun(from: &scan) {
                if run <= 1000 {
                    backtickPositions[run] = runStart
                }
            }
            scannedForBackticks = true
        }
        return nil
    }

    // MARK: Emphasis and strikethrough

    mutating func handleDelimiter(_ c: UInt8) {
        let before = Characters.scalar(in: b, before: pos) ?? "\n"
        let p = Scan.countByte(b, pos, end, c)
        let count = p - pos
        let after: Unicode.Scalar = p < end ? Characters.scalar(in: b, at: p).0 : "\n"
        let (afterSpace, afterPunct) = (Characters.isWhitespace(after), Characters.isPunctuation(after))
        let (beforeSpace, beforePunct) = (Characters.isWhitespace(before), Characters.isPunctuation(before))
        let left = !afterSpace && (!afterPunct || beforeSpace || beforePunct)
        let right = !beforeSpace && (!beforePunct || afterSpace || afterPunct)
        let (canOpen, canClose): (Bool, Bool) = switch c {
        case UInt8(ascii: "_"): (left && (!right || beforePunct), right && (!left || afterPunct))
        case UInt8(ascii: "~"): count <= 2 ? (left, right) : (false, false)
        default: (left, right)
        }
        let node = appendText(pos, count)
        if canOpen || canClose {
            let index = delimiters.count
            delimiters.append(Delimiter(
                char: c, canOpen: canOpen, canClose: canClose, node: node, length: count,
                position: pos, prev: lastDelimiter, next: -1
            ))
            if lastDelimiter >= 0 {
                delimiters[lastDelimiter].next = index
            }
            lastDelimiter = index
        }
        pos = p
    }

    mutating func removeDelimiter(_ index: Int) {
        let d = delimiters[index]
        if d.next >= 0 {
            delimiters[d.next].prev = d.prev
        } else {
            lastDelimiter = d.prev
        }
        if d.prev >= 0 {
            delimiters[d.prev].next = d.next
        }
    }

    mutating func removeDelimiters(from stackBottom: Int) {
        while lastDelimiter >= 0, delimiters[lastDelimiter].position >= stackBottom {
            removeDelimiter(lastDelimiter)
        }
    }

    mutating func processEmphasis(stackBottom: Int) {
        var closer = -1
        var hasCloser = false
        var candidate = lastDelimiter
        while candidate >= 0, delimiters[candidate].position >= stackBottom {
            if delimiters[candidate].canClose {
                hasCloser = true
            }
            closer = candidate
            candidate = delimiters[candidate].prev
        }
        guard closer >= 0 else { return }
        guard hasCloser else {
            removeDelimiters(from: stackBottom)
            return
        }
        var openersBottom = [Int](repeating: stackBottom, count: 18)
        while closer >= 0 {
            let c = delimiters[closer]
            guard c.canClose else {
                closer = c.next
                continue
            }
            let base = c.char == UInt8(ascii: "*") ? 0 : c.char == UInt8(ascii: "_") ? 6 : 12
            let bottomSlot = base + (c.canOpen ? 3 : 0) + c.length % 3
            var opener = c.prev
            var found = false
            while opener >= 0, delimiters[opener].position >= stackBottom,
                  delimiters[opener].position >= openersBottom[bottomSlot] {
                let o = delimiters[opener]
                if o.canOpen, o.char == c.char {
                    let matches = o.char == UInt8(ascii: "~")
                        ? o.length == c.length
                        : !(c.canOpen || o.canClose) || c.length % 3 == 0 || (o.length + c.length) % 3 != 0
                    if matches {
                        found = true
                        break
                    }
                }
                opener = o.prev
            }
            if found {
                closer = insertDelimiterPair(opener, closer)
            } else {
                let oldCloser = closer
                closer = c.next
                openersBottom[bottomSlot] = c.position
                if !c.canOpen {
                    removeDelimiter(oldCloser)
                }
            }
        }
        removeDelimiters(from: stackBottom)
    }

    mutating func insertDelimiterPair(_ opener: Int, _ closer: Int) -> Int {
        let isTilde = delimiters[closer].char == UInt8(ascii: "~")
        let (openerNode, closerNode) = (delimiters[opener].node, delimiters[closer].node)
        let (openerCount, closerCount) = (nodes[openerNode].length, nodes[closerNode].length)
        let use = isTilde ? openerCount : (closerCount >= 2 && openerCount >= 2 ? 2 : 1)
        nodes[openerNode].length = openerCount - use
        nodes[closerNode].length = closerCount - use
        var d = delimiters[closer].prev
        while d >= 0, d != opener {
            let prev = delimiters[d].prev
            removeDelimiter(d)
            d = prev
        }
        let wrapper = nodes.count
        nodes.append(InlineNode(kind: isTilde ? .strikethrough : (use == 1 ? .emphasis : .strong)))
        let first = nodes[openerNode].next
        if first != closerNode, first >= 0 {
            let last = nodes[closerNode].prev
            nodes[wrapper].first = first
            nodes[first].prev = -1
            nodes[last].next = -1
        }
        (nodes[openerNode].next, nodes[wrapper].prev, nodes[wrapper].next, nodes[closerNode].prev) =
            (wrapper, openerNode, closerNode, wrapper)
        if openerCount - use == 0 {
            nodes[openerNode].kind = .removed
            removeDelimiter(opener)
        }
        if closerCount - use == 0 {
            nodes[closerNode].kind = .removed
            let next = delimiters[closer].next
            removeDelimiter(closer)
            return next
        }
        return closer
    }

    // MARK: Links and images

    mutating func pushBracket(node: Int, isImage: Bool) {
        if !brackets.isEmpty {
            brackets[brackets.count - 1].bracketAfter = true
        }
        brackets.append(Bracket(node: node, position: pos, isImage: isImage))
    }

    mutating func handleCloseBracket(resolver: inout ReferenceResolver) {
        pos += 1
        let initialPosition = pos
        guard let opener = brackets.last else {
            appendText(pos - 1, 1)
            return
        }
        guard opener.isActive else {
            brackets.removeLast()
            appendText(pos - 1, 1)
            return
        }
        var target: LinkTarget?
        if pos < end, b[pos] == UInt8(ascii: "(") {
            let destStart = Scan.skipWhitespace(b, pos + 1, end)
            let dest: (Range<Int>, Int)? = (destStart < end && b[destStart] == UInt8(ascii: ")"))
                ? (destStart..<destStart, destStart) : Scan.linkDestination(b, destStart, end)
            if let (destination, afterDest) = dest {
                let titleStart = Scan.skipWhitespace(b, afterDest, end)
                let titleEnd = (titleStart != afterDest ? Scan.linkTitle(b, titleStart, end) : nil) ?? titleStart
                let close = Scan.skipWhitespace(b, titleEnd, end)
                if close < end, b[close] == UInt8(ascii: ")") {
                    let title = titleEnd > titleStart
                        ? String(markdownBytes: Entities.unescape(b, (titleStart + 1)..<(titleEnd - 1))) : nil
                    target = LinkTarget(
                        destination: String(markdownBytes: Entities.unescape(b, destination)),
                        title: title
                    )
                    pos = close + 1
                }
            }
        }
        if target == nil {
            var labelRange: Range<Int>?
            var labelIsBlank = true
            if let (range, after) = Scan.linkLabel(b, pos, end) {
                labelIsBlank = !range.contains { !b[$0].isASCIIWhitespace }
                if range.isEmpty || !labelIsBlank {
                    (labelRange, pos) = (range, after)
                } else {
                    pos = initialPosition
                }
            } else {
                pos = initialPosition
            }
            if labelIsBlank, !opener.bracketAfter {
                labelRange = opener.position..<(initialPosition - 1)
            }
            if let range = labelRange, range.count <= 1000, let label = normalizeLabel(b, range) {
                target = resolver.resolve(label)
            }
        }
        guard let target else {
            brackets.removeLast()
            pos = initialPosition
            appendText(pos - 1, 1)
            return
        }
        let node = opener.node
        targets.append(target)
        (nodes[node].kind, nodes[node].payload, nodes[node].literal) =
            (opener.isImage ? .image : .link, targets.count - 1, -1)
        adoptFollowing(node)
        processEmphasis(stackBottom: opener.position)
        brackets.removeLast()
        while let last = spans.last, last.position >= opener.position {
            spans.removeLast()
        }
        if !opener.isImage {
            for k in brackets.indices.reversed() where !brackets[k].isImage {
                if !brackets[k].isActive {
                    break
                }
                brackets[k].isActive = false
            }
        }
    }

    // MARK: Autolinks and raw HTML

    func findOnce(_ start: Int, _ literal: StaticString, failed: inout Bool) -> Int? {
        guard !failed else { return nil }
        if let match = Scan.find(b, start, end, literal) {
            return match
        }
        failed = true
        return nil
    }

    mutating func handlePointyBrace() {
        let start = pos
        let p = pos + 1
        let uriEnd = Scan.autolinkURI(b, p, end)
        if let e = uriEnd ?? Scan.autolinkEmail(b, p, end) {
            let text = Entities.unescape(b, p..<(e - 1), escapes: false)
            appendAutolink(destination: uriEnd == nil ? Array("mailto:".utf8) + text : text, text: text)
            pos = e
            return
        }
        var matchEnd: Int?
        var isOpenTag = false
        var isClosingTag = false
        if p < end {
            switch b[p] {
            case UInt8(ascii: "!"):
                if Scan.at(b, p + 1, end) == UInt8(ascii: "-"), Scan.at(b, p + 2, end) == UInt8(ascii: "-") {
                    if Scan.at(b, p + 3, end) == UInt8(ascii: ">") {
                        matchEnd = p + 4
                    } else if Scan.at(b, p + 3, end) == UInt8(ascii: "-"),
                              Scan.at(b, p + 4, end) == UInt8(ascii: ">") {
                        matchEnd = p + 5
                    } else {
                        matchEnd = findOnce(p + 3, "-->", failed: &noHTMLComment)
                    }
                } else if Scan.hasPrefix(b, p + 1, end, "[cdata[") {
                    matchEnd = findOnce(p + 8, "]]>", failed: &noCDATA)
                } else if Scan.at(b, p + 1, end).isASCIILetter {
                    matchEnd = findOnce(p + 2, ">", failed: &noDeclaration)
                }
            case UInt8(ascii: "?"):
                matchEnd = findOnce(p + 1, "?>", failed: &noProcessingInstruction)
            default:
                if let e = Scan.openTag(b, p, end)?.end {
                    (matchEnd, isOpenTag) = (e, true)
                } else if let e = Scan.closingTag(b, p, end) {
                    (matchEnd, isClosingTag) = (e, true)
                }
            }
        }
        guard let e = matchEnd else {
            consumeText()
            return
        }
        pos = e
        if options.htmlElements, isOpenTag || isClosingTag, handleHTMLElement(start, e, isClosing: isClosingTag) {
            return
        }
        nodes[appendText(start, e - start)].kind = .html
    }

    mutating func appendAutolink(destination: [UInt8], text: [UInt8]) {
        targets.append(LinkTarget(destination: String(markdownBytes: destination), title: nil))
        let link = append(InlineNode(kind: .link, payload: targets.count - 1))
        literals.append(text)
        nodes.append(InlineNode(kind: .text, literal: literals.count - 1))
        nodes[link].first = nodes.count - 1
    }

    static let spanTags: [([UInt8], MarkdownSpan)] = [
        (Array("sub".utf8), .subscript), (Array("sup".utf8), .superscript), (Array("kbd".utf8), .keyboard),
        (Array("mark".utf8), .highlight), (Array("u".utf8), .underline), (Array("ins".utf8), .underline),
    ]

    /// `<br>`, and the opening and closing tags of the supported spans. Returns whether it handled the tag.
    mutating func handleHTMLElement(_ start: Int, _ tagEnd: Int, isClosing: Bool) -> Bool {
        let nameStart = start + (isClosing ? 2 : 1)
        let nameEnd = Scan.tagName(b, nameStart, tagEnd) ?? nameStart
        if !isClosing, nameEnd - nameStart == 2, Scan.hasPrefix(b, nameStart, nameEnd, "br") {
            append(InlineNode(kind: .lineBreak))
            let after = Scan.skipSpaces(b, pos, end)
            if after < end, b[after] == .newline {
                pos = Scan.skipSpaces(b, after + 1, end)
            }
            return true
        }
        let name = (nameStart..<nameEnd).map { b[$0].asciiLowercased }
        guard let span = Self.spanTags.first(where: { $0.0 == name })?.1 else { return false }
        if !isClosing {
            guard tagEnd - start < 2 || b[tagEnd - 2] != UInt8(ascii: "/") else { return false }
            let node = appendText(start, tagEnd - start)
            nodes[node].kind = .html
            spans.append(SpanOpener(node: node, position: start, span: span, tag: name))
            return true
        }
        guard let index = spans.lastIndex(where: { $0.tag == name }) else { return false }
        let opener = spans[index]
        spans.removeSubrange(index...)
        let node = opener.node
        nodes[node].kind = .span
        nodes[node].payload = MarkdownSpan.allCases.firstIndex(of: span) ?? 0
        adoptFollowing(node)
        processEmphasis(stackBottom: opener.position)
        while let last = brackets.last, last.position >= opener.position {
            brackets.removeLast()
        }
        return true
    }

    // MARK: Math

    mutating func handleDollar() {
        let start = pos
        if pos + 1 < end, b[pos + 1] == UInt8(ascii: "$") {
            if start >= noDisplayMathCloserBefore {
                var q = start + 2
                while q < end {
                    let c = b[q]
                    if c == UInt8(ascii: "\\") {
                        q += 2; continue
                    }
                    if c == UInt8(ascii: "`") {
                        noDisplayMathCloserBefore = q
                        break
                    }
                    if c == UInt8(ascii: "$"), q + 1 < end, b[q + 1] == UInt8(ascii: "$") {
                        if (start + 2..<q).contains(where: { !b[$0].isASCIIWhitespace }) {
                            appendMath(start + 2..<q, display: true)
                            pos = q + 2
                            return
                        }
                        break
                    }
                    q += 1
                }
                if q >= end {
                    noDisplayMathCloserBefore = end
                }
            }
            consumeText(2)
            return
        }
        if pos + 1 < end, !b[pos + 1].isASCIIWhitespace, start >= noInlineMathCloserBefore {
            var q = pos + 1
            var lastWasSpace = false
            while q < end {
                let c = b[q]
                if c == UInt8(ascii: "\\") {
                    q += 2
                    lastWasSpace = false
                    continue
                }
                if c == UInt8(ascii: "`") {
                    break
                }
                if c == UInt8(ascii: "$") {
                    if q + 1 < end, b[q + 1] == UInt8(ascii: "$") {
                        break
                    }
                    if !lastWasSpace, !(q + 1 < end && b[q + 1].isASCIIDigit) {
                        appendMath(start + 1..<q, display: false)
                        pos = q + 1
                        return
                    }
                }
                lastWasSpace = c.isASCIIWhitespace
                q += 1
            }
            noInlineMathCloserBefore = min(q, end)
        }
        consumeText()
    }

    /// `\(…\)` or `\[…\]`; `pos` is at the `(` or `[`.
    mutating func matchBackslashMath(display: Bool) -> Bool {
        guard pos - 1 >= (display ? noBracketMathCloserBefore : noParenMathCloserBefore) else { return false }
        let closeChar = display ? UInt8(ascii: "]") : UInt8(ascii: ")")
        var q = pos + 1
        while q < end {
            let c = b[q]
            if c == UInt8(ascii: "`") {
                break
            }
            if c == UInt8(ascii: "\\"), q + 1 < end {
                if b[q + 1] == closeChar {
                    guard (pos + 1..<q).contains(where: { !b[$0].isASCIIWhitespace }) else { return false }
                    appendMath(pos + 1..<q, display: display)
                    pos = q + 2
                    return true
                }
                q += 2
                continue
            }
            q += 1
        }
        let limit = min(q, end)
        if display {
            noBracketMathCloserBefore = limit
        } else {
            noParenMathCloserBefore = limit
        }
        return false
    }

    mutating func appendMath(_ range: Range<Int>, display: Bool) {
        append(InlineNode(kind: .math, start: range.lowerBound, length: range.count, payload: display ? 1 : 0))
    }

    // MARK: Extended autolinks (GitHub)

    mutating func finishExtendedAutolink(
        linkStart: Int,
        domainEnd: Int,
        minEnd: Int,
        rewind: Int = 0,
        prefix: [UInt8] = []
    ) -> Bool {
        let rawEnd = Scan.advance(b, domainEnd, end) { !$0.isASCIIWhitespace && $0 != UInt8(ascii: "<") }
        let linkEnd = Scan.autolinkDelimiter(b, pos, rawEnd)
        guard linkEnd > minEnd else { return false }
        if rewind > 0 {
            nodes[rootLast].length -= rewind
        }
        let text = Array(UnsafeBufferPointer(rebasing: b[linkStart..<linkEnd]))
        appendAutolink(destination: prefix.isEmpty ? text : prefix + text, text: text)
        pos = linkEnd
        return true
    }

    /// `http://`, `https://` or `ftp://` and a domain, at a `:`.
    mutating func matchURL() -> Bool {
        guard brackets.isEmpty, end - pos >= 4, b[pos + 1] == UInt8(ascii: "/"),
              b[pos + 2] == UInt8(ascii: "/") else { return false }
        var rewind = 0
        while rewind < pos, b[pos - rewind - 1].isASCIILetter {
            rewind += 1
        }
        let schemeStart = pos - rewind
        let validScheme = (rewind == 4 && Scan.hasPrefix(b, schemeStart, pos, "http"))
            || (rewind == 5 && Scan.hasPrefix(b, schemeStart, pos, "https"))
            || (rewind == 3 && Scan.hasPrefix(b, schemeStart, pos, "ftp"))
        guard validScheme, rootLast >= 0, nodes[rootLast].kind == .text, nodes[rootLast].literal < 0,
              nodes[rootLast].start + nodes[rootLast].length == pos, nodes[rootLast].length >= rewind,
              pos + 3 >= noURLDomainBefore else { return false }
        let (domain, scanned) = checkDomain(pos + 3, allowShort: true)
        guard domain > 0 else {
            noURLDomainBefore = scanned
            return false
        }
        return finishExtendedAutolink(
            linkStart: schemeStart, domainEnd: pos + 3 + domain, minEnd: pos + 3, rewind: rewind
        )
    }

    /// `www.` and a domain, at a `w` that starts a word.
    mutating func matchWWW() -> Bool {
        guard brackets.isEmpty else { return false }
        if pos > 0 {
            let c = b[pos - 1]
            guard c.isASCIIWhitespace || c == UInt8(ascii: "*") || c == UInt8(ascii: "_")
                || c == UInt8(ascii: "~") || c == UInt8(ascii: "(") else { return false }
        }
        guard end - pos >= 4, b[pos + 1] == UInt8(ascii: "w"), b[pos + 2] == UInt8(ascii: "w"),
              b[pos + 3] == UInt8(ascii: "."), pos >= noWWWDomainBefore else { return false }
        let (domain, scanned) = checkDomain(pos, allowShort: false)
        guard domain > 0 else {
            noWWWDomainBefore = scanned
            return false
        }
        return finishExtendedAutolink(
            linkStart: pos, domainEnd: pos + domain, minEnd: pos + 4, prefix: Array("http://".utf8)
        )
    }

    func validHostScalar(_ i: Int) -> (valid: Bool, length: Int) {
        let c = b[i]
        if c < 0x80 {
            return (!c.isASCIIWhitespace && !c.isASCIIPunctuation && !c.isASCIIControl, 1)
        }
        if c & 0xC0 == 0x80 {
            return (false, 1)
        }
        let (scalar, length) = Characters.scalar(in: b, at: i)
        return (!Characters.isWhitespace(scalar) && !Characters.isPunctuation(scalar, includeSymbols: false), length)
    }

    func isDomainByte(at i: Int, allowDot: Bool) -> Bool {
        let c = b[i]
        return c == UInt8(ascii: "_") || c == UInt8(ascii: "-") || (allowDot && c == UInt8(ascii: "."))
            || validHostScalar(i).valid
    }

    /// cmark-gfm's domain check: returns the domain length (0 when invalid) and where the scan stopped.
    func checkDomain(_ start: Int, allowShort: Bool) -> (Int, Int) {
        let size = end - start
        guard size >= 1 else { return (0, end) }
        var (dots, underscores1, underscores2, lastSegmentLength, i) = (0, 0, 0, 0, 0)
        while i < size {
            if b[start + i] == UInt8(ascii: "\\"), i + 1 < size {
                guard isDomainByte(at: start + i + 1, allowDot: true) else { break }
                i += 1
            }
            switch b[start + i] {
            case UInt8(ascii: "_"):
                underscores2 += 1
                lastSegmentLength += 1
                i += 1
            case UInt8(ascii: "."):
                guard lastSegmentLength > 0, i + 1 < size, isDomainByte(at: start + i + 1, allowDot: false) else {
                    return (
                        (i == 0 || underscores1 > 0 || underscores2 > 0) ? 0 : (allowShort || dots > 0 ? i : 0),
                        start + i
                    )
                }
                (underscores1, underscores2, lastSegmentLength) = (underscores2, 0, 0)
                dots += 1
                i += 1
            case UInt8(ascii: "-"):
                lastSegmentLength += 1
                i += 1
            default:
                let (valid, length) = validHostScalar(start + i)
                guard valid else {
                    return (
                        (i == 0 || underscores1 > 0 || underscores2 > 0) ? 0 : (allowShort || dots > 0 ? i : 0),
                        start + i
                    )
                }
                lastSegmentLength += length
                i += length
            }
        }
        return ((i == 0 || underscores1 > 0 || underscores2 > 0) ? 0 : (allowShort || dots > 0 ? i : 0), start + i)
    }
}
