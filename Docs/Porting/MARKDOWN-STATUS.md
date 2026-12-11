# Markdown implementation notes

For API examples, see the [Markdown guide](../Markdown.md). The parser and highlighter can run on macOS. Rendering and selection require UIKit.

## Where the code is

| Thing | Place |
|---|---|
| Parser, document model, highlighter (pure) | `Sources/KimeMarkdown` |
| Nodes: `MarkdownNode`, `MarkdownDocumentNode`, blocks, selection | `Sources/KimeMarkdownUI` |
| List position keeping (`pinsToEnd`, `maintainsVisibleContentPosition`) | `Sources/KimeLists/Collection/CollectionContentPosition.swift`, `CollectionNodeView.swift` |
| Incremental typesetting of grown text | `Sources/KimeText/CoreText/TextLayout+Typesetter.swift` |
| Guide and reference | `Docs/Markdown.md`, `Docs/Markdown/*.md` |
| Example screens | `Examples/LayoutSpecExamples`, `-example 8` (document), `9` (chat, `-chatSpeed 0–3`), `10` (highlighter and math) |
| Device benchmarks | `Benchmarks/KimeBench/KimeMarkdownBench.swift`, `Benchmarks/Shared/FrameDriver.swift`, `TextContentSampler.swift` |
| Client conformance sample | `Sources/KimeClientConformance/KimeMarkdownClient.swift` |

## Layout regression coverage

A vertically scrolling document can contain code, tables and formulas that scroll horizontally. Two details prevent a nested layout pass from re-entering the parent.

- A cached measurement must supersede a pending layout for a different size range. See `LayoutPassReuseTests` for the conditions under which a subnode applies its pending layout.
- `MarkdownHorizontalScrollNode` measures content with one consistent size range. The scroller reattaches content after a transition. `MarkdownBackingTests` covers transitions between scrolling and fixed content.

## Performance checks

Use the [benchmark guide](../../Benchmarks/README.md) to compare static documents, streaming replies and scrolling. Check the visible content samples alongside frame times. An empty cell can arrive on time while its text is still being drawn.
