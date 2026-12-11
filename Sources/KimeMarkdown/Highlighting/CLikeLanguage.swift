/// A table that drives `CLikeLexer` for one language of the C-like and scripting families.
struct CLikeLanguage: Sendable {
    enum Hash: Sendable { case none, comment, preprocessor, swift, rustAttribute, privateName }
    enum SingleQuote: Sendable { case string, character, characterOrLifetime, none }
    enum Backtick: Sendable { case none, template, rawString, identifier, command }
    enum StringPrefixes: Sendable { case none, python, rust, cpp, c }
    enum Interpolation: Equatable, Sendable { case none, swift, dollarBrace, kotlin, ruby, php, brace, rawBrace(Int) }

    struct Features: OptionSet, Sendable {
        let rawValue: UInt64
        static let noSlashComments = Self(rawValue: 1 << 0), noSlashLineComments = Self(rawValue: 1 << 1)
        static let dashDashComments = Self(rawValue: 1 << 2), nestedComments = Self(rawValue: 1 << 3)
        static let rubyBlockComments = Self(rawValue: 1 << 4), atAttributes = Self(rawValue: 1 << 5)
        static let atAttributesLineStart = Self(rawValue: 1 << 6), objcAt = Self(rawValue: 1 << 7)
        static let rubySigils = Self(rawValue: 1 << 8), dollarVariables = Self(rawValue: 1 << 9)
        static let swiftDollar = Self(rawValue: 1 << 10), sqlParameters = Self(rawValue: 1 << 11)
        static let rubySymbols = Self(rawValue: 1 << 12), multilineDoubleQuotes = Self(rawValue: 1 << 13)
        static let doubledQuoteEscapes = Self(rawValue: 1 << 14), tripleQuotes = Self(rawValue: 1 << 15)
        static let noTripleQuoteEscapes = Self(rawValue: 1 << 16), csharpStrings = Self(rawValue: 1 << 17)
        static let regexLiterals = Self(rawValue: 1 << 18), noCapitalizedTypes = Self(rawValue: 1 << 19)
        static let noCapitalizedCallAsType = Self(rawValue: 1 << 20), adjacentCallOnly = Self(rawValue: 1 << 21)
        static let noAllCapsConstants = Self(rawValue: 1 << 22), underscoreTTypes = Self(rawValue: 1 << 23)
        static let dollarInIdentifiers = Self(rawValue: 1 << 24), rubyMethodSuffixes = Self(rawValue: 1 << 25)
        static let colonProperties = Self(rawValue: 1 << 26), objcSelectors = Self(rawValue: 1 << 27)
        static let bangMacros = Self(rawValue: 1 << 28), doubleBracketAttributes = Self(rawValue: 1 << 29)
        static let quoteDigitSeparators = Self(rawValue: 1 << 30), phpTags = Self(rawValue: 1 << 31)
        static let shebang = Self(rawValue: 1 << 32), noLeadingDotNumbers = Self(rawValue: 1 << 33)
        static let arrowMembers = Self(rawValue: 1 << 34)
    }

    var words: WordTable
    var hash: Hash = .none
    var singleQuote: SingleQuote = .string
    var backtick: Backtick = .none
    var interpolation: Interpolation = .none
    var stringPrefixes: StringPrefixes = .none
    var features: Features = []
}
