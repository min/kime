/// CSS and SCSS: at-rules, selectors, properties, custom properties/variables, values, numbers with units, and colors.
struct CSSLexer {
    private enum Mode { case statementStart, selector, property, value, prelude }

    private static let preludeKeywords = WordTable(caseInsensitive: true, [
        .keyword: "and not only or from through to in if else as with",
    ])

    private let code: CodeUnits
    private let end: Int
    private let scss: Bool
    private var depth = 0
    private var mode = Mode.statementStart
    private var attributeSelector: Bool?

    static func lex(_ code: CodeUnits, _ start: Int, _ end: Int, scss: Bool, into sink: inout TokenSink) {
        var lexer = CSSLexer(code: code, end: end, scss: scss)
        lexer.run(from: start, &sink)
    }

    private mutating func run(from start: Int, _ sink: inout TokenSink) {
        var i = start
        while i < end {
            let c = code[i], next = code.unit(i + 1, end)
            guard !isSpace(c) else { i += 1; continue }
            if c == Ch.slash, next == Ch.star || (scss && next == Ch.slash) {
                let e = next == Ch.star ? code.blockCommentEnd(i, end) : code.lineEnd(from: i, end)
                i = sink.emit(.comment, i, e); continue
            }
            if c == Ch.lbrace || c == Ch.rbrace || c == Ch.semicolon {
                if c == Ch.lbrace {
                    depth += 1
                } else if c == Ch.rbrace {
                    depth = max(0, depth - 1)
                }
                mode = .statementStart
                i = sink.emit(.punctuation, i, i + 1); continue
            }
            if mode == .statementStart {
                if c == Ch.at, isNameStart(next) {
                    mode = .prelude
                    i = sink.emit(.keyword, i, nameEnd(i + 1)); continue
                }
                mode = (c == Ch.dollar && scss) ? .property : (depth == 0 ? .selector : statementKind(i))
                attributeSelector = nil
            }
            i = switch mode {
            case .selector, .statementStart: selectorToken(i, c, next, &sink)
            case .property: propertyToken(i, c, next, &sink)
            case .value, .prelude: valueToken(i, c, next, &sink)
            }
        }
    }

    private func statementKind(_ i: Int) -> Mode {
        var j = i
        while j < end {
            let c = code[j], next = code.unit(j + 1, end)
            switch c {
            case Ch.lbrace: return .selector
            case Ch.semicolon, Ch.rbrace, Ch.newline: return .property
            case Ch.quote, Ch.apostrophe: j = code.quotedEnd(j, end)
            case Ch.slash where next == Ch.star:
                let le = code.lineEnd(from: j + 2, end)
                j = code.search("*/", from: j + 2, le) ?? le
            case Ch.slash where scss && next == Ch.slash: return .property
            case Ch.hash where scss && next == Ch.lbrace: j = interpEnd(j)
            default: j += 1
            }
        }
        return .property
    }

    @inline(__always) private func isNameStart(_ c: UInt16) -> Bool {
        isIdentStart(c) || c == Ch.minus
    }

    @inline(__always) private func isNamePart(_ c: UInt16) -> Bool {
        isIdentPart(c) || c == Ch.minus
    }

    private func nameEnd(_ i: Int) -> Int {
        code.scan(i, end, while: isNamePart)
    }

    private func interpEnd(_ i: Int) -> Int {
        let j = code.scan(i + 2, end) { $0 != Ch.rbrace && $0 != Ch.newline }
        return code.unit(j, end) == Ch.rbrace ? j + 1 : j
    }

    private mutating func selectorToken(_ i: Int, _ c: UInt16, _ next: UInt16, _ sink: inout TokenSink) -> Int {
        if let seenOp = attributeSelector {
            switch c {
            case Ch.rbracket: attributeSelector = nil; return sink.emit(.punctuation, i, i + 1)
            case Ch.quote, Ch.apostrophe: return sink.emit(.string, i, code.quotedEnd(i, end))
            case Ch.equals, Ch.caret, Ch.dollar, Ch.star, Ch.pipe, Ch.tilde:
                attributeSelector = true; return sink.emit(.operator, i, code.scanRun(i + 1, end, of: Ch.equals))
            default: return isNameStart(c) ? sink.emit(seenOp ? .string : .attribute, i, nameEnd(i)) : i + 1
            }
        }
        switch c {
        case Ch.comma, Ch.lparen, Ch.rparen, Ch.amp: return sink.emit(.punctuation, i, i + 1)
        case Ch.greater, Ch.plus, Ch.tilde, Ch.star: return sink.emit(.operator, i, i + 1)
        case Ch.lbracket: attributeSelector = false; return sink.emit(.punctuation, i, i + 1)
        case Ch.dot, Ch.percent: return isNameStart(next) ? sink.emit(.type, i, nameEnd(i + 1)) : i + 1
        case Ch.hash:
            return next == Ch.lbrace ? sink.emit(.variable, i, interpEnd(i))
                : (isNamePart(next) ? sink.emit(.type, i, nameEnd(i + 1)) : i + 1)
        case Ch.colon:
            let s = next == Ch.colon ? i + 2 : i + 1
            return isNameStart(code.unit(s, end)) ? sink.emit(.keyword, i, nameEnd(s)) : min(s, end)
        case Ch.quote, Ch.apostrophe: return sink.emit(.string, i, code.quotedEnd(i, end))
        case Ch.at where isNameStart(next): mode = .prelude; return sink.emit(.keyword, i, nameEnd(i + 1))
        default:
            guard !isDigit(c) else { return sink.emit(.number, i, numberEnd(i)) }
            return isNameStart(c) ? sink.emit(.tag, i, nameEnd(i)) : i + 1
        }
    }

    private mutating func propertyToken(_ i: Int, _ c: UInt16, _ next: UInt16, _ sink: inout TokenSink) -> Int {
        switch c {
        case Ch.colon: mode = .value; return sink.emit(.punctuation, i, i + 1)
        case Ch.dollar where isNameStart(next): return sink.emit(.variable, i, nameEnd(i + 1))
        case Ch.hash where next == Ch.lbrace: return sink.emit(.variable, i, interpEnd(i))
        default:
            guard isNameStart(c) else { return i + 1 }
            return sink.emit(c == Ch.minus && next == Ch.minus ? .variable : .property, i, nameEnd(i))
        }
    }

    private mutating func valueToken(_ i: Int, _ c: UInt16, _ next: UInt16, _ sink: inout TokenSink) -> Int {
        switch c {
        case Ch.quote, Ch.apostrophe: return sink.emit(.string, i, code.quotedEnd(i, end))
        case Ch.hash:
            return next == Ch.lbrace ? sink.emit(.variable, i, interpEnd(i))
                : (isNamePart(next) ? sink.emit(.number, i, nameEnd(i + 1)) : i + 1)
        case Ch.bang where isLetter(next): return sink.emit(.keyword, i, nameEnd(i + 1))
        case Ch.dollar where isNameStart(next), Ch.at where isNameStart(next):
            return sink.emit(.variable, i, nameEnd(i + 1))
        case Ch.percent where isNameStart(next): return sink.emit(.type, i, nameEnd(i + 1))
        case Ch.comma, Ch.lparen, Ch.rparen, Ch.colon: return sink.emit(.punctuation, i, i + 1)
        default: break
        }
        let after = code.unit(i + 2, end)
        let signed = (c == Ch.minus || c == Ch.plus) && (isDigit(next) || (next == Ch.dot && isDigit(after)))
        if isDigit(c) || (c == Ch.dot && isDigit(next)) || signed {
            return sink.emit(.number, i, numberEnd(signed ? i + 1 : i))
        }
        if isNameStart(c), !(c == Ch.minus && !isNameStart(next) && next != Ch.minus) {
            let e = nameEnd(i)
            guard !(c == Ch.minus && next == Ch.minus) else { return sink.emit(.variable, i, e) }
            if code.unit(e, end) == Ch.lparen {
                sink.add(.function, i, e)
                return code.equalsIgnoringCase(i, e, "url") ? urlContents(e, &sink) : e
            }
            if mode == .prelude {
                if code.unit(code.skipBlanks(e, end), end) == Ch.colon {
                    sink.add(.property, i, e)
                } else if Self.preludeKeywords.role(code, i, e) != nil {
                    sink.add(.keyword, i, e)
                }
            }
            return e
        }
        switch c {
        case Ch.plus, Ch.minus, Ch.star, Ch.slash, Ch.equals, Ch.less, Ch.greater, Ch.bang:
            return sink.emit(.operator, i, code.scanRun(i + 1, end, of: Ch.equals))
        default: return i + 1
        }
    }

    private func urlContents(_ open: Int, _ sink: inout TokenSink) -> Int {
        sink.add(.punctuation, open, open + 1)
        let s = code.skipBlanks(open + 1, end)
        guard s < end, code[s] != Ch.quote, code[s] != Ch.apostrophe else { return open + 1 }
        let e = code.scan(s, end) { $0 != Ch.rparen && $0 != Ch.newline }
        sink.add(.string, s, code.trimmedEnd(s, e))
        return e
    }

    private func numberEnd(_ i: Int) -> Int {
        var j = code.scan(i, end, while: isDigit)
        if code.unit(j, end) == Ch.dot, isDigit(code.unit(j + 1, end)) {
            j = code.scan(j + 1, end, while: isDigit)
        }
        let n1 = code.unit(j + 1, end), n2 = code.unit(j + 2, end)
        if j + 1 < end, (code[j] | 0x20) == 0x65,
           isDigit(n1) || ((n1 == Ch.minus || n1 == Ch.plus) && isDigit(n2)) {
            j = code.scan(j + 2, end, while: isDigit)
        }
        return code.unit(j, end) == Ch.percent ? j + 1 : code.scan(j, end, while: isLetter)
    }
}
