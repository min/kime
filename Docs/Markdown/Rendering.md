# Rendering Markdown: KimeMarkdownUI

`KimeMarkdownUI` draws a `MarkdownDocument` (the model from `KimeMarkdown`, which it re-exports) with Kime
nodes. It handles static documents and streaming text such as replies from a language model: each update
is diffed by block identifier, and only the blocks that changed are rebuilt and measured again.

## API

```swift
import KimeMarkdownUI

// From a string (uses the parser) …
let node = MarkdownNode(markdown: "# Hello\n\nSome *text*.")

// … or from a document you already have.
let node = MarkdownNode(document: document, style: .default)

// Streaming: append chunks as they arrive. The node keeps a MarkdownStream.
node.append(markdown: chunk)
node.finishStreaming()             // the reply is complete: show any held-back last line
node.set(markdown: wholeText)      // replace everything, new stream
node.document = newDocument         // or set a document directly (from any thread)

// Behaviour
node.baseURL = URL(string: "https://example.com/docs/")   // relative links and images
node.onLinkTap = { url in … }        // default: open http, https and mailto with UIApplication
node.onImageTap = { image, url in … }
node.onTaskToggle = { id, checked in … }   // nil: checkboxes are read-only
node.onCopyCode = { code, language in … }  // also copies to the pasteboard on iOS
node.highlighter = MyHighlighter()          // default BuiltInCodeHighlighter()
node.mathRenderer = MyMathRenderer()        // default nil: LaTeX source is shown
node.imageLoader = myLoader                 // default ImageLoading.loader
node.imageCache = myCache                   // default ImageLoading.cache
node.imageRequestModifier = { request in request.options… }
node.blockNodeProvider = { block in
    if case .codeBlock(let code) = block.content, code.language == "chart" { return ChartNode(code.code) }
    return nil                              // nil: the standard rendering
}
node.markdownStyle = style                  // (`style` is the node's layout style)
```

`MarkdownBlockNode` shows one block on its own and updates in place, for hosts that lay blocks out
themselves (list cells):

```swift
let environment = MarkdownEnvironment(style: .default)
var blockNode = MarkdownBlockNode.node(block: block, reusing: nil, environment: environment)
// later, for a newer version of the block (same id):
blockNode = MarkdownBlockNode.node(block: newer, reusing: blockNode, environment: environment)
// `node(block:reusing:)` returns the same node when it can show the block, else a new one.
// `canUpdate(block:)` / `update(block:)` do the same in two steps; `restyle()` rebuilds.
```

Every `MarkdownNode` has one `MarkdownEnvironment` (`node.environment`): the style, traits, callbacks,
loaders and every per-document cache and state (open `<details>`, image sizes, rendered formulas, running
background work). Blocks hosted elsewhere share an environment the same way. `waitForPendingWork()`
returns when highlighting, formula rendering and inline images started so far are done (tests, snapshots).

Other public types: `MarkdownStyle` (with nested element styles), `MarkdownFont`, `MarkdownCodeTheme`,
`MarkdownMathRenderer` / `MarkdownMathImage`, `MarkdownEnvironment.Traits`.

## Styling

`MarkdownStyle` is a `Sendable`, `Equatable` value with a style per element: `body`, `headings` (6),
`link`, `inlineCode`, `spans` (sub/superscript, keyboard, highlight, strikethrough), `codeBlock`,
`codeTheme`, `blockQuote`, `list`, `table`, `thematicBreak`, `image`, `math`, `details`, `html`, and
`blockSpacing`. Start from `.default` and change what you need:

```swift
var style = MarkdownStyle.default
style.body.font = .system(size: 16, relativeTo: .body)
style.codeBlock.wrapsLines = true
style.table.stripeColor = .secondarySystemBackground
style.html.display = .hidden
style.codeTheme[.keyword] = .systemPurple
```

- **Fonts** are `MarkdownFont`s: a base font and the text style it scales with
  (`UIFontMetrics(forTextStyle:)`), or `nil` for a fixed size. The node resolves them for the current
  content size category; bold and italic variants are derived (a synthetic slant when a font has no italic).
- **Colours** are `UIColor`s; the defaults are dynamic system colours. Colours resolve when drawing, and
  bitmaps made from colours (checkbox and disclosure symbols) are redrawn for light or dark.
- **Trait changes**: a change of content size category, light/dark or layout direction on the
  `MarkdownNode`'s trait collection rebuilds every block in place (same nodes) and re-measures. A host of
  standalone `MarkdownBlockNode`s sets `environment.traits` and calls `restyle()` on its blocks.

## Elements

| Element | Rendering | Options and fallbacks |
| --- | --- | --- |
| Paragraph, heading | A `TextNode` per block. Headings use their level's font and colour, spacing before/after; optional divider (levels 1–2 by default). | |
| Emphasis, strong, strikethrough | Font traits; Kime strikethrough decoration. | `spans.strikethroughColor` |
| Inline code | Monospaced, rounded background (`.textBackgroundBorder`), hair-space padding that copies as nothing. | `inlineCode.scalesWithText`, `relativeSize` |
| Links | `.link` attribute, link colour, touch highlight by `TextNode`. | Relative destinations resolve against `baseURL`; destinations that are not URLs are percent-encoded first. |
| Soft / hard break | Space / U+2028 line separator. | |
| Sub/superscript | Smaller font (`scriptScale`), baseline shifted (`kCTBaselineOffset`). | |
| Keyboard | Monospaced, rounded box with border, drawn behind the glyphs. | |
| Highlight, underline | Background border; underline decoration. | |
| Inline image | Attachment once loaded, at most `image.inlineMaximumLineHeights` lines tall. | Before it loads, or when it fails: the alt text in secondary colour. |
| Inline math | Attachment from `mathRenderer`, baseline aligned using the image's descent; copies as `$latex$`. | No renderer, or while rendering, or on failure: the LaTeX source in `math.sourceFont`. |
| Inline HTML | Source as plain text. | `html.display = .hidden`; comments never show. |
| Lists | One row per item: marker column on the leading edge, content after. Ordered markers count from `start` and are right-aligned in a column as wide as the widest marker; bullets change with depth. Any depth. Tight / loose item spacing. | `list.bullets`, `minimumMarkerWidth`, `markerSpacing` |
| Task items | SF Symbol checkbox. Read-only unless `onTaskToggle` is set; then a toggle button. | `checkedSymbol`, `uncheckedSymbol`, colours, `strikesThroughCheckedItems` |
| Block quote | A bar on the leading edge, the quoted blocks after it; nests. | `blockQuote.barColor`, `barWidth`, `spacing`, `textColor` |
| Code block | Monospaced on a rounded background; header with the language and a Copy button. Scrolls horizontally, or wraps. Colours from highlighter tokens (UTF-16 ranges) via `codeTheme`. | `codeBlock.wrapsLines`, `showsHeader`, titles. Unknown language or `nil` tokens: plain text. The pasteboard is not used on tvOS; the Copy button shows there only with `onCopyCode`. |
| Table | A grid of cells: header row styled, per-column alignment, borders (grid spacing over a border-coloured background) or stripes, wrapping cells. Columns take their natural width up to `maximumColumnWidth`; when too wide they shrink, never below their widest word or `minimumColumnWidth`; past that the table scrolls horizontally. | `table.*` |
| Thematic break | A line with vertical padding. | `thematicBreak.*` |
| Block image (a paragraph holding only an image, optionally linked) | `AsyncImageNode` as wide as the space (or its own width) at its aspect ratio; `image.placeholderHeight` and colour before the size is known. Tap: the link if any, else `onImageTap`. | `image.scalesUpToFillWidth`, `cornerRadius` |
| Display math | The rendered formula centred; scrolls when too wide. | No renderer: LaTeX source in the code font, centred. |
| Details | Disclosure row with the summary; tapping toggles the body. Open state is kept in the environment, so it survives document updates; `open` in the source sets the initial state. | `details.*` |
| HTML block | Source as plain text. | `html.display = .hidden`; comments show nothing and take no spacing. |
| Custom | `blockNodeProvider` may return a node for any top-level block; it is hosted at full width and kept across updates of the same block. | |

## Updates

Applying a document (`document =`, `append`, `set`) diffs blocks by `MarkdownBlockID` at every level —
top-level blocks, blocks inside quotes and details, list items (`MarkdownListItem.id`) and their blocks:

1. **Equal content**: the same node, untouched; its cached layout stays valid and it is not measured again.
2. **Same id, same kind** (text, list, code, table, …): the node is updated in place.
3. **Otherwise** (new id, or the kind changed): a new node; nodes whose ids disappeared are dropped.

An equal document is a no-op. Proven by `MarkdownUpdateTests`:
`appendingToTheLastParagraphKeepsTheOtherBlocks` (50 blocks; the other 49 are the same objects and their
layout computation count is unchanged), `equalDocumentDoesNothing`, `identityRules`, `nestedIdentity`,
`streamingSequence`, `standaloneBlockNode`; details state across updates in `MarkdownBlockTests.detailsToggle`.

Blocks are stacked with an internal column layout instead of a stretching `StackLayout`: a stack measures
its children with an undefined (NaN) parent height, which never matches a node's cached layout, so every
child would be measured again whenever the stack is (see *Known limits*).

Code highlighting keeps the tokens that lie in the unchanged prefix of streamed code while new tokens are
computed, so a growing code block does not flash plain.

## Threading

- `document`, `set(markdown:)`, `append(markdown:)` and every property may be set from any thread, before
  or after the node is loaded, like `TextNode.attributedText`. Updates are serialised per node; building
  nodes and measuring run on the calling thread; subnodes are inserted on main by the layout pass.
- Highlighting runs off the main thread: when a code block is built on main, tokens are computed in a
  background task and applied when ready (the block re-measures); built off main, tokens are computed inline.
- Formula rendering and inline images load in background tasks, deduplicated per environment; the waiting
  blocks rebuild when they arrive. Block images load through `AsyncImageNode`.
- No `@unchecked Sendable`; state lives in `Mutex`es. Tests run clean under Thread Sanitizer.

## Views and layers

A block entering the screen moves few views into the window (`MarkdownNodeBacking`). Every node is
layer-backed unless it needs a view: text with links (its touches, highlight and long press), task
checkboxes that toggle, `<details>` summaries, block images, the Copy button, the scroll node of a code
block, table or formula, and every node above one of those (a layer-backed node cannot hold a view).
Nodes created while a reply streams, and block nodes an app makes with `MarkdownBlockNode.node(block:…)`,
stay view-backed with everything below them. Blocks from `MarkdownNode.blockNodes` and
`MarkdownDocumentNode.blockNode(id:)` may be layer-backed: use `layer`, not `view`, on those.

The backing is chosen when a block is built or rebuilt, for nodes that are not loaded yet. When a loaded
layer-backed block would need a view (a link appears in text that had none, `onTaskToggle` is set), its
owner replaces it with a new node.

A code block, table or formula gets a `UIScrollView` only while it is wider than the space available
(`MarkdownHorizontalScrollNode` moves its content into a `MarkdownScrollerNode`, created the first time).
Content that fits sits in the scroll node directly. A streamed line or a narrower width makes the block
scroll at its next layout; a wider width stops it scrolling.

Pinned by `MarkdownBackingTests` (views per kind of block, accessibility, link taps and toggles after a
load, colours, anchoring, scrolling).

## Accessibility

- Text blocks are accessibility elements reading their text (attachments read as their alt text or LaTeX).
- Headings have the header trait. Paragraphs with links have the link trait and one custom action per link
  (“the docs”), so every link is reachable.
- List items read their marker first: “Bullet, milk”, “3., eggs”, “Checked, bread”. Interactive checkboxes
  are toggle buttons with a value.
- Code blocks announce “Code block, swift” (the header), and the Copy button is “Copy code”.
- Block images use their alt text (or title) with the image trait (plus link or button when tappable).
- Tables: every cell is its own element in reading order (row by row); header cells have the header trait
  and body cells carry their column's header as the accessibility value.
- Details summaries are buttons with “Expanded” / “Collapsed”.
- Display math with a renderer reads its LaTeX source.

## Right to left

With a right-to-left layout direction (trait or application), list markers, the quote bar, table columns
and the code header mirror to the leading (right) side. Text uses natural alignment — right in a
right-to-left interface, as `UILabel` — while the writing direction follows the text itself. Explicit
table alignments (`:--`, `--:`) are physical, as in HTML.

## Hooks for wave 2

- **Selection**: `MarkdownNode.textSegments` and `MarkdownBlockNode.textSegments` (internal) list every
  text node in reading order as `MarkdownTextSegment(node:role:separator:)`. `role` is `.content`,
  `.listMarker` or `.codeHeader` (a selection may skip the last two); `separator` is what joins a segment
  to the next: `.paragraph` between blocks, `.newline` between list items, table rows and code header and
  code, `.tab` between table cells and between a marker and its item, `.none` after the last. Hidden
  bodies of closed details are not listed; a display formula drawn as an image has no segment. Copying uses
  `NSAttributedString.plainText(range:)`, which honours the `TextBackedString`s the builder sets (inline
  code padding copies as nothing, math as `$latex$`, images as alt text, checkboxes as `[x]`/`[ ]`).
- **List cells**: `MarkdownBlockNode` works standalone; share one `MarkdownEnvironment` between the cells
  of a document so details state, image sizes and formulas are shared. Blocks report async size changes
  to their parent chain, or, when standalone, call `setNeedsLayoutFromAbove` on their host.
- **Environment**: all per-document shared state is in `MarkdownEnvironment` (`Configuration` and
  `SharedState` mutexes).

## Known limits

- The parser is a stub in this branch: `init(markdown:)`, `set(markdown:)` and `append(markdown:)` trap
  until it lands; their tests are disabled (“needs the parser; enabled at integration”).
- Inline images and formulas inside table cells and headings load like elsewhere, but an image taller than
  `inlineMaximumLineHeights` lines is scaled down.
- A display formula wider than the screen scrolls; it is never scaled down.
- Kime's node layout cache compares parent sizes with `==`, so a NaN parent dimension (what `StackLayout`
  passes when its own height is not fixed) never hits the cache. KimeMarkdownUI avoids stacks for blocks,
  but a `MarkdownNode` placed in a vertical `StackLayout` by an app is measured again whenever that stack
  is. See the proposal in the integration report.
- In tests the Copy button's pasteboard write is switched off (`environment.copiesToPasteboard`), because
  the simulator pasteboard can block a test process.
- Showcase references are tied to the iPhone 17 / iOS 26.5 simulator; other runtimes render text slightly
  differently.
