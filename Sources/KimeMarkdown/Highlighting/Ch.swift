/// ASCII code units by name and shared character classes.
/// All code units >= 0x80 are treated alike so token boundaries never split a UTF-16 surrogate pair.
enum Ch {
    static let tab: UInt16 = 0x09, newline: UInt16 = 0x0A, cr: UInt16 = 0x0D, space: UInt16 = 0x20
    static let bang: UInt16 = 0x21, quote: UInt16 = 0x22, hash: UInt16 = 0x23, dollar: UInt16 = 0x24
    static let percent: UInt16 = 0x25, amp: UInt16 = 0x26, apostrophe: UInt16 = 0x27
    static let lparen: UInt16 = 0x28, rparen: UInt16 = 0x29, star: UInt16 = 0x2A, plus: UInt16 = 0x2B
    static let comma: UInt16 = 0x2C, minus: UInt16 = 0x2D, dot: UInt16 = 0x2E, slash: UInt16 = 0x2F
    static let zero: UInt16 = 0x30, colon: UInt16 = 0x3A, semicolon: UInt16 = 0x3B
    static let less: UInt16 = 0x3C, equals: UInt16 = 0x3D, greater: UInt16 = 0x3E
    static let question: UInt16 = 0x3F, at: UInt16 = 0x40, lbracket: UInt16 = 0x5B
    static let backslash: UInt16 = 0x5C, rbracket: UInt16 = 0x5D, caret: UInt16 = 0x5E
    static let underscore: UInt16 = 0x5F, backtick: UInt16 = 0x60, lbrace: UInt16 = 0x7B
    static let pipe: UInt16 = 0x7C, rbrace: UInt16 = 0x7D, tilde: UInt16 = 0x7E
}

@inline(__always) func isLetter(_ c: UInt16) -> Bool {
    (c | 0x20) &- 0x61 < 26
}

@inline(__always) func isDigit(_ c: UInt16) -> Bool {
    c &- 0x30 < 10
}

@inline(__always) func isUpper(_ c: UInt16) -> Bool {
    c &- 0x41 < 26
}

@inline(__always) func isLower(_ c: UInt16) -> Bool {
    c &- 0x61 < 26
}

@inline(__always) func isAlnum(_ c: UInt16) -> Bool {
    isLetter(c) || isDigit(c)
}

@inline(__always) func isHexDigit(_ c: UInt16) -> Bool {
    isDigit(c) || (c | 0x20) &- 0x61 < 6
}

@inline(__always) func isIdentStart(_ c: UInt16) -> Bool {
    isLetter(c) || c == Ch.underscore || c >= 0x80
}

@inline(__always) func isIdentPart(_ c: UInt16) -> Bool {
    isAlnum(c) || c == Ch.underscore || c >= 0x80
}

@inline(__always) func isBlank(_ c: UInt16) -> Bool {
    c == Ch.space || c == Ch.tab
}

@inline(__always) func isLineEnd(_ c: UInt16) -> Bool {
    c == Ch.newline || c == Ch.cr
}

@inline(__always) func isSpace(_ c: UInt16) -> Bool {
    isBlank(c) || isLineEnd(c) || c == 0x0C
}

@inline(__always) func lowercased(_ c: UInt16) -> UInt16 {
    isUpper(c) ? c | 0x20 : c
}
