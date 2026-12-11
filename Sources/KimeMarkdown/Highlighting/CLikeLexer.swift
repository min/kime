/// Lexer for C-like and scripting languages driven by `CLikeLanguage`.
/// Runs in one forward pass with an explicit stack for strings and interpolations; lookahead never crosses line ends.
struct CLikeLexer {
    private enum Previous { case start, operand, keyword, functionKeyword, typeKeyword, member }
    private struct StringState {
        var close: UInt16
        var triple = false, escapes = true, doubled = false, multiline = false
        var hashes = 0, rawStart = 0, rawLen = -1
        var interp: CLikeLanguage.Interpolation = .none
    }

    private struct CodeFrame { var closer, opener: UInt16; var closeCount, depth: Int; var endsAtLineEnd: Bool }
    private enum Frame { case string(StringState), code(CodeFrame) }

    private let code: CodeUnits
    private let end: Int
    private let language: CLikeLanguage
    private(set) var sink = TokenSink()
    private var stack: [Frame] = []
    private var previous = Previous.start
    private var pendingStringStart: Int?
    private var noRegexBefore = 0

    static func lex(_ code: CodeUnits, _ start: Int, _ end: Int, _ lang: CLikeLanguage, into sink: inout TokenSink) {
        var lexer = CLikeLexer(code: code, end: end, language: lang)
        swap(&lexer.sink, &sink)
        lexer.run(from: start)
        swap(&lexer.sink, &sink)
    }

    @inline(__always) private func has(_ f: CLikeLanguage.Features) -> Bool {
        language.features.rawValue & f.rawValue != 0
    }

    @inline(__always) private mutating func emit(_ k: CodeTokenKind, _ s: Int, _ e: Int, _ p: Previous? = nil) -> Int {
        sink.add(k, s, e)
        previous = p ?? previous
        return e
    }

    @inline(__always) private mutating func pushString(
        _ start: Int, _ resume: Int, _ close: UInt16 = Ch.quote,
        triple: Bool = false, escapes: Bool = true, doubled: Bool = false, multiline: Bool = false,
        hashes: Int = 0, rawStart: Int = 0, rawLen: Int = -1, interp: CLikeLanguage.Interpolation = .none
    ) -> Int {
        pendingStringStart = start
        stack.append(.string(StringState(
            close: close, triple: triple, escapes: escapes, doubled: doubled, multiline: multiline,
            hashes: hashes, rawStart: rawStart, rawLen: rawLen, interp: interp
        )))
        return resume
    }

    private mutating func run(from start: Int) {
        var i = start, lineBegin = start, atLineStart = true
        if has(.shebang), code.matches("#!", at: i, end) {
            i = emit(.comment, i, code.lineEnd(from: i, end))
        }
        while i < end {
            if case .string(let state)? = stack.last {
                i = scanString(state, from: i); continue
            }
            let c = code[i]
            if c == Ch.newline {
                i += 1; lineBegin = i; atLineStart = true
                while case .code(let f)? = stack.last, f.endsAtLineEnd {
                    stack.removeLast()
                    if case .string? = stack.last {
                        stack.removeLast()
                    }
                }
                continue
            }
            guard !isBlank(c), c != Ch.cr, c != 0x0C else { i += 1; continue }
            let firstOnLine = atLineStart
            atLineStart = false
            if case .code(var frame)? = stack.last {
                if c == frame.closer, frame.depth == 0 {
                    let runEnd = frame.closeCount == 1 ? i + 1
                        : min(code.scanRun(i + 1, end, of: c), i + frame.closeCount)
                    sink.add(.punctuation, i, runEnd)
                    if runEnd - i == frame.closeCount {
                        stack.removeLast()
                    } else {
                        previous = .operand
                    }
                    i = runEnd; continue
                }
                if c == frame.opener || c == frame.closer {
                    frame.depth += c == frame.opener ? 1 : -1
                    stack[stack.count - 1] = .code(frame)
                }
            }
            i = token(at: i, c, firstOnLine: firstOnLine, lineBegin: lineBegin)
        }
    }

    // MARK: - Tokens in code

    private mutating func token(at i: Int, _ c: UInt16, firstOnLine: Bool, lineBegin: Int) -> Int {
        let next = code.unit(i + 1, end)
        let special: Int? = switch c {
        case Ch.slash: slashToken(at: i, next)
        case Ch.minus where has(.dashDashComments) && next == Ch.minus: emit(.comment, i, code.lineEnd(from: i, end))
        case Ch.hash: hashToken(at: i, next, firstOnLine: firstOnLine)
        case Ch.at: atToken(at: i, next, firstOnLine: firstOnLine)
        case Ch.dollar: dollarToken(at: i, next)
        case Ch.quote: openQuote(at: i, Ch.quote, interp: language.interpolation)
        case Ch.apostrophe: singleQuoteToken(at: i, next)
        case Ch.backtick: backtickToken(at: i)
        case Ch.equals where has(.rubyBlockComments) && i == lineBegin && code.matches("=begin", at: i, end):
            rubyBlockComment(at: i)
        case Ch.colon: colonToken(at: i, next)
        case Ch.lbracket where has(.doubleBracketAttributes) && next == Ch.lbracket:
            emit(
                .attribute,
                i,
                code.search("]]", from: i + 2, code.lineEnd(from: i, end)) ?? code.lineEnd(from: i, end),
                .start
            )
        case Ch.less where has(.phpTags) && next == Ch.question:
            phpOpenTag(at: i)
        case Ch.question where has(.phpTags) && next == Ch.greater: emit(.tag, i, i + 2, .start)
        case Ch.question where has(.sqlParameters): emit(.variable, i, i + 1, .operand)
        default: nil
        }
        if let special {
            return special
        }
        if isDigit(c) || (c == Ch.dot && !has(.noLeadingDotNumbers) && isDigit(next) && !followsOperand(i)) {
            return emit(.number, i, code.numberEnd(i, end, quoteSeparators: has(.quoteDigitSeparators)), .operand)
        }
        guard !isIdentStart(c), !(c == Ch.dollar && has(.dollarInIdentifiers)) else { return identifier(at: i) }
        return operatorOrPunctuation(at: i, c, next)
    }

    private mutating func phpOpenTag(at i: Int) -> Int {
        let extra = code.matches("php", at: i + 2, end, ignoreCase: true) ? 3
            : (code.unit(i + 2, end) == Ch.equals ? 1 : 0)
        return emit(.tag, i, i + 2 + extra, .start)
    }

    private mutating func slashToken(at i: Int, _ next: UInt16) -> Int? {
        if !has(.noSlashComments) {
            if next == Ch.slash, !has(.noSlashLineComments) {
                return emit(.comment, i, code.lineEnd(from: i, end))
            }
            if next == Ch.star {
                return emit(.comment, i, code.blockCommentEnd(i, end, nested: has(.nestedComments)))
            }
        }
        guard has(.regexLiterals), previous == .start || previous == .keyword, i >= noRegexBefore,
              let e = regexEnd(i) else { return nil }
        return emit(.string, i, e, .operand)
    }

    private mutating func rubyBlockComment(at i: Int) -> Int {
        var j = code.lineEnd(from: i, end)
        while j < end {
            let le = code.lineEnd(from: j + 1, end)
            guard !code.matches("=end", at: j + 1, le) else { return emit(.comment, i, le) }
            j = le
        }
        return emit(.comment, i, end)
    }

    private mutating func colonToken(at i: Int, _ next: UInt16) -> Int? {
        guard has(.rubySymbols) || has(.sqlParameters), isIdentStart(next),
              i == 0 || (code[i - 1] != Ch.colon && !isIdentPart(code[i - 1])) else { return nil }
        var e = code.identEnd(i + 1, end)
        if has(.rubyMethodSuffixes), e < end, code[e] == Ch.question || code[e] == Ch.bang || code[e] == Ch.equals,
           !(e + 1 < end && (code[e + 1] == Ch.equals || code[e + 1] == Ch.greater)) {
            e += 1
        }
        return emit(has(.rubySymbols) ? .constant : .variable, i, e, .operand)
    }

    private func followsOperand(_ i: Int) -> Bool {
        guard i > 0 else { return false }
        let p = code[i - 1]
        return isIdentPart(p) || p == Ch.rparen || p == Ch.rbracket || p == Ch.dot
    }

    private mutating func operatorOrPunctuation(at i: Int, _ c: UInt16, _ next: UInt16) -> Int {
        switch c {
        case Ch.lparen, Ch.lbracket, Ch.lbrace, Ch.comma, Ch.semicolon: return emit(.punctuation, i, i + 1, .start)
        case Ch.rparen, Ch.rbracket, Ch.rbrace: return emit(.punctuation, i, i + 1, .operand)
        case Ch.dot where next == Ch.dot:
            let e = code.scanRun(i + 1, end, of: Ch.dot)
            return emit(
                .operator,
                i,
                e + (code.unit(e, end) == Ch.less || code.unit(e, end) == Ch.equals ? 1 : 0),
                .start
            )
        case Ch.dot: return emit(.punctuation, i, i + 1, .member)
        case Ch.question where next == Ch.dot && !isDigit(code.unit(i + 2, end)):
            return emit(.operator, i, i + 2, .member)
        default: break
        }
        guard isOperatorUnit(c) else { return i + 1 }
        var e = i + 1
        while e < end, isOperatorUnit(code[e]), !startsCommentOrRegex(e) {
            e += 1
        }
        let arrow = has(.arrowMembers) && e - i >= 2 && code[e - 1] == Ch.greater && code[e - 2] == Ch.minus
        return emit(.operator, i, e, arrow ? .member : .start)
    }

    @inline(__always) private func isOperatorUnit(_ c: UInt16) -> Bool {
        switch c {
        case Ch.plus, Ch.minus, Ch.star, Ch.slash, Ch.percent, Ch.equals, Ch.less, Ch.greater, Ch.bang, Ch.amp,
             Ch.pipe, Ch.caret, Ch.tilde, Ch.question, Ch.colon, Ch.at: true
        default: false
        }
    }

    private func startsCommentOrRegex(_ i: Int) -> Bool {
        let c = code[i], next = code.unit(i + 1, end)
        if c == Ch.slash {
            return (!has(.noSlashComments) && (next == Ch.star || (next == Ch.slash && !has(.noSlashLineComments))))
                || has(.regexLiterals)
        }
        return (c == Ch.minus && has(.dashDashComments) && next == Ch.minus)
            || (c == Ch.question && has(.phpTags) && next == Ch.greater)
            || (c == Ch.colon && (has(.rubySymbols) || has(.sqlParameters)) && isIdentStart(next))
    }

    // MARK: - Sigils

    private mutating func hashToken(at i: Int, _ next: UInt16, firstOnLine: Bool) -> Int? {
        switch language.hash {
        case .none: return nil
        case .comment:
            if has(.phpTags), next == Ch.lbracket {
                return emit(.attribute, i, code.balancedEnd(i + 1, end, Ch.lbracket, Ch.rbracket), .start)
            }
            return emit(.comment, i, code.lineEnd(from: i, end))
        case .preprocessor:
            guard firstOnLine else { return nil }
            let nameStart = code.skipBlanks(i + 1, end), nameEnd = code.identEnd(nameStart, end)
            _ = emit(.attribute, i, nameEnd, .start)
            if code.equals(nameStart, nameEnd, "include") || code.equals(nameStart, nameEnd, "import") {
                let open = code.skipBlanks(nameEnd, end)
                if code.unit(open, end) == Ch.less {
                    let close = code.scan(open + 1, end) { $0 != Ch.greater && $0 != Ch.newline }
                    return emit(.string, open, code.unit(close, end) == Ch.greater ? close + 1 : close)
                }
            }
            return nameEnd
        case .swift:
            let j = code.scanRun(i, end, of: Ch.hash)
            if code.unit(j, end) == Ch.quote {
                let t = code.matches("\"\"\"", at: j, end)
                return pushString(i, j + (t ? 3 : 1), triple: t, multiline: t, hashes: j - i, interp: .swift)
            }
            return isIdentStart(next) ? emit(.attribute, i, code.identEnd(i + 1, end), .start) : j
        case .rustAttribute:
            let open = next == Ch.bang ? i + 2 : i + 1
            guard code.unit(open, end) == Ch.lbracket else { return nil }
            return emit(.attribute, i, code.balancedEnd(open, end, Ch.lbracket, Ch.rbracket), .start)
        case .privateName:
            return isIdentStart(next) ? emit(.property, i, code.identEnd(i + 1, end), .operand) : nil
        }
    }

    private mutating func atToken(at i: Int, _ next: UInt16, firstOnLine: Bool) -> Int? {
        if has(.objcAt) {
            guard next != Ch.quote else { return pushString(i, i + 2) }
            if isIdentStart(next) {
                let e = code.identEnd(i + 1, end)
                if CLikeLanguages.objcAtKeywords.role(code, i + 1, e) != nil {
                    return emit(.keyword, i, e, .keyword)
                }
            }
            return emit(.punctuation, i, i + 1, .start)
        }
        if has(.csharpStrings) {
            let interp = next == Ch.dollar, q = interp ? i + 2 : i + 1
            guard code.unit(q, end) == Ch.quote else { return nil }
            return pushString(i, q + 1, escapes: false, doubled: true, multiline: true, interp: interp ? .brace : .none)
        }
        if has(.rubySigils) {
            let s = next == Ch.at ? i + 2 : i + 1
            return isIdentStart(code.unit(s, end)) ? emit(.variable, i, code.identEnd(s, end), .operand) : nil
        }
        if has(.sqlParameters), isIdentStart(next) {
            return emit(.variable, i, code.identEnd(i + 1, end), .operand)
        }
        if has(.atAttributes), isIdentStart(next), firstOnLine || !has(.atAttributesLineStart) {
            var e = code.identEnd(i + 1, end)
            while e + 1 < end, code[e] == Ch.dot, isIdentStart(code[e + 1]) {
                e = code.identEnd(e + 1, end)
            }
            return emit(.attribute, i, e, .start)
        }
        return nil
    }

    private mutating func dollarToken(at i: Int, _ next: UInt16) -> Int? {
        if has(.csharpStrings) {
            var j = code.scanRun(i + 1, end, of: Ch.dollar)
            let dollars = j - i, v = dollars == 1 && code.unit(j, end) == Ch.at
            j += v ? 1 : 0
            if code.unit(j, end) == Ch.quote {
                if !v, code.matches("\"\"\"", at: j, end) {
                    return pushString(
                        i,
                        j + 3,
                        triple: true,
                        escapes: false,
                        multiline: true,
                        interp: .rawBrace(dollars)
                    )
                }
                if dollars == 1 {
                    return pushString(i, j + 1, escapes: !v, doubled: v, multiline: v, interp: .brace)
                }
            }
            return dollars > 1 ? j : nil
        }
        guard isIdentStart(next) || isDigit(next) else { return nil }
        let isVar = ((has(.dollarVariables) || has(.rubySigils)) && isIdentStart(next))
            || has(.swiftDollar)
            || (has(.sqlParameters) && isDigit(next))
        return isVar ? emit(.variable, i, code.identEnd(i + 1, end), .operand) : nil
    }

    // MARK: - Strings

    private mutating func openQuote(at i: Int, _ q: UInt16, interp: CLikeLanguage.Interpolation) -> Int {
        if has(.tripleQuotes), code.matches(q == Ch.quote ? "\"\"\"" : "'''", at: i, end) {
            return pushString(
                i,
                i + 3,
                q,
                triple: true,
                escapes: !has(.noTripleQuoteEscapes),
                multiline: true,
                interp: interp
            )
        }
        let d = has(.doubledQuoteEscapes)
        return pushString(i, i + 1, q, escapes: !d, doubled: d, multiline: has(.multilineDoubleQuotes), interp: interp)
    }

    private mutating func singleQuoteToken(at i: Int, _ next: UInt16) -> Int? {
        switch language.singleQuote {
        case .none: return nil
        case .string: return openQuote(at: i, Ch.apostrophe, interp: .none)
        case .character: return emit(.string, i, code.quotedEnd(i, end, stopAtCR: true), .operand)
        case .characterOrLifetime:
            guard next != Ch.backslash else { return emit(.string, i, code.quotedEnd(i, end, stopAtCR: true), .operand) }
            if i + 1 < end, next != Ch.newline {
                let w = UTF16.isLeadSurrogate(next) && i + 2 < end ? 2 : 1
                if code.unit(i + 1 + w, end) == Ch.apostrophe {
                    return emit(.string, i, i + 2 + w, .operand)
                }
            }
            if isIdentStart(next) {
                return emit(.variable, i, code.identEnd(i + 1, end), .operand)
            }
            return emit(.punctuation, i, i + 1)
        }
    }

    private mutating func backtickToken(at i: Int) -> Int? {
        switch language.backtick {
        case .none: return nil
        case .template: return pushString(i, i + 1, Ch.backtick, multiline: true, interp: .dollarBrace)
        case .rawString: return pushString(i, i + 1, Ch.backtick, escapes: false, multiline: true)
        case .command: return pushString(i, i + 1, Ch.backtick, multiline: true, interp: .ruby)
        case .identifier:
            let j = code.scan(i + 1, end) { $0 != Ch.backtick && $0 != Ch.newline }
            previous = .operand
            return code.unit(j, end) == Ch.backtick ? j + 1 : j
        }
    }

    private mutating func scanString(_ state: StringState, from start: Int) -> Int {
        var segment = pendingStringStart ?? start, i = start
        pendingStringStart = nil
        while i < end {
            let c = code[i]
            guard state.multiline || c != Ch.newline else { stack.removeLast(); return emit(
                .string,
                segment,
                i,
                .operand
            ) }
            if c == Ch.backslash, state.escapes {
                var j = i + 1
                if state.hashes > 0, state.interp == .swift {
                    let h = min(code.scanRun(j, end, of: Ch.hash), j + state.hashes)
                    guard h - j == state.hashes else { i += 1; continue }
                    j = h
                }
                guard state.interp != .swift || code.unit(j, end) != Ch.lparen else {
                    return openInterpolation(segment, i, j + 1 - i, Ch.rparen, Ch.lparen, state)
                }
                i = min(j + 1, end); continue
            }
            if state.rawLen >= 0 {
                if c == Ch.rparen, i + 1 + state.rawLen < end, code[i + 1 + state.rawLen] == Ch.quote,
                   code.equalSlice(state.rawStart, i + 1, count: state.rawLen) {
                    stack.removeLast()
                    return emit(.string, segment, i + 2 + state.rawLen, .operand)
                }
                i += 1; continue
            }
            if c == state.close {
                var e = i + 1
                if state.triple {
                    e = code.scanRun(e, end, of: c)
                    guard e - i >= 3 else { i = e; continue }
                } else if state.doubled, code.unit(e, end) == c {
                    i = e + 1; continue
                }
                if state.hashes > 0 {
                    let h = min(code.scanRun(e, end, of: Ch.hash), e + state.hashes)
                    guard h - e == state.hashes else { i = h; continue }
                    e = h
                }
                stack.removeLast()
                return emit(.string, segment, e, .operand)
            }
            let next = code.unit(i + 1, end)
            switch state.interp {
            case .dollarBrace where c == Ch.dollar && next == Ch.lbrace,
                 .ruby where c == Ch.hash && next == Ch.lbrace,
                 .kotlin where c == Ch.dollar && next == Ch.lbrace,
                 .php where c == Ch.dollar && next == Ch.lbrace:
                return openInterpolation(segment, i, 2, Ch.rbrace, Ch.lbrace, state)
            case .kotlin where c == Ch.dollar && isIdentStart(next),
                 .php where c == Ch.dollar && isIdentStart(next):
                sink.add(.string, segment, i)
                segment = sink.emit(.variable, i, code.identEnd(i + 1, end))
                i = segment; continue
            case .php where c == Ch.lbrace && next == Ch.dollar:
                return openInterpolation(segment, i, 1, Ch.rbrace, Ch.lbrace, state)
            case .brace where c == Ch.lbrace || c == Ch.rbrace:
                guard next != c else { i += 2; continue }
                guard c != Ch.lbrace else { return openInterpolation(segment, i, 1, Ch.rbrace, Ch.lbrace, state) }
            case .rawBrace(let count) where c == Ch.lbrace:
                let e = code.scanRun(i + 1, end, of: Ch.lbrace)
                guard e - i < count else {
                    return openInterpolation(segment, e - count, count, Ch.rbrace, Ch.lbrace, closeCount: count, state)
                }
                i = e; continue
            default: break
            }
            i += 1
        }
        return emit(.string, segment, end, .operand)
    }

    private mutating func openInterpolation(
        _ seg: Int, _ i: Int, _ len: Int, _ closer: UInt16, _ opener: UInt16, closeCount: Int = 1, _ s: StringState
    ) -> Int {
        sink.add(.string, seg, i)
        stack.append(.code(CodeFrame(
            closer: closer,
            opener: opener,
            closeCount: closeCount,
            depth: 0,
            endsAtLineEnd: !s.multiline
        )))
        return emit(.punctuation, i, i + len, .start)
    }

    private mutating func prefixedString(_ start: Int, _ quote: Int) -> Int? {
        let len = quote - start, q = code[quote]
        guard len <= 3 else { return nil }
        switch language.stringPrefixes {
        case .none: return nil
        case .python:
            guard q == Ch.quote || q == Ch.apostrophe, len <= 2 else { return nil }
            var fmt = false
            for k in start..<quote {
                switch lowercased(code[k]) {
                case 0x66: fmt = true
                case 0x72, 0x62, 0x75: break
                default: return nil
                }
            }
            let t = code.matches(q == Ch.quote ? "\"\"\"" : "'''", at: quote, end)
            return pushString(start, quote + (t ? 3 : 1), q, triple: t, multiline: t, interp: fmt ? .brace : .none)
        case .rust:
            guard len <= 2 else { return nil }
            var raw = false
            for k in start..<quote {
                if code[k] == 0x72 {
                    raw = true
                } else if code[k] != 0x62, code[k] != 0x63 {
                    return nil
                }
            }
            if q == Ch.apostrophe {
                guard code.equals(start, quote, "b") else { return nil }
                return emit(.string, start, code.quotedEnd(quote, end, stopAtCR: true), .operand)
            }
            let j = raw ? code.scanRun(quote, end, of: Ch.hash) : quote
            guard code.unit(j, end) == Ch.quote else { return nil }
            return pushString(start, j + 1, escapes: !raw, multiline: true, hashes: j - quote)
        case .cpp, .c:
            guard q == Ch.quote || q == Ch.apostrophe else { return nil }
            let raw = language.stringPrefixes == .cpp && q == Ch.quote && code[quote - 1] == 0x52
            let base = raw ? quote - 1 : quote
            guard base == start || code.equals(start, base, "L") || code.equals(start, base, "u")
                || code.equals(start, base, "U") || code.equals(start, base, "u8") else { return nil }
            guard q != Ch.apostrophe else { return emit(
                .string,
                start,
                code.quotedEnd(quote, end, stopAtCR: true),
                .operand
            ) }
            if raw {
                let j = code.scan(quote + 1, min(quote + 18, end)) { $0 != Ch.lparen && $0 != Ch.quote && !isSpace($0) }
                if code.unit(j, end) == Ch.lparen {
                    return pushString(
                        start,
                        j + 1,
                        escapes: false,
                        multiline: true,
                        rawStart: quote + 1,
                        rawLen: j - quote - 1
                    )
                }
            }
            return pushString(start, quote + 1)
        }
    }

    // MARK: - Regex literals & Names

    private mutating func regexEnd(_ i: Int) -> Int? {
        var j = i + 1, inClass = false
        guard j < end, !isBlank(code[j]) else { return nil }
        while j < end, !isLineEnd(code[j]) {
            let c = code[j]
            guard c != Ch.backslash else { j = code.escapeEnd(j, end, stopAtLineEnd: true); continue }
            if c == Ch.lbracket {
                inClass = true
            } else if c == Ch.rbracket {
                inClass = false
            } else if c == Ch.slash, !inClass {
                return code.scan(j + 1, end, while: isLetter)
            }
            j += 1
        }
        noRegexBefore = code.lineEnd(from: i, end)
        return nil
    }

    private mutating func identifier(at s: Int) -> Int {
        var e = has(.dollarInIdentifiers)
            ? code.scan(s + 1, end) { isIdentPart($0) || $0 == Ch.dollar }
            : code.identEnd(s, end)
        if has(.rubyMethodSuffixes), e < end, code[e] == Ch.question || code[e] == Ch.bang,
           !(e + 1 < end && (code[e + 1] == Ch.equals || code[e + 1] == Ch.colon || isIdentPart(code[e + 1]))) {
            e += 1
        }
        let next = code.unit(e, end)
        if language.stringPrefixes != .none, next == Ch.quote || next == Ch.apostrophe || next == Ch.hash,
           let resume = prefixedString(s, e) {
            return resume
        }
        let isMacro = has(.bangMacros) && next == Ch.bang && code.unit(e + 1, end) != Ch.equals
        let after = has(.adjacentCallOnly) ? next : code.unit(code.skipBlanks(e, end), end)
        if previous == .member {
            return isMacro
                ? emit(.function, s, e + 1, .operand)
                : emit(after == Ch.lparen ? .function : .property, s, e, .operand)
        }
        if let role = language.words.role(code, s, e) {
            let nextPrev: Previous = role == .keyword ? .keyword : role == .functionKeyword ? .functionKeyword
                : role == .typeKeyword ? .typeKeyword : .operand
            return emit(role.kind, s, e, nextPrev)
        }
        guard previous != .functionKeyword else {
            return emit(next == Ch.dot ? .type : .function, s, e, next == Ch.dot ? .functionKeyword : .operand)
        }
        guard previous != .typeKeyword else { return emit(.type, s, e, .operand) }
        previous = .operand
        guard !isMacro else { return emit(.function, s, e + 1) }
        if next == Ch.colon, code.unit(e + 1, end) != Ch.colon, has(.colonProperties) || has(.objcSelectors) {
            return emit(has(.colonProperties) ? .property : .function, s, e)
        }
        let capTypes = !has(.noCapitalizedTypes)
        let capitalized = capTypes && isUpper(code[s]) && (s + 1..<e).contains { isLower(code[$0]) }
        let kind: CodeTokenKind? = if after == Ch.lparen {
            capitalized && !has(.noCapitalizedCallAsType) ? .type : .function
        } else if !has(.noAllCapsConstants), e - s >= 2, code[s] != Ch.underscore,
                  (s..<e).allSatisfy({ isUpper(code[$0]) || isDigit(code[$0]) || code[$0] == Ch.underscore }),
                  (s..<e).contains(where: { isUpper(code[$0]) }) {
            .constant
        } else if (has(.underscoreTTypes) && e - s > 2 && code[e - 2] == Ch.underscore && code[e - 1] == 0x74)
            || capitalized || (capTypes && e - s == 1 && isUpper(code[s])) {
            .type
        } else {
            nil
        }
        if let kind {
            sink.add(kind, s, e)
        }
        return e
    }
}
