/// POSIX shell, bash and zsh; also drives the shell portions of Dockerfiles and Makefile recipes.
struct ShellLexer {
    enum DockerInstruction { case from, healthcheck, other }
    enum Position { case command, argument, assignments, assignmentValue, header }
    struct Options { var makeVariables = false, docker = false; var dockerInstruction: DockerInstruction = .other }
    private enum Frame { case code(closer: UInt16, depth: Int), doubleQuote }
    private struct Heredoc { var start, len: Int; var stripTabs, interpolates: Bool }

    private let code: CodeUnits
    private let end: Int
    private let options: Options
    var position: Position
    private var stack: [Frame] = []
    private var pending: [Heredoc] = []
    private var pendingStringStart: Int?
    private var functionNameNext = false, inCaseHeader = false, casePattern = false
    private var caseDepth = 0

    static let words = WordTable([
        .keyword: "if then else elif fi while until do done esac time coproc",
        .functionKeyword: "function",
        .typeKeyword: "for select case",
        .type: "local export readonly declare typeset",
        .constant: "return break continue in",
    ])

    @discardableResult static func lex(
        _ code: CodeUnits, _ start: Int, _ end: Int, options: Options = Options(),
        position: Position = .command, stopAtLineEnd: Bool = false, into sink: inout TokenSink
    ) -> Int {
        var lexer = ShellLexer(code: code, end: end, options: options, position: position)
        return lexer.run(from: start, stopAtLineEnd: stopAtLineEnd, into: &sink)
    }

    private mutating func run(from start: Int, stopAtLineEnd: Bool, into sink: inout TokenSink) -> Int {
        var i = start, atLineStart = true, lineIsComment = false, continued = false
        while i < end {
            if case .doubleQuote? = stack.last {
                i = doubleQuoted(from: i, &sink); continue
            }
            let c = code[i]
            if c == Ch.newline {
                let next = pending.isEmpty ? i + 1 : heredocBodies(from: i + 1, &sink)
                if stack.isEmpty, stopAtLineEnd {
                    guard options.docker, lineIsComment, continued else { return next }
                } else {
                    continued = false
                }
                (position, functionNameNext, atLineStart, lineIsComment, i) = (.command, false, true, false, next)
                continue
            }
            guard !isBlank(c), c != Ch.cr else {
                position = position == .assignmentValue ? .command : position
                i += 1; continue
            }
            if atLineStart {
                (atLineStart, lineIsComment) = (false, c == Ch.hash)
            }
            let next = code.unit(i + 1, end)
            switch c {
            case Ch.backslash where next == Ch.newline || (next == Ch.cr && code.unit(i + 2, end) == Ch.newline):
                i += next == Ch.cr ? 3 : 2; (continued, atLineStart) = (true, true)
            case Ch.hash: i = sink.emit(.comment, i, code.lineEnd(from: i, end))
            case Ch.apostrophe:
                argumentSeen()
                i = sink.emit(.string, i, code.quotedEnd(i, end, escapes: false, multiline: true))
            case Ch.quote:
                pendingStringStart = i; stack.append(.doubleQuote); argumentSeen(); i += 1
            case Ch.dollar: i = dollar(at: i, &sink)
            case Ch.backtick:
                if case .code(Ch.backtick, _)? = stack.last {
                    stack.removeLast(); position = .argument
                } else {
                    stack.append(.code(closer: Ch.backtick, depth: 0)); position = .command
                }
                i = sink.emit(.punctuation, i, i + 1)
            case Ch.semicolon, Ch.amp, Ch.pipe:
                var e = code.scan(i + 1, end) { $0 == Ch.semicolon || $0 == Ch.amp || $0 == Ch.pipe }
                e += code.unit(e, end) == Ch.greater ? 1 : 0
                if caseDepth > 0, c == Ch.semicolon, e - i >= 2,
                   code[i + 1] == Ch.semicolon || code[i + 1] == Ch.amp {
                    casePattern = true
                }
                (position, functionNameNext) = (.command, false)
                i = sink.emit(.operator, i, e)
            case Ch.less, Ch.greater: i = redirection(at: i, &sink)
            case Ch.lparen:
                if case .code(Ch.rparen, let d)? = stack.last {
                    stack[stack.count - 1] = .code(closer: Ch.rparen, depth: d + 1)
                }
                position = .command; i = sink.emit(.punctuation, i, i + 1)
            case Ch.rparen:
                if case .code(Ch.rparen, let d)? = stack.last {
                    if d == 0 {
                        stack.removeLast(); position = .argument
                    } else {
                        stack[stack.count - 1] = .code(closer: Ch.rparen, depth: d - 1); position = .command
                    }
                } else {
                    (casePattern, position) = (false, .command)
                }
                i = sink.emit(.punctuation, i, i + 1)
            case Ch.lbrace where isWordEnd(i + 1), Ch.rbrace where isWordEnd(i + 1):
                position = .command; i = sink.emit(.punctuation, i, i + 1)
            case Ch.lbracket where isWordEnd(i + 1) || (next == c && isWordEnd(i + 2)),
                 Ch.rbracket where isWordEnd(i + 1) || (next == c && isWordEnd(i + 2)):
                argumentSeen(); i = sink.emit(.punctuation, i, next == c ? i + 2 : i + 1)
            default: i = word(at: i, &sink)
            }
        }
        return end
    }

    private func isWordEnd(_ i: Int) -> Bool {
        guard i < end else { return true }
        let c = code[i]
        return isBlank(c) || isLineEnd(c) || c == Ch.semicolon || c == Ch.amp || c == Ch.pipe
    }

    @inline(__always) private func isWordUnit(_ c: UInt16) -> Bool {
        switch c {
        case Ch.space, Ch.tab, Ch.newline, Ch.cr, Ch.semicolon, Ch.amp, Ch.pipe, Ch.less, Ch.greater,
             Ch.lparen, Ch.rparen, Ch.apostrophe, Ch.quote, Ch.backtick, Ch.dollar: false
        default: true
        }
    }

    @inline(__always) private mutating func argumentSeen() {
        position = position == .command ? .argument : position
    }

    @inline(__always) private func isNameStart(_ c: UInt16) -> Bool {
        isLetter(c) || c == Ch.underscore
    }

    // MARK: - Words

    private mutating func word(at s: Int, _ sink: inout TokenSink) -> Int {
        var e = s, equals = -1
        while e < end, isWordUnit(code[e]) {
            guard code[e] != Ch.backslash else { e = code.escapeEnd(e, end); continue }
            if code[e] == Ch.equals, equals < 0 {
                equals = e
            }
            e += 1
        }
        guard e > s else { return s + 1 }
        if position == .command || position == .assignments, equals > s, isName(s, equals) {
            sink.add(.variable, s, equals)
            position = position == .assignments ? .assignments : .assignmentValue
            return sink.emit(.operator, equals, equals + 1)
        }
        switch position {
        case .command:
            guard !functionNameNext else {
                (functionNameNext, position) = (false, .argument); return sink.emit(.function, s, e)
            }
            guard !casePattern || code.equals(s, e, "esac") else { return e }
            if let role = Self.words.role(code, s, e) {
                sink.add(.keyword, s, e)
                if code.equals(s, e, "case") {
                    caseDepth += 1; inCaseHeader = true
                } else if code.equals(s, e, "esac") {
                    caseDepth = max(0, caseDepth - 1); casePattern = false
                }
                switch role {
                case .functionKeyword: functionNameNext = true
                case .typeKeyword: position = .header
                case .type: position = .assignments
                case .constant: position = .argument
                case .keyword, .function: break
                }
                return e
            }
            guard code[s] != Ch.minus, code[s] != Ch.bang else { return e }
            position = .argument; return sink.emit(.function, s, e)
        case .header:
            if code.equals(s, e, "in") {
                sink.add(.keyword, s, e)
                (inCaseHeader, casePattern, position) = inCaseHeader
                    ? (false, true, .command) : (false, casePattern, .argument)
            } else if code.equals(s, e, "do") {
                position = .command; sink.add(.keyword, s, e)
            }
        case .argument, .assignments, .assignmentValue:
            if code.scan(s, e, while: isDigit) == e {
                sink.add(.number, s, e)
            } else if options.dockerInstruction == .from, code.equalsIgnoringCase(s, e, "as") {
                sink.add(.keyword, s, e)
            } else if options.dockerInstruction == .healthcheck,
                      code.equalsIgnoringCase(s, e, "cmd") || code.equalsIgnoringCase(s, e, "none") {
                position = .command; sink.add(.keyword, s, e)
            }
        }
        return e
    }

    private func isName(_ s: Int, _ e: Int) -> Bool {
        guard isNameStart(code[s]) else { return false }
        return (s..<e).allSatisfy { k in
            let c = code[k]
            return isAlnum(c) || c == Ch.underscore || (options.docker && (c == Ch.dot || c == Ch.minus))
                || (c == Ch.plus && k == e - 1)
        }
    }

    // MARK: - Quoting and expansions

    private mutating func doubleQuoted(from start: Int, _ sink: inout TokenSink) -> Int {
        var segment = pendingStringStart ?? start, j = start
        pendingStringStart = nil
        while j < end {
            let c = code[j]
            guard c != Ch.quote else { stack.removeLast(); return sink.emit(.string, segment, j + 1) }
            guard c != Ch.backslash else { j = code.escapeEnd(j, end); continue }
            if c == Ch.backtick {
                sink.add(.string, segment, j)
                stack.append(.code(closer: Ch.backtick, depth: 0)); position = .command
                return sink.emit(.punctuation, j, j + 1)
            }
            if c == Ch.dollar, j + 1 < end {
                let n = code[j + 1]
                if n == Ch.lparen, !options.makeVariables {
                    sink.add(.string, segment, j); return substitution(at: j, &sink)
                }
                if n == Ch.lbrace || n == Ch.lparen || isNameStart(n) || isDigit(n) || isSpecialParam(n) {
                    sink.add(.string, segment, j)
                    let e = options.makeVariables
                        ? MakefileLexer.expansion(code, j, end, &sink)
                        : parameter(at: j, &sink)
                    (segment, j) = (e, e); continue
                }
            }
            j += 1
        }
        return sink.emit(.string, segment, end)
    }

    @inline(__always) private func isSpecialParam(_ c: UInt16) -> Bool {
        switch c {
        case Ch.at, Ch.star, Ch.hash, Ch.question, Ch.dollar, Ch.bang, Ch.minus: true
        default: false
        }
    }

    private mutating func dollar(at i: Int, _ sink: inout TokenSink) -> Int {
        argumentSeen()
        guard i + 1 < end else { return i + 1 }
        let n = code[i + 1]
        if options.makeVariables,
           n == Ch.lparen || n == Ch.lbrace || n == Ch.dollar || isNameStart(n) || MakefileLexer.isSpecial(n) {
            return MakefileLexer.expansion(code, i, end, &sink)
        }
        switch n {
        case Ch.lparen: return substitution(at: i, &sink)
        case Ch.apostrophe: return sink.emit(.string, i, code.quotedEnd(i + 1, end, escapes: true, multiline: true))
        case Ch.quote: pendingStringStart = i; stack.append(.doubleQuote); return i + 2
        default: return parameter(at: i, &sink)
        }
    }

    private mutating func substitution(at i: Int, _ sink: inout TokenSink) -> Int {
        let arith = code.unit(i + 2, end) == Ch.lparen
        stack.append(.code(closer: Ch.rparen, depth: arith ? 1 : 0))
        position = arith ? .argument : .command
        return sink.emit(.punctuation, i, i + (arith ? 3 : 2))
    }

    private func parameter(at i: Int, _ sink: inout TokenSink) -> Int {
        guard let e = parameterEnd(at: i) else { return i + 1 }
        return sink.emit(.variable, i, e)
    }

    private func parameterEnd(at i: Int) -> Int? {
        let n = code.unit(i + 1, end)
        guard n != Ch.lbrace else { return code.balancedEnd(i + 1, end, Ch.lbrace, Ch.rbrace) }
        guard !isNameStart(n) else { return code.scan(i + 2, end) { isAlnum($0) || $0 == Ch.underscore } }
        return isDigit(n) || isSpecialParam(n) ? i + 2 : nil
    }

    // MARK: - Redirections and here-docs

    private mutating func redirection(at i: Int, _ sink: inout TokenSink) -> Int {
        guard code[i] == Ch.less, code.unit(i + 1, end) == Ch.less else {
            let e = code.scan(i + 1, end) { $0 == Ch.less || $0 == Ch.greater || $0 == Ch.amp || $0 == Ch.pipe }
            return sink.emit(.operator, i, e)
        }
        guard code.unit(i + 2, end) != Ch.less else { return sink.emit(.operator, i, i + 3) }
        let stripTabs = code.unit(i + 2, end) == Ch.minus
        let s = code.skipBlanks(sink.emit(.operator, i, i + (stripTabs ? 3 : 2)), end)
        guard s < end else { return s }
        var e = s, dStart = s, dLen = 0, interp = true
        if code[s] == Ch.apostrophe || code[s] == Ch.quote {
            let q = code[s]
            e = code.scan(s + 1, end) { $0 != q && $0 != Ch.newline }
            (dStart, dLen, interp) = (s + 1, e - s - 1, false)
            e += code.unit(e, end) == q ? 1 : 0
        } else {
            if code[s] == Ch.backslash {
                (interp, dStart, e) = (false, s + 1, s + 1)
            }
            e = code.scan(e, end) { isWordUnit($0) && $0 != Ch.backslash }
            dLen = e - dStart
        }
        if dLen > 0 {
            sink.add(.keyword, s, e)
            pending.append(Heredoc(start: dStart, len: dLen, stripTabs: stripTabs, interpolates: interp))
        }
        return e
    }

    private mutating func heredocBodies(from start: Int, _ sink: inout TokenSink) -> Int {
        var j = start
        let docs = pending
        pending.removeAll()
        for doc in docs {
            while j < end {
                let (ce, next) = code.nextLine(from: j, end)
                let k = doc.stripTabs ? code.scanRun(j, ce, of: Ch.tab) : j
                j = next
                if ce - k == doc.len, code.equalSlice(k, doc.start, count: doc.len) {
                    sink.add(.keyword, k, ce); break
                }
                if doc.interpolates {
                    interpolatedLine(k, ce, &sink)
                } else {
                    sink.add(.string, k, ce)
                }
            }
        }
        return j
    }

    private func interpolatedLine(_ s: Int, _ e: Int, _ sink: inout TokenSink) {
        var segment = s, j = s
        while j < e {
            guard code[j] != Ch.backslash else { j = min(code.escapeEnd(j, end), e); continue }
            if code[j] == Ch.dollar, j + 1 < e {
                let n = code[j + 1]
                let v = n == Ch.lparen ? min(code.scan(j + 2, e) { $0 != Ch.rparen } + 1, e)
                    : (!options.makeVariables && (n == Ch.lbrace || isNameStart(n) || isDigit(n) || isSpecialParam(n))
                        ? (parameterEnd(at: j) ?? -1) : -1)
                if v > j {
                    sink.add(.string, segment, j)
                    segment = sink.emit(.variable, j, min(v, e))
                    j = segment; continue
                }
            }
            j += 1
        }
        sink.add(.string, segment, e)
    }
}
