import KimeMarkdown
import Testing

/// Golden tests for JSON, YAML and TOML.
@Suite struct DataHighlightTests {
    // new: JSON keys vs string values, constants, numbers, escapes and punctuation
    @Test func json() {
        let h = Highlighted(Samples.json, "json")
        #expect(h["\"name\""] == .property)
        #expect(h["\"kime-demo\""] == .string)
        #expect(h["true"] == .constant)
        #expect(h["\"Says \\\"hello\\\" with escapes \\u00e9 and emoji 😀\""] == .string)
        #expect(h["null"] == .constant)
        #expect(h["\"scripts\""] == .property)
        #expect(h["\"ui\""] == .string)
        #expect(h["1000"] == .number)
        #expect(h["-0.75"] == .number)
        #expect(h["1.5e-9"] == .number)
        #expect(h["6.02E+23"] == .number)
        #expect(h["false"] == .constant)
        #expect(h["\"C:\\\\Program Files\\\\Kime\""] == .string)
        #expect(h["\"https://example.com/?q=a:b\""] == .string)
        #expect(h["{"] == .punctuation)
        #expect(h.kind(":", in: "\"name\": ") == .punctuation)
        #expect(h["\"日本語 ✓\""] == .string)
    }

    // new: JSONC and JSON5 comments, single quotes, unquoted keys, hex and special numbers
    @Test func jsonWithComments() {
        let code = """
        // settings
        {
          /* block */ unquoted: 'single',
          "hex": 0xFF, "inf": Infinity, "nan": NaN, "pos": +1,
          "trailing": [1, 2,],
        }
        """
        for language in ["jsonc", "json5", "json"] {
            let h = Highlighted(code, language)
            #expect(h["// settings"] == .comment)
            #expect(h["/* block */"] == .comment)
            #expect(h["unquoted"] == .property)
            #expect(h["'single'"] == .string)
            #expect(h["0xFF"] == .number)
            #expect(h["Infinity"] == .constant)
            #expect(h["NaN"] == .constant)
            #expect(h["+1"] == .number)
        }
    }

    // new: YAML keys, anchors and aliases, tags, block scalars, flow collections and scalar types
    @Test func yaml() {
        let h = Highlighted(Samples.yaml, "yaml")
        #expect(h["# CI workflow"] == .comment)
        #expect(h["name"] == .property)
        #expect(h["Build & Test"] == .string)
        #expect(h["on"] == .property)
        #expect(h["branches"] == .property)
        #expect(h.kind("[", in: "[main") == .punctuation)
        #expect(h["main"] == .string)
        #expect(h["\"release/*\""] == .string)
        #expect(h["{}"] == .punctuation)
        #expect(h["SWIFT_VERSION"] == .property)
        #expect(h["\"6.2\""] == .string)
        #expect(h["3"] == .number)
        #expect(h["0.5"] == .number)
        #expect(h["0x1F"] == .number)
        #expect(h["true"] == .constant)
        #expect(h["null"] == .constant)
        #expect(h["~"] == .constant)
        #expect(h["&defaults"] == .variable)
        #expect(h["runs-on"] == .property)
        #expect(h["macos-15"] == .string)
        #expect(h["30"] == .number)
        #expect(h["<<"] == .property)
        #expect(h["*defaults"] == .variable)
        #expect(h.kind("-", in: "- uses") == .punctuation)
        #expect(h["uses"] == .property)
        #expect(h["actions/checkout@v4"] == .string)
        #expect(h["'Build it'"] == .string)
        #expect(h["swift build -c release"] == .string)
        #expect(h["# inline comment"] == .comment)
        #expect(h.kind("|", in: "run: |") == .punctuation)
        #expect(h["swift test --parallel"] == .string)
        #expect(h["echo \"done: #not-a-comment\""] == .string)
        #expect(h[">-"] == .punctuation)
        #expect(h["This is folded"] == .string)
        #expect(h["text."] == .string)
        #expect(h.kind("if", in: "if: ") == .property)
        #expect(h.kind("os", in: "{ os:") == .property)
        #expect(h["\"16.0\""] == .string)
        #expect(h["!!set"] == .attribute)
        #expect(h.kind("?", in: "? a") == .punctuation)
        #expect(h["---"] == .punctuation)
        #expect(h["second"] == .property)
        #expect(h["..."] == .punctuation)
    }

    // new: TOML tables, keys (bare, quoted, dotted), every string form, numbers, dates and arrays
    @Test func toml() {
        let h = Highlighted(Samples.toml, "toml")
        #expect(h["# Package manifest"] == .comment)
        #expect(h["title"] == .property)
        #expect(h["\"Kime \\\"demo\\\"\""] == .string)
        #expect(h["'1.0.0'"] == .string)
        #expect(h["true"] == .constant)
        #expect(h["3"] == .number)
        #expect(h["0.75"] == .number)
        #expect(h["0xDEAD_BEEF"] == .number)
        #expect(h["0o755"] == .number)
        #expect(h["0b1101"] == .number)
        #expect(h["1_000_000"] == .number)
        #expect(h["-3.14e+2"] == .number)
        #expect(h.kind("inf", in: "= inf") == .number)
        #expect(h.kind("nan", in: "= nan") == .number)
        #expect(h["1979-05-27T07:32:00Z"] == .number)
        #expect(h["2024-01-15"] == .number)
        #expect(h["[owner]"] == .type)
        #expect(h["\"quoted key\""] == .property)
        #expect(h["site"] == .property)
        #expect(h["url"] == .property)
        #expect(h["[dependencies]"] == .type)
        #expect(h["kime"] == .property)
        #expect(h.kind("version", in: "{ version") == .property)
        #expect(h["features"] == .property)
        #expect(h["\"markdown\""] == .string)
        #expect(h["swift-syntax"] == .property)
        #expect(h["[[targets]]"] == .type)
        #expect(h["# main"] == .comment)
        #expect(h["\"Sources/Shared\""] == .string)
        #expect(h["[targets.settings]"] == .type)
        #expect(h["\"\"\"\nMulti-line\n\"basic\" string\n\"\"\""] == .string)
        #expect(h["'''\\d+ 'raw' text'''"] == .string)
        #expect(h["'C:\\Users\\kime'"] == .string)
        #expect(h["literal_path"] == .property)
    }

    // new: unterminated strings and block scalars end where they must
    @Test func unterminatedData() {
        let json = Highlighted("{\"a\": \"open\n\"b\": 1}", "json")
        #expect(json["\"b\""] == .property)
        let yaml = Highlighted("a: \"open\nb: 2", "yaml")
        #expect(yaml["b"] == .property)
        let toml = Highlighted("a = \"\"\"\nstill\nstring", "toml")
        #expect(toml.within("string") == .string)
    }
}
