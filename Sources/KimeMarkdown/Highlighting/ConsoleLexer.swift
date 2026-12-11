/// Terminal sessions: `$` / `%` prompts (and `>` after `\` continuations) are shell commands; output stays plain.
enum ConsoleLexer {
    static func lex(_ code: CodeUnits, _ start: Int, _ end: Int, into sink: inout TokenSink) {
        var i = start, continuation = false
        while i < end {
            let (contentEnd, next) = code.nextLine(from: i, end)
            let c = code.unit(i, contentEnd)
            if c == Ch.dollar || c == Ch.percent || (continuation && c == Ch.greater),
               i + 1 == contentEnd || isBlank(code[i + 1]) {
                sink.add(.punctuation, i, i + 1)
                ShellLexer.lex(code, i + 1, contentEnd, into: &sink)
                let last = code.trimmedEnd(i, contentEnd)
                continuation = last > i && code[last - 1] == Ch.backslash
            } else {
                continuation = false
            }
            i = next
        }
    }
}
