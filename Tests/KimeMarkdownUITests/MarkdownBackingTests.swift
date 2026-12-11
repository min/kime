import KimeDisplay
import KimeLayout
import KimeLists
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeNodes
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

/// How many views a block puts into the window when its cell appears (`MarkdownNodeBacking`), and that
/// what needs a view (links, controls, scrolling, accessibility, streaming) keeps working with fewer.
@Suite(.serialized) @MainActor struct MarkdownBackingTests {
    func environment() -> MarkdownEnvironment {
        let environment = MarkdownEnvironment(
            highlighter: WordHighlighter(),
            imageLoader: FakeImageLoader(),
            imageCache: nil
        )
        environment.copiesToPasteboard.store(false, ordering: .relaxed)
        return environment
    }

    // MARK: Counting views

    /// One block of each kind the counts cover, by name. Different bullets keep adjacent lists apart.
    static let blocks: [(name: String, markdown: String)] = [
        ("paragraph", "A paragraph with *emphasis*, `code` and enough words to wrap across two lines."),
        ("paragraph-link", "A paragraph with [a link](https://example.com) in the middle of it."),
        ("heading", "## A heading"),
        ("bullets", "- First item\n- Second item\n- Third item"),
        ("bullets-link", "+ First item\n+ Second item with [a link](https://example.com)\n+ Third item"),
        ("nested", "1. One\n   - Nested a\n   - Nested b\n2. Two"),
        ("tasks", "* [ ] Todo\n* [x] Done"),
        ("quote", "> A quotation, long enough to wrap onto a second line at this width."),
        ("code-narrow", "```swift\nlet x = 1\n```"),
        ("code-wide", "```swift\nlet value = someFunction(argument: 1, another: 2, yetAnother: 3, andMore: 4)\n```"),
        ("table-narrow", "| A | B |\n| --- | --- |\n| 1 | 2 |\n| 3 | 4 |"),
        (
            "table-wide",
            "| Column one | Column two | Column three | Column four | Column five |\n| --- | --- | --- | --- | --- |\n"
                + "| alpha beta gamma | delta epsilon zeta | eta theta iota | kappa lambda mu | nu xi omicron |"
        ),
        ("rule", "---"),
        ("math", "$$\nE = mc^2\n$$"),
        ("details", "<details>\n<summary>More</summary>\n\nHidden text.\n\n</details>"),
    ]

    /// The views below a block's cell node, and how many of them are scroll views.
    struct Counts: Equatable, CustomStringConvertible {
        var views: Int
        var scrollViews: Int

        var description: String {
            "\(views) views, \(scrollViews) scroll views"
        }
    }

    static func counts(below view: UIView) -> Counts {
        var counts = Counts(views: 0, scrollViews: 0)
        for subview in view.subviews {
            let inner = Self.counts(below: subview)
            counts.views += 1 + inner.views
            counts.scrollViews += (subview is UIScrollView ? 1 : 0) + inner.scrollViews
        }
        return counts
    }

    /// Every block of `Self.blocks` in its own cell of a window tall enough to show them all.
    func countsByBlock() async throws -> [String: Counts] {
        let source = Self.blocks.map(\.markdown).joined(separator: "\n\n") + "\n"
        let node = MarkdownDocumentNode(document: MarkdownDocument(), environment: environment())
        let host = DocumentHost(node, size: CGSize(width: 320, height: 4000))
        node.set(markdown: source)
        await host.update()
        let ids = node.document.blocks.map(\.id)
        #expect(ids.count == Self.blocks.count)
        var result: [String: Counts] = [:]
        for (index, entry) in Self.blocks.enumerated() where index < ids.count {
            let cell = try #require(host.cell(ids[index]), "no cell for \(entry.name)")
            #expect(cell.isLoaded, "\(entry.name) is not on screen")
            result[entry.name] = Self.counts(below: cell.view)
            print("MarkdownBacking: \(entry.name): \(Self.counts(below: cell.view))")
        }
        return result
    }

    // new: a block adds a view below its cell only for what takes touches or scrolls: text with links
    // (and the nodes above it), the Copy button, scroll nodes, a details summary; a scroll view (with its
    // scroll indicator) only while the content is wider than the block. Before: one view per node
    // (paragraph 2, heading 3, bullets 16, nested 22, tasks 11, quote 4, code 9, tables 19 and 25, rule 2,
    // math 6, details 3), each code block, table and formula with a scroll view.
    @Test func viewsOnlyWhereNeeded() async throws {
        let counts = try await countsByBlock()
        let expected: [String: Counts] = [
            "paragraph": Counts(views: 0, scrollViews: 0),
            // The block and its text node.
            "paragraph-link": Counts(views: 2, scrollViews: 0),
            "heading": Counts(views: 0, scrollViews: 0),
            "bullets": Counts(views: 0, scrollViews: 0),
            // The list, the canvas and the text node for the link item.
            "bullets-link": Counts(views: 3, scrollViews: 0),
            "nested": Counts(views: 0, scrollViews: 0),
            // Without `onTaskToggle` the checkboxes take no touches.
            "tasks": Counts(views: 0, scrollViews: 0),
            "quote": Counts(views: 0, scrollViews: 0),
            // The block, the Copy button and the scroll node, which needs no scroll view while the code fits.
            "code-narrow": Counts(views: 3, scrollViews: 0),
            // ... and when it does not: the scroll view and its indicator (two views).
            "code-wide": Counts(views: 6, scrollViews: 1),
            // The block and the scroll node; a wide table adds the scroll view and its indicator.
            "table-narrow": Counts(views: 2, scrollViews: 0),
            "table-wide": Counts(views: 5, scrollViews: 1),
            "rule": Counts(views: 0, scrollViews: 0),
            // The block and the scroll node: the formula fits.
            "math": Counts(views: 2, scrollViews: 0),
            // The block and the summary row.
            "details": Counts(views: 2, scrollViews: 0),
        ]
        for entry in Self.blocks {
            #expect(counts[entry.name] == expected[entry.name], "\(entry.name)")
        }
    }

    // MARK: Accessibility

    /// An accessibility item exposed by a node tree: either a backing `Node` or a custom
    /// `UIAccessibilityElement` produced by a canvas-drawn node (`CustomAccessibilityElementsProvider`).
    enum AccessibilityEntry {
        case node(Node)
        case element(NSObject)
    }

    static func accessibilityEntries(_ node: Node, in container: UIView) -> [AccessibilityEntry] {
        if node.isHidden || node.accessibilityElementsHidden {
            return []
        }
        if let provider = node as? any CustomAccessibilityElementsProvider,
           let custom = provider.customAccessibilityElements(in: container) {
            return custom.compactMap { entry -> AccessibilityEntry? in
                if let view = entry as? UIView, let backing = view.node {
                    return .node(backing)
                }
                return (entry as? NSObject).map { .element($0) }
            }
        }
        if node.isAccessibilityElement {
            return [.node(node)]
        }
        return node.subnodes.flatMap { accessibilityEntries($0, in: container) }
    }

    static func describe(_ entry: AccessibilityEntry) -> String {
        switch entry {
        case .node(let node): describe(node)
        case .element(let object): describe(object)
        }
    }

    static func describe(
        label: String?,
        value: String?,
        traits elementTraits: UIAccessibilityTraits,
        actions: [UIAccessibilityCustomAction]?
    ) -> String {
        var traits: [String] = []
        for (trait, name) in [
            (UIAccessibilityTraits.header, "header"), (.link, "link"), (.button, "button"),
            (.staticText, "text"), (.image, "image"), (.toggleButton, "toggle"),
        ] where elementTraits.contains(trait) {
            traits.append(name)
        }
        let valueText = value.map { " = \($0)" } ?? ""
        let names = (actions ?? []).map(\.name)
        let actionText = names.isEmpty ? "" : " actions \(names)"
        return "\(label ?? "")\(valueText) [\(traits.joined(separator: ","))]\(actionText)"
    }

    static func describe(_ node: Node) -> String {
        describe(
            label: node.accessibilityLabel,
            value: node.accessibilityValue,
            traits: node.accessibilityTraits,
            actions: node.accessibilityCustomActions
        )
    }

    static func describe(_ element: NSObject) -> String {
        describe(
            label: element.accessibilityLabel,
            value: element.accessibilityValue,
            traits: element.accessibilityTraits,
            actions: element.accessibilityCustomActions
        )
    }

    // new: every block's accessibility elements in reading order, with labels, values, traits and link
    // actions; links, an interactive checkbox and the Copy button stay views (touches, custom actions,
    // activation); a layer-backed element is exposed with its node's values and frame
    @Test func accessibilityElements() async throws {
        let markdownEnvironment = environment()
        let toggled = Mutex(0)
        markdownEnvironment.onTaskToggle = { _, _ in toggled.withLock { $0 += 1 } }
        let source = """
        ## Title

        Read [the docs](https://example.com/docs) first.

        - Bullet one
        - Bullet two
          - Nested

        - [ ] Todo

        > Quoted text.

        | Name | Value |
        | --- | --- |
        | alpha | 1 |

        ```swift
        let x = 1
        ```

        ---

        """
        let node = MarkdownDocumentNode(document: MarkdownDocument(), environment: markdownEnvironment)
        let host = DocumentHost(node, size: CGSize(width: 320, height: 2000))
        node.set(markdown: source)
        await host.update()
        var described: [String] = []
        var entries: [AccessibilityEntry] = []
        for id in node.document.blocks.map(\.id) {
            let cell = try #require(host.cell(id))
            let cellEntries = Self.accessibilityEntries(cell, in: cell.view)
            entries += cellEntries
            described += cellEntries.map(Self.describe)
        }
        #expect(described == [
            "Title [header,text]",
            "Read the docs first. [link,text] actions [\"the docs\"]",
            "Bullet, Bullet one [text]",
            "Bullet, Bullet two [text]",
            "Bullet, Nested [text]",
            "Unchecked = 0 [button,toggle]",
            "Todo [text]",
            "Quoted text. [text]",
            "Name [header,text]",
            "Value [header,text]",
            "alpha = Name [text]",
            "1 = Value [text]",
            "Code block, swift [text]",
            "Copy code [button]",
            "let x = 1 [text]",
        ])
        // What acts stays a view: the link (touches, custom actions), the checkbox (activation), the button.
        guard case .node(let link) = entries[1] else {
            Issue.record("Expected link to be a backing Node")
            return
        }
        #expect(link is MarkdownTextNode && !link.isLayerBacked && link.view.isAccessibilityElement)
        guard case .node(let checkbox) = entries[5] else {
            Issue.record("Expected checkbox to be a backing Node")
            return
        }
        #expect(checkbox is MarkdownTapNode && !checkbox.isLayerBacked)
        #expect(checkbox.view.accessibilityActivate())
        #expect(toggled.withLock { $0 } == 1)
        guard case .node(let copyButton) = entries[13] else {
            Issue.record("Expected copy button to be a backing Node")
            return
        }
        #expect(copyButton is ButtonNode && !copyButton.isLayerBacked)

        // A layer-backed element is exposed by the nearest view above it with its node's values and frame.
        // (The test process has no accessibility runtime: views report no element count and a zero
        // accessibility frame, so how UIKit walks and orders views cannot be checked here.)
        guard case .node(let heading) = entries[0] else {
            Issue.record("Expected heading to be a backing Node")
            return
        }
        #expect(heading.isLayerBacked)
        let cell = try #require(host.cell(node.document.blocks[0].id))
        let exposed = try #require(cell.view.accessibilityElements?.first as? NSObject)
        #expect(Self.describe(exposed) == "Title [header,text]")
        #expect(exposed.accessibilityFrame == heading.convert(rect: heading.bounds, target: nil))
    }

    // MARK: Interaction

    // new: a link that appears in a loaded, layer-backed paragraph (`document =` with the same block)
    // replaces the block with a view-backed one whose link takes touches; the other blocks keep their nodes
    @Test func linkAddedAfterLoadGetsAView() async throws {
        let node = MarkdownDocumentNode(
            document: doc(paragraph(1, "Plain text."), paragraph(2, "Other text.")),
            environment: environment()
        )
        let host = DocumentHost(node)
        await host.update()
        let before = try #require(node.blockNode(id: id(1)) as? MarkdownTextBlockNode)
        let other = try #require(node.blockNode(id: id(2)))
        #expect(before.isLoaded && before.isLayerBacked && before.textNode.isLayerBacked)

        let tapped = Mutex<[URL]>([])
        node.onLinkTap = { url in tapped.withLock { $0.append(url) } }
        node.document = doc(
            paragraph(1, inlines: [
                text("Now "),
                .link(MarkdownLink(destination: "https://example.com", content: [text("a link")])),
                text("."),
            ]),
            paragraph(2, "Other text.")
        )
        await host.update()
        let after = try #require(node.blockNode(id: id(1)) as? MarkdownTextBlockNode)
        #expect(after !== before)
        #expect(node.blockNode(id: id(2)) === other)
        #expect(after.isLoaded && !after.isLayerBacked && !after.textNode.isLayerBacked)
        let textNode = after.textNode
        let string = (textNode.attributedText?.string ?? "") as NSString
        let rect = textNode.frame(range: string.range(of: "a link"))
        let point = textNode.convert(point: CGPoint(x: rect.midX, y: rect.midY), target: nil)
        #expect(host.window.hitTest(point, with: nil)?.node === textNode)
        let hit = try #require(textNode.linkAttribute(point: CGPoint(x: rect.midX, y: rect.midY)))
        textNode.onLinkTap?(hit, .zero)
        #expect(tapped.withLock { $0 } == [URL(string: "https://example.com")])
    }

    // new: setting `onTaskToggle` after a task list is on screen (its checkboxes layer-backed) gives the
    // list view-backed checkboxes that toggle
    @Test func taskToggleAfterLoadGetsAView() throws {
        let markdownEnvironment = environment()
        let node = MarkdownNode(
            document: doc(list(1, item(2, task: .unchecked, paragraph(3, "todo")))),
            environment: markdownEnvironment
        )
        let window = makeTestWindow()
        node.frame = CGRect(origin: .zero, size: layOut(node, width: 320))
        window.addSubview(node.view)
        node.layoutIfNeeded()
        let before = try #require(node.blockNodes[0] as? MarkdownListBlockNode)
        #expect(before.isLoaded && before.isLayerBacked && before.canvasNode?.isLayerBacked == true)

        let toggled = Mutex<[Bool]>([])
        node.onTaskToggle = { _, checked in toggled.withLock { $0.append(checked) } }
        node.frame = CGRect(origin: .zero, size: layOut(node, width: 320))
        node.layoutIfNeeded()
        let after = try #require(node.blockNodes[0] as? MarkdownListBlockNode)
        let checkbox = after.items[0].checkbox
        #expect(after !== before)
        #expect(after.isLoaded && !after.isLayerBacked && !checkbox.isLayerBacked)
        #expect(checkbox.isUserInteractionEnabled)
        #expect(checkbox.accessibilityActivate())
        #expect(toggled.withLock { $0 } == [true])
        node.view.removeFromSuperview()
    }

    // new: nodes made by a streamed update keep their views (their text may still gain links), and so do
    // block nodes an app creates with `MarkdownBlockNode.node(block:reusing:environment:)`
    @Test func streamedAndStandaloneNodesKeepViews() throws {
        let streamed = MarkdownNode()
        streamed.append(markdown: "Some streamed text\n\n- an item")
        let streamedParagraph = try #require(streamed.blockNodes[0] as? MarkdownTextBlockNode)
        let streamedList = try #require(streamed.blockNodes[1] as? MarkdownListBlockNode)
        #expect(!streamedParagraph.isLayerBacked && !streamedParagraph.textNode.isLayerBacked)
        #expect(!streamedList.isLayerBacked && !streamedList.items[0].isLayerBacked)
        #expect(!streamedList.items[0].markerNode.isLayerBacked)

        let set = MarkdownNode(markdown: "Some text\n\n- an item")
        let layerBacked = set.blockNodes.map(\.isLayerBacked)
        #expect(layerBacked == [true, true])

        let standalone = MarkdownBlockNode.node(
            block: list(1, item(2, paragraph(3, "item"))),
            reusing: nil,
            environment: environment()
        )
        let standaloneList = try #require(standalone as? MarkdownListBlockNode)
        #expect(!standaloneList.isLayerBacked && standaloneList.canvasNode?.isLayerBacked == false)
        #expect(standalone.view.node === standalone)
    }

    // new: layer-backed text anchors its drawing where the text starts, as view-backed text does
    // (`contentMode` becomes the layer's contents gravity)
    @Test(arguments: [false, true]) func layerBackedTextAnchorsWhereTextStarts(rightToLeft: Bool) throws {
        let node = MarkdownNode(document: doc(paragraph(1, "Some text")), environment: environment())
        var traits = TraitCollection()
        traits.layoutDirection = rightToLeft ? .rightToLeft : .leftToRight
        traits.displayScale = 3
        node.traitCollection = traits
        let window = makeTestWindow()
        node.frame = CGRect(origin: .zero, size: layOut(node, width: 320))
        window.addSubview(node.view)
        node.layoutIfNeeded()
        let textNode = try #require((node.blockNodes[0] as? MarkdownTextBlockNode)?.textNode)
        #expect(textNode.isLayerBacked)
        let mode: UIView.ContentMode = rightToLeft ? .topRight : .topLeft
        #expect(textNode.contentMode == mode)
        #expect(textNode.layer.contentsGravity == CoreAnimationExtras.contentsGravity(for: mode))
        node.view.removeFromSuperview()
    }

    // MARK: Colours

    /// the fills Markdown layer-backs (dividers, quote bars, rules, code headers, table cells, grid
    /// borders, stripes) show their colour for the node's traits, as views do
    @Test func layerBackedFillsResolveColoursForTheirTraits() {
        let markdownEnvironment = environment()
        let node = MarkdownNode(document: MarkdownDocument(), environment: markdownEnvironment)
        var traits = TraitCollection()
        traits.userInterfaceStyle = .dark
        node.traitCollection = traits
        node.set(markdown: """
        # Title

        > Quote

        ---

        ```swift
        let x = 1
        ```

        | A | B |
        | --- | --- |
        | 1 | 2 |
        | 3 | 4 |

        """)
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 2000))
        window.overrideUserInterfaceStyle = .dark
        let size = layOut(node, width: 320)
        node.frame = CGRect(origin: .zero, size: size)
        window.addSubview(node.view)
        node.layoutIfNeeded()
        var checked = 0
        DisplayNodeExtras.performOnEveryNode(node) { subnode in
            guard subnode.isLayerBacked, subnode.isLoaded, let color = subnode.backgroundColor else { return }
            checked += 1
            let expected = color.resolved(for: subnode.traitCollection).cgColor
            #expect(subnode.traitCollection.userInterfaceStyle == .dark, "\(type(of: subnode))")
            #expect(subnode.layer.backgroundColor == expected, "\(type(of: subnode))")
        }
        #expect(checked >= 6)
        node.view.removeFromSuperview()
    }

    // MARK: Scrolling

    /// The scroll views in `view`'s tree.
    static func scrollViews(below view: UIView) -> [UIScrollView] {
        view.subviews.flatMap { subview in
            (subview as? UIScrollView).map { [$0] } ?? [] + scrollViews(below: subview)
        }
    }

    // new: a table that fits the width has no scroll view; its grid is laid out in the scroll node itself
    @Test func narrowTableHasNoScrollView() throws {
        let node = MarkdownNode(document: MarkdownDocument(), environment: environment())
        node.set(markdown: "| A | B |\n| --- | --- |\n| 1 | 2 |\n")
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 800))
        let size = layOut(node, width: 320)
        node.frame = CGRect(origin: .zero, size: size)
        window.addSubview(node.view)
        node.layoutIfNeeded()
        let table = try #require(node.blockNodes.first as? MarkdownTableBlockNode)
        #expect(!table.scrollNode.scrolls)
        #expect(table.scrollNode.scroller == nil)
        #expect(table.gridNode.supernode === table.scrollNode)
        #expect(Self.scrollViews(below: node.view).isEmpty)
        #expect(table.gridNode.frame.width <= table.scrollNode.frame.width)
        node.view.removeFromSuperview()
    }

    // new: a table wider than the width scrolls as before: its grid is in a scroll view as wide as the
    // node, whose content is the whole grid
    @Test func wideTableScrolls() throws {
        let node = MarkdownNode(document: MarkdownDocument(), environment: environment())
        let wide = try #require(Self.blocks.first { $0.name == "table-wide" })
        node.set(markdown: wide.markdown + "\n")
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 800))
        let size = layOut(node, width: 320)
        node.frame = CGRect(origin: .zero, size: size)
        window.addSubview(node.view)
        node.layoutIfNeeded()
        let table = try #require(node.blockNodes.first as? MarkdownTableBlockNode)
        #expect(table.scrollNode.scrolls)
        let scroller = try #require(table.scrollNode.scroller)
        #expect(table.gridNode.supernode === scroller)
        let scrollView = table.scrollNode.scrollView
        #expect(Self.scrollViews(below: node.view) == [scrollView])
        #expect(scrollView.window === window)
        #expect(scrollView.bounds.width == table.scrollNode.bounds.width)
        #expect(scrollView.contentSize == table.scrollNode.contentSize)
        #expect(scrollView.contentSize.width > scrollView.bounds.width)
        #expect(scrollView.isScrollEnabled && scrollView.delegate is MarkdownScrollObserver)
        #expect(table.gridNode.frame.width + 0.5 >= scrollView.contentSize.width - 2 * table.gridNode.frame.minX)
        node.view.removeFromSuperview()
    }

    // new: a table scrolls at a width it does not fit and stops when it fits again, keeping its grid
    @Test func tableScrollsOnlyAtWidthsItDoesNotFit() throws {
        let node = MarkdownNode(document: MarkdownDocument(), environment: environment())
        let wide = try #require(Self.blocks.first { $0.name == "table-wide" })
        node.set(markdown: wide.markdown + "\n")
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 2000, height: 800))
        func layOutInWindow(width: CGFloat) {
            let size = layOut(node, width: width)
            node.frame = CGRect(origin: .zero, size: size)
            node.setNeedsLayout()
            node.layoutIfNeeded()
        }
        layOutInWindow(width: 2000)
        window.addSubview(node.view)
        layOutInWindow(width: 2000)
        let table = try #require(node.blockNodes.first as? MarkdownTableBlockNode)
        let gridWidth = table.gridNode.frame.width
        #expect(!table.scrollNode.scrolls && Self.scrollViews(below: node.view).isEmpty)
        layOutInWindow(width: 320)
        #expect(table.scrollNode.scrolls)
        let scroller = try #require(table.scrollNode.scroller)
        #expect(table.gridNode.supernode === scroller && table.gridNode.isInHierarchy)
        #expect(Self.scrollViews(below: node.view) == [scroller.scrollView])
        #expect(scroller.scrollView.contentSize.width > scroller.scrollView.bounds.width)
        layOutInWindow(width: 2000)
        #expect(!table.scrollNode.scrolls)
        #expect(table.gridNode.supernode === table.scrollNode && table.gridNode.isInHierarchy)
        #expect(Self.scrollViews(below: node.view).isEmpty)
        #expect(table.gridNode.frame.width == gridWidth)
        node.view.removeFromSuperview()
    }

    // new: content wider than the scroll node is computed once: the scroller measures it in the same size
    // range and finds that layout (before the fix it computed it again, one level deeper, which overflowed
    // the stack of the streaming benchmarks on device and simulator)
    @Test func scrolledContentIsComputedOnce() {
        let content = CountingNode(size: CGSize(width: 600, height: 40))
        let scrollNode = MarkdownHorizontalScrollNode(content: content)
        scrollNode.contentInsets = UIEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        let range = SizeRange(uncheckedMin: CGSize(width: 300, height: 0), max: CGSize(width: 300, height: 1000))
        let layout = scrollNode.measure(sizeRange: range)
        #expect(layout.size == CGSize(width: 300, height: 48))
        #expect(scrollNode.scrolls)
        #expect(content.computations.load(ordering: .relaxed) == 1)
        #expect(scrollNode.scroller?.contentSize == CGSize(width: 616, height: 48))
    }

    // new: a streamed code block whose new line is wider than the view moves its lines into a scroll view
    // and keeps its text, the selection in it and its place on screen
    @Test func streamedCodeBlockStartsScrolling() throws {
        let harness = SelectionHarness(MarkdownDocument())
        defer { harness.tearDown() }
        harness.node.append(markdown: "Intro text.\n\n```swift\nlet short = 1\n")
        harness.layOutInWindow()
        let codeBlock = try #require(harness.node.blockNodes.last as? MarkdownCodeBlockNode)
        #expect(!codeBlock.scrollNode.scrolls)
        #expect(Self.scrollViews(below: harness.node.view).isEmpty)
        let range = harness.range(of: "short")
        harness.node.selectedRange = range
        let textNode = try #require(codeBlock.codeLines.chunks.first)
        let before = harness.frame(of: textNode)
        let rectsBefore = harness.input.selectionRects(for: harness.range(range.lowerBound, range.upperBound))
            .map(\.rect)

        let long = "let wide = \"" + String(repeating: "abcdefghij", count: 12) + "\"\n"
        harness.node.append(markdown: long)
        harness.layOutInWindow()
        #expect(harness.node.blockNodes.last === codeBlock)
        #expect(codeBlock.scrollNode.scrolls)
        let scroller = try #require(codeBlock.scrollNode.scroller)
        #expect(codeBlock.codeLines.supernode === scroller)
        let scrollView = codeBlock.scrollNode.scrollView
        #expect(Self.scrollViews(below: harness.node.view) == [scrollView])
        #expect(scrollView.contentSize.width > scrollView.bounds.width)
        #expect(scrollView.contentOffset == .zero)
        #expect(harness.node.selectableText.contains("let short = 1"))
        #expect(harness.node.selectableText.contains(String(repeating: "abcdefghij", count: 12)))
        #expect(harness.node.selectedRange == range)
        #expect(textNode.supernode != nil && textNode.isInHierarchy)
        #expect(harness.frame(of: textNode).origin == before.origin)
        let rectsAfter = harness.input.selectionRects(for: harness.range(range.lowerBound, range.upperBound))
            .map(\.rect)
        #expect(rectsAfter == rectsBefore)
        // Scrolling moves the selection with the lines.
        scrollView.contentOffset = CGPoint(x: 10, y: 0)
        let scrolled = harness.input.selectionRects(for: harness.range(range.lowerBound, range.upperBound))
            .map(\.rect)
        #expect(scrolled.count == rectsBefore.count)
        if let old = rectsBefore.first, let new = scrolled.first {
            #expect(abs(new.minX - (old.minX - 10)) < 0.5)
        }
    }

    /// A reply with code that becomes wide, a table that becomes wide and a formula, in 24-byte pieces.
    static let streamedReply: [String] = {
        var source = "Here is the answer, with some code and a table.\n\n```swift\nlet a = 1\n}\n"
        source += "    let count = items.map { $0 * 42 } // a comment that makes this line wide enough to scroll\n"
        source += "}\n```\n\nThen a table:\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n"
        source += "| a longer cell that widens the column | another long cell to push the table wider still |\n\n"
        source += "$$\nE = mc^2\n$$\n\n```python\nx = 1\n```\n\nThe end of the reply.\n"
        var pieces: [String] = []
        var rest = Substring(source)
        while !rest.isEmpty {
            pieces.append(String(rest.prefix(24)))
            rest = rest.dropFirst(24)
        }
        return pieces
    }()

    // new: streaming code and a table that grow wider than the view, a piece per layout, as the streaming
    // benchmarks do (measure, set the frame, lay out), leaves every scroll node's content below it once
    // and lays out without recursing
    @Test func streamingIntoScrollNodesLaysOut() {
        let node = MarkdownNode(document: MarkdownDocument(), environment: environment())
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 800))
        let scrollView = UIScrollView(frame: window.bounds)
        window.addSubview(scrollView)
        scrollView.addSubview(node.view)
        let range = SizeRange(
            uncheckedMin: CGSize(width: 320, height: 0),
            max: CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude)
        )
        for piece in Self.streamedReply {
            node.append(markdown: piece)
            let size = node.measure(sizeRange: range).size
            node.frame = CGRect(origin: .zero, size: size)
            node.view.layoutIfNeeded()
            scrollView.contentSize = size
        }
        node.finishStreaming()
        let size = node.measure(sizeRange: range).size
        node.frame = CGRect(origin: .zero, size: size)
        node.view.layoutIfNeeded()
        var scrollNodes: [MarkdownHorizontalScrollNode] = []
        DisplayNodeExtras.performOnEveryNode(node) { subnode in
            if let scrollNode = subnode as? MarkdownHorizontalScrollNode {
                scrollNodes.append(scrollNode)
            }
        }
        #expect(scrollNodes.count >= 3)
        for scrollNode in scrollNodes {
            let parent = scrollNode.scrolls ? scrollNode.scroller : scrollNode
            #expect(scrollNode.content.supernode === parent)
            #expect(scrollNode.content.layer.superlayer === parent?.layer)
        }
        #expect(scrollNodes.contains { scrollNode in scrollNode.scrolls })
        scrollView.removeFromSuperview()
    }

    // new: real cache misses while a scroller is present — trait changes (Dynamic Type and dark mode),
    // style changes, and width changes — re-measure and lay out cleanly with the grid still inside its
    // scroller
    @Test func scrollerHandlesTraitStyleAndWidthCacheMisses() throws {
        let markdownEnvironment = environment()
        let node = MarkdownNode(document: MarkdownDocument(), environment: markdownEnvironment)
        let wide = try #require(Self.blocks.first { $0.name == "table-wide" })
        node.set(markdown: wide.markdown + "\n")
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 600, height: 1200))
        window.addSubview(node.view)
        func layOutAt(width: CGFloat) {
            let size = layOut(node, width: width)
            node.frame = CGRect(origin: .zero, size: size)
            node.view.layoutIfNeeded()
        }
        layOutAt(width: 300)
        let table = try #require(node.blockNodes.first as? MarkdownTableBlockNode)
        #expect(table.scrollNode.scrolls)
        let scroller = try #require(table.scrollNode.scroller)
        let initialContentSize = scroller.scrollView.contentSize
        #expect(table.gridNode.supernode === scroller)

        // Trait change: larger Dynamic Type + dark mode forces a real cache miss across every cell.
        var traits = node.traitCollection
        traits.preferredContentSizeCategory = TraitCollection.ContentSizeCategory(
            rawValue: UIContentSizeCategory.accessibilityLarge.rawValue
        )
        traits.userInterfaceStyle = .dark
        node.traitCollection = traits
        layOutAt(width: 300)
        #expect(table.scrollNode.scrolls)
        #expect(table.gridNode.supernode === scroller)
        #expect(scroller.scrollView.contentSize.height > initialContentSize.height)

        // Style change: larger table padding and font forces another full restyle + cache miss.
        var biggerStyle = markdownEnvironment.style
        biggerStyle.table.cellPadding = UIEdgeInsets(top: 16, left: 20, bottom: 16, right: 20)
        node.markdownStyle = biggerStyle
        layOutAt(width: 300)
        let afterStyle = scroller.scrollView.contentSize
        #expect(table.scrollNode.scrolls)
        #expect(table.gridNode.supernode === scroller)
        #expect(afterStyle.width > initialContentSize.width)

        // Width narrower then wider while still scrolling, then wide enough to stop scrolling.
        layOutAt(width: 220)
        #expect(table.scrollNode.scrolls)
        #expect(scroller.scrollView.bounds.width == 220)
        layOutAt(width: 360)
        #expect(table.scrollNode.scrolls)
        #expect(scroller.scrollView.bounds.width == 360)
        layOutAt(width: 2400)
        #expect(!table.scrollNode.scrolls)
        #expect(table.gridNode.supernode === table.scrollNode)
        node.view.removeFromSuperview()
    }

    // new: streaming additional rows into a table that is already scrolling forces cache misses on every
    // row without recursing and keeps the grid inside its scroller with updated contentSize
    @Test func streamingMoreRowsIntoAlreadyScrollingTable() throws {
        let node = MarkdownNode(document: MarkdownDocument(), environment: environment())
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 280, height: 1200))
        window.addSubview(node.view)
        let range = SizeRange(
            uncheckedMin: CGSize(width: 280, height: 0),
            max: CGSize(width: 280, height: CGFloat.greatestFiniteMagnitude)
        )
        func commit() {
            let size = node.measure(sizeRange: range).size
            node.frame = CGRect(origin: .zero, size: size)
            node.view.layoutIfNeeded()
        }

        node.append(markdown: "| Column One | Column Two | Column Three | Column Four |\n| --- | --- | --- | --- |\n")
        node.append(markdown: "| First long value | Second long value | Third long value | Fourth long value |\n")
        commit()
        let table = try #require(node.blockNodes.first as? MarkdownTableBlockNode)
        #expect(table.scrollNode.scrolls)
        let scroller = try #require(table.scrollNode.scroller)
        let heightBefore = scroller.scrollView.contentSize.height

        for row in 2...6 {
            node
                .append(
                    markdown: "| Row \(row) alpha text | Row \(row) beta text | Row \(row) gamma text | Row \(row) delta text |\n"
                )
            commit()
            #expect(table.scrollNode.scrolls)
            #expect(table.gridNode.supernode === scroller)
        }
        node.finishStreaming()
        commit()
        #expect(scroller.scrollView.contentSize.height > heightBefore)
        #expect(scroller.scrollView.contentSize.width > scroller.scrollView.bounds.width)
        node.view.removeFromSuperview()
    }

    // new: scrolling code and table blocks nested inside blockquotes and lists lay out cleanly with their
    // scrollers on initial layout and on width/style changes
    @Test func nestedScrollingBlocksInQuotesAndLists() throws {
        let source = """
        > - Outer item
        >   > ```swift
        >   > let deeplyNestedLine = "a very long string literal that exceeds the narrow nested viewport width"
        >   > ```
        >   >
        >   > | Alpha | Beta | Gamma | Delta |
        >   > | --- | --- | --- | --- |
        >   > | Long nested cell A | Long nested cell B | Long nested cell C | Long nested cell D |

        """
        let node = MarkdownNode(document: MarkdownDocument(), environment: environment())
        node.set(markdown: source)
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 1200))
        window.addSubview(node.view)
        for width: CGFloat in [300, 240, 300, 1400, 260] {
            let size = layOut(node, width: width)
            node.frame = CGRect(origin: .zero, size: size)
            node.view.layoutIfNeeded()
        }
        var scrollNodes: [MarkdownHorizontalScrollNode] = []
        DisplayNodeExtras.performOnEveryNode(node) { subnode in
            if let scrollNode = subnode as? MarkdownHorizontalScrollNode {
                scrollNodes.append(scrollNode)
            }
        }
        #expect(scrollNodes.count == 2)
        for scrollNode in scrollNodes {
            #expect(scrollNode.scrolls)
            let scroller = try #require(scrollNode.scroller)
            #expect(scrollNode.content.supernode === scroller)
            #expect(scroller.scrollView.contentSize.width > scroller.scrollView.bounds.width)
        }
        node.view.removeFromSuperview()
    }

    // new: inside a MarkdownDocumentNode (CollectionNodeView.layoutSubviews -> DataController.relayoutNodes),
    // streaming rows into a scrolling table and forcing trait/style cache misses lays out cleanly without
    // recursing or losing the grid
    @Test func documentNodeScrollerHandlesStreamingAndCacheMisses() async throws {
        let markdownEnvironment = environment()
        let node = MarkdownDocumentNode(document: MarkdownDocument(), environment: markdownEnvironment)
        let host = DocumentHost(node)
        node.append(
            markdown: "| Col1 | Col2 | Col3 | Col4 | Col5 | Col6 |\n| --- | --- | --- | --- | --- | --- |\n"
        )
        node.append(
            markdown: "| LongCell1 | LongCell2 | LongCell3 | LongCell4 | LongCell5 | LongCell6 |\n"
        )
        await host.update()
        let blockID = try #require(node.document.blocks.first?.id)
        let table = try #require(node.blockNode(id: blockID) as? MarkdownTableBlockNode)
        #expect(table.scrollNode.scrolls)
        let scroller = try #require(table.scrollNode.scroller)
        let heightBefore = scroller.scrollView.contentSize.height

        for row in 2...4 {
            node.append(
                markdown: "| Row\(row)A | Row\(row)B | Row\(row)C | Row\(row)D | Row\(row)E | Row\(row)F |\n"
            )
            await host.update()
            #expect(table.scrollNode.scrolls)
            #expect(table.gridNode.supernode === scroller)
        }
        node.finishStreaming()
        await host.update()
        #expect(scroller.scrollView.contentSize.height > heightBefore)

        var traits = node.traitCollection
        traits.preferredContentSizeCategory = TraitCollection.ContentSizeCategory(
            rawValue: UIContentSizeCategory.accessibilityLarge.rawValue
        )
        traits.userInterfaceStyle = .dark
        node.traitCollection = traits
        await host.update()
        #expect(table.scrollNode.scrolls)
        #expect(table.gridNode.supernode === scroller)
        #expect(scroller.scrollView.contentSize.width > scroller.scrollView.bounds.width)
    }
}
