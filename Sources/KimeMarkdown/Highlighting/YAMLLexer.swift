/// YAML: keys, typed scalars (constants/numbers/strings), anchors/aliases, tags, block scalars, flow collections,
/// comments.
enum YAMLLexer {
    private static let constants = WordTable(caseInsensitive: true, [.constant: "true false null yes no on off"])

    static func lex(_ code: CodeUnits, _ start: Int, _ end: Int, into sink: inout TokenSink) {
        var blockParent = -1, flowDepth = 0, i = start
        while i < end {
            let (contentEnd, next) = code.nextLine(from: i, end)
            line(code, i, contentEnd, &blockParent, &flowDepth, &sink)
            i = next
        }
    }

    private static func line(
        _ code: CodeUnits, _ lineStart: Int, _ end: Int,
        _ blockParent: inout Int, _ flowDepth: inout Int, _ sink: inout TokenSink
    ) {
        var p = code.skipBlanks(lineStart, end)
        let indent = p - lineStart
        if blockParent >= 0 {
            guard p < end else { return }
            guard indent <= blockParent else { sink.add(.string, p, end); return }
            blockParent = -1
        }
        guard flowDepth == 0 else { value(code, p, end, indent: indent, &blockParent, &flowDepth, &sink); return }
        if p == lineStart, p < end {
            guard code[p] != Ch.percent else { sink.add(.attribute, p, end); return }
            if code.matches("---", at: p, end) || code.matches("...", at: p, end),
               p + 3 == end || isBlank(code[p + 3]) {
                p = code.skipBlanks(sink.emit(.punctuation, p, p + 3), end)
            }
        }
        while p < end, code[p] == Ch.minus || code[p] == Ch.question, p + 1 == end || isBlank(code[p + 1]) {
            p = code.skipBlanks(sink.emit(.punctuation, p, p + 1), end)
        }
        guard code.unit(p, end) != Ch.hash else { sink.add(.comment, p, end); return }
        if let (keyEnd, colon) = key(code, p, end) {
            sink.add(.property, p, keyEnd)
            p = sink.emit(.punctuation, colon, colon + 1)
        }
        value(code, p, end, indent: indent, &blockParent, &flowDepth, &sink)
    }

    private static func key(_ code: CodeUnits, _ p: Int, _ end: Int) -> (Int, Int)? {
        guard p < end else { return nil }
        let c = code[p]
        if c == Ch.quote || c == Ch.apostrophe {
            let e = code.quotedEnd(p, end, escapes: c == Ch.quote, doubled: c == Ch.apostrophe)
            let colon = code.skipBlanks(e, end)
            return code.unit(colon, end) == Ch
                .colon && (colon + 1 == end || isBlank(code[colon + 1])) ? (e, colon) : nil
        }
        switch c {
        case Ch.lbracket, Ch.lbrace, Ch.amp, Ch.star, Ch.bang, Ch.pipe, Ch.greater, Ch.at, Ch.backtick, Ch.hash:
            return nil
        default: break
        }
        for j in p..<end {
            if code[j] == Ch.colon, j + 1 == end || isBlank(code[j + 1]) {
                let keyEnd = code.trimmedEnd(p, j)
                return keyEnd > p ? (keyEnd, j) : nil
            }
            guard !(code[j] == Ch.hash && j > p && isBlank(code[j - 1])) else { return nil }
        }
        return nil
    }

    private static func value(
        _ code: CodeUnits, _ start: Int, _ end: Int, indent: Int,
        _ blockParent: inout Int, _ flowDepth: inout Int, _ sink: inout TokenSink
    ) {
        var j = start
        while j < end {
            let c = code[j], inFlow = flowDepth > 0
            guard !isBlank(c) else { j += 1; continue }
            guard !(c == Ch.hash && (j == start || isBlank(code[j - 1]))) else { sink.add(.comment, j, end); return }
            switch c {
            case Ch.amp, Ch.star, Ch.bang:
                let e = code.scan(j + 1, end) { !isBlank($0) && !(inFlow && isFlowIndicator($0)) }
                if c == Ch.bang || e > j + 1 {
                    j = sink.emit(c == Ch.bang ? .attribute : .variable, j, e); continue
                }
            case Ch.pipe where !inFlow, Ch.greater where !inFlow:
                let e = code.scan(j + 1, end) { $0 == Ch.minus || $0 == Ch.plus || isDigit($0) }
                let rest = code.skipBlanks(e, end)
                if rest == end || code[rest] == Ch.hash {
                    blockParent = indent; j = sink.emit(.punctuation, j, e); continue
                }
            case Ch.quote, Ch.apostrophe:
                let e = code.quotedEnd(j, end, escapes: c == Ch.quote, doubled: c == Ch.apostrophe)
                let isKey = inFlow && code.unit(code.skipBlanks(e, end), end) == Ch.colon
                j = sink.emit(isKey ? .property : .string, j, e); continue
            case Ch.lbracket, Ch.lbrace:
                flowDepth += 1; j = sink.emit(.punctuation, j, j + 1); continue
            case Ch.rbracket, Ch.rbrace:
                flowDepth = max(0, flowDepth - 1); j = sink.emit(.punctuation, j, j + 1); continue
            case Ch.comma where inFlow,
                 Ch.colon where inFlow && (j + 1 == end || isBlank(code[j + 1]) || isFlowIndicator(code[j + 1])):
                j = sink.emit(.punctuation, j, j + 1); continue
            default: break
            }
            var e = j + 1
            while e < end {
                let u = code[e]
                let stopsColon = u == Ch
                    .colon && (e + 1 == end || isBlank(code[e + 1]) || (inFlow && isFlowIndicator(code[e + 1])))
                guard !(u == Ch.hash && isBlank(code[e - 1])), !stopsColon,
                      !(inFlow && isFlowIndicator(u)) else { break }
                e += 1
            }
            let scalarEnd = code.trimmedEnd(j, e)
            let isKey = inFlow && code.unit(code.skipBlanks(e, end), end) == Ch.colon
            let kind: CodeTokenKind = isKey ? .property
                : ((scalarEnd - j == 1 && code[j] == Ch.tilde) || constants.role(code, j, scalarEnd) != nil) ? .constant
                : isNumber(code, j, scalarEnd) ? .number : .string
            sink.add(kind, j, scalarEnd)
            j = e
        }
    }

    @inline(__always) private static func isFlowIndicator(_ c: UInt16) -> Bool {
        c == Ch.comma || c == Ch.lbracket || c == Ch.rbracket || c == Ch.lbrace || c == Ch.rbrace
    }

    static func isNumber(_ code: CodeUnits, _ s: Int, _ e: Int) -> Bool {
        var k = s + (s < e && (code[s] == Ch.plus || code[s] == Ch.minus) ? 1 : 0)
        guard k < e else { return false }
        guard !code.equalsIgnoringCase(k, e, ".inf"), !code.equalsIgnoringCase(k, e, ".nan") else { return true }
        func scanDigits(hex: Bool) -> Int {
            var count = 0
            while k < e {
                let u = code[k]
                if hex ? isHexDigit(u) : isDigit(u) {
                    count += 1
                } else if u != Ch.underscore || count == 0 {
                    break
                }
                k += 1
            }
            return count
        }
        if code[k] == Ch.zero, k + 1 < e {
            let m = code[k + 1] | 0x20
            guard m != 0x78, m != 0x6F, m != 0x62 else { k += 2; return scanDigits(hex: m == 0x78) > 0 && k == e }
        }
        let intDigits = scanDigits(hex: false)
        var fracDigits = 0
        if code.unit(k, e) == Ch.dot {
            k += 1; fracDigits = scanDigits(hex: false)
        }
        guard intDigits + fracDigits > 0 else { return false }
        if k < e, (code[k] | 0x20) == 0x65 {
            k += 1 + (code.unit(k + 1, e) == Ch.plus || code.unit(k + 1, e) == Ch.minus ? 1 : 0)
            guard k < e, isDigit(code[k]) else { return false }
            k = code.scan(k, e, while: isDigit)
        }
        return k == e
    }
}
