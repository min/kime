# Text selection and copy: KimeMarkdownUI

A reader can select text in a `MarkdownNode` the way they can in a read-only `UITextView`, across block
boundaries, and copy it. iOS only; compiled out on tvOS (which has no text selection).

## API

```swift
let node = MarkdownNode(markdown: reply)

node.isSelectable = false            // default true; turning it off clears the selection
node.onSelectionChange = { node in   // main thread: reader, API, or an update moved/removed the text
    print(node.selectedText ?? "")
}

node.selectableText                  // the document's selectable string (see below)
node.selectedRange                   // Range<Int>? of selectableText, UTF-16 offsets
node.selectedRange = 0..<12          // select (clamped) and show it; nil clears
node.selectAll()
node.clearSelection()
node.selectedText                    // what Copy puts on the pasteboard
node.selectedMarkdown()              // Markdown source of wholly selected blocks, text of partial ones
node.selectedMarkdown(source: text)  // with an explicit source
```

The selection API is `@MainActor`; `isSelectable` and `onSelectionChange` can be set from any thread.
Setting `selectedRange` makes the node first responder when it is in a window (as `UITextView` does
when selecting), so the system shows the highlight and handles.

### `selectableText` and offsets

Every content text node in reading order — paragraphs, headings, list items, quotes, table cells, code,
`<details>` summaries (and bodies while open), HTML source, display math shown as source — with **one
separator character** between consecutive nodes: `\n` between blocks, list items, table rows and lines
of different blocks, `\t` between table cells. Inline attachments (loaded inline images, rendered inline
math) are one U+FFFC character each; inline code keeps its hair-space padding.
List markers, checkboxes, code block headers (language, Copy button), block images and display formulas
drawn as images are **not** part of it: the caret cannot go there.

### Copied text (`selectedText`, Copy, ⌘C)

Plain text, built from the selected part of each node with `NSAttributedString.plainText(range:)`:

| Between | Copied as |
| --- | --- |
| blocks (paragraphs, headings, quotes, code, tables, details) | `\n\n` |
| list items, table rows | `\n` |
| table cells | `\t` |
| inside a node | its text; hard breaks `\n`, inline code padding dropped, inline images as their description, rendered inline math as `$latex$` |

When a selection spans more than one node, it also copies what cannot be selected on its own:

- list markers before the items it covers, followed by a tab: `•\tmilk`, `3.\tthree`, `[x]\tdone`
  (a marker is included when the selection starts at or before its item's first character);
- a block image as its description and a display formula drawn as an image as `$$latex$$`, when the
  selection crosses into it from before (or starts at the document start / ends at the document end
  next to it). Top-level blocks only; such blocks nested in lists or quotes are skipped.

A word inside one list item copies without its marker. Code block headers are never copied.

### `selectedMarkdown(source:)`

For each **top-level** block touched by the selection, joined by blank lines:

- wholly selected and with a `sourceRange` in the source: the block's Markdown source (UTF-8 range,
  trailing newlines trimmed);
- selected in part (or without source): the copied text of the selected part;
- a block without text (image, formula, thematic break) inside the selection: its source, or its
  copied text.

The source defaults to the node's own when the shown document came from `init(markdown:)`,
`set(markdown:)` or `append(markdown:)` (it is checked against the shown document); a document set with
`document =` has none unless you pass one.

## How it works

| Piece | Role |
| --- | --- |
| `MarkdownSelectionIndex` | The document string: entries (text node, text snapshot, start offset, separator, block), copy-only items (markers, image/formula blocks), blocks. Offset ↔ (entry, offset) by binary search; `text(in:)`, `copyText(in:)`. Built from `[MarkdownSelectionBlock]` (block, node, `textSegments`); reads `attributedText`, lays nothing out. |
| `MarkdownSelectionController` | Main actor. Owns the selected `NSRange` and the lazily built index; hit-testing (`closestOffset`), caret, first and selection rects, line moves, `selectedMarkdown`; keeps the selection across content changes. Works on any `MarkdownSelectionHost`. |
| `MarkdownSelectionHost` | Small internal protocol: the blocks in order, the geometry of a node (frame and visible rect, or `nil` when its layout is not available), the controller. `MarkdownNode` adopts it. |
| `MarkdownTextInputView` | The `UITextInput` (read-only, `isEditable == false`) and `UITextInteractionDelegate`. A zero-size responder subview of the host view; `textInputView` is the host view, so UIKit installs its gestures and its selection views (highlight, handles, loupe) there, above the blocks. |
| `MarkdownScrollObserver` | Delegate of the code-block/table scroll views; tells the host's controller when they scroll so the selection follows. |
| `TextNode.displayedTextLayout()` | (KimeNodes, `package`) the layout a text node draws at its bounds, reusing its measured layout. |

**System interaction: `UITextInteraction(for: .nonEditable)`.** It gives long-press and double-tap word
selection, handles, the loupe, the edit menu (Copy, Look Up, Translate, Share, Select All), keyboard
⌘C/⌘A through the responder chain, and pointer selection on iPad, with no custom gesture code.
`UITextSelectionDisplayInteraction` plus own gestures was not needed: the one gap — the display does not
activate for a selection set from code — is closed by activating the `UITextSelectionDisplayInteraction`
that `UITextInteraction` installs (`interactions` of the host view) and calling
`setNeedsSelectionUpdate()` after programmatic or geometry changes. UIKit installs the interaction's
gestures and views on `textInput.textInputView`, not on the view the interaction is added to (found by
trying), which is why the host view is the `textInputView`.

**Coordinates.** Everything is in the host view's coordinates. A node's frame comes from converting its
layer's bounds to the host's layer, which accounts for horizontal scroll offsets; ancestors that clip
(scroll nodes, rounded code blocks) bound the visible rect. Fill rects are clipped to it; a caret
scrolled out of a code block sits at the visible edge.

**Hit-testing.** Block frames (top-level, cached until the next layout or scroll) are binary-searched
for the point's y; inside the nearest block(s) the closest text node wins (vertical distance, then
horizontal); `TextLayout.closestPosition` gives the offset.

**Taps keep working.** `interactionShouldBegin(_:at:)` returns false over a link character, the Copy
button, an interactive checkbox and a `<details>` summary (UIControls and enabled control nodes under
the point), so the system's tap, long-press and double-tap gestures fail there and the touch goes to the
control. Exception: within a finger of a selection handle, so a handle over a link can still be dragged.
Horizontal scrolling is untouched (no gesture is added to the scroll views); the selection views ignore
touches outside the handles.

**Streaming.** The index is built on first use (a selection gesture's first query, or the API) and
dropped whenever the content changes while nothing is selected. With a selection, every document update
and layout pass rebuilds it (≈3 ms for 2,000 blocks) and remaps each end: same text node and unchanged
text before the end → same offset in that node; text before it changed → clamped into the node's text;
node gone, or the ends cross or meet → the selection is cleared. Blocks before an append keep their
nodes, so a selection in them stays exactly. Updates from background threads remap on the main thread.
The selection also ends when the node resigns first responder (selecting elsewhere), as in other text
views.

**Cost.** Nothing selected: one extra zero-size view and the interaction's gesture recognizers per
loaded `MarkdownNode`; document updates check an atomic flag; layout passes do nothing extra. Selecting
reads each touched text node's existing layout once per layout pass (cached), never lays text out.
Measured on the iOS 26 simulator, debug build, 2,000 paragraphs: index 2.6 ms, 100 hit tests 4.3 ms,
Select All rectangles 44 ms first (reads 2,000 layouts) and 10 ms after.

## Adopting it in a list-backed document view

A container that shows one `MarkdownBlockNode` per collection cell adopts selection like this:

1. Conform its node to `MarkdownSelectionHost`:
   - `selectionBlocks()`: one `MarkdownSelectionBlock(block:node:segments:)` per top-level block, in
     order — `MarkdownSelectionBlock(node: blockNode)` when the cell's block node exists. `node` is
     whatever stands for the block's geometry (the block node, or the cell node).
   - `selectionGeometry(of:)`: the node's bounds in the collection view's coordinates and its visible
     rect, or `nil` when the node is not loaded or its cell is not on screen.
     `MarkdownSelectionGeometry.of(node, in: rootNode)` does this for nodes under one root node; for
     cells, convert the node's layer to the collection view's layer after checking the node is loaded
     and its cell is visible.
   - `selectionController`: a stored `MarkdownSelectionController` whose `host` is the container and
     whose `onSelectionChange` / `onGeometryChange` call `MarkdownTextInputView.refreshSelectionDisplay()`.
2. Create a `MarkdownTextInputView(controller:)` and `install(in: collectionView)`: the collection view is
   the `textInputView`, so the highlight and handles live in its content and scroll with it.
3. Call `controller.contentDidChange()` after every document update and after cells are laid out or
   reloaded (the index must match the blocks), and `controller.geometryDidChange()` when cell frames
   change without content changes. `MarkdownScrollObserver` finds the host through `UIView.node` up the
   view hierarchy, so code blocks and tables in cells report their scrolling once the collection view's
   node conforms.
4. Gate `interactionShouldBegin` as `MarkdownNode.selectionAllowsGesture(at:)` does, using the
   collection view's hit-testing.

**What is hard about unloaded cells.**

- *Text without nodes.* The index needs every block's text in order. If cells far away have no block
  node, `textSegments` cannot be read. Either keep block nodes for all blocks (cheap: the nodes exist
  without views or layout) and only defer loading/display, or extend the index with placeholder entries
  built from the block model (`MarkdownInline.plainText`). Placeholder text differs from the rendered
  text (attachments, padding), so offsets shift when the cell's node appears: the index must be rebuilt
  and the selection remapped then — by block identifier and offset within the block, not by text node.
- *Geometry without layout.* An off-screen block has no frame. `closestOffset` skips blocks without
  geometry, so a drag can only land in laid-out cells; extending a selection beyond the screen relies on
  the collection view auto-scrolling during the handle drag (UIKit scrolls an enclosing scroll view of the
  `textInputView`; for a collection view that *is* the `textInputView` this needs checking) and cells
  loading as they come near.
- *Select All and copying* work from the index alone (no geometry), so they are correct for unloaded
  cells only if their text is in the index (first point).
- *Rects for unloaded cells* are omitted; the system asks again on `setNeedsSelectionUpdate()`, so call
  `geometryDidChange()` when cells appear.
- *Handles on recycled cells.* A handle whose text node is not on screen has no caret rect; UIKit hides
  it. When the cell comes back the next geometry refresh shows it again.

## Tests

`MarkdownSelectionIndexTests` (index mapping, selectable string, copied text for every block kind,
markers, copy-only blocks, build cost), `MarkdownSelectionTextInputTests` (UITextInput driven as UIKit
does: hit-testing in every block, rects across blocks, caret/first rect, scrolled code block, table cells,
text/tokenizer/positions, `selectedTextRange` round trip, copy with an injected pasteboard, Select All,
gates for links/buttons/checkboxes/summaries, controls still acting with a selection, enclosing scroll
view, `isSelectable`, no index without a selection, accessibility, 2,000-block performance),
`MarkdownSelectionUpdateTests` (append, growing paragraph, insertion, clamp/clear, background update,
300 random updates), `MarkdownSelectionMarkdownTests` (`selectedMarkdown`), and
`MarkdownSelectionSnapshotTests` (references `selection-light.png` / `selection-dark.png`: the
rectangles handed to the system drawn over the rendering; the system's own highlight views do not draw
into a layer rendering). Copying in tests goes to an injected recorder; `environment.copiesToPasteboard`
keeps the real pasteboard out of the test process.

## Needs a device

Gestures cannot be synthesized in unit tests. On a device, try: long-press a word (loupe, then word
selected, menu); double-tap a word; drag both handles across a heading, a list, a quote, a table and a
code block; scroll a code block horizontally with a selection inside; tap a link, the Copy button, a
checkbox and a details summary with and without a selection; scroll the enclosing list/scroll view
starting on text; Look Up, Translate and Share from the menu; ⌘C/⌘A with a keyboard; pointer drag on
iPad; that no keyboard appears when selecting; VoiceOver unchanged.

## Known limits

- Selecting on a link itself does not start a selection (the link keeps its tap); select from next to
  it and drag over it.
- Copy-only text for block images and display formulas is top-level only.
- The selection ends when the node resigns first responder, also when a sheet such as Translate takes
  first responder.
- VoiceOver text selection is not provided: the text input view is hidden from accessibility so the
  existing block elements are unchanged.
- The selection highlight is drawn by UIKit and cannot be captured by a layer snapshot.
