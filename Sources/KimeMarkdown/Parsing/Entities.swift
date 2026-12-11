enum Entities {
    /// Named references without `&` and `;`, mapped to their UTF-8 replacement.
    static let named: [[UInt8]: [UInt8]] = {
        var table: [[UInt8]: [UInt8]] = [:]
        table.reserveCapacity(2200)
        var name: [UInt8] = []
        var value: [UInt8] = []
        let bytes = Array(entityTable.utf8)
        var i = 0
        while i < bytes.count {
            let b = bytes[i]
            if b == .space || b == .newline {
                i += 1
                continue
            }
            let prefix = Int(b < 0x41 ? b - 0x30 : b - 0x37)
            name.removeLast(name.count - prefix)
            i += 1
            while i < bytes.count, bytes[i] != UInt8(ascii: "=") {
                name.append(bytes[i])
                i += 1
            }
            i += 1
            value.removeAll(keepingCapacity: true)
            while i < bytes.count, bytes[i] != .space, bytes[i] != .newline {
                var codepoint: UInt32 = 0
                while i < bytes.count, bytes[i] != UInt8(ascii: "+"), bytes[i] != .space, bytes[i] != .newline {
                    let d = bytes[i]
                    let digit = d <= 0x39 ? d - 0x30 : d <= 0x5A ? d - 0x41 + 10 : d - 0x61 + 36
                    codepoint = codepoint * 62 + UInt32(digit)
                    i += 1
                }
                if let scalar = Unicode.Scalar(codepoint) {
                    value.append(contentsOf: scalar.utf8)
                }
                if i < bytes.count, bytes[i] == UInt8(ascii: "+") {
                    i += 1
                }
            }
            table[name] = value
        }
        return table
    }()

    static let longestName = 32

    /// Decodes the reference starting just after `&` at `index`. Returns the UTF-8 replacement and
    /// bytes consumed (through `;`), or `nil` when invalid.
    static func decode(_ bytes: Bytes, at index: Int, end: Int) -> ([UInt8], Int)? {
        var i = index
        guard i < end else { return nil }
        if bytes[i] == UInt8(ascii: "#") {
            i += 1
            guard i < end else { return nil }
            let isHex = (bytes[i] | 0x20) == UInt8(ascii: "x")
            if isHex {
                i += 1
            }
            let (base, maxDigits): (UInt32, Int) = isHex ? (16, 6) : (10, 7)
            var codepoint: UInt32 = 0
            var digits = 0
            while i < end, digits <= maxDigits, isHex ? bytes[i].isASCIIHexDigit : bytes[i].isASCIIDigit {
                let b = bytes[i]
                let digit = b.isASCIIDigit ? b - 0x30 : (b | 0x20) - 0x61 + 10
                codepoint = codepoint * base + UInt32(digit)
                digits += 1
                i += 1
            }
            guard digits >= 1, digits <= maxDigits, i < end, bytes[i] == UInt8(ascii: ";") else { return nil }
            let scalar: Unicode.Scalar = codepoint == 0 ? "\u{FFFD}" : (Unicode.Scalar(codepoint) ?? "\u{FFFD}")
            return (Array(scalar.utf8), i + 1 - index)
        }
        while i < end, i - index < longestName, bytes[i].isASCIIAlphanumeric {
            i += 1
        }
        guard i > index, i < end, bytes[i] == UInt8(ascii: ";"), let value = named[Array(bytes[index..<i])] else {
            return nil
        }
        return (value, i + 1 - index)
    }

    /// Resolves entity references and (when `escapes` is true) backslash escapes in `bytes[range]`.
    static func unescape(_ bytes: Bytes, _ range: Range<Int>, escapes: Bool = true) -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(range.count)
        var i = range.lowerBound
        let end = range.upperBound
        while i < end {
            let b = bytes[i]
            if escapes, b == UInt8(ascii: "\\"), i + 1 < end, bytes[i + 1].isASCIIPunctuation {
                out.append(bytes[i + 1])
                i += 2
            } else if b == UInt8(ascii: "&"), let (value, length) = decode(bytes, at: i + 1, end: end) {
                out.append(contentsOf: value)
                i += 1 + length
            } else {
                out.append(b)
                i += 1
            }
        }
        return out
    }
}

extension [UInt8] {
    /// Runs `body` with an unsafe view of the bytes.
    @inline(__always) func withBytes<R>(_ body: (Bytes) throws -> R) rethrows -> R {
        try withUnsafeBufferPointer(body)
    }
}
