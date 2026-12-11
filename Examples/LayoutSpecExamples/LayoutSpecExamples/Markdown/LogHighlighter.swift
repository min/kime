import Kime

/// Colours `log` code blocks by level and returns `nil` for every other language, so that a highlighter
/// chained after it (`fallingBack(to:)`) handles them.
struct LogHighlighter: CodeHighlighter {
    func tokens(code: String, language: String?) -> [CodeToken]? {
        guard language == "log" else { return nil }
        var tokens: [CodeToken] = []
        var offset = 0
        for line in code.split(separator: "\n", omittingEmptySubsequences: false) {
            let level = line.prefix { !$0.isWhitespace }
            let kind: CodeTokenKind? = switch level {
            case "ERROR": .deleted
            case "WARN": .attribute
            case "INFO": .comment
            default: nil
            }
            if let kind {
                let levelLength = level.utf16.count
                tokens.append(CodeToken(kind: kind, range: offset..<offset + levelLength))
                // Digits in the message, to show a second token kind on the line.
                var index = offset + levelLength
                for unit in line.utf16.dropFirst(levelLength) {
                    if (48...57).contains(unit) {
                        tokens.append(CodeToken(kind: .number, range: index..<index + 1))
                    }
                    index += 1
                }
            }
            offset += line.utf16.count + 1 // the newline
        }
        return tokens
    }
}
