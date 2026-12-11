/// Unified and normal diffs: added/removed lines, file headers, hunk headers, normal-diff commands, and notes.
enum DiffLexer {
    private static let headers: [StaticString] = [
        "diff ", "index ", "--- ", "+++ ", "new file", "deleted file", "similarity", "dissimilarity", "rename ",
        "old mode", "new mode", "copy from", "copy to", "Binary files", "Only in ", "From ", "Index: ", "====",
    ]

    static func lex(_ code: CodeUnits, _ start: Int, _ end: Int, into sink: inout TokenSink) {
        var oldLeft = 0, newLeft = 0, countsUnknown = false, i = start
        while i < end {
            let (e, next) = code.nextLine(from: i, end)
            defer { i = next }
            if code.matches("@@", at: i, e) {
                let headerEnd = code.search("@@", from: i + 2, e) ?? e
                sink.add(.attribute, i, headerEnd)
                if let (old, new) = hunkCounts(code, i + 2, headerEnd) {
                    (oldLeft, newLeft, countsUnknown) = (old, new, false)
                } else {
                    countsUnknown = true
                }
                continue
            }
            if countsUnknown || oldLeft > 0 || newLeft > 0 {
                switch e > i ? code[i] : Ch.space {
                case Ch.plus: sink.add(.inserted, i, e); newLeft -= 1; continue
                case Ch.minus: sink.add(.deleted, i, e); oldLeft -= 1; continue
                case Ch.space, Ch.tab: oldLeft -= 1; newLeft -= 1; continue
                case Ch.backslash: sink.add(.comment, i, e); continue
                default: (oldLeft, newLeft, countsUnknown) = (0, 0, false)
                }
            }
            guard e > i else { continue }
            if headers.contains(where: { code.matches($0, at: i, e) }) {
                sink.add(.keyword, i, e); continue
            }
            switch code[i] {
            case Ch.plus, Ch.greater: sink.add(.inserted, i, e)
            case Ch.minus, Ch.less: sink.add(.deleted, i, e)
            case Ch.backslash: sink.add(.comment, i, e)
            default: if isNormalCommand(code, i, e) {
                    sink.add(.attribute, i, e)
                }
            }
        }
    }

    private static func hunkCounts(_ code: CodeUnits, _ s: Int, _ e: Int) -> (Int, Int)? {
        var k = code.skipBlanks(s, e)
        func readInt() -> Int? {
            var value = 0, digits = 0
            while k < e, isDigit(code[k]), digits < 9 {
                value = value * 10 + Int(code[k] - Ch.zero)
                k += 1
                digits += 1
            }
            return digits > 0 ? value : nil
        }
        func range(_ sign: UInt16) -> Int? {
            guard code.unit(k, e) == sign else { return nil }
            k += 1
            guard readInt() != nil else { return nil }
            var count = 1
            if code.unit(k, e) == Ch.comma {
                k += 1
                guard let parsed = readInt() else { return nil }
                count = parsed
            }
            k = code.skipBlanks(k, e)
            return count
        }
        guard let old = range(Ch.minus), let new = range(Ch.plus) else { return nil }
        return (old, new)
    }

    private static func isNormalCommand(_ code: CodeUnits, _ s: Int, _ e: Int) -> Bool {
        var k = s
        func readRange() -> Bool {
            let n1 = code.scan(k, e, while: isDigit)
            guard n1 > k else { return false }
            k = n1
            guard code.unit(k, e) == Ch.comma else { return true }
            let n2 = code.scan(k + 1, e, while: isDigit)
            guard n2 > k + 1 else { return false }
            k = n2
            return true
        }
        guard readRange(), let op = k < e ? code[k] : nil, op == 0x61 || op == 0x63 || op == 0x64 else { return false }
        k += 1
        return readRange() && k == e
    }
}
