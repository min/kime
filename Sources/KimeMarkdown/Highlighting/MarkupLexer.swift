/// HTML and XML: tags, attributes, entities, comments, CDATA, doctypes, PIs, and embedded `<script>`/`<style>`.
enum MarkupLexer {
    private static let jsTypes: [StaticString] = ["javascript", "module", "ecmascript", "babel", "jsx"]

    static func lex(_ code: CodeUnits, _ start: Int, _ end: Int, into sink: inout TokenSink) {
        var i = start
        while i < end {
            if code[i] == Ch.less {
                i = markup(code, i, end, &sink)
            } else if code[i] == Ch.amp {
                let e = entityEnd(code, i, end); sink.add(.constant, i, e); i = max(e, i + 1)
            } else {
                i += 1
            }
        }
    }

    private static func markup(_ code: CodeUnits, _ i: Int, _ end: Int, _ sink: inout TokenSink) -> Int {
        let next = code.unit(i + 1, end)
        guard !code.matches("<!--", at: i, end) else {
            return sink.emit(.comment, i, code.search("-->", from: i + 4, end) ?? end)
        }
        if code.matches("<![CDATA[", at: i, end) {
            sink.add(.punctuation, i, i + 9)
            guard let close = code.search("]]>", from: i + 9, end) else { return sink.emit(.string, i + 9, end) }
            sink.add(.string, i + 9, close - 3)
            return sink.emit(.punctuation, close - 3, close)
        }
        guard next != Ch.bang else {
            return sink.emit(.attribute, i, min(code.scan(i + 2, end) { $0 != Ch.greater } + 1, end))
        }
        guard next != Ch.question else {
            return sink.emit(.attribute, i, code.search("?>", from: i + 2, end) ?? end)
        }
        let closing = next == Ch.slash, nameStart = closing ? i + 2 : i + 1
        guard nameStart < end, isLetter(code[nameStart]) || code[nameStart] >= 0x80 else { return i + 1 }
        sink.add(.punctuation, i, nameStart)
        let nameEnd = code.scan(nameStart, end) {
            isAlnum($0) || $0 == Ch.minus || $0 == Ch.colon || $0 == Ch.underscore || $0 == Ch.dot || $0 >= 0x80
        }
        sink.add(.tag, nameStart, nameEnd)

        var k = nameEnd, attr = 0..<0, scriptType = 0..<0, selfClosing = false, closed = false
        while k < end {
            let c = code[k]
            guard !isSpace(c) else { k += 1; continue }
            guard c != Ch.greater else { k = sink.emit(.punctuation, k, k + 1); closed = true; break }
            if c == Ch.slash {
                guard code.unit(k + 1, end) != Ch.greater else {
                    k = sink.emit(.punctuation, k, k + 2); (selfClosing, closed) = (true, true); break
                }
                k = sink.emit(.punctuation, k, k + 1); continue
            }
            guard c != Ch.less else { break }
            if c == Ch.equals {
                k = code.skipBlanks(sink.emit(.punctuation, k, k + 1), end)
                guard k < end else { break }
                let vs = k
                if code[k] == Ch.quote || code[k] == Ch.apostrophe {
                    k = attributeValue(code, k, end, &sink)
                } else {
                    let ve = code.scan(k, end) { !isSpace($0) && $0 != Ch.greater && $0 != Ch.less }
                    k = sink.emit(.string, vs, ve)
                }
                if code.equalsIgnoringCase(attr.lowerBound, attr.upperBound, "type")
                    || code.equalsIgnoringCase(attr.lowerBound, attr.upperBound, "lang") {
                    scriptType = vs..<k
                }
                continue
            }
            let s = k
            let ae = code
                .scan(k, end) { !isSpace($0) && $0 != Ch.equals && $0 != Ch.greater && $0 != Ch.slash && $0 != Ch.less }
            k = max(s + 1, ae)
            attr = s..<k; sink.add(.attribute, s, k)
        }

        guard closed, !closing, !selfClosing else { return k }
        let isScript = code.equalsIgnoringCase(nameStart, nameEnd, "script")
        guard isScript || code.equalsIgnoringCase(nameStart, nameEnd, "style") else { return k }
        let contentEnd = rawTextEnd(code, k, end, nameStart: nameStart, nameEnd: nameEnd)
        if isScript {
            lexScript(code, k, contentEnd, rawType: scriptType, &sink)
        } else {
            let scss = code.search("scss", from: scriptType.lowerBound, scriptType.upperBound, ignoreCase: true) != nil
            CSSLexer.lex(code, k, contentEnd, scss: scss, into: &sink)
        }
        return contentEnd
    }

    private static func lexScript(_ code: CodeUnits, _ s: Int, _ e: Int, rawType: Range<Int>, _ sink: inout TokenSink) {
        let t = unquoted(code, rawType)
        func has(_ w: StaticString) -> Bool {
            code.search(w, from: t.lowerBound, t.upperBound, ignoreCase: true) != nil
        }
        func eq(_ w: StaticString) -> Bool {
            code.equalsIgnoringCase(t.lowerBound, t.upperBound, w)
        }
        if rawType.isEmpty || t.isEmpty {
            CLikeLexer.lex(code, s, e, CLikeLanguages.javascript, into: &sink)
        } else if has("json") {
            JSONLexer.lex(code, s, e, into: &sink)
        } else if has("typescript") || eq("ts") || eq("tsx") {
            CLikeLexer.lex(code, s, e, CLikeLanguages.typescript, into: &sink)
        } else if eq("js") || jsTypes.contains(where: has) {
            CLikeLexer.lex(code, s, e, CLikeLanguages.javascript, into: &sink)
        }
    }

    private static func unquoted(_ code: CodeUnits, _ range: Range<Int>) -> Range<Int> {
        var low = range.lowerBound, high = range.upperBound
        if high - low >= 2, code[low] == Ch.quote || code[low] == Ch.apostrophe, code[high - 1] == code[low] {
            low += 1; high -= 1
        }
        low = code.scan(low, high, while: isSpace)
        while high > low, isSpace(code[high - 1]) {
            high -= 1
        }
        return low..<high
    }

    private static func attributeValue(_ code: CodeUnits, _ i: Int, _ end: Int, _ sink: inout TokenSink) -> Int {
        let quote = code[i]
        var segment = i, j = i + 1
        while j < end {
            guard code[j] != quote else { return sink.emit(.string, segment, j + 1) }
            if code[j] == Ch.amp {
                let e = entityEnd(code, j, end)
                if e > j {
                    sink.add(.string, segment, j); segment = sink.emit(.constant, j, e); j = e; continue
                }
            }
            j += 1
        }
        return sink.emit(.string, segment, end)
    }

    static func entityEnd(_ code: CodeUnits, _ i: Int, _ end: Int) -> Int {
        var j = i + 1
        guard j < end else { return i }
        if code[j] == Ch.hash {
            j += 1
            let hex = j < end && (code[j] | 0x20) == 0x78
            j += hex ? 1 : 0
            let start = j
            j = code.scan(j, min(j + 8, end)) { hex ? isHexDigit($0) : isDigit($0) }
            guard j > start else { return i }
        } else {
            guard isLetter(code[j]) else { return i }
            j = code.scan(j, min(j + 32, end), while: isAlnum)
        }
        return code.unit(j, end) == Ch.semicolon ? j + 1 : i
    }

    private static func rawTextEnd(_ code: CodeUnits, _ i: Int, _ end: Int, nameStart: Int, nameEnd: Int) -> Int {
        let len = nameEnd - nameStart
        for j in i..<max(i, end - len - 2) {
            if code[j] == Ch.less, code[j + 1] == Ch.slash,
               code.equalSlice(j + 2, nameStart, count: len, ignoreCase: true) {
                let b = code[j + 2 + len]
                guard b != Ch.greater, b != Ch.slash, !isSpace(b) else { return j }
            }
        }
        return end
    }
}
