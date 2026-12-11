/// TOML: table headers, bare/quoted/dotted keys, basic/literal/multiline strings, numbers/dates, booleans, containers.
enum TOMLLexer {
    static func lex(_ code: CodeUnits, _ start: Int, _ end: Int, into sink: inout TokenSink) {
        var containers: [Bool] = [], keyMode = true, atLineStart = true, i = start
        while i < end {
            let c = code[i], next = code.unit(i + 1, end)
            guard c != Ch.newline else { i += 1; atLineStart = true; keyMode = containers.isEmpty ? true : keyMode; continue }
            guard !isBlank(c), c != Ch.cr else { i += 1; continue }
            let firstOnLine = atLineStart
            atLineStart = false
            guard c != Ch.hash else { i = sink.emit(.comment, i, code.lineEnd(from: i, end)); continue }
            if c == Ch.lbracket, firstOnLine, containers.isEmpty, keyMode {
                let j = code.scan(i + 1, end) { $0 != Ch.newline && $0 != Ch.rbracket }
                let e = code.unit(j, end) == Ch.rbracket ? (code.unit(j + 1, end) == Ch.rbracket ? j + 2 : j + 1)
                    : (j > i && code[j - 1] == Ch.cr ? j - 1 : j)
                i = sink.emit(.type, i, e); continue
            }
            if keyMode {
                switch c {
                case Ch.quote, Ch.apostrophe: i = sink.emit(
                        .property,
                        i,
                        code.quotedEnd(i, end, escapes: c == Ch.quote)
                    )
                case Ch.dot: i = sink.emit(.punctuation, i, i + 1)
                case Ch.equals: keyMode = false; i = sink.emit(.operator, i, i + 1)
                case Ch.rbrace:
                    if containers.last == true {
                        containers.removeLast()
                    }
                    keyMode = containers.isEmpty
                    i = sink.emit(.punctuation, i, i + 1)
                default: i = isBareKey(c) ? sink.emit(.property, i, code.scan(i + 1, end, while: isBareKey)) : i + 1
                }
                continue
            }
            switch c {
            case Ch.quote, Ch.apostrophe:
                let e = next == c && code.unit(i + 2, end) == c
                    ? multilineEnd(code, i, end, escapes: c == Ch.quote)
                    : code.quotedEnd(i, end, escapes: c == Ch.quote)
                i = sink.emit(.string, i, e)
            case Ch.lbracket, Ch.lbrace:
                containers.append(c == Ch.lbrace); keyMode = c == Ch.lbrace ? true : keyMode
                i = sink.emit(.punctuation, i, i + 1)
            case Ch.rbracket, Ch.rbrace:
                if !containers.isEmpty {
                    containers.removeLast()
                }
                i = sink.emit(.punctuation, i, i + 1)
            case Ch.comma:
                keyMode = containers.last == true ? true : keyMode
                i = sink.emit(.punctuation, i, i + 1)
            case Ch.equals: i = sink.emit(.operator, i, i + 1)
            default:
                if isDigit(c) || ((c == Ch.plus || c == Ch.minus) && (isDigit(next) || next == 0x69 || next == 0x6E)) {
                    let e = code.scan(i + 1, end) {
                        isAlnum($0) || $0 == Ch.underscore || $0 == Ch.colon || $0 == Ch.dot || $0 == Ch
                            .plus || $0 == Ch.minus
                    }
                    i = sink.emit(.number, i, e)
                } else if isBareKey(c) {
                    let e = code.scan(i + 1, end, while: isBareKey)
                    if code.equals(i, e, "true") || code.equals(i, e, "false") {
                        sink.add(.constant, i, e)
                    } else if code.equals(i, e, "inf") || code.equals(i, e, "nan") {
                        sink.add(.number, i, e)
                    }
                    i = e
                } else {
                    i += 1
                }
            }
        }
    }

    @inline(__always) private static func isBareKey(_ c: UInt16) -> Bool {
        isAlnum(c) || c == Ch.underscore || c == Ch.minus || c >= 0x80
    }

    private static func multilineEnd(_ code: CodeUnits, _ i: Int, _ end: Int, escapes: Bool) -> Int {
        let quote = code[i]
        var j = i + 3
        while j < end {
            guard !(code[j] == Ch.backslash && escapes) else { j += 2; continue }
            if code[j] == quote {
                let e = code.scanRun(j, end, of: quote)
                guard e - j < 3 else { return e }
                j = e; continue
            }
            j += 1
        }
        return end
    }
}
