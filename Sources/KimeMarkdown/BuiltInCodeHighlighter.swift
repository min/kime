/// Kime's own highlighter: a lexer per language family, no grammar files and no dependencies.
///
/// It never guesses: a `nil` or unknown language gives `nil` (plain text). See
/// `Docs/Markdown/Highlighting.md` for the languages, the token kinds per family and the guarantees.
public struct BuiltInCodeHighlighter: CodeHighlighter {
    private let extraAliases: [String: String]

    public init() {
        extraAliases = [:]
    }

    /// A highlighter that also accepts the names in `aliases`, each mapped to a supported language name
    /// (`["swiftui": "swift"]`). Entries that map to an unsupported name are ignored.
    public init(aliases: [String: String]) {
        var normalized: [String: String] = [:]
        for (alias, target) in aliases {
            normalized[alias.lowercased()] = target.lowercased()
        }
        extraAliases = normalized
    }

    /// The language names and aliases this highlighter accepts.
    public static let supportedLanguages: Set<String> = Set(HighlightLanguage.byName.keys)

    public func tokens(code: String, language: String?) -> [CodeToken]? {
        guard let language else { return nil }
        let resolved: HighlightLanguage? = if !extraAliases.isEmpty,
                                              let target = extraAliases[language] ??
                                              extraAliases[language.lowercased()] {
            HighlightLanguage.named(target)
        } else {
            HighlightLanguage.named(language)
        }
        return resolved?.tokens(code)
    }
}
