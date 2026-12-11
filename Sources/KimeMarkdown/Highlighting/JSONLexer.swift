/// JSON, JSONC and JSON5: comments, single/double quotes, unquoted keys, hex/special numbers.
enum JSONLexer {
    private static let constants = WordTable([.constant: "true false null Infinity NaN undefined"])

    static func lex(_ code: CodeUnits, _ start: Int, _ end: Int, into sink: inout TokenSink) {
        var i = start
        while i < end {
            let c = code[i], next = code.unit(i + 1, end)
            switch c {
            case Ch.slash where next == Ch.slash:
                i = sink.emit(.comment, i, code.lineEnd(from: i, end))
            case Ch.slash where next == Ch.star:
                i = sink.emit(.comment, i, code.blockCommentEnd(i, end))
            case Ch.quote, Ch.apostrophe:
                let e = code.quotedEnd(i, end)
                i = sink.emit(code.unit(code.skipBlanks(e, end), end) == Ch.colon ? .property : .string, i, e)
            case Ch.lbrace, Ch.rbrace, Ch.lbracket, Ch.rbracket, Ch.comma, Ch.colon:
                i = sink.emit(.punctuation, i, i + 1)
            case Ch.minus, Ch.plus:
                if isDigit(next) || (next == Ch.dot && isDigit(code.unit(i + 2, end))) {
                    i = sink.emit(.number, i, code.numberEnd(i + 1, end))
                } else if next == 0x49 || next == 0x4E {
                    let e = code.scan(i + 1, end) { isIdentPart($0) || $0 == Ch.dollar }
                    if code.equals(i + 1, e, "Infinity") || code.equals(i + 1, e, "NaN") {
                        i = sink.emit(.constant, i, e)
                    } else {
                        i += 1
                    }
                } else {
                    i += 1
                }
            default:
                if isDigit(c) || (c == Ch.dot && isDigit(next)) {
                    i = sink.emit(.number, i, code.numberEnd(i, end))
                } else if isIdentStart(c) || c == Ch.dollar {
                    let e = code.scan(i + 1, end) { isIdentPart($0) || $0 == Ch.dollar }
                    if constants.role(code, i, e) != nil {
                        sink.add(.constant, i, e)
                    } else if code.unit(code.skipBlanks(e, end), end) == Ch.colon {
                        sink.add(.property, i, e)
                    }
                    i = e
                } else {
                    i += 1
                }
            }
        }
    }
}
