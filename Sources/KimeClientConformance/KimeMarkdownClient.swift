import Kime
import UIKit

// Typical client use of KimeMarkdown and KimeMarkdownUI from app code: parsing off the main actor (in a
// detached task and in an actor that owns a stream), handing the document to the main actor, building
// and updating a MarkdownNode, streaming a reply with `append(markdown:)`, setting every handler, a custom
// highlighter, math renderer, image loader and style, a custom block node, Markdown inside a list cell,
// and a standalone block node. Compiles under Swift 6 with no unsafe annotations and no pre-concurrency
// imports.
//
// The code samples of Docs/Markdown.md are copied from this file: each sits between `// guide:` markers.

// MARK: - Quick start

// guide: static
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

// guide: end

// guide: streaming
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

// guide: end

// MARK: - Parsing off the main actor

// guide: detached-parse
/// Parses a long document in the background and shows it on the main actor. `MarkdownDocument` is a
/// `Sendable` value, so it crosses actors freely.
@MainActor func loadDocument(from url: URL, into node: MarkdownNode) async throws {
    let text = try String(contentsOf: url, encoding: .utf8)
    let document = await Task.detached(priority: .userInitiated) {
        MarkdownParser(options: .gitHub).parse(text)
    }.value
    node.document = document
}

// guide: end

// guide: actor-stream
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

// guide: end

/// Parsing is a value-type operation: also fine from a non-isolated synchronous context.
func summary(of markdown: String) -> String {
    let document = MarkdownDocument(parsing: markdown, options: .commonMark)
    let headings = document.blocks.compactMap { block -> String? in
        if case .heading(_, let content) = block.content {
            return content.plainText
        }
        return nil
    }
    return headings.joined(separator: " · ")
}

/// Building the HTML of a document, for export.
func exportHTML(_ markdown: String) -> String {
    MarkdownParser().parse(markdown).html(filtersDisallowedRawHTML: true)
}

// MARK: - Handlers, highlighter, math, images, style

// guide: handlers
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

// guide: end

// guide: highlighter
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

// guide: end

// guide: math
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

// guide: end

/// Serves `asset:` URLs from the app bundle and everything else from the network.
struct BundleImageLoader: ImageLoader {
    let network: URLSessionImageLoader

    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse {
        guard request.url.scheme == "asset" else {
            return try await network.loadImage(request: request, context: context)
        }
        guard let image = UIImage(named: request.url.lastPathComponent) else {
            throw ImageLoadingError.undecodableData
        }
        return ImageResponse(image: image, source: .file)
    }
}

// guide: style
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

// guide: end

// guide: custom-block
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

// guide: end

/// Every configuration point at once.
@MainActor func configureEverything(_ node: MarkdownNode) {
    node.options = .gitHub
    node.markdownStyle = .reading
    node.highlighter = LogHighlighter().fallingBack(to: BuiltInCodeHighlighter())
    node.mathRenderer = ItalicMathRenderer()
    node.imageLoader = BundleImageLoader(network: .shared)
    node.imageCache = nil
    node.imageRequestModifier = { request in
        request.targetSize = CGSize(width: 1024, height: 1024)
    }
    node.baseURL = URL(string: "https://example.com/")
    node.onLinkTap = { url in print(url) }
    node.onImageTap = { image, _ in print(image.alternative.plainText) }
    node.onTaskToggle = { id, isChecked in print(id, isChecked) }
    node.onCopyCode = { code, _ in print(code.count) }
    node.blockNodeProvider = { _ in nil }
}

/// A node made and filled off the main actor (as a prefetching layer might), then shown on main.
func prebuildMarkdownNode(_ markdown: String) async -> MarkdownNode {
    await Task.detached {
        let node = MarkdownNode(markdown: markdown, options: .default, style: .reading)
        node.mathRenderer = ItalicMathRenderer()
        node.append(markdown: "\n\nAppended off the main thread.")
        return node
    }.value
}

/// Waits for highlighting, formulas and inline images, before a snapshot or a share sheet.
@MainActor func snapshotWhenReady(_ node: MarkdownNode) async -> UIImage? {
    await node.environment.waitForPendingWork()
    let size = node.measure(sizeRange: SizeRange(
        min: CGSize(width: 390, height: 0), max: CGSize(width: 390, height: CGFloat.greatestFiniteMagnitude)
    )).size
    node.frame = CGRect(origin: .zero, size: size)
    return UIGraphicsImageRenderer(size: size).image { context in
        node.layer.render(in: context.cgContext)
    }
}

// MARK: - In a list

// guide: cell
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

// guide: end

// guide: chat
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

// guide: end

// MARK: - Standalone block nodes

// guide: block-node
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

// guide: end

/// The model can be walked without UIKit, for search or a table of contents.
func headings(in document: MarkdownDocument) -> [(level: Int, title: String, id: MarkdownBlockID)] {
    document.blocks.compactMap { block in
        guard case .heading(let level, let content) = block.content else { return nil }
        return (level, content.plainText, block.id)
    }
}
