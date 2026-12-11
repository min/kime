import Foundation
import Kime
import XCTest

// Markdown scenarios (Kime only; "Markdown" in the report). Texture has no Markdown component, so the
// reference rows are Apple's: Foundation's `AttributedString(markdown:)` for parsing, and the same text
// laid out and drawn by TextKit (`TextKitMarkdown`) or shown in a `UITextView` for layout, display and
// streaming.

extension KimeBench {
    // MARK: 11a. Parse

    /// Parse one long document (every kind of block) with Kime's parser.
    func testMarkdownParse() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05)
            let source = BenchMarkdown.document(seed: BenchConfig.seed(#function, iteration))
            iteration += 1
            let parser = MarkdownParser()
            var document = MarkdownDocument()
            Bench.begin(self)
            document = parser.parse(source)
            Bench.end(self)
            XCTAssertGreaterThan(document.blocks.count, 100)
            withExtendedLifetime(document) {}
        }
    }

    /// Reference row: the same documents parsed by Foundation (`AttributedString(markdown:)`, full
    /// syntax). It knows no math and no HTML elements, and builds an attributed string, not a tree.
    func testMarkdownParseFoundation() {
        var iteration: UInt64 = 0
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full)
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05)
            let source = BenchMarkdown.document(seed: BenchConfig.seed("testMarkdownParse()", iteration))
            iteration += 1
            var parsed: AttributedString?
            Bench.begin(self)
            parsed = try? AttributedString(markdown: source, options: options)
            Bench.end(self)
            XCTAssertNotNil(parsed)
            withExtendedLifetime(parsed) {}
        }
    }

    // MARK: 11b. Stream

    private func replyChunks(scenario: String, iteration: UInt64) -> [[String]] {
        (0..<BenchMarkdown.replyCount).map { index in
            let seed = BenchConfig.seed(scenario, iteration) &+ UInt64(index) &* 0x1F3
            return BenchMarkdown.chunks(of: BenchMarkdown.reply(seed: seed))
        }
    }

    /// Replies arriving a few tokens at a time, each through its own `MarkdownStream`: after every
    /// piece the stream's document is up to date.
    func testMarkdownStream() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05)
            let replies = replyChunks(scenario: #function, iteration: iteration)
            iteration += 1
            var blocks = 0
            Bench.begin(self)
            for chunks in replies {
                var stream = MarkdownStream()
                for chunk in chunks {
                    stream.append(chunk)
                }
                blocks += stream.document.blocks.count
            }
            Bench.end(self)
            XCTAssertGreaterThan(blocks, BenchMarkdown.replyCount)
        }
    }

    /// Reference row: the same replies and pieces, parsing the whole text so far after every piece
    /// with `MarkdownParser` (what a stream saves).
    func testMarkdownStreamReparse() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05)
            let replies = replyChunks(scenario: "testMarkdownStream()", iteration: iteration)
            iteration += 1
            let parser = MarkdownParser()
            var blocks = 0
            Bench.begin(self)
            for chunks in replies {
                var source = ""
                var document = MarkdownDocument()
                for chunk in chunks {
                    source += chunk
                    document = parser.parse(source)
                }
                blocks += document.blocks.count
            }
            Bench.end(self)
            XCTAssertGreaterThan(blocks, BenchMarkdown.replyCount)
        }
    }

    // MARK: 11c. Highlight

    /// Tokenise source code in four languages with the built-in highlighter.
    func testMarkdownHighlight() {
        var iteration: UInt64 = 0
        let highlighter = BuiltInCodeHighlighter()
        let share = BenchMarkdown.codeBytes / BenchMarkdown.codeLanguages.count
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05)
            let seed = BenchConfig.seed(#function, iteration)
            iteration += 1
            let sources = BenchMarkdown.codeLanguages.map { language in
                (language, BenchMarkdown.code(language: language, bytes: share, seed: seed))
            }
            var tokens = 0
            Bench.begin(self)
            for (language, code) in sources {
                tokens += highlighter.tokens(code: code, language: language)?.count ?? 0
            }
            Bench.end(self)
            XCTAssertGreaterThan(tokens, 10000)
        }
    }

    // MARK: 11d. Layout

    private var markdownWidthRange: SizeRange {
        SizeRange(
            min: CGSize(width: BenchConfig.layoutWidth, height: 0),
            max: CGSize(width: BenchConfig.layoutWidth, height: .infinity)
        )
    }

    /// Lay out one long document (`BenchMarkdown.document`, 200 KB) in a new `MarkdownNode` at 390 pt,
    /// off the main thread, like `testLayoutSerial`. Parsing and building the block nodes are setup.
    func testMarkdownLayout() {
        var iteration: UInt64 = 0
        let parser = MarkdownParser()
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05)
            let source = BenchMarkdown.document(seed: BenchConfig.seed("testMarkdownParse()", iteration))
            iteration += 1
            let node = MarkdownNode(document: parser.parse(source))
            let range = markdownWidthRange
            var height: CGFloat = 0
            Bench.begin(self)
            Bench.offMain {
                height = node.measure(sizeRange: range).size.height
            }
            Bench.end(self)
            XCTAssertGreaterThan(height, 10000)
            withExtendedLifetime(node) {}
        }
    }

    /// Reference row: the same documents through `AttributedString(markdown:)` (see `TextKitMarkdown`),
    /// measured with `NSAttributedString.boundingRect` at 390 pt, off the main thread. Parsing and the
    /// conversion are setup. One TextKit layout of one string, against one text node per block.
    func testMarkdownLayoutTextKit() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05)
            let source = BenchMarkdown.document(seed: BenchConfig.seed("testMarkdownParse()", iteration))
            iteration += 1
            let string = TextKitMarkdown.attributedString(source)
            var height: CGFloat = 0
            Bench.begin(self)
            Bench.offMain {
                height = string.boundingRect(
                    with: CGSize(width: BenchConfig.layoutWidth, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    context: nil
                ).height
            }
            Bench.end(self)
            XCTAssertGreaterThan(height, 10000)
        }
    }

    // MARK: 11e. Display

    private func replySources(scenario: String, iteration: UInt64) -> [String] {
        (0..<BenchMarkdown.displayReplyCount).map { index in
            BenchMarkdown.reply(seed: BenchConfig.seed(scenario, iteration) &+ UInt64(index) &* 0x1F3)
        }
    }

    /// Laid-out, loaded nodes for `sources` (setup of the display scenarios).
    private func laidOutMarkdownNodes(_ sources: [String]) -> [MarkdownNode] {
        let parser = MarkdownParser()
        return sources.map { source in
            let node = MarkdownNode(document: parser.parse(source))
            let layout = node.measure(sizeRange: markdownWidthRange)
            node.frame = CGRect(origin: .zero, size: layout.size)
            node.view.layoutIfNeeded()
            return node
        }
    }

    private static func hasContents(_ layer: CALayer) -> Bool {
        layer.contents != nil || (layer.sublayers ?? []).contains(where: hasContents)
    }

    /// Draw 50 chat replies (`BenchMarkdown.reply`), laid out and loaded, synchronously on the main
    /// thread, like `testDisplay`: every text node, code block and table cell renders its contents.
    func testMarkdownDisplay() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05)
            let nodes = laidOutMarkdownNodes(replySources(scenario: "testMarkdownDisplay()", iteration: iteration))
            iteration += 1
            Bench.begin(self)
            for node in nodes {
                node.ensureDisplay(synchronously: true)
            }
            Bench.end(self)
            XCTAssertTrue(Self.hasContents(nodes[0].layer), "nothing was rendered")
            withExtendedLifetime(nodes) {}
        }
    }

    /// Reference row: the same replies through `AttributedString(markdown:)` (see `TextKitMarkdown`), each
    /// drawn with `NSAttributedString.draw(with:)` into an image context of the size the Markdown node
    /// had for that reply. One string per reply, without code backgrounds, table grid or list markers.
    func testMarkdownDisplayTextKit() {
        var iteration: UInt64 = 0
        let format = UIGraphicsImageRendererFormat()
        format.scale = Bench.hostView.traitCollection.displayScale
        format.opaque = false
        measure(metrics: Bench.metrics, options: Bench.options()) {
            Bench.settle(0.05)
            let sources = replySources(scenario: "testMarkdownDisplay()", iteration: iteration)
            iteration += 1
            let sizes = laidOutMarkdownNodes(sources).map(\.bounds.size)
            let strings = sources.map(TextKitMarkdown.attributedString)
            var images: [UIImage] = []
            images.reserveCapacity(strings.count)
            Bench.begin(self)
            for (string, size) in zip(strings, sizes) {
                let renderer = UIGraphicsImageRenderer(size: size, format: format)
                images.append(renderer.image { _ in
                    string.draw(
                        with: CGRect(origin: .zero, size: size),
                        options: [.usesLineFragmentOrigin],
                        context: nil
                    )
                })
            }
            Bench.end(self)
            XCTAssertEqual(images.count, BenchMarkdown.displayReplyCount)
        }
    }

    // MARK: 11f. Streaming on screen

    /// A scroll view of the layout width and the host's height, in the host window.
    private func streamingScrollView() -> UIScrollView {
        let host = Bench.hostView
        let scrollView = UIScrollView(frame: CGRect(
            x: 0,
            y: 0,
            width: BenchConfig.layoutWidth,
            height: host.bounds.height
        ))
        host.addSubview(scrollView)
        return scrollView
    }

    /// At most `maximum` measured iterations (the frame-driven Markdown scenarios run for seconds each).
    private func options(atMost maximum: Int) -> XCTMeasureOptions {
        let options = Bench.options()
        options.iterationCount = min(options.iterationCount, maximum)
        return options
    }

    /// Appends `pieces` to a new `MarkdownNode` in a scroll view, one per frame, measuring, framing and
    /// laying it out and following the bottom in the callback (see `testMarkdownStreaming`). With a
    /// `sampler`, every callback first samples the text on screen.
    private func streamOnScreen(_ pieces: [String], sampler: TextContentSampler? = nil) {
        let scrollView = streamingScrollView()
        let node = MarkdownNode()
        scrollView.addSubview(node.view)
        let range = markdownWidthRange
        Bench.settle(0.2)

        var index = 0
        Bench.begin(self)
        let frames = FrameDriver(expectedFrames: pieces.count) { _ in
            sampler?.sample(in: scrollView)
            node.append(markdown: pieces[index])
            index += 1
            let size = node.measure(sizeRange: range).size
            node.frame = CGRect(origin: .zero, size: size)
            node.view.layoutIfNeeded()
            scrollView.contentSize = size
            scrollView.contentOffset.y = max(0, size.height - scrollView.bounds.height)
            return index < pieces.count
        }.run()
        if let sampler {
            TextContentMetric.lastResult = sampler.result(frames: frames)
        }
        Bench.end(self)

        XCTAssertEqual(index, pieces.count)
        XCTAssertGreaterThan(node.document.blocks.count, 3)
        scrollView.removeFromSuperview()
        Bench.settle(0.2)
    }

    /// One long reply (`BenchMarkdown.streamedReply`, 500 pieces of 24 bytes) appended to an on-screen
    /// `MarkdownNode`, one piece per display-link callback at 120 Hz. After each `append`, the node is
    /// measured, given its new frame and laid out, and the scroll view follows the bottom, all in the
    /// callback, so every piece is committed in its own frame. Text is drawn asynchronously, so a frame
    /// can show a text node before its new contents are drawn; this measures the main thread only.
    func testMarkdownStreaming() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.frameMetrics, options: Bench.options()) {
            Bench.settle(0.05)
            let pieces = BenchMarkdown.streamedReply(seed: BenchConfig.seed("testMarkdownStreaming()", iteration))
            iteration += 1
            streamOnScreen(pieces)
        }
    }

    /// Reference row: the same pieces into a `UITextView`. Every piece re-parses the whole text so far
    /// with `AttributedString(markdown:)` (there is no incremental API), converts it (`TextKitMarkdown`),
    /// sets `attributedText`, lays out and scrolls to the end, in the callback. UITextView draws its text
    /// on the main thread during the commit, which the Markdown node does off it.
    func testMarkdownStreamingTextView() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.frameMetrics, options: Bench.options()) {
            Bench.settle(0.05)
            let pieces = BenchMarkdown.streamedReply(seed: BenchConfig.seed("testMarkdownStreaming()", iteration))
            iteration += 1
            let host = Bench.hostView
            let textView = UITextView(frame: CGRect(
                x: 0,
                y: 0,
                width: BenchConfig.layoutWidth,
                height: host.bounds.height
            ))
            textView.isEditable = false
            textView.textContainerInset = .zero
            textView.textContainer.lineFragmentPadding = 0
            host.addSubview(textView)
            Bench.settle(0.2)

            var index = 0
            var source = ""
            Bench.begin(self)
            FrameDriver(expectedFrames: pieces.count) { _ in
                source += pieces[index]
                index += 1
                textView.attributedText = TextKitMarkdown.attributedString(source)
                textView.layoutIfNeeded()
                let length = textView.textStorage.length
                textView.scrollRangeToVisible(NSRange(location: max(0, length - 1), length: min(1, length)))
                return index < pieces.count
            }.run()
            Bench.end(self)

            XCTAssertEqual(index, pieces.count)
            textView.removeFromSuperview()
            Bench.settle(0.2)
        }
    }

    /// `testMarkdownStreaming` looking at the screen instead of the clock: every callback first samples
    /// the visible text nodes (`TextContentSampler`): frames in which one has no contents (blank) or
    /// still shows contents drawn before its latest text (stale). Not timed (sampling costs main-thread
    /// time). 3 iterations.
    func testMarkdownStreamingContent() {
        var iteration: UInt64 = 0
        measure(metrics: [TextContentMetric()], options: options(atMost: 3)) {
            Bench.settle(0.05)
            let pieces = BenchMarkdown.streamedReply(seed: BenchConfig.seed("testMarkdownStreaming()", iteration))
            iteration += 1
            streamOnScreen(pieces, sampler: TextContentSampler())
        }
    }

    // MARK: 11g. Streaming large blocks

    /// The worst case for an open block: `BenchMarkdown.longReply` (40 KB: a 2 KB paragraph, a 200-line
    /// code block, a 40-row table, a 60-item nested list, 2 KB paragraphs), about 1,700 pieces of 24
    /// bytes, one per frame into an on-screen `MarkdownNode` as in `testMarkdownStreaming`: expected
    /// frames = pieces (about 14 s at 120 Hz). The work per piece should not grow with the size of the
    /// block being streamed. 3 iterations.
    func testMarkdownStreamingLong() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.frameMetrics, options: options(atMost: 3)) {
            Bench.settle(0.05)
            let seed = BenchConfig.seed("testMarkdownStreamingLong()", iteration)
            iteration += 1
            streamOnScreen(BenchMarkdown.streamedLongReply(seed: seed))
        }
    }

    /// `testMarkdownStreamingLong` with the text sampled on every frame (see
    /// `testMarkdownStreamingContent`). Not timed. 2 iterations.
    func testMarkdownStreamingLongContent() {
        var iteration: UInt64 = 0
        measure(metrics: [TextContentMetric()], options: options(atMost: 2)) {
            Bench.settle(0.05)
            let seed = BenchConfig.seed("testMarkdownStreamingLong()", iteration)
            iteration += 1
            streamOnScreen(BenchMarkdown.streamedLongReply(seed: seed), sampler: TextContentSampler())
        }
    }

    // MARK: 11h. Streaming into a chat list

    /// The number of finished messages above the streamed reply in the chat scenario.
    private static let chatHistoryCount = 30

    /// A `CollectionNode` of `chatHistoryCount` finished messages (`MarkdownChatCellNode`, one shared
    /// environment) and a last cell hosting `reply`, with `pinsToEnd`, full screen, laid out and settled.
    private func chatList(reply: MarkdownNode, source: MarkdownChatSource) -> CollectionNode {
        let host = Bench.hostView
        let collection = CollectionNode(layout: Bench.flowLayout())
        collection.dataSource = source
        collection.itemSizeRange = { _ in SizeRange(min: Bench.cellSizeRange.min, max: Bench.cellSizeRange.max) }
        collection.pinsToEnd = true
        collection.frame = host.bounds
        host.addSubview(collection.view)
        collection.reloadData()
        collection.waitForUpdates()
        collection.view.layoutIfNeeded()
        Bench.settle(0.5)
        return collection
    }

    private func streamIntoChat(_ pieces: [String], seed: UInt64, sampler: TextContentSampler? = nil) {
        let reply = MarkdownNode()
        let history = BenchMarkdown.chatHistory(count: Self.chatHistoryCount, seed: seed).map(\.markdown)
        let source = MarkdownChatSource(history: history, environment: MarkdownEnvironment(), replyNode: reply)
        let collection = chatList(reply: reply, source: source)
        let collectionView = collection.collectionView

        var index = 0
        Bench.begin(self)
        let frames = FrameDriver(expectedFrames: pieces.count) { _ in
            sampler?.sample(in: collectionView)
            reply.append(markdown: pieces[index])
            index += 1
            // The cell's new height reaches the list in this frame; `pinsToEnd` keeps the list at the end.
            collectionView.layoutIfNeeded()
            return index < pieces.count
        }.run()
        if let sampler {
            TextContentMetric.lastResult = sampler.result(frames: frames)
        }
        Bench.end(self)

        XCTAssertEqual(index, pieces.count)
        let insets = collectionView.adjustedContentInset
        let bottom = max(-insets.top, collectionView.contentSize.height + insets.bottom - collectionView.bounds.height)
        XCTAssertEqual(collectionView.contentOffset.y, bottom, accuracy: 1, "the list did not follow the end")
        withExtendedLifetime(source) {}
        collection.view.removeFromSuperview()
        Bench.settle(0.2)
    }

    /// The chat pattern (`Docs/Markdown/DocumentView.md`, the example's chat screen): the reply of
    /// `testMarkdownStreaming` (500 pieces) streams into the last cell of a `CollectionNode` of 30
    /// earlier messages (`MarkdownChatCellNode`) with `pinsToEnd`. Each callback appends a piece and
    /// lays the collection view out, so the cell is measured again and the list follows the end in that
    /// frame: expected frames = 500. 5 iterations.
    func testMarkdownChatStreaming() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.frameMetrics, options: options(atMost: 5)) {
            Bench.settle(0.05)
            let seed = BenchConfig.seed("testMarkdownStreaming()", iteration)
            iteration += 1
            streamIntoChat(BenchMarkdown.streamedReply(seed: seed), seed: seed)
        }
    }

    /// `testMarkdownChatStreaming` with the text sampled on every frame. Not timed. 3 iterations.
    func testMarkdownChatStreamingContent() {
        var iteration: UInt64 = 0
        measure(metrics: [TextContentMetric()], options: options(atMost: 3)) {
            Bench.settle(0.05)
            let seed = BenchConfig.seed("testMarkdownStreaming()", iteration)
            iteration += 1
            streamIntoChat(BenchMarkdown.streamedReply(seed: seed), seed: seed, sampler: TextContentSampler())
        }
    }

    // MARK: 11i. The list-backed document

    /// Spins the main run loop until every update of `node` is applied and laid out.
    private func waitForUpdates(_ node: MarkdownDocumentNode) {
        var done = false
        Task { @MainActor in
            await node.waitForUpdates()
            done = true
        }
        Bench.spin { done }
    }

    /// A `MarkdownDocumentNode` of the layout width and the host's height in the host window, showing
    /// `source` (or nothing), every update applied and laid out, settled.
    private func documentNode(source: String?, followsTail: Bool = false) -> MarkdownDocumentNode {
        let host = Bench.hostView
        let node = MarkdownDocumentNode()
        node.followsTail = followsTail
        node.frame = CGRect(x: 0, y: 0, width: BenchConfig.layoutWidth, height: host.bounds.height)
        host.addSubview(node.view)
        node.view.layoutIfNeeded()
        if let source {
            node.set(markdown: source)
        }
        waitForUpdates(node)
        node.view.layoutIfNeeded()
        Bench.settle(0.5)
        return node
    }

    /// `distance`, or less if the content of `scrollView` ends before.
    private func scrollDistance(_ distance: CGFloat, in scrollView: UIScrollView) -> CGFloat {
        let available = scrollView.contentSize.height - scrollView.bounds.height - scrollView.contentOffset.y
        XCTAssertGreaterThan(available, BenchConfig.scrollDistance)
        return min(distance, available - 1)
    }

    private func scrollDocument(step: CGFloat, distance: CGFloat, sampler: TextContentSampler?) {
        let source = BenchMarkdown.document(seed: BenchConfig.seed("testMarkdownParse()", 0))
        let node = documentNode(source: source)
        let scrollView = node.collectionNode.collectionView
        let driver = ScrollDriver(
            scrollView: scrollView,
            distance: scrollDistance(distance, in: scrollView),
            step: step
        )
        if let sampler {
            driver.sample = { scrollView in sampler.sample(in: scrollView) }
        }
        Bench.begin(self)
        driver.run()
        if let sampler {
            TextContentMetric.lastResult = sampler.result(frames: FrameDriver.lastResult)
        }
        Bench.end(self)
        node.view.removeFromSuperview()
        Bench.settle(0.2)
    }

    /// The 200 KB document of the parse and layout scenarios (`BenchMarkdown.document`) in a
    /// `MarkdownDocumentNode` (one cell per top-level block), loaded and settled, then scrolled by
    /// `ScrollDriver` like `testScrolling`: 40 pt per frame over 20,000 pt, expected frames = 500.
    /// 5 iterations.
    func testMarkdownDocumentScrolling() {
        measure(metrics: Bench.frameMetrics, options: options(atMost: 5)) {
            Bench.settle(0.05)
            scrollDocument(step: BenchConfig.scrollStepPerFrame, distance: BenchConfig.scrollDistance, sampler: nil)
        }
    }

    /// Reference row: the same text through `AttributedString(markdown:)` (`TextKitMarkdown`) in a
    /// non-editable, full-height `UITextView` at the layout width, laid out and settled, scrolled the
    /// same way. 5 iterations.
    func testMarkdownDocumentScrollingTextView() {
        measure(metrics: Bench.frameMetrics, options: options(atMost: 5)) {
            Bench.settle(0.05)
            let source = BenchMarkdown.document(seed: BenchConfig.seed("testMarkdownParse()", 0))
            let host = Bench.hostView
            let textView = UITextView(frame: CGRect(
                x: 0,
                y: 0,
                width: BenchConfig.layoutWidth,
                height: host.bounds.height
            ))
            textView.isEditable = false
            textView.attributedText = TextKitMarkdown.attributedString(source)
            host.addSubview(textView)
            textView.layoutIfNeeded()
            Bench.settle(0.5)
            let driver = ScrollDriver(
                scrollView: textView,
                distance: scrollDistance(BenchConfig.scrollDistance, in: textView)
            )
            Bench.begin(self)
            driver.run()
            Bench.end(self)
            textView.removeFromSuperview()
            Bench.settle(0.2)
        }
    }

    /// `testMarkdownDocumentScrolling` with the text sampled on every frame: visible text nodes without
    /// contents, and visible cells whose node is not mounted. Not timed. 3 iterations.
    func testMarkdownDocumentScrollingContent() {
        measure(metrics: [TextContentMetric()], options: options(atMost: 3)) {
            Bench.settle(0.05)
            scrollDocument(
                step: BenchConfig.scrollStepPerFrame,
                distance: BenchConfig.scrollDistance,
                sampler: TextContentSampler()
            )
        }
    }

    /// The same at the fling speed of `testScrollingContentFling` (200 pt per frame, 24,000 pt/s), over
    /// as much of the document as there is, up to 60,000 pt. Not timed. 3 iterations.
    func testMarkdownDocumentScrollingContentFling() {
        measure(metrics: [TextContentMetric()], options: options(atMost: 3)) {
            Bench.settle(0.05)
            scrollDocument(
                step: BenchConfig.scrollStepPerFrame * 5,
                distance: BenchConfig.scrollDistance * 3,
                sampler: TextContentSampler()
            )
        }
    }

    private func streamIntoDocument(_ pieces: [String], sampler: TextContentSampler? = nil) {
        let node = documentNode(source: nil, followsTail: true)
        let scrollView = node.collectionNode.collectionView

        var index = 0
        Bench.begin(self)
        let frames = FrameDriver(expectedFrames: pieces.count) { _ in
            sampler?.sample(in: scrollView)
            node.append(markdown: pieces[index])
            index += 1
            return index < pieces.count
        }.run()
        waitForUpdates(node)
        if let sampler {
            TextContentMetric.lastResult = sampler.result(frames: frames)
        }
        Bench.end(self)

        XCTAssertEqual(index, pieces.count)
        XCTAssertTrue(node.isFollowingTail, "the document did not follow the end")
        node.view.removeFromSuperview()
        Bench.settle(0.2)
    }

    /// The reply of `testMarkdownStreaming` (500 pieces) appended to an on-screen, initially empty
    /// `MarkdownDocumentNode` with `followsTail`, one piece per callback. The node applies the pieces in
    /// its own display-link pass (diff and rebuild off the main thread, visible cells refreshed and the
    /// list laid out on it), so the callback only appends: expected frames = 500, and the main-thread
    /// time per frame includes the node's pass. 5 iterations.
    func testMarkdownDocumentStreaming() {
        var iteration: UInt64 = 0
        measure(metrics: Bench.frameMetrics, options: options(atMost: 5)) {
            Bench.settle(0.05)
            let pieces = BenchMarkdown.streamedReply(seed: BenchConfig.seed("testMarkdownStreaming()", iteration))
            iteration += 1
            streamIntoDocument(pieces)
        }
    }

    /// `testMarkdownDocumentStreaming` with the text sampled on every frame. Not timed. 3 iterations.
    func testMarkdownDocumentStreamingContent() {
        var iteration: UInt64 = 0
        measure(metrics: [TextContentMetric()], options: options(atMost: 3)) {
            Bench.settle(0.05)
            let pieces = BenchMarkdown.streamedReply(seed: BenchConfig.seed("testMarkdownStreaming()", iteration))
            iteration += 1
            streamIntoDocument(pieces, sampler: TextContentSampler())
        }
    }
}
