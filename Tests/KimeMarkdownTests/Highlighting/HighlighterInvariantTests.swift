import KimeMarkdown
import Testing

/// Properties that hold for every language: well-formed tokens on any input, linear time, and
/// colours of earlier lines that do not change while code streams in.
@Suite struct HighlighterInvariantTests {
    static let fragments: [String] = [
        "\"", "'", "`", "\"\"\"", "'''", "\\", "\\\"", "\\(", "${", "#{", "{", "}", "(", ")", "[", "]",
        "/*", "*/", "//", "#", "--", "<!--", "-->", "<", ">", "</", "/>", "<script>", "</script>", "<style>",
        "&amp;", "&#x1F600;", "$", "$(", "@", "@\"", "r#\"", "\"#", "#\"", "<<EOF", "<<-'END'", "EOF", "END",
        "```", "~~~", "*", "**", "_", "[", "](", "|", "---", "+++", "@@ -1,2 +1,3 @@", "+", "-", ":", ": ", "- ",
        "=", ":=", "&", "*alias", "!tag", "?", "!", "%", "0x1F", "0b101", "0o17", "1_000", "3.14e-10", "42",
        "1.", ".5", "func", "let", "class", "def", "fn", "function", "return", "if", "true", "null", "None",
        "SELECT", "FROM", "RUN", "Foo", "foo", "bar_baz", "Ünïcødé", "变量", "😀", "👩‍👩‍👧", "🇯🇵", "é", " ", "  ",
        "\t", "\n", "\r\n", "\n\n", "\r", "\u{2028}", "\u{FEFF}", "\u{0}",
    ]

    static func seed(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in text.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x100_0000_01B3
        }
        return hash
    }

    static func randomCode(_ rng: inout SeededRandom, maxFragments: Int) -> String {
        var code = ""
        for _ in 0..<Int.random(in: 0...maxFragments, using: &rng) {
            code += fragments.randomElement(using: &rng)!
        }
        return code
    }

    static func check(_ code: String, _ language: String, sourceLocation: SourceLocation = #_sourceLocation) {
        let units = Array(code.utf16)
        guard let tokens = BuiltInCodeHighlighter().tokens(code: code, language: language) else {
            Issue.record("\(language) returned nil", sourceLocation: sourceLocation)
            return
        }
        if let violation = tokenInvariantViolation(tokens, units: units) {
            Issue.record("\(language): \(violation) for \(code.debugDescription)", sourceLocation: sourceLocation)
        }
    }

    // new: random fragment soup in every language yields ordered, disjoint, in-bounds tokens
    @Test(arguments: canonicalLanguages) func randomInputIsWellFormed(language: String) {
        var rng = SeededRandom(seed: Self.seed(language))
        for _ in 0..<400 {
            Self.check(Self.randomCode(&rng, maxFragments: 80), language)
        }
    }

    // new: random unicode scalars (including astral planes) yield well-formed tokens
    @Test(arguments: canonicalLanguages) func randomScalarsAreWellFormed(language: String) {
        var rng = SeededRandom(seed: Self.seed("scalars-" + language))
        for _ in 0..<100 {
            var code = ""
            for _ in 0..<Int.random(in: 0...200, using: &rng) {
                let pick = Int.random(in: 0..<10, using: &rng)
                let value =
                    switch pick {
                    case 0..<6: UInt32.random(in: 0x09...0x7E, using: &rng)
                    case 6: UInt32.random(in: 0x80...0xD7FF, using: &rng)
                    case 7: UInt32.random(in: 0xE000...0xFFFD, using: &rng)
                    default: UInt32.random(in: 0x10000...0x10FFFF, using: &rng)
                    }
                if let scalar = Unicode.Scalar(value) {
                    code.unicodeScalars.append(scalar)
                }
            }
            Self.check(code, language)
        }
    }

    // new: every sample, cut at random points and spliced together, is well formed in every language
    @Test(arguments: canonicalLanguages) func mutatedSamplesAreWellFormed(language: String) {
        var rng = SeededRandom(seed: Self.seed("samples-" + language))
        let samples = Samples.all.sorted { $0.key < $1.key }.map { Array($0.value.unicodeScalars) }
        for sample in samples {
            Self.check(String(String.UnicodeScalarView(sample)), language)
        }
        for _ in 0..<60 {
            let a = samples.randomElement(using: &rng)!
            let b = samples.randomElement(using: &rng)!
            let cutA = Int.random(in: 0...a.count, using: &rng)
            let cutB = Int.random(in: 0...b.count, using: &rng)
            var mixed = String.UnicodeScalarView(a[..<cutA])
            mixed.append(contentsOf: Self.randomCode(&rng, maxFragments: 3).unicodeScalars)
            mixed.append(contentsOf: b[cutB...])
            Self.check(String(mixed), language)
            Self.check(String(mixed).replacing("\n", with: "\r\n"), language)
            Self.check(String(mixed).replacing("    ", with: "\t"), language)
        }
    }

    static func adversarialInputs() -> [(String, String)] {
        let n = 50000
        var inputs: [(String, String)] = []
        for unit in [
            "\"",
            "'",
            "`",
            "/",
            "*",
            "#",
            "<",
            "{",
            "(",
            "[",
            "\\",
            "$",
            "@",
            "-",
            "_",
            "=",
            ":",
            "a",
            " ",
            "\n",
            "😀",
            "&",
            "|",
            "!",
            ".",
            "0",
            "%",
            "~",
            "+",
            ">",
        ] {
            inputs.append(("\(unit) x 100 KB", String(repeating: unit, count: 100_000 / unit.utf16.count)))
        }
        let body = String(repeating: "a", count: n)
        for opener in [
            "\"",
            "'",
            "`",
            "/*",
            "<!--",
            "\"\"\"",
            "'''",
            "r#\"",
            "#\"",
            "@\"",
            "<<EOF\n",
            "<a href=\"",
            "```\n",
            "<script>",
            "<style>",
            "[[",
            "{{",
            "${",
            "$(",
            "\"\\(",
        ] {
            inputs.append(("unterminated \(opener)", opener + body))
            inputs.append(("unterminated lines \(opener)", opener + String(repeating: "aaaa bbb\n", count: n / 9)))
        }
        let depth = 10000
        for nest in [
            "\"\\(",
            "`${",
            "\"#{",
            "f\"{",
            "\"${",
            "\"$(",
            "$\"{",
            "\"{$",
            "(",
            "{",
            "[",
            "<a ",
            "/* ",
            "${",
        ] {
            inputs.append(("nested \(nest)", String(repeating: nest, count: depth)))
        }
        for pattern in [
            "(/",
            "*a ",
            "`a ",
            "[a ",
            "a: ",
            "- ",
            "<a ",
            "&amp",
            "_a ",
            "**a ",
            "![a](",
            "\\(",
            "x = /",
            "a\\\n",
            "#{",
            "$x ",
            ":a ",
            "'a ",
            "\"a\n",
            "<<A\n",
            "--- ",
            "@@ ",
            "\t\t",
            "a\r\n",
        ] {
            inputs.append(("pattern \(pattern)", String(repeating: pattern, count: n / pattern.utf16.count)))
        }
        return inputs
    }

    // new: adversarial inputs terminate in linear time (a quadratic lexer takes minutes on 50 KB)
    @Test(arguments: canonicalLanguages) func adversarialInputsAreLinear(language: String) {
        let clock = ContinuousClock()
        for (name, code) in Self.adversarialInputs() {
            var tokens: [CodeToken]?
            let elapsed = clock.measure { tokens = BuiltInCodeHighlighter().tokens(code: code, language: language) }
            #expect(elapsed < .seconds(3), "\(language) \(name) took \(elapsed)")
            if let tokens, let violation = tokenInvariantViolation(tokens, units: Array(code.utf16)) {
                Issue.record("\(language) \(name): \(violation)")
            }
        }
    }

    // new: the tokens of every line-boundary prefix of a sample are a prefix of the full result
    @Test(arguments: Samples.all.keys.sorted()) func prefixesAreStable(language: String) {
        let code = Samples.all[language]!
        for variant in [code, code.replacing("\n", with: "\r\n")] {
            let units = Array(variant.utf16)
            let full = BuiltInCodeHighlighter().tokens(code: variant, language: language) ?? []
            #expect(!full.isEmpty)
            for (index, unit) in units.enumerated() where unit == 0x0A {
                let prefix = String(decoding: units[...index], as: UTF16.self)
                let partial = BuiltInCodeHighlighter().tokens(code: prefix, language: language) ?? []
                let stable = partial.dropLast()
                if Array(full.prefix(stable.count)) != Array(stable) {
                    let firstDifference = zip(stable, full).first { $0 != $1 }
                    Issue
                        .record(
                            "\(language): prefix ending at \(index) diverges at \(String(describing: firstDifference))"
                        )
                    break
                }
            }
        }
    }
}
