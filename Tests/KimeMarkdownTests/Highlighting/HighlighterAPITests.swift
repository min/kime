import KimeMarkdown
import Testing

@Suite struct HighlighterAPITests {
    let highlighter = BuiltInCodeHighlighter()

    // new: every documented name and alias is accepted
    @Test func acceptsEveryDocumentedAlias() {
        let names = [
            "swift", "objc", "objective-c", "objectivec", "m", "c", "h", "cpp", "c++", "cc", "hpp",
            "csharp", "cs", "c#", "java", "kotlin", "kt", "go", "golang", "rust", "rs", "javascript", "js", "jsx",
            "mjs", "typescript", "ts", "tsx", "python", "py", "ruby", "rb", "php", "sh", "bash", "zsh", "shell",
            "console", "sql", "json", "jsonc", "json5", "yaml", "yml", "toml", "html", "xml", "svg", "plist",
            "css", "scss", "markdown", "md", "diff", "patch", "dockerfile", "makefile",
        ]
        for name in names {
            #expect(BuiltInCodeHighlighter.supportedLanguages.contains(name), "\(name)")
            #expect(highlighter.tokens(code: "x", language: name) != nil, "\(name)")
        }
        for name in canonicalLanguages {
            #expect(BuiltInCodeHighlighter.supportedLanguages.contains(name), "\(name)")
        }
    }

    // new: every name in supportedLanguages is accepted
    @Test func supportedLanguagesAreAllAccepted() {
        for name in BuiltInCodeHighlighter.supportedLanguages {
            #expect(highlighter.tokens(code: "a = 1", language: name) != nil, "\(name)")
        }
    }

    // new: language names are matched case-insensitively and trimmed
    @Test func languageNamesAreCaseInsensitive() {
        #expect(highlighter.tokens(code: "let x = 1", language: "Swift") != nil)
        #expect(highlighter.tokens(code: "let x = 1", language: "JSON") != nil)
        #expect(highlighter.tokens(code: "FROM x", language: "Dockerfile") != nil)
        #expect(highlighter.tokens(code: "x", language: " C++ ") != nil)
    }

    // new: no guessing — nil or unknown languages are plain text
    @Test func unknownLanguagesAreNotHighlighted() {
        #expect(highlighter.tokens(code: "let x = 1", language: nil) == nil)
        #expect(highlighter.tokens(code: "let x = 1", language: "") == nil)
        #expect(highlighter.tokens(code: "let x = 1", language: "brainfuck") == nil)
        #expect(highlighter.tokens(code: "let x = 1", language: "text") == nil)
        #expect(BuiltInCodeHighlighter.supportedLanguages.allSatisfy { $0 == $0.lowercased() })
    }

    // new: empty code gives no tokens
    @Test func emptyCodeHasNoTokens() {
        for name in canonicalLanguages {
            #expect(highlighter.tokens(code: "", language: name) == [], "\(name)")
        }
    }

    // new: extra aliases map to built-in languages
    @Test func extraAliasesMapToBuiltInLanguages() {
        let custom = BuiltInCodeHighlighter(aliases: ["swiftui": "swift", "gradle": "kotlin", "bogus": "nope"])
        #expect(custom.tokens(code: "let x = 1", language: "swiftui") == highlighter.tokens(
            code: "let x = 1",
            language: "swift"
        ))
        #expect(custom.tokens(code: "val x = 1", language: "GRADLE") != nil)
        #expect(custom.tokens(code: "x", language: "bogus") == nil)
        #expect(custom.tokens(code: "x", language: "swift") != nil)
    }

    // new: a custom highlighter is tried first and the built-in one fills in
    @Test func fallingBackTriesTheFirstHighlighterFirst() {
        struct OnlyLua: CodeHighlighter {
            func tokens(code: String, language: String?) -> [CodeToken]? {
                language == "lua" ? [CodeToken(kind: .keyword, range: 0..<5)] : nil
            }
        }
        let combined = OnlyLua().fallingBack(to: BuiltInCodeHighlighter())
        #expect(combined.tokens(code: "local x", language: "lua") == [CodeToken(kind: .keyword, range: 0..<5)])
        #expect(combined.tokens(code: "let x", language: "swift") == highlighter.tokens(
            code: "let x",
            language: "swift"
        ))
        #expect(combined.tokens(code: "x", language: "cobol") == nil)
    }

    // new: the highlighter can be used from concurrent tasks
    @Test func highlightsConcurrently() async {
        let code = String(repeating: "func f(x: Int) -> String { \"\\(x)\" } // done\n", count: 50)
        let expected = highlighter.tokens(code: code, language: "swift")
        await withTaskGroup(of: [CodeToken]?.self) { group in
            for _ in 0..<8 {
                group.addTask { BuiltInCodeHighlighter().tokens(code: code, language: "swift") }
            }
            for await result in group {
                #expect(result == expected)
            }
        }
    }
}
