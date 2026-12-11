/// Markdown source: headings, emphasis, code spans, links, block markers, fences (with nested lexing), and HTML tags.
enum MarkdownLexer {
    static func lex(_ code: CodeUnits, _ start: Int, _ end: Int, into sink: inout TokenSink) {
        var i = start
        while i < end {
            i = block(code, i, end, &sink)
        }
    }

    private static func block(_ code: CodeUnits, _ i: Int, _ end: Int, _ sink: inout TokenSink) -> Int {
        let (ce, next) = code.nextLine(from: i, end)
        var q = code.skipBlanks(i, ce)
        guard q < ce else { return next }
        if q - i <= 3, let fenceEnd = fence(code, q, ce, next, end, &sink) {
            return fenceEnd
        }
        while q < ce, code[q] == Ch.greater {
            q = code.skipBlanks(sink.emit(.punctuation, q, q + 1), ce)
        }
        guard q < ce else { return next }
        let c = code[q]
        if c == Ch.hash {
            let n = code.scanRun(q, ce, of: Ch.hash)
            guard n - q > 6 || (n < ce && !isBlank(code[n])) else {
                sink.add(.keyword, q, code.trimmedEnd(q, ce)); return next
            }
        }
        if c == Ch.minus || c == Ch.star || c == Ch.underscore || c == Ch.equals {
            var count = 0, only = true
            for k in q..<ce {
                if code[k] == c {
                    count += 1
                } else if !isBlank(code[k]) {
                    only = false; break
                }
            }
            guard !only || count < (c == Ch.equals ? 2 : 3) else {
                sink.add(.punctuation, q, code.trimmedEnd(q, ce)); return next
            }
        }
        if c == Ch.pipe || c == Ch.colon || c == Ch.minus, isDelimiterRow(code, q, ce) {
            sink.add(.punctuation, q, code.trimmedEnd(q, ce)); return next
        }
        guard c != Ch.lbracket || !referenceDefinition(code, q, ce, &sink) else { return next }
        if c == Ch.minus || c == Ch.star || c == Ch.plus, q + 1 == ce || isBlank(code[q + 1]) {
            q = taskBox(code, code.skipBlanks(sink.emit(.punctuation, q, q + 1), ce), ce, &sink)
        } else if isDigit(c) {
            let n = code.scan(q, min(q + 9, ce), while: isDigit)
            if n < ce, code[n] == Ch.dot || code[n] == Ch.rparen, n + 1 == ce || isBlank(code[n + 1]) {
                q = taskBox(code, code.skipBlanks(sink.emit(.punctuation, q, n + 1), ce), ce, &sink)
            }
        }
        inline(code, q, ce, &sink)
        return next
    }

    private static func taskBox(_ code: CodeUnits, _ q: Int, _ end: Int, _ sink: inout TokenSink) -> Int {
        guard q + 3 <= end, code[q] == Ch.lbracket, code[q + 2] == Ch.rbracket,
              code[q + 1] == Ch.space || (code[q + 1] | 0x20) == 0x78,
              q + 3 == end || isBlank(code[q + 3]) else { return q }
        return sink.emit(.punctuation, q, q + 3)
    }

    private static func isDelimiterRow(_ code: CodeUnits, _ s: Int, _ e: Int) -> Bool {
        var dash = false, edge = false
        for k in s..<e {
            switch code[k] {
            case Ch.minus: dash = true
            case Ch.pipe, Ch.colon: edge = true
            case Ch.space, Ch.tab: break
            default: return false
            }
        }
        return dash && edge
    }

    private static func referenceDefinition(_ code: CodeUnits, _ q: Int, _ e: Int, _ sink: inout TokenSink) -> Bool {
        let close = code.scan(q + 1, e) { $0 != Ch.rbracket }
        guard close + 1 < e, close > q + 1, code[close + 1] == Ch.colon else { return false }
        sink.add(.tag, q, close + 1)
        let dest = code.skipBlanks(sink.emit(.punctuation, close + 1, close + 2), e)
        sink.add(.string, dest, code.trimmedEnd(dest, e))
        return true
    }

    private static func fence(
        _ code: CodeUnits, _ q: Int, _ ce: Int, _ bodyStart: Int, _ end: Int, _ sink: inout TokenSink
    ) -> Int? {
        let marker = code[q]
        guard marker == Ch.backtick || marker == Ch.tilde else { return nil }
        let n = code.scanRun(q, ce, of: marker), length = n - q
        guard length >= 3,
              marker != Ch.backtick || !(n..<ce).contains(where: { code[$0] == Ch.backtick }) else { return nil }
        sink.add(.punctuation, q, n)
        let infoStart = code.skipBlanks(n, ce), infoEnd = code.trimmedEnd(infoStart, ce)
        sink.add(.attribute, infoStart, infoEnd)
        let wordEnd = code.scan(infoStart, infoEnd) { !isBlank($0) && $0 != Ch.lbrace }

        var closeStart = end, closeF = end, closeE = end, afterClose = end, k = bodyStart
        while k < end {
            let (lce, next) = code.nextLine(from: k, end), f = code.skipBlanks(k, lce)
            if f - k <= 3 {
                let r = code.scanRun(f, lce, of: marker)
                if r - f >= length, code.skipBlanks(r, lce) == lce {
                    (closeStart, closeF, closeE, afterClose) = (
                        k,
                        f,
                        r,
                        next
                    ); break
                }
            }
            k = next
        }
        if bodyStart < closeStart {
            if wordEnd > infoStart, let lang = languageNamed(code, infoStart, wordEnd), case .markdown = lang {
                emitPlainBody(code, bodyStart, closeStart, end, &sink)
            } else if wordEnd > infoStart, let lang = languageNamed(code, infoStart, wordEnd) {
                lang.lex(code, bodyStart, closeStart, into: &sink)
            } else {
                emitPlainBody(code, bodyStart, closeStart, end, &sink)
            }
        }
        if closeStart < end {
            sink.add(.punctuation, closeF, closeE)
        }
        return afterClose
    }

    private static func emitPlainBody(
        _ code: CodeUnits,
        _ start: Int,
        _ closeStart: Int,
        _ end: Int,
        _ sink: inout TokenSink
    ) {
        var bodyEnd = closeStart
        if closeStart < end, bodyEnd > start, code[bodyEnd - 1] == Ch.newline {
            bodyEnd -= 1
        }
        if bodyEnd > start, code[bodyEnd - 1] == Ch.cr {
            bodyEnd -= 1
        }
        sink.add(.string, start, bodyEnd)
    }

    private static func languageNamed(_ code: CodeUnits, _ s: Int, _ e: Int) -> HighlightLanguage? {
        guard e - s <= 32 else { return nil }
        var name = ""
        for k in s..<e {
            guard let scalar = Unicode.Scalar(code[k]) else { return nil }
            name.unicodeScalars.append(scalar)
        }
        return HighlightLanguage.named(name.lowercased())
    }

    private struct Searches {
        var failed: UInt64 = 0, bracket = -1, bracketStart = Int.max, noBracketFrom = Int.max

        mutating func nextBracket(_ code: CodeUnits, from p: Int, _ end: Int) -> Int? {
            guard p < noBracketFrom else { return nil }
            guard bracketStart > p || p > bracket else { return bracket }
            let k = code.scan(p, end) { $0 != Ch.rbracket }
            guard k < end else { noBracketFrom = p; return nil }
            (bracket, bracketStart) = (k, p)
            return k
        }

        mutating func fail(_ bit: Int) {
            failed |= 1 << UInt64(bit)
        }

        func hasFailed(_ bit: Int) -> Bool {
            failed & (1 << UInt64(bit)) != 0
        }
    }

    private static func inline(_ code: CodeUnits, _ start: Int, _ end: Int, _ sink: inout TokenSink) {
        var searches = Searches(), j = start
        while j < end {
            let c = code[j]
            switch c {
            case Ch.backslash: j += 2
            case Ch.backtick, Ch.star, Ch.underscore, Ch.tilde:
                let n = code.scanRun(j, end, of: c), len = n - j, isCode = c == Ch.backtick
                let valid = isCode ? len <= 16 : (c == Ch.tilde ? len == 2 : len <= 3)
                let opens = isCode ||
                    (n < end && !isBlank(code[n]) && !(c == Ch.underscore && j > start && isAlnum(code[j - 1])))
                let bit = isCode ? len : (c == Ch.star ? 17 : c == Ch.underscore ? 20 : 23) + len - 1
                if valid, opens, !searches.hasFailed(bit) {
                    if let close = runEnd(code, c, len, from: n, end) {
                        j = sink.emit(isCode ? .string : .constant, j, close); continue
                    }
                    searches.fail(bit)
                }
                j = n
            case Ch.bang where code.unit(j + 1, end) == Ch.lbracket: j = link(code, j, j + 1, end, &searches, &sink)
            case Ch.lbracket: j = link(code, j, j, end, &searches, &sink)
            case Ch.less: j = angle(code, j, end, &searches, &sink)
            case Ch.pipe: j = sink.emit(.punctuation, j, j + 1)
            default: j += 1
            }
        }
    }

    private static func runEnd(_ code: CodeUnits, _ marker: UInt16, _ length: Int, from i: Int, _ end: Int) -> Int? {
        var k = i
        while k < end {
            if code[k] == marker {
                let r = code.scanRun(k, end, of: marker)
                if r - k == length, marker == Ch.backtick || !isBlank(code[k - 1]),
                   !(marker == Ch.underscore && r < end && isAlnum(code[r])) {
                    return r
                }
                k = r
            } else {
                k += (code[k] == Ch.backslash && marker != Ch.backtick) ? 2 : 1
            }
        }
        return nil
    }

    private static func link(
        _ code: CodeUnits, _ start: Int, _ open: Int, _ end: Int, _ searches: inout Searches, _ sink: inout TokenSink
    ) -> Int {
        guard let close = searches.nextBracket(code, from: open + 1, end), close + 1 < end else { return open + 1 }
        let after = code[close + 1]
        if after == Ch.lparen, !searches.hasFailed(40) {
            let paren = code.scan(close + 2, end) { $0 != Ch.rparen }
            guard paren < end else { searches.fail(40); return open + 1 }
            sink.add(.tag, start, close + 1)
            return sink.emit(.string, close + 1, paren + 1)
        }
        if after == Ch.lbracket, let second = searches.nextBracket(code, from: close + 2, end) {
            return sink.emit(.tag, start, second + 1)
        }
        return open + 1
    }

    private static func angle(
        _ code: CodeUnits, _ i: Int, _ end: Int, _ searches: inout Searches, _ sink: inout TokenSink
    ) -> Int {
        let next = code.unit(i + 1, end)
        guard isLetter(next) || next == Ch.slash || next == Ch.bang, !searches.hasFailed(41) else { return i + 1 }
        var close = i + 1, colon = false, blank = false
        while close < end, code[close] != Ch.greater {
            colon = colon || code[close] == Ch.colon
            blank = blank || isBlank(code[close])
            close += 1
        }
        guard close < end else { searches.fail(41); return i + 1 }
        return sink.emit(isLetter(next) && colon && !blank ? .string : .tag, i, close + 1)
    }
}
