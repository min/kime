# Code highlighting

`KimeMarkdown` colours fenced code blocks through the `CodeHighlighter` protocol. The default,
`BuiltInCodeHighlighter`, is a set of hand-written lexers in `Sources/KimeMarkdown/Highlighting/`. It
has no dependencies, no grammar files, no regular expressions (neither `NSRegularExpression` nor
Swift `Regex`) and no UIKit.

```swift
let highlighter = BuiltInCodeHighlighter()
let tokens = highlighter.tokens(code: "let x = 1", language: "swift")  // [CodeToken]?
```

The highlighter never guesses. A `nil` or unknown language returns `nil`, and the block renders as
plain text. Empty code in a known language returns `[]`.

## Languages and aliases

Names are matched after trimming and lowercasing, so `Swift`, ` swift ` and `SWIFT` all select Swift.
`BuiltInCodeHighlighter.supportedLanguages` lists every accepted name.

| Language | Accepted names |
|---|---|
| Swift | `swift` |
| Objective-C | `objc`, `objective-c`, `objectivec`, `obj-c`, `m`, `mm`, `objective-c++`, `objc++` |
| C | `c`, `h` |
| C++ | `cpp`, `c++`, `cc`, `cxx`, `hpp`, `hh`, `hxx` |
| C# | `csharp`, `cs`, `c#` |
| Java | `java` |
| Kotlin | `kotlin`, `kt`, `kts` |
| Go | `go`, `golang` |
| Rust | `rust`, `rs` |
| JavaScript | `javascript`, `js`, `jsx`, `mjs`, `cjs` |
| TypeScript | `typescript`, `ts`, `tsx`, `mts`, `cts` |
| Python | `python`, `py`, `python3`, `py3`, `pyi` |
| Ruby | `ruby`, `rb` |
| PHP | `php` |
| SQL | `sql`, `mysql`, `postgresql`, `postgres`, `sqlite`, `plsql` |
| JSON | `json`, `jsonc`, `json5`, `jsonl`, `geojson`, `webmanifest` |
| YAML | `yaml`, `yml` |
| TOML | `toml` |
| HTML | `html`, `htm`, `xhtml`, `vue`, `svelte` |
| XML | `xml`, `svg`, `plist`, `xsd`, `xsl`, `xslt`, `rss`, `atom`, `xaml`, `storyboard`, `xib` |
| CSS | `css` |
| SCSS | `scss`, `sass`, `less` |
| Markdown | `markdown`, `md`, `mdown`, `mkd` |
| Shell | `shell`, `sh`, `bash`, `zsh`, `ksh`, `fish`, `shellscript`, `bats`, `envrc` |
| Console session | `console`, `shell-session`, `terminal`, `shellsession` |
| Diff | `diff`, `patch`, `udiff` |
| Dockerfile | `dockerfile`, `docker`, `containerfile` |
| Makefile | `makefile`, `make`, `mk`, `mak` |

`console` is a terminal transcript, not a script. Lines that start with a `$ ` or `% ` prompt, and
`> ` continuation lines after a line ending in `\`, are highlighted as shell. Every other line is
output and stays plain.

To accept more names, map them to a supported name:
`BuiltInCodeHighlighter(aliases: ["swiftui": "swift", "zshrc": "zsh"])`.

## Token kinds per family

Kinds are the existing `CodeTokenKind` cases. No kind was added.

| Family | Kinds and what they mark |
|---|---|
| C family (Swift, Objective-C, C, C++, C#, Java, Kotlin, Go, Rust) and scripting (JavaScript, TypeScript, Python, Ruby, PHP, SQL) | `keyword`. `type`: built-in types, type declarations, capitalized names where the language uses that convention. `function`: called and declared names, built-in functions. `property`: names after `.`, `->` or `::`, Swift `.member`. `variable`: `$var`, Ruby `@ivar`, Ruby symbols, SQL parameters. `constant`: `true`, `nil`, `ALL_CAPS`. `attribute`: `@attr`, `#[attr]`, `[[attr]]`, preprocessor directives, decorators. `string`, including interpolation delimiters, regex literals and C `#include <…>`. `number`. `comment`. `operator`. `punctuation`. `tag`: the PHP `<?php` and `?>` markers. |
| JSON | `property` (keys), `string`, `number`, `constant` (`true`, `false`, `null`, `NaN`, `Infinity`), `comment` (JSONC and JSON5), `punctuation` |
| YAML | `property` (keys), `string`, `number`, `constant` (booleans and null), `variable` (anchors and aliases), `attribute` (tags), `comment`, `punctuation` (indicators and document markers) |
| TOML | `type` (table headers), `property` (keys), `string`, `number` (including dates), `constant`, `operator`, `comment`, `punctuation` |
| HTML / XML | `tag`, `attribute` (attribute names, doctypes, processing instructions), `string`, `constant` (entities), `comment`, `punctuation`. `<script>` and `<style>` contents go to the JavaScript, TypeScript, JSON or CSS lexer. |
| CSS / SCSS | `tag` (element selectors), `type` (classes, ids, placeholders), `keyword` (at-rules, pseudo-classes, `!important`), `attribute`, `property`, `variable` (custom properties, `$vars`), `function`, `number` (with units, hex colours), `string`, `operator`, `comment`, `punctuation` |
| Markdown | `keyword` (headings), `constant` (emphasis, strikethrough), `string` (code spans, link destinations, unknown fenced code), `tag` (link text, inline HTML), `attribute` (fence info strings), `punctuation` (list, quote, table and fence markers). Fenced code in a known language is highlighted by that language's lexer. |
| Shell | `function` (command names), `keyword`, `variable` (`$x`, `${…}`, `$1`, `$@`, assignment names), `string` (quotes and here-doc bodies), `keyword` (here-doc delimiters), `number`, `operator` (`|`, `&&`, `;;`, redirections), `punctuation` (`$(`, `)`, backticks, `[[`), `comment` |
| Console | `punctuation` (prompts), then shell kinds on command lines |
| Diff | `inserted`, `deleted`, `keyword` (file headers: `diff`, `index`, `---`, `+++`, `new file`, `rename`), `attribute` (`@@ … @@` hunk headers and normal-diff commands such as `2c2`), `comment` (`\ No newline at end of file`) |
| Dockerfile | `keyword` (instructions, `AS`, `HEALTHCHECK … CMD`), `comment`. The rest of each instruction uses shell kinds: commands in `RUN`, `CMD` and `ENTRYPOINT`, assignments in `ENV`, `ARG` and `LABEL`. |
| Makefile | `variable` (assignment names, `$(VAR)`, `$@`, `$<`), `operator` (`=`, `:=`, `?=`, `+=`, `!=`, `:`), `function` (rule targets, `$(function …)` names), `keyword` (directives, special targets such as `.PHONY`), `string` (`define` bodies), `comment`, `punctuation`. Recipe lines use shell kinds, with Make expansions. |

## Guarantees

Every guarantee has a test in `Tests/KimeMarkdownTests/Highlighting/`.

| Guarantee | Test |
|---|---|
| Tokens are ordered, do not overlap, stay inside the UTF-16 length, are never empty, and never split a surrogate pair. | `HighlighterInvariantTests`: `randomInputIsWellFormed` (seeded fragment soup), `randomScalarsAreWellFormed` (random scalars including astral planes), `mutatedSamplesAreWellFormed` (every sample cut and spliced, in every language, also with `\r\n` and tabs), `adversarialInputsAreLinear`. Checked by `tokenInvariantViolation`. |
| It never crashes and runs in linear time. | `adversarialInputsAreLinear`, in every language, with a 3-second bound per input even in debug builds. The inputs: 100 KB of each of 30 repeated characters (quotes, comment and bracket openers, `$`, `#`, `\`, an emoji, …), 20 openers left unterminated before 50 KB of text or lines, 14 openers nested 10,000 deep (interpolations, substitutions, brackets, tags), and 24 repeated patterns that trip backtracking (`*a `, `![a](`, `<<A\n`, `@@ `, …). The lexers use no recursion on input. The C-like and shell lexers keep an explicit frame stack. Failed searches are remembered per line, so nothing is rescanned. |
| An unterminated construct at the end is highlighted to the end. Single-line strings end at the line end. | `unterminatedConstructs`, `nestedInterpolation`, `deeplyNestedTemplates`, `unterminatedData`, `unterminatedMarkup`, `unterminatedShell`, plus the adversarial cases. |
| Prefix stability: the tokens of any prefix that ends at a line boundary are a prefix of the full result (the last token may differ). This lets streaming text be highlighted again cheaply. | `HighlighterInvariantTests.prefixesAreStable`, with every sample cut at every line boundary, for `\n` and `\r\n`. |
| Each language matches a hand-written 30–60 line sample. | `CFamilyHighlightTests`, `ScriptingHighlightTests`, `DataHighlightTests`, `MarkupHighlightTests`, `ToolsHighlightTests`, with samples in `Samples+*.swift`. |
| The public API is `Sendable` and safe to call from many tasks. | `HighlighterAPITests.highlightsConcurrently` |

## Performance

`HighlighterThroughputTests` highlights about 500 KB per language (the golden sample repeated) and
prints the rate in MB/s. Use a release build for numbers that mean anything:

```sh
KIME_PURE=1 swift test -c release -Xswiftc -enable-testing --filter HighlighterThroughput
```

Measured on an Apple Silicon Mac, release build, about 500 KB per language:

| Family | MB/s | Per language |
|---|---|---|
| C family | 199 | Swift 168, Objective-C 207, C 203, C++ 195, C# 222, Java 214, Kotlin 181, Go 208, Rust 204 |
| Scripting | 216 | JavaScript 212, TypeScript 196, Python 212, Ruby 228, PHP 239, SQL 216 |
| Data | 311 | JSON 275, YAML 306, TOML 365 |
| Markup | 267 | HTML 252, XML 323, CSS 239, SCSS 257, Markdown 282 |
| Tools | 251 | shell 214, console 229, diff 429, Dockerfile 273, Makefile 203 |

Debug builds run about 100 times slower: 1–3 MB/s for the C-like lexers, 10–30 MB/s for the others.

## Plugging in another highlighter

`CodeHighlighter` is a single method. Return `nil` for languages you do not handle:

```swift
struct TreeSitterHighlighter: CodeHighlighter {
    func tokens(code: String, language: String?) -> [CodeToken]? { … }
}
```

Tokens must be in order, must not overlap, and must be UTF-16 offsets into `code`.

To use your own highlighter for some languages and the built-in one for the rest, chain them:

```swift
let highlighter = TreeSitterHighlighter().fallingBack(to: BuiltInCodeHighlighter())
// or: FallbackCodeHighlighter(primary: TreeSitterHighlighter(), fallback: BuiltInCodeHighlighter())
```

The primary highlighter is asked first. The fallback is used only when the primary returns `nil`.

To add a built-in language:
1. Add a case and its names to `HighlightLanguage`.
2. Dispatch it in `lex`.
3. Either add a `CLikeLanguage` table to `CLikeLanguages` (for brace or keyword languages), or write a lexer that feeds a `TokenSink`. `TokenSink` drops empty tokens, clips overlaps and merges neighbouring tokens of the same kind. Keep lookahead within the current line, and classify code units ≥ 0x80 as one class.
4. Add a sample to `Samples`, a golden test, and the name to `canonicalLanguages` so the invariant tests cover it.

## Known limits

These are lexers, not parsers. They classify tokens by local context.

- **Swift, Kotlin, C#, Java:** a type is recognized by its capital letter, its declaration, or a
  built-in name. A lowercase type (`var x: foo`) is plain. C# `[Attr]` attributes come out as types,
  not attributes (the `@` and `#[…]` forms of other languages are attributes).
- **C, C++, Objective-C:** macros are not expanded. A type defined by `typedef` or a macro is plain
  where it is used, unless it is capitalized or ends in `_t`.
- **JavaScript, TypeScript:** JSX and TSX markup is lexed as code (tags come out as operators and
  names). Whether `/` starts a regex or divides is decided by the previous token, which can be wrong
  after a `)` that ends an `if (…)` condition.
- **Ruby, PHP:** here-docs (`<<~EOS`, `<<<EOT`) are not recognized. Their bodies are lexed as code.
  Ruby `%w[]` and `%q{}` literals are not recognized. PHP text outside `<?php … ?>` is lexed as PHP.
- **Python:** f-string format specs (`{x:>10}`) are highlighted as code.
- **SQL:** one keyword table covers all dialects. Dialect-only keywords may be plain.
- **YAML:** colouring goes a line at a time, so a plain scalar that continues on the next line may
  have that line coloured as a key or as another type.
- **CSS:** inside a block, `name:` followed by a value is taken as a declaration. A nested SCSS
  selector with a pseudo-class (`a:hover { … }`) is told apart only by the `{` later on the same line.
- **Markdown:** the setext heading text (the line above `===`) stays plain, because colouring it would
  need lookahead past a line end. Inline constructs that span lines are not followed.
- **Shell:** keywords are recognized in command position only. `case` patterns stay plain. Inside
  `$(( ))` only numbers and variables are coloured, not the operators. zsh and fish syntax that differs from bash is lexed as
  bash.
- **Diff:** a word diff or a combined diff (`@@@`) is shown with the same rules as a unified diff.
- **Dockerfile:** the exec form (`CMD ["a", "b"]`) is lexed as JSON when it fits on one line. Parser
  directives (`# syntax=…`) are shown as comments.
- **Makefile:** conditional and function syntax is coloured but not parsed. Recipe lines must start
  with a tab (`.RECIPEPREFIX` is ignored).
