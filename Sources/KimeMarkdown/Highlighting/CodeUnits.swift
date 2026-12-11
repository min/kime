/// The code being highlighted, as UTF-16 code units.
typealias CodeUnits = UnsafeBufferPointer<UInt16>

extension UnsafeBufferPointer where Element == UInt16 {
    @inline(__always) func unit(_ i: Int, _ end: Int) -> UInt16 {
        i < end ? self[i] : 0
    }

    @inline(__always) func scan(_ i: Int, _ end: Int, while predicate: (UInt16) -> Bool) -> Int {
        var j = i
        while j < end, predicate(self[j]) {
            j += 1
        }
        return j
    }

    @inline(__always) func scanRun(_ i: Int, _ end: Int, of unit: UInt16) -> Int {
        scan(i, end) { $0 == unit }
    }

    @inline(__always) func lineEnd(from i: Int, _ end: Int) -> Int {
        scan(i, end) { $0 != Ch.newline }
    }

    @inline(__always) func skipBlanks(_ i: Int, _ end: Int) -> Int {
        scan(i, end, while: isBlank)
    }

    @inline(__always) func identEnd(_ i: Int, _ end: Int) -> Int {
        scan(i, end, while: isIdentPart)
    }

    /// Returns `(contentEnd, next)` for the line starting at `i`, stripping a trailing `\r`.
    @inline(__always) func nextLine(from i: Int, _ end: Int) -> (contentEnd: Int, next: Int) {
        let le = lineEnd(from: i, end)
        return (le > i && self[le - 1] == Ch.cr ? le - 1 : le, Swift.min(le + 1, end))
    }

    @inline(__always) func trimmedEnd(_ start: Int, _ end: Int) -> Int {
        var t = end
        while t > start, isBlank(self[t - 1]) {
            t -= 1
        }
        return t
    }

    @inline(__always) func matches(_ literal: StaticString, at i: Int, _ end: Int, ignoreCase: Bool = false) -> Bool {
        let count = literal.utf8CodeUnitCount
        guard i + count <= end else { return false }
        return literal.withUTF8Buffer { bytes in
            (0..<count).allSatisfy { (ignoreCase ? lowercased(self[i + $0]) : self[i + $0]) == UInt16(bytes[$0]) }
        }
    }

    @inline(__always) func equals(_ s: Int, _ e: Int, _ literal: StaticString) -> Bool {
        e - s == literal.utf8CodeUnitCount && matches(literal, at: s, e)
    }

    @inline(__always) func equalsIgnoringCase(_ s: Int, _ e: Int, _ literal: StaticString) -> Bool {
        e - s == literal.utf8CodeUnitCount && matches(literal, at: s, e, ignoreCase: true)
    }

    @inline(__always) func equalSlice(_ a: Int, _ b: Int, count: Int, ignoreCase: Bool = false) -> Bool {
        (0..<count).allSatisfy {
            ignoreCase ? lowercased(self[a + $0]) == lowercased(self[b + $0]) : self[a + $0] == self[b + $0]
        }
    }

    /// The index just past the first `literal` at or after `i`, or `nil`.
    func search(_ literal: StaticString, from i: Int, _ end: Int, ignoreCase: Bool = false) -> Int? {
        let first = literal.withUTF8Buffer { UInt16($0[0]) }, count = literal.utf8CodeUnitCount
        var j = i
        while j + count <= end {
            let u = ignoreCase ? lowercased(self[j]) : self[j]
            guard u != first || !matches(literal, at: j, end, ignoreCase: ignoreCase) else { return j + count }
            j += 1
        }
        return nil
    }

    /// Scans a balanced `opener`/`closer` pair starting at `open` within the current line.
    func balancedEnd(_ open: Int, _ end: Int, _ opener: UInt16, _ closer: UInt16) -> Int {
        var j = open, depth = 0
        while j < end, self[j] != Ch.newline {
            if self[j] == opener {
                depth += 1
            } else if self[j] == closer {
                depth -= 1; guard depth != 0 else { return j + 1 }
            }
            j += 1
        }
        return j
    }

    /// Advances past an escape sequence starting at `\` at `i` without splitting a surrogate pair.
    @inline(__always) func escapeEnd(_ i: Int, _ end: Int, stopAtLineEnd: Bool = false) -> Int {
        let next = i + 1
        guard next < end, !stopAtLineEnd || !isLineEnd(self[next]) else { return next }
        let surrogate = UTF16.isLeadSurrogate(self[next]) && next + 1 < end && UTF16.isTrailSurrogate(self[next + 1])
        return next + (surrogate ? 2 : 1)
    }

    /// The end of a quoted string starting at `i` (delimiter `self[i]`).
    func quotedEnd(
        _ i: Int, _ end: Int, escapes: Bool = true, doubled: Bool = false, multiline: Bool = false,
        stopAtCR: Bool = false
    ) -> Int {
        let quote = self[i]
        var j = i + 1
        while j < end {
            let c = self[j]
            if c == quote {
                guard doubled, j + 1 < end, self[j + 1] == quote else { return j + 1 }
                j += 2; continue
            }
            guard multiline || (c != Ch.newline && !(stopAtCR && c == Ch.cr)) else { return j }
            j = escapes && c == Ch.backslash ? escapeEnd(j, end, stopAtLineEnd: !multiline) : j + 1
        }
        return end
    }

    /// The end of a `/* … */` comment starting at `i`, or `end`.
    func blockCommentEnd(_ i: Int, _ end: Int, nested: Bool = false) -> Int {
        var depth = 1, j = i + 2
        while j + 1 < end {
            let c = self[j]
            if c == Ch.star, self[j + 1] == Ch.slash {
                depth -= 1; j += 2
                guard nested, depth != 0 else { return j }
            } else if nested, c == Ch.slash, self[j + 1] == Ch.star {
                depth += 1; j += 2
            } else {
                j += 1
            }
        }
        return end
    }

    /// The end of a C-like number starting at `i` (`0x`/`0o`/`0b`, `_`/`'` separators, fraction, exponent, suffix).
    func numberEnd(_ i: Int, _ end: Int, quoteSeparators: Bool = false) -> Int {
        var j = i, isHex = false
        @inline(__always) func sep(_ k: Int) -> Bool {
            quoteSeparators && self[k] == Ch.apostrophe && k + 1 < end && isAlnum(self[k + 1])
        }
        if self[j] == Ch.zero, j + 1 < end {
            let m = self[j + 1] | 0x20
            if m == 0x62 || m == 0x6F {
                j += 2
                while j < end, isAlnum(self[j]) || self[j] == Ch.underscore || sep(j) {
                    j += 1
                }
                return j
            }
            if m == 0x78 {
                isHex = true; j += 2
            }
        }
        @inline(__always) func isRadix(_ c: UInt16) -> Bool {
            isHex ? isHexDigit(c) : isDigit(c)
        }
        while j < end, isRadix(self[j]) || self[j] == Ch.underscore || sep(j) {
            j += 1
        }
        if j + 1 < end, self[j] == Ch.dot, isRadix(self[j + 1]) {
            j += 1
            while j < end, isRadix(self[j]) || self[j] == Ch.underscore || (!isHex && sep(j)) {
                j += 1
            }
        }
        if j < end, (self[j] | 0x20) == (isHex ? 0x70 : 0x65) {
            let k = j + 1 + (unit(j + 1, end) == Ch.plus || unit(j + 1, end) == Ch.minus ? 1 : 0)
            if k < end, isDigit(self[k]) {
                j = k
            }
        }
        return scan(j, end) { isAlnum($0) || $0 == Ch.underscore }
    }
}
