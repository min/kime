/// A language the built-in highlighter knows, and the names it goes by.
enum HighlightLanguage: Sendable {
    case cLike(CLikeLanguage), json, yaml, toml, markup, css(scss: Bool), markdown, shell, console, diff, dockerfile,
         makefile

    static let byName: [String: HighlightLanguage] = {
        let entries: [(HighlightLanguage, String)] = [
            (.cLike(CLikeLanguages.swift), "swift"),
            (.cLike(CLikeLanguages.objc), "objc objective-c objectivec obj-c m mm objective-c++ objc++"),
            (.cLike(CLikeLanguages.c), "c h"),
            (.cLike(CLikeLanguages.cpp), "cpp c++ cc cxx hpp hh hxx"),
            (.cLike(CLikeLanguages.csharp), "csharp cs c#"),
            (.cLike(CLikeLanguages.java), "java"),
            (.cLike(CLikeLanguages.kotlin), "kotlin kt kts"),
            (.cLike(CLikeLanguages.go), "go golang"),
            (.cLike(CLikeLanguages.rust), "rust rs"),
            (.cLike(CLikeLanguages.javascript), "javascript js jsx mjs cjs"),
            (.cLike(CLikeLanguages.typescript), "typescript ts tsx mts cts"),
            (.cLike(CLikeLanguages.python), "python py python3 py3 pyi"),
            (.cLike(CLikeLanguages.ruby), "ruby rb"),
            (.cLike(CLikeLanguages.php), "php"),
            (.cLike(CLikeLanguages.sql), "sql mysql postgresql postgres sqlite plsql"),
            (.json, "json jsonc json5 jsonl geojson webmanifest"),
            (.yaml, "yaml yml"),
            (.toml, "toml"),
            (.markup, "html htm xhtml vue svelte xml svg plist xsd xsl xslt rss atom xaml storyboard xib"),
            (.css(scss: false), "css"),
            (.css(scss: true), "scss sass less"),
            (.markdown, "markdown md mdown mkd"),
            (.shell, "shell sh bash zsh ksh fish shellscript bats envrc"),
            (.console, "console shell-session terminal shellsession"),
            (.diff, "diff patch udiff"),
            (.dockerfile, "dockerfile docker containerfile"),
            (.makefile, "makefile make mk mak"),
        ]
        var map: [String: HighlightLanguage] = [:]
        for (lang, names) in entries {
            for name in names.split(separator: " ") {
                map[String(name)] = lang
            }
        }
        return map
    }()

    static func named(_ name: String) -> HighlightLanguage? {
        if let language = byName[name] {
            return language
        }
        let scalars = name.unicodeScalars
        guard let first = scalars.firstIndex(where: { !$0.properties.isWhitespace }) else { return nil }
        let last = scalars.lastIndex(where: { !$0.properties.isWhitespace }) ?? first
        return byName[Substring(scalars[first...last]).lowercased()]
    }

    func lex(_ code: CodeUnits, _ start: Int, _ end: Int, into sink: inout TokenSink) {
        switch self {
        case .cLike(let lang): CLikeLexer.lex(code, start, end, lang, into: &sink)
        case .json: JSONLexer.lex(code, start, end, into: &sink)
        case .yaml: YAMLLexer.lex(code, start, end, into: &sink)
        case .toml: TOMLLexer.lex(code, start, end, into: &sink)
        case .markup: MarkupLexer.lex(code, start, end, into: &sink)
        case .css(let scss): CSSLexer.lex(code, start, end, scss: scss, into: &sink)
        case .markdown: MarkdownLexer.lex(code, start, end, into: &sink)
        case .shell: ShellLexer.lex(code, start, end, into: &sink)
        case .console: ConsoleLexer.lex(code, start, end, into: &sink)
        case .diff: DiffLexer.lex(code, start, end, into: &sink)
        case .dockerfile: DockerfileLexer.lex(code, start, end, into: &sink)
        case .makefile: MakefileLexer.lex(code, start, end, into: &sink)
        }
    }

    func tokens(_ code: String) -> [CodeToken] {
        guard !code.isEmpty else { return [] }
        func run(_ buf: CodeUnits) -> [CodeToken] {
            var sink = TokenSink(codeUnitCount: buf.count)
            lex(buf, 0, buf.count, into: &sink)
            return sink.tokens
        }
        if let tokens = code.utf16.withContiguousStorageIfAvailable(run) {
            return tokens
        }
        var copy = code
        return copy.withUTF8 { utf8 in
            withUnsafeTemporaryAllocation(of: UInt16.self, capacity: utf8.count) { storage in
                let count = Self.transcodeUTF8ToUTF16(utf8, into: storage)
                return run(UnsafeBufferPointer(start: storage.baseAddress, count: count))
            }
        }
    }

    private static func transcodeUTF8ToUTF16(
        _ utf8: UnsafeBufferPointer<UInt8>, into dst: UnsafeMutableBufferPointer<UInt16>
    ) -> Int {
        let total = utf8.count
        var i = 0, out = 0
        while i < total {
            let b0 = utf8[i]
            if b0 < 0x80 {
                dst[out] = UInt16(b0); out += 1; i += 1
            } else if b0 < 0xE0, i + 1 < total {
                dst[out] = (UInt16(b0 & 0x1F) << 6) | UInt16(utf8[i + 1] & 0x3F); out += 1; i += 2
            } else if b0 < 0xF0, i + 2 < total {
                dst[out] = (UInt16(b0 & 0x0F) << 12) | (UInt16(utf8[i + 1] & 0x3F) << 6) | UInt16(utf8[i + 2] & 0x3F)
                out += 1; i += 3
            } else if i + 3 < total {
                let s = ((UInt32(b0 & 0x07) << 18) | (UInt32(utf8[i + 1] & 0x3F) << 12)
                    | (UInt32(utf8[i + 2] & 0x3F) << 6) | UInt32(utf8[i + 3] & 0x3F)) &- 0x10000
                dst[out] = 0xD800 | UInt16(s >> 10); dst[out + 1] = 0xDC00 | UInt16(s & 0x3FF); out += 2; i += 4
            } else {
                break
            }
        }
        return out
    }
}
