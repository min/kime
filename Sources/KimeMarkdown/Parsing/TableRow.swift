enum TableRow {
    @inline(__always) static func skipTableSpaces(_ b: Bytes, _ i: Int, _ end: Int) -> Int {
        Scan.advance(b, i, end) { $0 == .space || $0 == .tab || $0 == 0x0B || $0 == 0x0C }
    }

    /// The cells of the row `b[start..<end]` (one line, no line ending), pipes unescaped and trimmed;
    /// empty when the line holds no cell (a lone `|`).
    static func cells(_ b: Bytes, _ start: Int, _ end: Int) -> [[UInt8]] {
        var offset = start + cellEnd(b, start, end)
        var cells: [[UInt8]] = []
        while offset < end {
            var p = offset
            while p < end, b[p] != UInt8(ascii: "|") {
                p += (b[p] == UInt8(ascii: "\\") && p + 1 < end && b[p + 1] == UInt8(ascii: "|")) ? 2 : 1
            }
            let pipeLength = cellEnd(b, p, end)
            if p > offset || pipeLength > 0 {
                cells.append(unescapePipesAndTrim(b, offset..<p))
            }
            offset = p + pipeLength
            if pipeLength == 0 {
                break
            }
        }
        return cells
    }

    /// A pipe and the spaces after it.
    static func cellEnd(_ b: Bytes, _ start: Int, _ end: Int) -> Int {
        guard start < end, b[start] == UInt8(ascii: "|") else { return 0 }
        return skipTableSpaces(b, start + 1, end) - start
    }

    static func unescapePipesAndTrim(_ b: Bytes, _ range: Range<Int>) -> [UInt8] {
        let trimmed = Scan.trimWhitespace(b, range)
        var out: [UInt8] = []
        out.reserveCapacity(trimmed.count)
        var p = trimmed.lowerBound
        while p < trimmed.upperBound {
            if b[p] == UInt8(ascii: "\\"), p + 1 < trimmed.upperBound, b[p + 1] == UInt8(ascii: "|") {
                out.append(UInt8(ascii: "|"))
                p += 2
            } else {
                out.append(b[p])
                p += 1
            }
        }
        return out
    }

    /// The delimiter row `b[start..<end]`: one alignment per column, or `nil`.
    static func delimiterRow(_ b: Bytes, _ start: Int, _ end: Int) -> [MarkdownTable.Alignment?]? {
        var p = (start < end && b[start] == UInt8(ascii: "|")) ? start + 1 : start
        var alignments: [MarkdownTable.Alignment?] = []
        while true {
            p = skipTableSpaces(b, p, end)
            let left = p < end && b[p] == UInt8(ascii: ":")
            if left {
                p += 1
            }
            let afterDashes = Scan.countByte(b, p, end, UInt8(ascii: "-"))
            guard afterDashes > p else { return nil }
            p = afterDashes
            let right = p < end && b[p] == UInt8(ascii: ":")
            if right {
                p += 1
            }
            p = skipTableSpaces(b, p, end)
            alignments.append(left && right ? .center : left ? .left : right ? .right : nil)
            if p == end {
                break
            }
            guard b[p] == UInt8(ascii: "|") else { return nil }
            p = skipTableSpaces(b, p + 1, end)
            if p == end {
                break
            }
        }
        return alignments
    }
}
