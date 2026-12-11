/// Dockerfiles: instructions, comments, JSON exec arrays, and shell arguments/continuations.
enum DockerfileLexer {
    private static let instructions = WordTable(caseInsensitive: true, [
        .keyword: "maintainer expose add copy volume user workdir onbuild stopsignal",
        .function: "run cmd entrypoint shell",
        .type: "env arg label",
        .typeKeyword: "from",
        .constant: "healthcheck",
    ])

    static func lex(_ code: CodeUnits, _ start: Int, _ end: Int, into sink: inout TokenSink) {
        var i = start
        while i < end {
            let (contentEnd, next) = code.nextLine(from: i, end)
            let q = code.skipBlanks(i, contentEnd)
            guard q < contentEnd else { i = next; continue }
            if code[q] == Ch.hash {
                sink.add(.comment, q, contentEnd); i = next; continue
            }
            var options = ShellLexer.Options(docker: true), position = ShellLexer.Position.argument, rest = q
            var match = instruction(code, q, contentEnd)
            if let (r, _) = match, code.equalsIgnoringCase(r.lowerBound, r.upperBound, "onbuild") {
                rest = sink.emit(.keyword, r.lowerBound, r.upperBound)
                match = instruction(code, code.skipBlanks(rest, contentEnd), contentEnd)
            }
            if let (r, role) = match {
                rest = sink.emit(.keyword, r.lowerBound, r.upperBound)
                switch role {
                case .function: position = .command
                case .type: position = .assignments
                case .typeKeyword: options.dockerInstruction = .from
                case .constant: options.dockerInstruction = .healthcheck
                case .keyword, .functionKeyword: break
                }
            }
            let arg = code.skipBlanks(rest, contentEnd)
            if match != nil, code.unit(arg, contentEnd) == Ch.lbracket {
                JSONLexer.lex(code, arg, contentEnd, into: &sink); i = next; continue
            }
            i = ShellLexer.lex(code, rest, end, options: options, position: position, stopAtLineEnd: true, into: &sink)
        }
    }

    private static func instruction(_ code: CodeUnits, _ q: Int, _ end: Int) -> (Range<Int>, WordTable.Role)? {
        let w = code.scan(q, end, while: isLetter)
        guard w > q, w == end || isBlank(code[w]), let role = instructions.role(code, q, w) else { return nil }
        return (q..<w, role)
    }
}
