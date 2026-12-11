/// Collects tokens in order, dropping empty tokens, clipping overlaps, and merging adjacent same-kind tokens.
struct TokenSink {
    private(set) var tokens: [CodeToken] = []

    init(codeUnitCount: Int = 0) {
        if codeUnitCount > 0 {
            tokens.reserveCapacity(max(16, codeUnitCount / 8))
        }
    }

    @inline(__always) mutating func add(_ kind: CodeTokenKind, _ start: Int, _ end: Int) {
        var start = start
        if let last = tokens.last {
            let lastEnd = last.range.upperBound
            if start < lastEnd {
                start = lastEnd
            }
            guard start < end else { return }
            if lastEnd == start, last.kind == kind {
                tokens[tokens.count - 1].range = last.range.lowerBound..<end
                return
            }
        } else if start >= end {
            return
        }
        tokens.append(CodeToken(kind: kind, range: start..<end))
    }

    @discardableResult @inline(__always) mutating func emit(_ kind: CodeTokenKind, _ start: Int, _ end: Int) -> Int {
        add(kind, start, end)
        return end
    }
}
