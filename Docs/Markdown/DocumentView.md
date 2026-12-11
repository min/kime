# Long documents and Markdown in list cells

`KimeMarkdownUI` has two ways to show Markdown:

- `MarkdownNode` lays out every block of the document in one column. Right for a chat message, a short
  reply, a card: anything that is part of a larger layout.
- `MarkdownDocumentNode` is a scrolling list with one cell per top-level block. Right for a long document
  (a manual, a 5,000-block log) or a long streamed reply that fills the screen.

Both conform to `MarkdownRendering`: the same content API and the same style and handler properties,
declared once, so they cannot drift apart. They also look the same: for the same document and width
the blocks have the same frames (see *Layout parity*).

This page also describes the other case, an app's own list of messages where each cell holds a
`MarkdownNode` that grows while its reply streams (*Markdown in your own list cells*).

## MarkdownDocumentNode

```swift
import KimeMarkdownUI

let documentNode = MarkdownDocumentNode()                 // any thread
documentNode.contentInsets = UIEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
documentNode.onLinkTap = { url in … }                     // every MarkdownNode property works here too
await documentNode.load(markdown: manual)                 // parsed off the main thread

documentNode.scrollTo(heading: "Installation")            // text or GitHub anchor ("#installation")
documentNode.scrollTo(headingAt: 2)
documentNode.scrollTo(block: id, animated: true)
let ids = documentNode.visibleBlockIDs                    // document order

// Streaming
let reply = MarkdownDocumentNode()
reply.followsTail = true
for await chunk in replyStream { reply.append(markdown: chunk) }
reply.finishStreaming()
```

| Member | |
| --- | --- |
| `init(document:style:)`, `init(document:environment:)`, `init(markdown:options:style:)` | Any thread. `init(markdown:)` parses on the calling thread. |
| `document`, `options`, `set(markdown:)`, `append(markdown:)`, `finishStreaming()` | As on `MarkdownNode` (`MarkdownRendering`). Any thread. |
| `load(markdown:) async` | Parses in a detached task, then shows the document; returns when it is on screen. |
| `markdownStyle`, `highlighter`, `mathRenderer`, `baseURL`, `imageLoader`, `imageCache`, `imageRequestModifier`, `blockNodeProvider`, `onLinkTap`, `onImageTap`, `onTaskToggle`, `onCopyCode` | From `MarkdownRendering`, shared with `MarkdownNode`; one `MarkdownEnvironment` for all cells. |
| `animatesUpdates` | Default `false`. When set, insertions, removals and cell size changes animate. |
| `followsTail` / `isFollowingTail` | Keep the view at the end while text arrives, if the reader is at the end. |
| `contentInsets` | Space around the document; blocks are as wide as the view minus left and right insets. |
| `scrollTo(block:)`, `scrollTo(headingAt:)`, `scrollTo(heading:)`, `visibleBlockIDs` | Main actor. Top-level headings only. |
| `blockNode(id:)` | The block's node if its cell exists. |
| `waitForUpdates() async` | Returns when every change so far is applied to the list and laid out. |
| `collectionNode` | The underlying `CollectionNode`, read-only, for advanced use. Its data source, `pinsToEnd` and `maintainsVisibleContentPosition` belong to the document node. |

### Why a CollectionNode

The document node is backed by a `CollectionNode` with a flow layout (no line spacing) and a
`CollectionDiffableDataSource<Section, MarkdownBlockID>`, not a `TableNode`:

- No row chrome to switch off: no separators, selection style, accessory or separator insets, and no
  `UITableViewCell` content view between the list and the block.
- The two content-position policies the document needs (`pinsToEnd`, `maintainsVisibleContentPosition`)
  were added to `CollectionNode` only; it is also the list an app's chat would use, so both cases share
  one implementation.
- Item widths come from the collection view's width minus its content insets, which is exactly the
  column width `MarkdownNode` would get.

### Layout parity

Each cell is the block's `MarkdownBlockNode` below the space that separates it from the previous block,
and the cells are stacked without gaps. The space comes from `MarkdownBlockSpacing`, the rule
`MarkdownNode`'s column uses as well: a heading's own spacing before a heading and after one, the style's
block spacing otherwise, nothing before the first shown block, and collapsed blocks (hidden HTML,
comments) take no space and are skipped when looking for the previous block. A cell's top is therefore
where `MarkdownNode` would put the previous block's bottom, and the block inside it is where
`MarkdownNode` would put it.

Tested by `MarkdownDocumentNodeTests.blockFramesMatchMarkdownNode` (four documents including the
showcase, headings after headings, hidden HTML in the middle and at the start, at 320 and 700 points,
with content insets: every block frame equals `MarkdownNode`'s, the content height equals its height,
and on screen the content starts after the insets), and by `MarkdownDocumentShowcaseTests`, which
renders the showcase through the document node and compares it with `MarkdownNode`'s showcase
references (light narrow, dark wide). The renderings are byte-identical; the document node's PNGs are
kept as `ReferenceImages/document-*.png` and written to `.dd/markdown-showcase/`.

### Updates

Every change (`document =`, `set`, `load`, `append`, a style or trait change) is recorded and applied in
an *update pass* at the next display frame (a `CADisplayLink`, paused while idle). Any number of changes
between two frames make one pass.

1. **Off the main thread**: the newest document's blocks are compared with the shown ones by
   `MarkdownBlockID` (only the blocks the stream reported in `changedBlockIndexes` after appends; every
   block after `document =` or `set`), the spacing before each block is computed, and the store that cell
   factories read is updated. Changed blocks whose cells exist but have no view yet are rebuilt here, in
   parallel.
2. **On the main thread**: changed cells that have views are rebuilt (Kime allows setting a loaded node's
   accessibility properties only on the main thread, and rebuilding a block sets them), each changed cell
   is told its size may have changed (`setNeedsLayoutFromAbove`, which the list turns into a re-measure of
   that cell alone in its next layout pass), and, if the order of identifiers changed, a snapshot is
   applied to the diffable data source: new blocks are inserted, removed ones deleted.

A changed block keeps its cell: `MarkdownBlockNode.node(block:reusing:)` updates the block node in place,
or makes a new block node inside the same cell when the block's kind changed (a paragraph that became a
table keeps its identifier). The list never reloads a cell for a content change, so nothing flashes.

The list keeps its place (`CollectionNode.maintainsVisibleContentPosition`): when blocks above the first
visible one change height, are inserted or removed, or the width changes, the first visible block stays
where it is on screen. Blocks below it never move the offset.

A first load of more than `initialBlockCount` (64) blocks inserts those first and the rest in the next
pass, so the first screen does not wait for every cell of a long document.

### Streaming and following the tail

`append(markdown:)` feeds the node's `MarkdownStream` on the calling thread (bounded by the open block,
see `Parser.md`) and records the identifiers in `changedBlockIndexes`; removed identifiers disappear from
the order and are deleted. `followsTail` sets `CollectionNode.pinsToEnd`: while the reader is at the end,
the end stays in view as blocks grow or are appended; scrolling up stops it, and returning to the end
resumes it.

### Threading

| Work | Where |
| --- | --- |
| `init(markdown:)`, `set(markdown:)` parsing | Calling thread |
| `load(markdown:)` parsing | Detached task |
| `append(markdown:)` parsing | Calling thread (bounded by the open block) |
| Diff, spacing, rebuilding blocks whose cells have no view | Background task, once per frame |
| Rebuilding blocks whose cells have views | Main thread, once per frame |
| Creating and measuring cells (new blocks, the first load) | KimeLists' editing queue, in parallel |
| Snapshot diff | Main thread up to 10,000 items, background above (the data source's rule) |
| Re-measuring changed cells, width changes | Main thread, in the list's layout pass |

### Traits

The node takes content size, light or dark and layout direction from its trait collection
(`environment.update(traits:)`, shared with `MarkdownNode`) and restyles every existing cell in place;
the list then re-measures all cells. A width change (rotation) re-measures every cell at the new width
and keeps the first visible block at the top.

### Accessibility

The collection view presents the cells in document order; each block's elements are those of
`MarkdownNode` (headings keep the header trait, links their actions). Off-screen blocks are reachable
by VoiceOver's scrolling like any list.

### Performance (iPhone 17 simulator, iOS 26.5, rough)

Measured on a heavily loaded machine; the first number is the suite run alone, the second (where
given) the whole KimeMarkdownUI test run in parallel.

| | `MarkdownDocumentNode` | `MarkdownNode` |
| --- | --- | --- |
| 5,000 blocks: time to first content | 50–100 ms (first 64 blocks) | 660–840 ms to build and measure, 3.1–3.4 s with views for every block, before anything draws |
| 5,000 blocks: whole list ready | 0.5–4.7 s (cells created and measured in parallel off the main thread) | – |
| 5,000 blocks: memory | 140–147 MB (all block nodes, views for visible cells, drawn) | 107–120 MB built, 158–170 MB with views (nothing drawn; drawing every block would add backing stores for the whole document) |
| 5,000 blocks: rotation | ≈ 0.4 s on the main thread (every cell re-measured) | – |
| Streamed append, 2,000 blocks, main thread | 0.13–0.16 ms parse + 0.1–0.2 ms update pass + < 0.1 ms list layout | ≈ 8 ms append and measure |
| `load(markdown:)`, 1 MB (13,000 blocks) | 0.8–13 s; parsing is off the main thread, inserting 13,000 items into the list is not | – |

Printed by `MarkdownDocumentPerformanceTests` (prefix `MarkdownDocumentPerformance:`).

## Markdown in your own list cells

The chat case: a `CollectionNode` of messages, each cell holding a `MarkdownNode` that grows while its
reply streams. This works without a special cell type:

```swift
final class MessageCellNode: CellNode {
    let markdown: MarkdownNode

    init(text: String, environment: MarkdownEnvironment) {
        markdown = MarkdownNode(document: MarkdownDocument(), environment: environment)
        super.init()
        managesSubnodes = true
        animatesSizeChanges = false      // resize as text streams in, without animating each step
        markdown.set(markdown: text)
    }

    override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        InsetLayout(insets: LayoutInsets(top: 8, left: 16, bottom: 8, right: 16), child: markdown)
    }
}

let collectionNode = CollectionNode(layout: UICollectionViewFlowLayout())
collectionNode.pinsToEnd = true          // stay at the newest message while the reader is there

// While the reply streams:
replyCell.markdown.append(markdown: chunk)
```

What happens on an append: the `MarkdownNode` rebuilds the changed blocks and invalidates itself; in the
next layout pass it finds its new size and reports it up the hierarchy (`setNeedsLayoutFromAbove`); the
cell reports it to the list, which re-measures that cell alone (the other cells' cached layouts stay) and
updates the flow layout without reloading the cell, in the same pass. Any number of appends between two
frames cost one re-measure. With `animatesSizeChanges = false` on the cell (or any node inside it) the
list resizes the cell without animation; otherwise each step animates. With `pinsToEnd` the list stays
at the end while the reader is there; with `maintainsVisibleContentPosition` messages above the visible
one may change height (an image loading) without moving what the reader sees.

Proven by `MarkdownChatCellTests`: after every append and one layout pass the list's frame for the cell
equals the Markdown content plus padding, the cell node is the same, no cell is displayed again, the data
source submitted no batch, the other cells were not measured again, and the list stays at the end;
50 appends between two passes measure the cell at most three times; scrolled up, the offset does not
move; a reply that grows while far off screen has the right size when scrolled back to.

A `MarkdownCellNode` convenience was not added: message cells nearly always have more than the Markdown
(avatar, bubble, actions), and the pattern above is three lines beyond any cell node.

### KimeLists additions

Two opt-in properties on `CollectionNode` (vertical lists), applied after every layout pass of the
collection view; both default to `false`:

- `pinsToEnd`: while the list is at the end of its content, keep it there when items grow, shrink or are
  appended; scrolling away stops it until the reader returns to the end. A list starts at the end.
- `maintainsVisibleContentPosition`: keep the first visible item at the same place on screen when items
  above it change size, are inserted or removed, or the width changes.

Tests: `CollectionContentPositionTests` in `KimeListsTests`.

## Selection

The selection work needs, from a container of block nodes, the blocks in order and their text segments
(`MarkdownBlockNode.textSegments`). `MarkdownDocumentNode` can give the order of every block
(`document.blocks`) and the node of each block whose cell exists (`blockNode(id:)`), but cells far from
the screen may not have views, and a list may release cells of removed blocks. A selection that spans
off-screen blocks should be modelled on the document (block identifiers and offsets in each block's
plain text), with block nodes used only for hit testing and drawing highlights of visible cells; copying
should read the text from the document model, not from nodes.

## Known limits

- KimeLists creates and measures every cell's node when items are inserted (off the main thread, in
  parallel); only views and drawing are limited to cells near the screen. A 5,000-block document keeps
  5,000 block nodes and their text layouts in memory.
- A width change re-measures every cell on the main thread (KimeLists' `relayoutItems`): about 0.4 s
  for 5,000 blocks on the simulator.
- Inserting a very large document (13,000 blocks) runs UIKit's batch insertion on the main thread.
- Blocks whose cells have views are rebuilt on the main thread (Kime's accessibility setters require it);
  a streamed reply's open block is such a block.
- Whether an HTML block is collapsed is decided from the block and the style; a `blockNodeProvider` node
  for a hidden HTML block gets no spacing before it.
- Scrolling to headings covers top-level headings (headings inside quotes or details are not cells).
