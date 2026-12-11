import Foundation
import KimeMarkdown
import Testing

/// Regression tests for highlighter correctness, prefix stability, and UTF-16 range fidelity.
@Suite struct HighlighterAuditTests {
    private static func assertPrefixStable(
        _ code: String,
        language: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let highlighter = BuiltInCodeHighlighter()
        for variant in [code, code.replacing("\n", with: "\r\n")] {
            let units = Array(variant.utf16)
            guard let full = highlighter.tokens(code: variant, language: language) else {
                Issue.record("\(language) returned nil", sourceLocation: sourceLocation)
                return
            }
            if let violation = tokenInvariantViolation(full, units: units) {
                Issue.record("\(language) full invariant: \(violation)", sourceLocation: sourceLocation)
                return
            }
            for (index, unit) in units.enumerated() where unit == 0x0A {
                let prefix = String(decoding: units[...index], as: UTF16.self)
                guard let partial = highlighter.tokens(code: prefix, language: language) else {
                    Issue.record("\(language) prefix returned nil", sourceLocation: sourceLocation)
                    return
                }
                if let violation = tokenInvariantViolation(partial, units: Array(prefix.utf16)) {
                    Issue.record(
                        "\(language) prefix at \(index) invariant: \(violation)",
                        sourceLocation: sourceLocation
                    )
                    return
                }
                let stable = partial.dropLast()
                if Array(full.prefix(stable.count)) != Array(stable) {
                    let firstDifference = zip(stable, full).first { left, right in
                        left != right
                    }
                    Issue.record(
                        "\(language): prefix ending at \(index) diverges at \(String(describing: firstDifference))",
                        sourceLocation: sourceLocation
                    )
                    return
                }
            }
        }
    }

    // MARK: - 1. CLikeLexer interpolation previous state

    @Test func interpolationResetsPreviousStateForRegexAndCode() {
        let js = Highlighted("const s = `${/abc/g}`", "javascript")
        #expect(js["${"] == .punctuation)
        #expect(js["/abc/g"] == .string)
        #expect(js["}"] == .punctuation)

        let ts = Highlighted("const s = `${/foo\\/bar/im}`", "typescript")
        #expect(ts["/foo\\/bar/im"] == .string)

        let ruby = Highlighted("s = \"#{/abc/i}\"", "ruby")
        #expect(ruby["#{"] == .punctuation)
        #expect(ruby["/abc/i"] == .string)
        #expect(ruby["}"] == .punctuation)

        // After a closed inner string inside an interpolation, `/` is division, not a regex.
        let jsDivisionInInterpolation = Highlighted("const s = `${\"foo\" / 2}`", "javascript")
        #expect(jsDivisionInInterpolation["\"foo\""] == .string)
        #expect(jsDivisionInInterpolation.kind("/", in: "\"foo\" / 2") == .operator)
        #expect(jsDivisionInInterpolation["2"] == .number)

        // After the closing template literal, `/` is division, not a regex.
        let jsDivisionAfterTemplate = Highlighted("const n = `${x}` / 2", "javascript")
        #expect(jsDivisionAfterTemplate.kind("/", in: "` / 2") == .operator)
        #expect(jsDivisionAfterTemplate["2"] == .number)

        // Swift interpolation entry resets previous state to `.start`.
        let swift = Highlighted("func \"\\(bar)\"", "swift")
        #expect(swift["\\("] == .punctuation)
        #expect(swift.plain("bar"))

        let swiftRaw = Highlighted("let s = #\"a\\#(bar)b\"#", "swift")
        #expect(swiftRaw["\\#("] == .punctuation)
        #expect(swiftRaw.plain("bar"))
    }

    // MARK: - 2. CLikeLexer trailing backslash before newline & surrogate pairs

    @Test func trailingBackslashBeforeNewlinePreservesPrefixStability() {
        let jsRegex = "const x = /foo\\\nbar / 2"
        Self.assertPrefixStable(jsRegex, language: "javascript")
        Self.assertPrefixStable(jsRegex, language: "typescript")
        let hJS = Highlighted(jsRegex, "javascript")
        #expect(hJS.kind("/", in: "= /foo") == .operator)
        #expect(hJS["2"] == .number)

        let jsRegexMultiToken = "const x = /foo + bar\\\nbaz / 2"
        Self.assertPrefixStable(jsRegexMultiToken, language: "javascript")

        let rubyRegex = "x = /foo\\\nbar / 2"
        Self.assertPrefixStable(rubyRegex, language: "ruby")
        let hRuby = Highlighted(rubyRegex, "ruby")
        #expect(hRuby.kind("/", in: "= /foo") == .operator)

        for language in ["c", "cpp", "csharp", "java", "kotlin", "go", "rust", "swift"] {
            let charCode = "let x = '\\\na'"
            Self.assertPrefixStable(charCode, language: language)
            if language != "swift" {
                let highlighted = Highlighted(charCode, language)
                #expect(highlighted["'\\"] == .string)
                #expect(highlighted.plain("a"))
            }
        }
    }

    @Test func escapedSurrogatePairsInRegexAndCharLiterals() {
        let js = Highlighted("const r = /a\\😀/g", "javascript")
        #expect(js["/a\\😀/g"] == .string)
        #expect(tokenInvariantViolation(js.tokens, units: js.units) == nil)

        for language in ["c", "java", "go", "rust"] {
            let closed = Highlighted("let c = '\\😀'", language)
            #expect(closed["'\\😀'"] == .string)
            #expect(tokenInvariantViolation(closed.tokens, units: closed.units) == nil)

            let unterminated = Highlighted("let c = '\\😀", language)
            #expect(unterminated["'\\😀"] == .string)
            #expect(tokenInvariantViolation(unterminated.tokens, units: unterminated.units) == nil)
        }
    }

    // MARK: - 3. C# 11 raw interpolated strings

    @Test func csharpRawInterpolatedStringsRespectDollarBraceCount() {
        let doubleDollar = Highlighted(
            """
            var json = $$""\"
            { "name": {{user.Name}}, "count": {{42}} }
            ""\";
            """,
            "csharp"
        )
        #expect(doubleDollar.within("{ \"name\": ") == .string)
        #expect(doubleDollar["{{", 0] == .punctuation)
        #expect(doubleDollar["Name"] == .property)
        #expect(doubleDollar["}}", 0] == .punctuation)
        #expect(doubleDollar.within(", \"count\": ") == .string)
        #expect(doubleDollar["{{", 1] == .punctuation)
        #expect(doubleDollar["42"] == .number)
        #expect(doubleDollar["}}", 1] == .punctuation)
        #expect(doubleDollar.within(" }\n\"\"\"") == .string)

        let tripleDollar = Highlighted(
            "var s = $$$\"\"\"{{literal}} {{{123}}}\"\"\";",
            "csharp"
        )
        #expect(tripleDollar.within("{{literal}} ") == .string)
        #expect(tripleDollar["{{{"] == .punctuation)
        #expect(tripleDollar["123"] == .number)
        #expect(tripleDollar["}}}"] == .punctuation)

        // Extra leading/trailing literal braces adjacent to interpolation delimiters.
        let extraBraces = Highlighted("var s = $$\"\"\"{{{42}}}\"\"\";", "csharp")
        #expect(extraBraces["$$\"\"\"{"] == .string)
        #expect(extraBraces["{{", 1] == .punctuation)
        #expect(extraBraces["42"] == .number)
        #expect(extraBraces["}}", 0] == .punctuation)
        #expect(extraBraces["}\"\"\""] == .string)

        // Nested single braces inside $$"""{{ ... }}""" do not close the interpolation early.
        let nestedBraces = Highlighted("var s = $$\"\"\"{{ new { A = 1 } }}\"\"\";", "csharp")
        #expect(nestedBraces["new"] == .keyword)
        #expect(nestedBraces["1"] == .number)
        #expect(nestedBraces["}}"] == .punctuation)
        #expect(nestedBraces["\"\"\"", 1] == .string)

        // Single-dollar raw interpolated string still interpolates single `{...}`.
        let singleDollar = Highlighted("var s = $\"\"\"val = {99}\"\"\";", "csharp")
        #expect(singleDollar["{"] == .punctuation)
        #expect(singleDollar["99"] == .number)
        #expect(singleDollar["}"] == .punctuation)

        // Regular interpolated string still escapes doubled braces.
        let regular = Highlighted("var s = $\"{{literal}} {7}\";", "csharp")
        #expect(regular.within("{{literal}} ") == .string)
        #expect(regular["7"] == .number)

        // Single `}` at depth 0 inside $$"""{{ ... }}""" does not close the interpolation.
        let strayBrace = Highlighted("var s = $$\"\"\"{{ 1 } 2 }}\"\"\";", "csharp")
        #expect(strayBrace["1"] == .number)
        #expect(strayBrace["2"] == .number)
        #expect(strayBrace["}}"] == .punctuation)
    }

    // MARK: - 4. MarkupLexer <script> fixes

    @Test func markupScriptLangAndClosingBoundary() {
        for tag in [
            "<script lang='ts'>",
            "<script lang=ts>",
            "<script lang=\"ts\">",
            "<script lang='typescript'>",
            "<script lang=typescript>",
            "<script type=\"text/typescript\">",
            "<script lang='tsx'>",
        ] {
            let h = Highlighted("\(tag)interface Foo { x: number; }</script>", "html")
            #expect(h["interface"] == .keyword, "Failed for \(tag)")
            #expect(h["Foo"] == .type, "Failed for \(tag)")
            #expect(h["number"] == .type, "Failed for \(tag)")
        }

        for tag in [
            "<script lang='js'>",
            "<script lang=js>",
            "<script lang='javascript'>",
            "<script lang=javascript>",
        ] {
            let h = Highlighted("\(tag)const x = 1;</script>", "html")
            #expect(h["const"] == .keyword, "Failed for \(tag)")
            #expect(h["1"] == .number, "Failed for \(tag)")
        }

        // Non-JS/TS types stay plain (do not falsely match "ts" inside "stats").
        let plainStats = Highlighted("<script type=\"text/stats\">const x = 1;</script>", "html")
        #expect(plainStats.plain("const"))

        // `</scripture>` does not prematurely close `<script>`.
        let scripture = Highlighted(
            "<script>const s = \"</scripture>\"; const n = 42;</script>",
            "html"
        )
        #expect(scripture["const", 0] == .keyword)
        #expect(scripture["\"</scripture>\""] == .string)
        #expect(scripture["const", 1] == .keyword)
        #expect(scripture["42"] == .number)
        #expect(scripture.kind("script", in: "</script>") == .tag)

        // `</stylesheet>` does not prematurely close `<style>`.
        let stylesheet = Highlighted(
            "<style>.a { content: \"</stylesheet>\"; color: red; }</style>",
            "html"
        )
        #expect(stylesheet["content"] == .property)
        #expect(stylesheet["\"</stylesheet>\""] == .string)
        #expect(stylesheet["color"] == .property)
        #expect(stylesheet.kind("style", in: "</style>") == .tag)

        // Valid end-tag boundaries (`>`, `/`, whitespace) still close `<script>`.
        let spacedClose = Highlighted("<script>const x = 1;</script >", "html")
        #expect(spacedClose["const"] == .keyword)
        #expect(spacedClose["script", 1] == .tag)
    }

    // MARK: - 5. CSSLexer statementKind

    @Test func cssStatementKindSkipsStringsAndComments() {
        let doubleQuoted = Highlighted(".box {\n  content: \"{\";\n  color: red;\n}", "css")
        #expect(doubleQuoted["content"] == .property)
        #expect(doubleQuoted["\"{\""] == .string)
        #expect(doubleQuoted["color"] == .property)

        let singleQuoted = Highlighted(".box {\n  content: '{';\n  color: red;\n}", "css")
        #expect(singleQuoted["content"] == .property)
        #expect(singleQuoted["'{'"] == .string)
        #expect(singleQuoted["color"] == .property)

        let blockComment = Highlighted(".box {\n  color: /* { */ red;\n}", "css")
        #expect(blockComment["color"] == .property)
        #expect(blockComment["/* { */"] == .comment)

        let nestedSelectorWithString = Highlighted(".box {\n  a[data-x=\"{\"] {\n    color: blue;\n  }\n}", "css")
        #expect(nestedSelectorWithString.kind("a", in: "a[data-x") == .tag)
        #expect(nestedSelectorWithString["data-x"] == .attribute)
        #expect(nestedSelectorWithString["\"{\""] == .string)
        #expect(nestedSelectorWithString["color"] == .property)

        let scssLineComment = Highlighted(".box {\n  color: red // {\n}", "scss")
        #expect(scssLineComment["color"] == .property)
        #expect(scssLineComment["// {"] == .comment)

        let scssInterpolation = Highlighted(".box {\n  margin-#{$side}: 10px;\n}", "scss")
        #expect(scssInterpolation["margin-"] == .property)
        #expect(scssInterpolation["#{$side}"] == .variable)
        #expect(scssInterpolation["10px"] == .number)

        Self.assertPrefixStable(".box {\n  color: /*\n  { */ red;\n}", language: "css")
    }

    // MARK: - 6. TOMLLexer single-quoted keys

    @Test func tomlSingleQuotedKeysAreLiteral() {
        let windowsKey = Highlighted("'C:\\Users\\' = 1", "toml")
        #expect(windowsKey["'C:\\Users\\'"] == .property)
        #expect(windowsKey["="] == .operator)
        #expect(windowsKey["1"] == .number)

        let dotted = Highlighted("'a\\'.'b\\' = \"ok\"", "toml")
        #expect(dotted["'a\\'"] == .property)
        #expect(dotted["."] == .punctuation)
        #expect(dotted["'b\\'"] == .property)
        #expect(dotted["\"ok\""] == .string)

        let inlineTable = Highlighted("t = { 'C:\\' = true }", "toml")
        #expect(inlineTable["'C:\\'"] == .property)
        #expect(inlineTable["true"] == .constant)

        // Double-quoted keys still honor backslash escapes.
        let doubleQuotedKey = Highlighted("\"a\\\"b\" = 2", "toml")
        #expect(doubleQuotedKey["\"a\\\"b\""] == .property)
        #expect(doubleQuotedKey["2"] == .number)
    }

    // MARK: - 7. YAMLLexer isNumber

    @Test func yamlUnderscoreOnlyScalarsAreNotNumbers() {
        let code = """
        a: _
        b: ___
        c: +_
        d: -_
        e: ._
        f: _._
        g: _1
        h: 0x_
        i: 0o_
        j: 0b_
        k: 1_000
        l: 3.14_15
        m: .5
        n: 0x1_F
        o: 0o7_55
        p: 0b10_10
        q: -.inf
        r: .nan
        """
        let h = Highlighted(code, "yaml")
        for nonNumber in ["_", "___", "+_", "-_", "._", "_._", "_1", "0x_", "0o_", "0b_"] {
            #expect(h[nonNumber] == .string, "Expected \(nonNumber) to be .string")
        }
        for number in ["1_000", "3.14_15", ".5", "0x1_F", "0o7_55", "0b10_10", "-.inf", ".nan"] {
            #expect(h[number] == .number, "Expected \(number) to be .number")
        }
    }

    // MARK: - 8. ShellLexer $'...' escape with surrogate pairs

    @Test func shellDollarSingleQuoteEscapesSurrogatePairsCleanly() {
        let h = Highlighted("echo $'a\\😀b'", "shell")
        #expect(h["echo"] == .function)
        #expect(h["$'a\\😀b'"] == .string)
        #expect(tokenInvariantViolation(h.tokens, units: h.units) == nil)

        let escapedQuote = Highlighted("echo $'it\\'s\\😀ok'", "shell")
        #expect(escapedQuote["$'it\\'s\\😀ok'"] == .string)
        #expect(tokenInvariantViolation(escapedQuote.tokens, units: escapedQuote.units) == nil)

        let unterminatedEmoji = Highlighted("echo $'a\\😀", "shell")
        #expect(unterminatedEmoji["$'a\\😀"] == .string)
        #expect(tokenInvariantViolation(unterminatedEmoji.tokens, units: unterminatedEmoji.units) == nil)

        let trailingBackslash = Highlighted("echo $'a\\", "shell")
        #expect(trailingBackslash["$'a\\"] == .string)
        #expect(tokenInvariantViolation(trailingBackslash.tokens, units: trailingBackslash.units) == nil)
    }

    // MARK: - 9. JSONLexer signed constants

    @Test func jsonSignedConstantsValidateExactNames() {
        let invalid = Highlighted(
            "{\"a\": -Invalid, \"b\": +Nope, \"c\": -InfinityX, \"d\": +NaN1, \"e\": -Infinity$}",
            "json5"
        )
        for text in ["-Invalid", "+Nope", "-InfinityX", "+NaN1", "-Infinity$"] {
            #expect(invalid[text] != .constant, "Did not expect \(text) to be .constant")
        }

        let valid = Highlighted(
            "{\"a\": -Infinity, \"b\": +Infinity, \"c\": -NaN, \"d\": +NaN}",
            "json5"
        )
        for text in ["-Infinity", "+Infinity", "-NaN", "+NaN"] {
            #expect(valid[text] == .constant, "Expected \(text) to be .constant")
        }
    }

    // MARK: - 10. UTF-16 range fidelity across all UTF-8 byte widths

    @Test func utf16RangesMatchAcrossMultiByteAndAstralUnicode() {
        let code = "let é = \"日本語 ✓ 😀 👩‍👩‍👧 🇯🇵 \u{10FFFF}\" // end"
        let h = Highlighted(code, "swift")
        #expect(tokenInvariantViolation(h.tokens, units: h.units) == nil)
        #expect(h["let"] == .keyword)
        #expect(h["\"日本語 ✓ 😀 👩‍👩‍👧 🇯🇵 \u{10FFFF}\""] == .string)
        #expect(h["// end"] == .comment)

        // Bridged UTF-16 NSString produces identical tokens to native UTF-8 String.
        let bridged = NSString(string: code) as String
        let highlighter = BuiltInCodeHighlighter()
        #expect(highlighter.tokens(code: bridged, language: "swift") == h.tokens)
    }

    @Test func csharpMultiDollarAdversarialInputsStayLinear() {
        let highlighter = BuiltInCodeHighlighter()
        let clock = ContinuousClock()
        let manyDollars = String(repeating: "$", count: 5000)
        let inputs = [
            manyDollars + "x",
            manyDollars + "\"\"\"" + String(repeating: "{", count: 5000) + String(repeating: "}a", count: 2500),
            "$$\"\"\"" + String(repeating: "{ ", count: 5000) + "\"\"\"",
        ]
        for input in inputs {
            var tokens: [CodeToken]?
            let elapsed = clock.measure {
                tokens = highlighter.tokens(code: input, language: "csharp")
            }
            #expect(elapsed < .seconds(2))
            if let tokens {
                #expect(tokenInvariantViolation(tokens, units: Array(input.utf16)) == nil)
            } else {
                Issue.record("csharp returned nil")
            }
        }
    }
}
