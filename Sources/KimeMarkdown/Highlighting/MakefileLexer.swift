/// Makefiles: assignments, rules, directives, expansions, comments, `define` bodies and shell recipes.
enum MakefileLexer {
    private static let directives = WordTable([
        .keyword: "include -include sinclude ifeq ifneq ifdef ifndef else endif define endef vpath undefine",
        .typeKeyword: "export override private unexport",
    ])

    static func lex(_ code: CodeUnits, _ start: Int, _ end: Int, into sink: inout TokenSink) {
        var i = start, inDefine = false, continued = false
        while i < end {
            let (ce, next) = code.nextLine(from: i, end), q = code.skipBlanks(i, ce)
            if inDefine {
                let trimmed = code.trimmedEnd(q, ce)
                if code.equals(q, trimmed, "endef") {
                    sink.add(.keyword, q, trimmed); inDefine = false
                } else {
                    sink.add(.string, q, ce)
                }
                i = next; continue
            }
            if code.unit(i, ce) == Ch.tab {
                let r = code.scan(i + 1, ce) { $0 == Ch.at || $0 == Ch.minus || $0 == Ch.plus }
                sink.add(.punctuation, i + 1, r)
                i = ShellLexer.lex(code, r, end, options: .init(makeVariables: true), stopAtLineEnd: true, into: &sink)
                continued = false; continue
            }
            if q < ce {
                if continued {
                    value(code, q, ce, &sink)
                } else if code[q] == Ch.hash {
                    sink.add(.comment, q, ce)
                } else {
                    line(code, q, ce, &inDefine, &sink)
                }
            }
            continued = ce > i && code[ce - 1] == Ch.backslash
            i = next
        }
    }

    private static func line(
        _ code: CodeUnits,
        _ start: Int,
        _ end: Int,
        _ inDefine: inout Bool,
        _ sink: inout TokenSink
    ) {
        var q = start
        while q < end {
            let w = code.scan(q, end) { isLetter($0) || $0 == Ch.minus }
            guard w > q, w == end || isBlank(code[w]) || code[w] == Ch.lparen,
                  let role = directives.role(code, q, w) else { break }
            sink.add(.keyword, q, w)
            let rest = code.skipBlanks(w, end)
            guard !code.equals(q, w, "define") else {
                inDefine = true; sink.add(.variable, rest, code.trimmedEnd(rest, end)); return
            }
            guard role == .typeKeyword else { value(code, rest, end, &sink); return }
            q = rest
        }
        guard q < end else { return }
        var j = q, depth = 0
        while j < end {
            let c = code[j]
            if c == Ch.dollar, code.unit(j + 1, end) == Ch.lparen || code.unit(j + 1, end) == Ch.lbrace {
                depth += 1; j += 2; continue
            }
            if depth > 0 {
                depth -= (c == Ch.rparen || c == Ch.rbrace) ? 1 : 0; j += 1; continue
            }
            guard c != Ch.hash else { break }
            if c == Ch.equals {
                let p = j > q ? code[j - 1] : 0
                let opStart = p == Ch.question || p == Ch.plus || p == Ch.bang ? j - 1 : j
                return assignment(code, q, opStart, j + 1, end, &sink)
            }
            if c == Ch.colon {
                guard code.unit(j + 1, end) != Ch.equals else { return assignment(code, q, j, j + 2, end, &sink) }
                if code.unit(j + 1, end) == Ch.colon, code.unit(j + 2, end) == Ch.equals {
                    return assignment(code, q, j, j + 3, end, &sink)
                }
                return rule(code, q, j, end, &sink)
            }
            j += 1
        }
        value(code, q, end, &sink)
    }

    private static func assignment(
        _ code: CodeUnits, _ s: Int, _ opStart: Int, _ opEnd: Int, _ end: Int, _ sink: inout TokenSink
    ) {
        let nameEnd = code.trimmedEnd(s, opStart)
        var k = s
        while k < nameEnd {
            k = code[k] == Ch.dollar && k + 1 < nameEnd
                ? expansion(code, k, nameEnd, &sink)
                : sink.emit(.variable, k, code.scan(k + 1, nameEnd) { $0 != Ch.dollar })
        }
        sink.add(.operator, opStart, opEnd)
        value(code, opEnd, end, &sink)
    }

    private static func rule(_ code: CodeUnits, _ s: Int, _ colon: Int, _ end: Int, _ sink: inout TokenSink) {
        var k = s
        while k < colon {
            guard !isBlank(code[k]) else { k += 1; continue }
            guard !(code[k] == Ch.dollar && k + 1 < colon) else { k = expansion(code, k, colon, &sink); continue }
            let e = code.scan(k + 1, colon) { !isBlank($0) && $0 != Ch.dollar }
            k = sink.emit(code[k] == Ch.dot && k + 1 < e && isUpper(code[k + 1]) ? .keyword : .function, k, e)
        }
        let colonEnd = code.unit(colon + 1, end) == Ch.colon ? colon + 2 : colon + 1
        sink.add(.operator, colon, colonEnd)
        value(code, colonEnd, end, &sink)
    }

    private static func value(_ code: CodeUnits, _ s: Int, _ end: Int, _ sink: inout TokenSink) {
        var k = s
        while k < end {
            let c = code[k]
            if c == Ch.dollar, k + 1 < end {
                k = expansion(code, k, end, &sink)
            } else if c == Ch.hash, k == s || code[k - 1] != Ch.backslash {
                sink.add(.comment, k, end); return
            } else {
                k = c == Ch.rparen || c == Ch.rbrace ? sink.emit(.punctuation, k, k + 1) : k + 1
            }
        }
    }

    @inline(__always) static func isSpecial(_ c: UInt16) -> Bool {
        switch c {
        case Ch.at, Ch.less, Ch.caret, Ch.question, Ch.star, Ch.percent, Ch.plus, Ch.pipe: true
        default: false
        }
    }

    static func expansion(_ code: CodeUnits, _ i: Int, _ end: Int, _ sink: inout TokenSink) -> Int {
        guard i + 1 < end else { return i + 1 }
        let n = code[i + 1]
        guard n != Ch.dollar else {
            return sink.emit(.variable, i, code.scan(i + 2, end) { isAlnum($0) || $0 == Ch.underscore })
        }
        if n == Ch.lparen || n == Ch.lbrace {
            let closer = n == Ch.lparen ? Ch.rparen : Ch.rbrace
            let e = code.scan(i + 2, end) { isAlnum($0) || $0 == Ch.underscore || $0 == Ch.dot || $0 == Ch.minus }
            guard !(e > i + 2 && code.unit(e, end) == closer) else { return sink.emit(.variable, i, e + 1) }
            sink.add(.punctuation, i, i + 2)
            return e > i + 2 && e < end && isBlank(code[e]) ? sink.emit(.function, i + 2, e) : i + 2
        }
        return isAlnum(n) || n == Ch.underscore || isSpecial(n) ? sink.emit(.variable, i, i + 2) : i + 1
    }
}
