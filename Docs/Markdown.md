# Markdown

Kime can show Markdown with two modules:

- `KimeMarkdown` parses Markdown into a `MarkdownDocument`. It is pure Swift with no dependencies.
- `KimeMarkdownUI` draws that document with Kime nodes. It re-exports `KimeMarkdown`, and `import Kime`
  brings in both.

It handles a document you show once, and also text that keeps arriving, such as a reply from a language
model. Each update is compared block by block, and only the blocks that changed are rebuilt and measured
again. Layout runs off the main thread and text is drawn in the background, like every other Kime node.

This guide covers how to use it. For the details, see:

- [Docs/Markdown/Parser.md](Markdown/Parser.md): the grammar, the streaming identity rule and cost
  model, conformance, and parser limits.
- [Docs/Markdown/Rendering.md](Markdown/Rendering.md): how each element is rendered, update rules,
  threading, accessibility and right to left.
- [Docs/Markdown/Highlighting.md](Markdown/Highlighting.md): languages, token kinds and highlighter
  guarantees.

Every code sample below is copied from
[`Sources/KimeClientConformance/KimeMarkdownClient.swift`](../Sources/KimeClientConformance/KimeMarkdownClient.swift).
That file is compiled in Swift 6 language mode with strict concurrency, so the samples build as written.
The screenshots come from the example app (`Examples/LayoutSpecExamples`, the "Markdown" rows).

<p>
<img src="Assets/Markdown/document.png" width="260" alt="A Markdown document with headings, inline formatting and links">
<img src="Assets/Markdown/chat.png" width="260" alt="A chat reply streaming into a list cell">
<img src="Assets/Markdown/highlighter.png" width="260" alt="Code blocks coloured by a custom highlighter">
</p>

## Quick start

### A static document

Put a `MarkdownNode` wherever you would put a text node. Here it sits in a scroll node:

```swift
/// A screen that shows one Markdown document.
final class ReleaseNotesViewController: NodeViewController<ScrollNode> {
    let markdownNode = MarkdownNode(markdown: """
    # Release notes

    - **Faster** layout
    - [x] Dark mode
    - [ ] Widgets

    See [the docs](https://example.com/docs).
    """)

    init() {
        let scrollNode = ScrollNode()
        scrollNode.managesContentSize = true
        scrollNode.managesSubnodes = true
        scrollNode.backgroundColor = .systemBackground
        let markdownNode = markdownNode
        scrollNode.layoutProvider = { _, _ in
            InsetLayout(insets: LayoutInsets(top: 16, left: 16, bottom: 16, right: 16), child: markdownNode)
        }
        super.init(node: scrollNode)
        markdownNode.onLinkTap = { url in
            UIApplication.shared.open(url)
        }
    }
}
```

To parse a long document, do it off the main thread. `MarkdownDocument` is a `Sendable` value, so you can
pass it back to the main actor:

```swift
/// Parses a long document in the background and shows it on the main actor. `MarkdownDocument` is a
/// `Sendable` value, so it crosses actors freely.
@MainActor func loadDocument(from url: URL, into node: MarkdownNode) async throws {
    let text = try String(contentsOf: url, encoding: .utf8)
    let document = await Task.detached(priority: .userInitiated) {
        MarkdownParser(options: .gitHub).parse(text)
    }.value
    node.document = document
}
```

### Streaming text

For a sendable async sequence of strings, use `try await node.stream(pieces)`. The node starts a new reply and finalizes it when the sequence ends. Set `batchSize` to a positive number of chunks to reduce updates. Normal completion displays a partial final batch. Cancellation or failure finalizes only the batches already displayed and propagates the error. Replacing the input prevents an older stream from writing further batches. Cancel the producer too if it might remain suspended.

In SwiftUI, use `KimeMarkdownView(stream: pieces, id: messageID).imagePolicy(.disabled)`. Keep the ID stable across updates and change it to start a different reply.

For manual control, append each piece and finish the reply explicitly.

```swift
/// Shows a reply while it is generated: every piece is appended to the node, which re-parses only the
/// part of the source that can still change and rebuilds only the blocks that changed. While the reply
/// streams, an unfinished last construct (a table's first line, an empty heading or list item) is held
/// back; `finishStreaming()` shows it once the reply is complete.
@MainActor func showReply(_ pieces: AsyncStream<String>, in node: MarkdownNode) async {
    node.set(markdown: "")
    for await piece in pieces {
        node.append(markdown: piece)
    }
    node.finishStreaming()
}
```

`set(markdown:)` replaces everything and starts a new stream. `append(markdown:)` continues the source
from the last `set(markdown:)` or `init(markdown:)`. Setting `document` directly does not change that
source (see [Limits](#limits)).

If the pieces arrive on another actor, keep the stream there and send documents to the main actor:

```swift
/// Owns the stream of one reply. Pieces arrive on this actor (from the network, say); the documents it
/// returns go to the main actor.
actor ReplyAssembler {
    private var stream = MarkdownStream()

    /// Appends a piece and returns the document so far and the top-level blocks that changed.
    func append(_ piece: String) -> (document: MarkdownDocument, changed: [Int]) {
        stream.append(piece)
        return (stream.document, stream.changedBlockIndexes)
    }

    func reset() {
        stream.reset()
    }
}

@MainActor func receive(_ pieces: [String], assembler: ReplyAssembler, node: MarkdownNode) async {
    for piece in pieces {
        let (document, _) = await assembler.append(piece)
        // Same block identifiers as the previous document: only the changed blocks are rebuilt.
        node.document = document
    }
}
```

### In a list cell

A cell holds a `MarkdownNode` like any other subnode. The finished messages share one
`MarkdownEnvironment`, so they share one style, one highlighter and one image cache. Cells are created off
the main actor, so the message must be `Sendable`:

```swift
/// A chat message: immutable and Sendable, as cell factories need.
struct ChatMessage: Sendable, Hashable, Identifiable {
    let id: Int
    let isFromUser: Bool
    let markdown: String
}

/// A cell that shows one message's Markdown. Created off the main actor by the cell factory.
final class ChatMessageCellNode: CellNode {
    let markdownNode: MarkdownNode

    nonisolated init(message: ChatMessage, environment: MarkdownEnvironment) {
        markdownNode = MarkdownNode(document: MarkdownDocument(parsing: message.markdown), environment: environment)
        super.init()
        managesSubnodes = true
        selectionStyle = .none
    }

    /// For the reply being generated: the view controller keeps this node and appends to it.
    nonisolated init(streaming node: MarkdownNode) {
        markdownNode = node
        super.init()
        managesSubnodes = true
        selectionStyle = .none
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        InsetLayout(insets: LayoutInsets(top: 8, left: 16, bottom: 8, right: 16), child: markdownNode)
    }
}
```

For a chat, the view controller keeps the node of the reply being generated and appends to it. When a
block grows, the cell measures itself again and the collection node moves the rows below it:

```swift
/// A conversation whose last reply streams in. Finished messages are parsed by their cells; the reply
/// being generated lives in one `MarkdownNode` that the controller appends to, and the cell grows with it.
final class ConversationViewController: UIViewController, CollectionDataSource {
    private let collectionNode = CollectionNode(layout: UICollectionViewFlowLayout())
    private var messages: [ChatMessage] = []
    private let replyNode = MarkdownNode()
    /// One environment for the finished messages: one style, highlighter and image cache.
    private let environment = MarkdownEnvironment()

    init() {
        super.init(nibName: nil, bundle: nil)
        collectionNode.dataSource = self
        collectionNode.itemSizeRange = { [weak self] _ in
            guard let self else { return nil }
            let width = collectionNode.bounds.width
            return SizeRange(min: CGSize(width: width, height: 0), max: CGSize(width: width, height: .infinity))
        }
        replyNode.onLinkTap = { url in UIApplication.shared.open(url) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(collectionNode.view)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        collectionNode.frame = view.bounds
    }

    /// Adds the reply's row, then appends its pieces as they arrive.
    func stream(reply pieces: AsyncStream<String>) async throws {
        replyNode.set(markdown: "")
        let row = messages.count
        try await collectionNode.performBatchUpdates(animated: false) {
            messages.append(ChatMessage(id: row, isFromUser: false, markdown: ""))
            collectionNode.insert(items: [IndexPath(item: row, section: 0)])
        }
        var text = ""
        for await piece in pieces {
            text += piece
            replyNode.append(markdown: piece) // the cell re-measures and the list moves the rows below it
        }
        messages[row] = ChatMessage(id: row, isFromUser: false, markdown: text)
    }

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        messages.count
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        let message = messages[indexPath.item]
        if indexPath.item == messages.count - 1, !message.isFromUser {
            let replyNode = replyNode
            return { ChatMessageCellNode(streaming: replyNode) }
        }
        let environment = environment
        return { ChatMessageCellNode(message: message, environment: environment) }
    }
}
```

To keep the list pinned to the bottom while a reply streams, scroll after the cell's new height has
reached the collection view. Otherwise the offset you set is for the previous frame's content, and the
end of the reply sits below the screen for a frame. The chat example does this in its display-link
callback: it appends the frame's pieces, calls `collectionView.layoutIfNeeded()`, then scrolls to the
bottom. Stop following when the reader starts dragging (`onWillBeginDragging`), and start again when
they come back to the bottom (`onDidEndDragging`, `onDidEndDecelerating`). See
`Examples/LayoutSpecExamples/LayoutSpecExamples/Markdown/MarkdownChatViewController.swift`.

## The document model

`MarkdownDocument` is an immutable `Sendable`, `Equatable` value: a list of `MarkdownBlock`s. Each block
has:

- an `id` (`MarkdownBlockID`);
- a `content` enum: paragraph, heading, list, block quote, code block, table, thematic break, math block,
  details, HTML;
- a `sourceRange` in UTF-8 offsets.

Inline content is a tree of `MarkdownInline` values (text, emphasis, strong, strikethrough, code, links,
images, math, breaks, HTML elements). List items have identifiers and source ranges as well.

You can walk the tree to build a table of contents, for example, or write HTML with
`document.html(filtersDisallowedRawHTML:)`. Identifiers are what the renderer diffs by. A stream keeps a
block's identifier while the block grows. See *Streaming: identity rule and cost model* in
[Parser.md](Markdown/Parser.md#streaming-identity-rule-and-cost-model).

## Parser options

`MarkdownParser(options:)` and `MarkdownStream(options:)` take a `MarkdownOptions`. Use `.commonMark`
(no extensions), `.gitHub` (the four GFM extensions) or `.default` (everything). `MarkdownNode.options`
sets what `set(markdown:)` and `append(markdown:)` use. Each extension is a flag in
`MarkdownOptions.Extensions`:

| Flag | What it adds |
|---|---|
| `.tables` | GFM tables, with per-column alignment |
| `.strikethrough` | `~a~` and `~~a~~` |
| `.taskLists` | `- [ ]` and `- [x]` items, with a checkbox |
| `.autolinks` | bare `www.`, `http(s)://`, `ftp://` and e-mail links |
| `.math` | `$…$`, `$$…$$`, `\(…\)` and `\[…\]` |
| `.htmlElements` | `<br>`, `<sub>`, `<sup>`, `<kbd>`, `<mark>`, `<u>` and `<details>` as model nodes |

Without `.htmlElements`, those tags stay raw HTML. The renderer shows raw HTML as source text, or hides it
with `style.html.display = .hidden`. The exact rules for math and HTML elements are in
[Parser.md](Markdown/Parser.md#flags).

## Styling and theming

`MarkdownStyle` is a `Sendable` value with one style per element. Start from `.default` and change what you
need, then set it on the node (`markdownNode.markdownStyle = .reading`):

```swift
extension MarkdownStyle {
    /// A serif reading style with warmer colours and wrapped code.
    static let reading: MarkdownStyle = {
        var style = MarkdownStyle.default
        style.body.font = .system(size: 18, design: .serif, relativeTo: .body)
        style.body.lineSpacing = 5
        for level in 0..<style.headings.count {
            style.headings[level].text.font = style.headings[level].text.font.with(size: 30 - CGFloat(level) * 3)
            style.headings[level].text.color = .systemBrown
            style.headings[level].showsDivider = false
        }
        style.link = MarkdownStyle.LinkStyle(color: .systemOrange, isUnderlined: true)
        style.blockQuote.barColor = .systemOrange
        style.codeBlock.wrapsLines = true
        style.codeBlock.cornerRadius = 4
        style.codeTheme[.keyword] = .systemPink
        style.codeTheme[.string] = .systemGreen
        style.list.bullets = ["–"]
        style.table.stripeColor = nil
        style.html.display = .hidden
        return style
    }()
}
```

- **Fonts** are `MarkdownFont`s. Give the text style a font scales with (`relativeTo:`) for Dynamic Type,
  or `nil` for a fixed size.
- **Colours** are `UIColor`s. Use dynamic colours and the style works in light and dark mode.
- **Trait changes**: when Dynamic Type, light or dark mode, or layout direction changes, the node rebuilds
  its blocks in place and measures them again. You do not have to do anything.

Changing `markdownStyle` rebuilds every block, keeping the same nodes. To render one kind of block your own
way, return a node from `blockNodeProvider`. It is called off the main thread for every top-level block,
so build the node there and do not touch views. Return `nil` to keep the built-in rendering:

```swift
/// Shows ```` ```chart ```` code blocks as a bar of values instead of code.
final class ChartBlockNode: Node {
    private let values: [Double]

    nonisolated init(source: String) {
        values = source.split(whereSeparator: \.isWhitespace).compactMap { Double($0) }
        super.init()
        style.preferredSize = CGSize(width: 0, height: 120)
        backgroundColor = .secondarySystemBackground
        cornerRadius = 8
    }

    nonisolated var count: Int {
        values.count
    }
}

@MainActor func installChartBlocks(on node: MarkdownNode) {
    node.blockNodeProvider = { block in
        guard case .codeBlock(let code) = block.content, code.language == "chart" else { return nil }
        return ChartBlockNode(source: code.code) // called off the main thread: build, do not touch views
    }
}
```

<p>
<img src="Assets/Markdown/document-reading.png" width="260" alt="The same document in the reading style">
<img src="Assets/Markdown/custom-block.png" width="260" alt="A chart block from blockNodeProvider, details and raw HTML">
</p>

## Code highlighting

Fenced code blocks are coloured by `markdownNode.highlighter`, which defaults to
`BuiltInCodeHighlighter()`. The built-in highlighter knows about forty languages and their common aliases
(listed in [Highlighting.md](Markdown/Highlighting.md#languages-and-aliases)). An unknown language is shown
as plain text. Colours come from `style.codeTheme`, one colour per `CodeToken.Kind`.

To plug in another highlighter, implement `CodeHighlighter`'s one method. It returns tokens with UTF-16
ranges into `code`, in order and not overlapping, or `nil` for a language it does not handle. Chain it in
front of the built-in one with `fallingBack(to:)`. The built-in highlighter also takes extra aliases:

```swift
/// Colours `log` blocks itself and leaves every other language to the built-in highlighter.
struct LogHighlighter: CodeHighlighter {
    func tokens(code: String, language: String?) -> [CodeToken]? {
        guard language == "log" else { return nil }
        var tokens: [CodeToken] = []
        var offset = 0
        for line in code.split(separator: "\n", omittingEmptySubsequences: false) {
            let length = line.utf16.count
            if line.hasPrefix("ERROR") {
                tokens.append(CodeToken(kind: .deleted, range: offset..<offset + length))
            } else if line.hasPrefix("WARN") {
                tokens.append(CodeToken(kind: .attribute, range: offset..<offset + length))
            }
            offset += length + 1 // the newline
        }
        return tokens
    }
}

@MainActor func useLogHighlighter(on node: MarkdownNode) {
    node.highlighter = LogHighlighter().fallingBack(to: BuiltInCodeHighlighter(aliases: ["swiftui": "swift"]))
}
```

The highlighter is called off the main thread. While a streamed code block grows, the tokens for its
unchanged start are kept, so the block does not flash plain.

## Math

The parser recognizes math (`.math`), but Kime does not typeset LaTeX. Without a renderer, the node shows
the LaTeX source in the code font. To typeset, set `mathRenderer` to a type that turns LaTeX into an image,
for example with a math library you already use. The renderer is called off the main thread, once per
formula, size and colour, and the results are cached in the node's environment. The `descent` you return
puts the image's baseline on the text's baseline. Display math arrives already scaled by
`style.math.displayScale`.

This renderer only draws the source in an italic serif font. It shows where a real typesetter plugs in:

```swift
/// Draws the LaTeX source in an italic serif font. It shows where a real typesetter plugs in.
struct ItalicMathRenderer: MarkdownMathRenderer {
    func image(latex: String, isDisplay: Bool, fontSize: CGFloat, color: UIColor, scale: CGFloat) async
        -> MarkdownMathImage? {
        let size = fontSize // display math arrives already scaled by `MarkdownStyle.math.displayScale`
        let base = UIFont.systemFont(ofSize: size)
        let descriptor = base.fontDescriptor.withDesign(.serif)?.withSymbolicTraits(.traitItalic)
        let font = descriptor.map { UIFont(descriptor: $0, size: size) } ?? base
        let text = NSAttributedString(string: latex, attributes: [.font: font, .foregroundColor: color])
        let bounds = text.boundingRect(
            with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin], context: nil
        ).integral
        guard bounds.width > 0 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        let image = UIGraphicsImageRenderer(size: bounds.size, format: format).image { _ in
            text.draw(at: .zero)
        }
        // The baseline sits `descender` above the bottom of the line box.
        return MarkdownMathImage(image: image, descent: -font.descender)
    }
}
```

Return `nil` and the source is shown instead. A display formula wider than the screen scrolls
horizontally.

<img src="Assets/Markdown/math.png" width="260" alt="Inline and display math from a custom renderer">

## Images and links

Markdown loads HTTPS images automatically by default. An image request can tell a remote host when someone reads a message. For untrusted documents, configure the policy before assigning content.

```swift
let node = MarkdownNode()
node.imagePolicy = .disabled
node.set(markdown: reply)
```

In SwiftUI, use `KimeMarkdownView(reply).imagePolicy(.disabled)`. To restrict images to a CDN, use `.httpsHosts(["images.example.org"])`. Host matches are exact and case insensitive. The example app uses `.schemes(["sample"])` with its own loader.

The policy checks inline and block destinations after resolving relative paths and before cache lookup. Local files require explicit scheme opt-in. Block images with a file URL use the node's local file handling and may bypass a custom loader. Only allow files for trusted documents. App-provided request modifiers and network redirects can change destinations after the check. Enforce any final destination restrictions in the networking layer too. Changing policy cannot undo a request already sent.


- **Links** call `onLinkTap`. The default opens `http`, `https` and `mailto` links with `UIApplication`.
  Relative links and images are resolved against `baseURL`.
- **Block images** (a paragraph that holds only an image) are as wide as the text column, at the image's
  aspect ratio. A placeholder of `style.image.placeholderHeight` is shown until the size is known. Tapping
  a linked image opens its link. Tapping any other image calls `onImageTap`.
- **Inline images** sit on the text's baseline, at most `style.image.inlineMaximumLineHeights` lines tall.
  Their alt text shows until they load.
- **Loading** goes through `imageLoader`, `imageCache` and `imageRequestModifier`. They default to
  Kime's `ImageLoading.loader` and `ImageLoading.cache`, which are documented in
  [ImageLoading.md](ImageLoading.md). You can load your own URL schemes with a custom loader. The example
  app draws `sample://` images this way.

All the handlers on one screen:

```swift
/// A screen that wires every handler of a `MarkdownNode`.
final class DocumentViewController: NodeViewController<ScrollNode> {
    private let markdownNode = MarkdownNode()
    private var checkedTasks: Set<MarkdownBlockID> = []

    init(markdown: String) {
        let scrollNode = ScrollNode()
        scrollNode.managesContentSize = true
        scrollNode.managesSubnodes = true
        super.init(node: scrollNode)
        let markdownNode = markdownNode
        scrollNode.layoutProvider = { _, _ in
            InsetLayout(insets: LayoutInsets(top: 16, left: 16, bottom: 16, right: 16), child: markdownNode)
        }

        markdownNode.baseURL = URL(string: "https://example.com/docs/")
        markdownNode.onLinkTap = { [weak self] url in
            self?.open(url)
        }
        markdownNode.onImageTap = { [weak self] image, url in
            self?.showImage(source: image.source, url: url)
        }
        markdownNode.onTaskToggle = { [weak self] id, isChecked in
            // The node does not change the document: record the state and update the source if you keep it.
            if isChecked {
                self?.checkedTasks.insert(id)
            } else {
                self?.checkedTasks.remove(id)
            }
        }
        markdownNode.onCopyCode = { code, language in
            print("copied \(code.count) characters of \(language ?? "plain text")")
        }
        markdownNode.set(markdown: markdown)
    }

    private func open(_ url: URL) {
        if url.host == "example.com" {
            navigationController?.pushViewController(
                DocumentViewController(markdown: "# \(url.lastPathComponent)"),
                animated: true
            )
        } else {
            UIApplication.shared.open(url)
        }
    }

    private func showImage(source: String, url: URL?) {
        print("tapped image \(source) at \(url?.absoluteString ?? "an unresolved URL")")
    }
}
```

Checkboxes are read-only until you set `onTaskToggle`. The callback does not change the document,
because the app owns the text. To keep the new state, change `[ ]` to `[x]` in your source at the item's
`sourceRange` and set the source again. Unchanged blocks keep their nodes. The document example does this
(`MarkdownDocumentViewController.toggleTask`).

## Updating and streaming

Whenever the node gets a new document (`document =`, `set(markdown:)` or `append(markdown:)`), it compares
blocks by identifier at every level: top-level blocks, blocks in quotes and details, list items and their
blocks. For each block:

1. **Equal content**: the same node, untouched. Its cached layout stays valid, so it is not measured again.
2. **Same identifier, same kind**: the node is updated in place.
3. **Anything else**: a new node. Nodes whose identifiers disappeared are removed.

Setting an equal document does nothing. When a reply streams in, only the last open block changes, so each
piece costs the re-parse of that block, an update of its node and a measurement of that node. A
`MarkdownStream` keeps identifiers stable while blocks grow. If you parse each version yourself with
`MarkdownParser`, every document numbers its blocks from 1. Blocks then keep their identifiers only while
their position does not change, so prefer a stream.

To lay out blocks yourself, for example one block per cell, use `MarkdownBlockNode` directly with a
shared environment:

```swift
/// Shows a document's blocks one by one in a host's own layout, sharing one environment.
final class BlockColumn {
    private let environment = MarkdownEnvironment(style: .reading)
    private var nodes: [MarkdownBlockID: MarkdownBlockNode] = [:]

    /// The nodes for `document`, reusing a node for every block whose identifier it already showed.
    func nodes(for document: MarkdownDocument) -> [MarkdownBlockNode] {
        var updated: [MarkdownBlockID: MarkdownBlockNode] = [:]
        let result = document.blocks.map { block in
            let node = MarkdownBlockNode.node(block: block, reusing: nodes[block.id], environment: environment)
            updated[block.id] = node
            return node
        }
        nodes = updated
        return result
    }

    /// After a change of style or Dynamic Type size.
    func restyle(traits: MarkdownEnvironment.Traits) {
        environment.traits = traits
        for node in nodes.values {
            node.restyle()
        }
    }
}
```

## Threading

- `MarkdownParser`, `MarkdownStream` and `MarkdownDocument` are plain `Sendable` values. Use them on any
  thread or actor.
- `MarkdownNode` follows Kime's rules. You can create it and set `document`, `set(markdown:)`,
  `append(markdown:)` and its properties from any thread, and measure it off the main thread. Updates to
  one node happen one at a time. View access and the callbacks run on the main thread.
- Highlighting, formula rendering and inline images run in background tasks. When they finish, the
  affected blocks rebuild and report their new size up the node tree, to the cell if there is one.
  `environment.waitForPendingWork()` returns when all of that work is done, which is useful in tests and
  snapshots.
- `blockNodeProvider` and the highlighter and math renderer are called off the main thread.

There is one known problem in this branch: see [Limits](#limits).

## Accessibility

You get this without setting anything:

- Text blocks read their text, and headings have the header trait.
- Each link in a paragraph has its own custom action.
- List items read their marker first ("Bullet, milk"; "3., eggs"; "Checked, bread"). Interactive
  checkboxes are toggle buttons.
- Code blocks announce their language, and the Copy button reads "Copy code".
- Each table cell is its own element, and body cells carry their column header.
- `<details>` summaries are buttons that read "Expanded" or "Collapsed".
- Images read their alt text. Formulas read their LaTeX source.

Fonts scale with Dynamic Type when they are `relativeTo:` a text style, as in `.default`. The full list is
in [Rendering.md](Markdown/Rendering.md#accessibility).

## Performance

These numbers come from `scripts/bench.sh` on two phones: an iPhone 13 Pro (iOS 27.2.1) and an iPhone Air
(iOS 26). Each Kime scenario is compared with a reference row from the same run on the same phone. The
scenarios are described in [Benchmarks/README.md](../Benchmarks/README.md). Each value is a median, in
milliseconds unless the row says otherwise.

| Scenario | Kime, 13 Pro | Reference, 13 Pro | Kime, Air | Reference, Air | Reference is |
|---|--:|--:|--:|--:|---|
| Parse a 200 KB document | 5.7 | 76.0 | 5.8 | 52.5 | `AttributedString(markdown:)` |
| Stream 40 replies in 24-byte pieces (parse only) | 72.9 | 176.3 | 54.2 | 136.2 | a full `MarkdownParser.parse` after every piece |
| Highlight 200 KB of code | 5.4 | | 4.1 | | |
| Lay out the 200 KB document at 390 pt, off the main thread | 113.1 | 18.4 | 82.8 | 13.9 | `NSAttributedString.boundingRect` of the same text |
| Draw 50 replies: clock | 256.5 | 298.0 | 224.8 | 281.8 | `NSAttributedString.draw(with:)` |
| Draw 50 replies: main-thread CPU | 30.8 | 302.9 | 17.8 | 286.3 | |
| Stream 500 pieces on screen, one a frame at 120 Hz: main-thread CPU | 1,375 | 3,516 | 1,282 | 2,481 | `UITextView`, re-parsing every piece |
| Same: missed frames | 0 | 41 | 0 | 6.5 | |

- **Parsing** runs at about 35 MB of source per second on both phones. That is 9 to 13 times faster than
  Foundation. A stream re-parses only the open block.
- **Layout** of a long document costs about six times as much as one TextKit layout of the same text. The
  TextKit reference does much less work: one string, with no tables, list markers, code backgrounds,
  highlighting or math. The node lays out one text node per block, off the main thread.
- **Drawing** uses 6–10% of the main-thread time that TextKit needs, because text nodes draw on
  background threads.
- **Streaming** costs about 2.6–2.8 ms of main-thread time per piece. That covers the append, the parse,
  the rebuild of the open block, measuring and layout. It is 40–50% of what `UITextView` costs when it
  re-parses each time. Kime missed no frames at 120 Hz. The text view missed 41 on the 13 Pro and 6.5 on
  the Air. Text is drawn off the main thread, so the newest piece can appear a frame after its layout.

Tips:

- Parse long documents off the main thread (`Task.detached`) and set `document`.
- Share one `MarkdownEnvironment` between the cells of a conversation.
- Stream with `append(markdown:)` or a `MarkdownStream`, not by parsing the whole text after every piece.
- Do not put a `MarkdownNode` in a vertical `StackLayout` whose height is not fixed. The stack measures it
  again on every pass (see *Known limits* in [Rendering.md](Markdown/Rendering.md#known-limits)). Use an
  `InsetLayout`, or the node as the cell's only child.

## Compared with `AttributedString(markdown:)` and `UITextView`

| | `MarkdownNode` | `AttributedString(markdown:)` + `UITextView` |
|---|---|---|
| Syntax | CommonMark 0.31.2, GFM tables, strikethrough, task lists, autolinks, math, a set of HTML elements | Most of CommonMark, plus strikethrough. Tables are parsed only as intents. No math or HTML elements |
| Block rendering | Headings, lists with markers, quotes with bars, code blocks, tables, rules, images, details | Text runs carry `presentationIntent`, but `UITextView` ignores it: no block breaks, list markers, quote bars or tables unless you add them |
| Code | Highlighted in about 40 languages, scrolls or wraps, Copy button | Monospaced text |
| Images and math | Block and inline images through Kime's image loading. Math through a renderer you provide | Not rendered |
| Streaming | Incremental: each piece re-parses the open block and rebuilds its node | Re-parse everything after every piece. There is no incremental API |
| Threading | Parse, layout and drawing off the main thread | Parsing anywhere. Layout and drawing on the main thread |
| Text selection | Not yet | Yes |
| Accessibility | Per block, with traits for headings, lists, tables, code and links | One text element |
| Cost (iPhone 13 Pro, medians) | Streaming 500 pieces: 1.4 s main-thread CPU, no missed frames. 200 KB layout: 113 ms off main | Streaming: 3.5 s main-thread CPU, 41 missed frames. 200 KB layout: 18 ms, rendering much less |

If you need text selection or editing, use `UITextView`. Use `MarkdownNode` when the document needs to
look like a document, or when it streams.

## Limits

- **Selection**: text cannot be selected yet. Copying works through the code blocks' Copy button.
- **Footnotes, front matter and heading anchors** are not supported (see
  [Parser.md](Markdown/Parser.md#limits)).
- **HTML**: only the elements listed under [Parser options](#parser-options) are interpreted. Other HTML
  is shown as source text or hidden.
- **Math** needs a renderer that you provide. Display formulas wider than the screen scroll, and are
  never scaled down.
- **`append(markdown:)` after `document =`** does not continue the document you set. It continues the
  source from the last `set(markdown:)` or `init(markdown:)`, which is empty if you only ever set
  `document`. Use `set(markdown:)` to start, or keep your own `MarkdownStream`.
  (`Tests/KimeMarkdownUITests/MarkdownLoadedResourceTests.swift`, `appendAfterSettingADocumentContinuesIt`,
  disabled.)
- **Debug builds**: an inline image or formula that arrives after the node is on screen trips Kime's
  thread-affinity assertion. The rebuild reads a view property off the main thread. Release builds are not
  affected. (`resourceArrivingAfterLoadDoesNotTouchTheViewOffMain`, disabled.) Until it is fixed, the
  example app's scheme runs in Release.
- **One huge top-level block**, such as a 1 MB list with no break, is re-parsed whole on every append.
  Normal replies close blocks often.
- The rendering limits in [Rendering.md](Markdown/Rendering.md#known-limits) and the highlighter limits
  in [Highlighting.md](Markdown/Highlighting.md#known-limits) also apply.
