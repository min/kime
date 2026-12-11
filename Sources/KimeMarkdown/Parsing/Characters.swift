extension UInt8 {
    static let tab: UInt8 = 0x09
    static let newline: UInt8 = 0x0A
    static let carriageReturn: UInt8 = 0x0D
    static let space: UInt8 = 0x20

    var isSpaceOrTab: Bool {
        self == .space || self == .tab
    }

    var isLineEnd: Bool {
        self == .newline || self == .carriageReturn
    }

    /// Space, tab, line feed, vertical tab, form feed, carriage return.
    var isASCIIWhitespace: Bool {
        self == .space || (self >= 0x09 && self <= 0x0D)
    }

    var isASCIIDigit: Bool {
        self >= 0x30 && self <= 0x39
    }

    var isASCIIHexDigit: Bool {
        isASCIIDigit || ((self | 0x20) >= 0x61 && (self | 0x20) <= 0x66)
    }

    var isASCIILetter: Bool {
        (self | 0x20) >= 0x61 && (self | 0x20) <= 0x7A
    }

    var isASCIIAlphanumeric: Bool {
        isASCIIDigit || isASCIILetter
    }

    var isASCIIControl: Bool {
        self < 0x20 || self == 0x7F
    }

    var asciiLowercased: UInt8 {
        (self >= 0x41 && self <= 0x5A) ? self | 0x20 : self
    }

    /// ASCII punctuation: `!"#$%&'()*+,-./:;<=>?@[\]^_`{|}~`.
    var isASCIIPunctuation: Bool {
        (self >= 0x21 && self <= 0x2F) || (self >= 0x3A && self <= 0x40)
            || (self >= 0x5B && self <= 0x60) || (self >= 0x7B && self <= 0x7E)
    }
}

enum Characters {
    /// Decodes the scalar starting at `index`; returns it and its byte length.
    static func scalar(in bytes: Bytes, at index: Int) -> (Unicode.Scalar, Int) {
        let b0 = bytes[index]
        if b0 < 0x80 {
            return (Unicode.Scalar(b0), 1)
        }
        let (length, mask): (Int, UInt8) = if b0 & 0xE0 == 0xC0 {
            (2, 0x1F)
        } else if b0 & 0xF0 == 0xE0 {
            (3, 0x0F)
        } else if b0 & 0xF8 == 0xF0 {
            (4, 0x07)
        } else {
            (0, 0)
        }
        guard length > 0, index + length <= bytes.count else { return ("\u{FFFD}", 1) }
        var value = UInt32(b0 & mask)
        for k in 1..<length {
            let b = bytes[index + k]
            guard b & 0xC0 == 0x80 else { return ("\u{FFFD}", 1) }
            value = value << 6 | UInt32(b & 0x3F)
        }
        return (Unicode.Scalar(value) ?? "\u{FFFD}", length)
    }

    /// The scalar ending just before `index` (`nil` at the start).
    static func scalar(in bytes: Bytes, before index: Int, lowerBound: Int = 0) -> Unicode.Scalar? {
        guard index > lowerBound else { return nil }
        var start = index - 1
        while start > lowerBound, bytes[start] & 0xC0 == 0x80, index - start < 4 {
            start -= 1
        }
        return scalar(in: bytes, at: start).0
    }

    /// Unicode whitespace: the Zs category plus tab, line feed, form feed and carriage return.
    static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if v < 0x80 {
            return v == 0x20 || v == 0x09 || v == 0x0A || v == 0x0C || v == 0x0D
        }
        return scalar.properties.generalCategory == .spaceSeparator
    }

    /// Unicode punctuation: P categories, and when `includeSymbols` is true also S categories (CommonMark 0.31).
    static func isPunctuation(_ scalar: Unicode.Scalar, includeSymbols: Bool = true) -> Bool {
        let v = scalar.value
        if v < 0x80 {
            return UInt8(v).isASCIIPunctuation
        }
        switch scalar.properties.generalCategory {
        case .connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation,
             .initialPunctuation, .finalPunctuation, .otherPunctuation:
            return true
        case .mathSymbol, .currencySymbol, .modifierSymbol, .otherSymbol:
            return includeSymbols
        default:
            return false
        }
    }
}

extension String {
    /// Builds a string from UTF-8 bytes, replacing U+0000 with U+FFFD as CommonMark requires.
    init(markdownBytes bytes: some Collection<UInt8>) {
        guard bytes.contains(0) else {
            self.init(repairingUTF8: bytes)
            return
        }
        var copy: [UInt8] = []
        copy.reserveCapacity(bytes.count + 8)
        for b in bytes {
            if b == 0 {
                copy.append(contentsOf: [0xEF, 0xBF, 0xBD])
            } else {
                copy.append(b)
            }
        }
        self.init(repairingUTF8: copy)
    }

    /// Builds a string from UTF-8 bytes, replacing each ill-formed sequence with U+FFFD.
    init(repairingUTF8 bytes: some Collection<UInt8>) {
        if let valid = String(validating: bytes, as: UTF8.self) {
            self = valid
            return
        }
        var scalars = String.UnicodeScalarView()
        var decoder = UTF8()
        var iterator = bytes.makeIterator()
        decoding: while true {
            switch decoder.decode(&iterator) {
            case .scalarValue(let scalar): scalars.append(scalar)
            case .error: scalars.append("\u{FFFD}")
            case .emptyInput: break decoding
            }
        }
        self = String(scalars)
    }
}
