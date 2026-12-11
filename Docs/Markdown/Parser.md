# The Markdown parser

`KimeMarkdown` turns Markdown source into a `MarkdownDocument`: a tree of `MarkdownBlock`s with
`MarkdownInline` content. It is pure Swift and has no dependencies. Foundation is imported nowhere in the
module. It works on the source's UTF-8 bytes.

```swift
let document = MarkdownParser().parse(text)                 // all extensions on
let strict = MarkdownParser(options: .commonMark).parse(text)

var stream = MarkdownStream()                               // for a reply that arrives in pieces
for await piece in reply { stream.append(piece); render(stream.document) }

let html = document.html()                                   // cmark-compatible HTML
```

## What is supported

- **CommonMark 0.31.2**: the whole specification. The parser ports cmark's algorithms: the block phase from
  `blocks.c` and the inline phase from `inlines.c` (the delimiter stack, the bracket stack, the rule of 3,
  link deactivation).
- **GitHub extensions**, each behind its own flag:
  - tables;
  - strikethrough (`~` and `~~`);
  - task list items;
  - extended autolinks (`www.`, `http(s)://`, `ftp://`, e-mail, `mailto:`, `xmpp:`).

  Each follows cmark-gfm's behavior.
- **Math** and **HTML elements**: Kime extensions, described below.
- **Source ranges**: every block, and every list item, has its `sourceRange` in UTF-8 offsets.
- **HTML rendering**: `MarkdownHTMLRenderer` writes HTML byte for byte as cmark and cmark-gfm do. It is what
  the conformance tests compare against, and a reference for other renderers. With
  `filtersDisallowedRawHTML`, it applies GFM's tag filter.

## Flags

`MarkdownOptions.Extensions`:

| Flag | Effect |
|---|---|
| `.tables` | GFM tables → `.table` |
| `.strikethrough` | `~a~`, `~~a~~` → `.strikethrough` |
| `.taskLists` | `- [ ]`, `- [x]` → `MarkdownListItem.task` |
| `.autolinks` | GFM extended autolinks → `.link` |
| `.math` | `$…$`, `$$…$$`, `\(…\)`, `\[…\]` → `.math`, `.mathBlock` |
| `.htmlElements` | `<br>`, a few inline tags and `<details>` → model nodes |
| `.gitHub` | the four GFM extensions |
| `.all` | everything (the default) |

The option sets are `MarkdownOptions.commonMark` (no extensions), `.gitHub` and `.default` (all).

The GFM tag filter is not a parser flag. The model keeps raw HTML as `.html` either way, and the filter is
applied when HTML is written: `MarkdownHTMLRenderer(filtersDisallowedRawHTML: true)` or
`document.html(filtersDisallowedRawHTML: true)`. It escapes the leading `<` of `title`, `textarea`,
`style`, `xmp`, `iframe`, `noembed`, `noframes`, `script` and `plaintext` tags.

## Math rules (`.math`)

The math rules follow pandoc's `tex_math_dollars`.

**Inline `$…$`.**
- The opening `$` must not be followed by a space, tab or newline.
- The closing `$` must not be preceded by a space, tab or newline, and must not be followed by a digit.
  So `$5 and $10` stays text.
- `\$` is a literal dollar, in text and inside math (where the backslash is kept, as TeX needs it).
- `\x` pairs are skipped while looking for the closer.
- The content is kept verbatim: no emphasis, links, entities or escapes inside.

**`$$…$$` and `\[…\]` inside a paragraph.**
- They are display math found inline.
- When they are the only thing in the paragraph (`$$x$$` on its own, possibly over several lines), the
  paragraph becomes a `.mathBlock`.
- When the paragraph has other text, they become an inline `.math` (the model has no display flag on
  inline math). The HTML renderer writes them like inline math.
- *This is the decision for display math within a paragraph.*

**Fenced display math.**
- A line that is only `$$` or `\[` (up to three spaces of indentation) opens a math block, like a code
  fence. It can interrupt a paragraph.
- The first later line that ends in `$$` or `\]` closes it. Text before the closer on that line belongs to
  the math.
- An unclosed block runs to the end of its container.

**`\(…\)`** is inline math. `\[…\]` is display math as above.
- With `.math` on, these two pairs are no longer escapes, but only when a closer follows in the same
  paragraph. Otherwise `\(` and `\[` stay the CommonMark escapes for `(` and `[`.

**Code wins.**
- Code spans are resolved first, and math content cannot contain a backtick. So `` $a `b$` `` is text
  followed by the code `b$`.
- Code blocks never contain math.

HTML output: `<span class="math inline">\(…\)</span>` and `<div class="math display">\[…\]</div>`, the
convention KaTeX's and MathJax's auto-render use.

## HTML element rules (`.htmlElements`)

**Line breaks.** `<br>`, `<br/>` and `<br />`, in any case and with attributes, become `.lineBreak`.

**Spans.** These inline tags become `.span(kind, content)`, with the content parsed as inlines:

| Tag | Kind |
|---|---|
| `<sub>` | `.subscript` |
| `<sup>` | `.superscript` |
| `<kbd>` | `.keyboard` |
| `<mark>` | `.highlight` |
| `<u>`, `<ins>` | `.underline` |

- A span needs a matching closing tag in the same paragraph.
- Spans nest properly with links and emphasis. They are matched like brackets, so a span cannot cross a
  link or an emphasis boundary. Anything that would cross stays raw.
- An unmatched tag stays `.html`.

**Details.** `<details>` becomes `.details(MarkdownDetails)`.
- The opening line is exactly `<details>` or `<details open>` (any attributes; `open` sets `isOpen`).
  `<summary>…</summary>` may follow on the same line, or be the next line on its own.
- The summary is parsed as inlines.
- The lines after it are parsed as blocks: the body, with no blank line needed.
- A line that is exactly `</details>` closes the innermost open details. It does not close it when it sits
  inside fenced code, math or a literal HTML block.
- Details nest. An unclosed one runs to the end of its container.
- A `<details>` line with anything else on it is an ordinary HTML block.

**Everything else**, and all of the above with the flag off, stays `.html` exactly as CommonMark parses it.

## Streaming: identity rule and cost model

`MarkdownStream.append(_:)` adds text. After every append:

- **Equivalence.** `stream.document` equals `MarkdownParser(options:).parse(stream.source)`, ignoring
  identifiers. This holds for any way of cutting the text into pieces: inside a UTF-8 sequence or grapheme
  cluster, between `\r` and `\n`, in a fence, a table delimiter row or a link reference definition.
- **Identity rule** (documented on `MarkdownBlockID`).
  - A block or list item keeps the identifier of the block in the previous document that has the same
    parent and starts at the same UTF-8 offset, whatever its kind became. A paragraph that turns into a
    setext heading or a table keeps its identifier, and so does a list that gains items.
  - Every other block gets a new identifier, larger than any handed out before. Identifiers are unique
    within a document and never reused by a stream.
  - `parse` numbers blocks 1, 2, 3, … in pre-order, so a whole parse is deterministic.
- **Change report.**
  - `changedBlockIndexes` lists the top-level blocks whose value changed in the last append.
  - `removedBlockIDs` lists top-level identifiers that disappeared, for example when a paragraph and the
    `===` under it merge into a heading.
- **Cost.**
  - The stream keeps a *checkpoint*: the start of the line where the top-level block still open after the
    last complete line begins. Everything before it is final.
  - An append re-parses only from the checkpoint to the end of the source: the open top-level block plus
    the new text. It rebuilds only those blocks.
  - Final blocks are not touched, except by late definitions.
  - `MarkdownStreamTests.appendCostIsBoundedByTheOpenBlock` streams a 300 KB document in 30-byte pieces.
    It checks that no append parses more than 4 KB, and that the total parsing stays proportional to
    the source size.
- **Late link reference definitions.**
  - Each final block records the labels it looked up.
  - When a definition appears, changes or disappears, the final blocks that looked up that label are
    re-parsed from their own source slice. Only those blocks are re-parsed.
  - If a slice no longer parses as one block (it does not happen in practice), the stream re-parses
    everything, keeping identifiers under the identity rule.
- `reset()` empties the stream. `source` returns the text so far.

Because the stream equals a whole parse of the prefix, an unfinished construct looks the way CommonMark
reads it. For example, `**bold` is literal `**bold` until the closer arrives, and an unclosed code fence
holds the rest of the text.

## Robustness

**Time.** Every input parses in linear time. The parser ports cmark's linearity measures:
- `openers_bottom` per delimiter kind;
- a memo of backtick-run positions;
- one-shot flags for unclosed comments, processing instructions, declarations and CDATA.

It adds its own for the extensions:
- math closer memos;
- failed-domain memos for autolinks;
- a limit of 0x80000 padded table cells.

**Depth.** Nothing recurses on input depth, and both nesting caps keep the content as text rather than
dropping it:
- Blocks nest at most 96 deep. A deeper `>` or list marker is text.
- Inlines nest at most 48 deep. Deeper emphasis, links and spans are flattened into their parent.

**Tests.**
- `PathologicalTests` runs 32 inputs modeled on cmark's `pathological_tests.py` plus the extensions. Each
  runs at two sizes, with a time bound and a growth bound.
- `FuzzTests` throws deterministic random Markdown-like and random-scalar text at every option set, the
  renderer and the stream.

Hot paths use no `Regex` or `NSRegularExpression`.

## Conformance

- **CommonMark 0.31.2**: 652 of 652 spec examples pass (`CommonMarkSpecTests`).
- **GFM spec** (`gfm-spec.txt`, extension examples): 24 of 24 pass.
- **cmark-gfm extension tests** (`gfm-extensions.txt`): 27 of 30 pass. The three that fail, recorded as
  known issues:
  - Examples 23, 24 and 25 are footnotes, which Kime does not support (there is no footnote node in the
    model).

  The example marked `<IGNORE>` is only checked to terminate.

Known deviations from cmark-gfm, none of them covered by a spec example:
- **Paragraph before a table.** It is parsed like any other paragraph: it can hold link reference
  definitions, and its `\|` is not unescaped. In cmark-gfm, these lines go through the table's row
  parser.
- **Task markers.** A task marker is recognized after any list marker. cmark-gfm only recognizes one when
  the item starts at the line's start.
- **Wide tables.** A table ends at the row that would exceed the padded-cell limit.
- **Nesting.** The nesting caps above apply.

## Throughput

Measured with `KIME_PURE=1 swift test -c release --filter ThroughputTests` on a generated, realistic 1 MB
document (4,857 blocks: paragraphs with inline markup, lists, tables, code, quotes, math, details) on the
development Mac:

| Operation | Speed |
|---|---|
| `MarkdownParser.parse` | ≈ 40 MB/s |
| HTML rendering | ≈ 70 MB/s |
| `MarkdownStream`, 30-byte appends | ≈ 2.7 MB/s of source (≈ 90,000 appends/s) |

## Limits

- **No footnotes.** The model has no footnote node.
- **No other GFM extras.** There are no front matter or heading anchors.
- **One huge top-level block.** The stream's checkpoint is a top-level block. A single top-level block
  that grows without end, such as a 1 MB list with no blank-line break out of it, is re-parsed whole on
  each append, so streaming it is quadratic. Ordinary replies close their top-level blocks often.
- **Display flag.** Inline `.math` does not record whether it came from `$$`/`\[` (display) or `$`/`\(`.
- **HTML elements.** Only the listed elements are recognized. Attributes other than `open` on `<details>`
  are ignored.
