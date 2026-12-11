import KimeDisplay
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeNodes
import KimeText
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

/// The block renderers: lists, quotes, code, tables, images, math, details, HTML and custom blocks.
@Suite struct MarkdownBlockTests {
    let environment = MarkdownEnvironment()

    func make(_ block: MarkdownBlock, environment: MarkdownEnvironment? = nil) -> MarkdownBlockNode {
        MarkdownBlockNode.node(block: block, reusing: nil, environment: environment ?? self.environment)
    }

    func markerText(_ item: MarkdownListItemNode) -> String {
        item.markerNode.attributedText?.attributedString.string ?? ""
    }

    // MARK: Lists

    // new: ordered lists count from `start`; markers share one right-aligned column as wide as the widest
    @Test func orderedListMarkers() throws {
        let node = try #require(make(list(
            1,
            ordered: true,
            start: 9,
            item(2, paragraph(3, "nine")),
            item(
                4,
                paragraph(5, "ten")
            )
        )) as? MarkdownListBlockNode)
        layOut(node, width: 300)
        let canvas = try #require(node.canvasNode)
        let rows = canvas.rows
        let drawn = canvas.drawnRows
        #expect(rows.compactMap { $0.markerText?.string } == ["9.", "10."])
        #expect(rows[0].markerWidth >= MarkdownListBlockNode.width(
            of: "10.",
            font: environment.resolvedStyle.body
        ))
        #expect(rows[0].markerWidth == rows[1].markerWidth)
        let paragraph = try #require(rows[0].markerText?.attributedString
            .attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        #expect(paragraph.alignment == .right)
        // The content starts after the marker column on the leading edge.
        let content = drawn[0].contentFrame
        let marker = drawn[0].markerFrame
        #expect(marker.minX == 0)
        #expect(marker.width == rows[0].markerWidth)
        #expect(content.minX >= rows[0].markerWidth)
    }

    // new: bullets change with depth; nesting works to any depth
    @Test func nestedBullets() throws {
        var inner = list(30, item(31, paragraph(32, "deepest")))
        for depth in (0..<5).reversed() {
            inner = list(
                UInt64(40 + depth),
                item(UInt64(50 + depth), paragraph(UInt64(60 + depth), "level \(depth)"), inner)
            )
        }
        let root = try #require(make(inner) as? MarkdownListBlockNode)
        layOut(root, width: 320)
        let canvas = try #require(root.canvasNode)
        let markers = canvas.rows.compactMap { $0.markerText?.string }
        #expect(markers.count == 6)
        let style = MarkdownStyle.default.list
        #expect(markers == (0..<6).map { style.bullet(depth: $0) })
        #expect(markers[0] != markers[1])
    }

    // new: loose lists put more space between items than tight ones
    @Test func tightAndLooseSpacing() throws {
        let tight = try #require(make(list(
            1,
            tight: true,
            item(2, paragraph(3, "a")),
            item(4, paragraph(5, "b"))
        )) as? MarkdownListBlockNode)
        let loose = try #require(make(list(
            1,
            tight: false,
            item(2, paragraph(3, "a")),
            item(4, paragraph(5, "b"))
        )) as? MarkdownListBlockNode)
        #expect(try #require(tight.canvasNode).rows[1].spacingBefore == MarkdownStyle.default.list.tightItemSpacing)
        #expect(try #require(loose.canvasNode).rows[1].spacingBefore == MarkdownStyle.default.list.looseItemSpacing)
        #expect(layOut(loose, width: 300).height > layOut(tight, width: 300).height)
    }

    // new: task items show a checkbox that is read-only without `onTaskToggle` and toggles through it
    @Test @MainActor func taskItems() throws {
        let toggled = Mutex<[(MarkdownBlockID, Bool)]>([])
        let node = try #require(make(list(
            1,
            item(2, task: .unchecked, paragraph(3, "todo")),
            item(4, task: .checked, paragraph(5, "done"))
        )) as? MarkdownListBlockNode)
        // Without `onTaskToggle`, static task lists use the layer-backed canvas (no interactive checkbox).
        let readOnlyCanvas = try #require(node.canvasNode)
        #expect(node.items.isEmpty)
        // Checked items are struck through when the style asks.
        let plainDone: TextDecoration? = attribute(
            .textStrikethrough,
            in: readOnlyCanvas.rows[1].content.attributedText.attributedString,
            of: "done"
        )
        #expect(plainDone == nil)
        var strikeStyle = MarkdownStyle.default
        strikeStyle.list.strikesThroughCheckedItems = true
        let struck = try #require(make(
            list(1, item(4, task: .checked, paragraph(5, "done"))),
            environment: MarkdownEnvironment(style: strikeStyle)
        ) as? MarkdownListBlockNode)
        let strike: TextDecoration? = try attribute(
            .textStrikethrough,
            in: #require(struck.canvasNode).rows[0].content.attributedText.attributedString,
            of: "done"
        )
        #expect(strike != nil)

        environment.onTaskToggle = { id, checked in toggled.withLock { $0.append((id, checked)) } }
        node.restyle()
        let checkbox = node.items[0].checkbox
        #expect(checkbox.isAccessibilityElement)
        #expect(checkbox.accessibilityTraits.contains(.button))
        #expect(checkbox.accessibilityLabel == "Unchecked")
        #expect(checkbox.accessibilityActivate())
        #expect(node.items[1].checkbox.accessibilityActivate())
        let calls = toggled.withLock { $0 }
        #expect(calls.map(\.0) == [id(2), id(4)])
        #expect(calls.map(\.1) == [true, false])
    }

    // new: VoiceOver reads a list item's marker before its text
    @Test func listItemsReadTheirMarker() throws {
        let bullets = try #require(make(list(1, item(2, paragraph(3, "milk")))) as? MarkdownListBlockNode)
        let ordered = try #require(make(list(
            1,
            ordered: true,
            start: 3,
            item(2, paragraph(3, "eggs"))
        )) as? MarkdownListBlockNode)
        let tasks = try #require(make(list(
            1,
            item(2, task: .checked, paragraph(3, "bread"))
        )) as? MarkdownListBlockNode)
        func label(_ list: MarkdownListBlockNode) -> String? {
            list.canvasNode?.rows.first?.accessibilityLabel
                ?? (list.items.first?.children.first as? MarkdownTextBlockNode)?.textNode.defaultAccessibilityLabel
        }
        #expect(label(bullets) == "Bullet, milk")
        #expect(label(ordered) == "3., eggs")
        #expect(label(tasks) == "Checked, bread")
    }

    // MARK: Quotes

    // new: a block quote has a bar on the leading edge and indented, possibly nested, content
    @Test func blockQuote() throws {
        let node = try #require(make(quote(
            1,
            paragraph(2, "outer"),
            quote(3, paragraph(4, "inner"))
        )) as? MarkdownQuoteBlockNode)
        layOut(node, width: 300)
        let style = MarkdownStyle.default.blockQuote
        #expect(node.children.count == 2)
        let inner = try #require(node.children[1] as? MarkdownQuoteBlockNode)
        #expect(inner.context.quoteDepth == 1)
        #expect(node.children[0].context.quoteDepth == 1)
        #expect(node.bar.backgroundColor == style.barColor)
        let bar = try #require(frame(of: node.bar, in: node, width: 300))
        let height = layOut(node, width: 300).height
        #expect(bar.width == style.barWidth)
        #expect(bar.minX == 0)
        #expect(bar.height == height)
        #expect(frame(of: node.children[0], in: node, width: 300)?.minX == style.barWidth + style.spacing)
    }

    // MARK: Code

    // new: code blocks are monospaced on a rounded background with a language header and a Copy button
    @Test func codeBlockAppearance() throws {
        let node = try #require(make(code(1, "let x = 1\n", language: "swift")) as? MarkdownCodeBlockNode)
        let style = MarkdownStyle.default.codeBlock
        let codeText = try #require(node.codeNode.attributedText?.attributedString)
        #expect(codeText.string == "let x = 1")
        #expect(font(in: codeText, of: "let")?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true)
        #expect(node.backgroundColor == style.backgroundColor)
        #expect(node.cornerRadius == style.cornerRadius)
        #expect(node.languageNode.attributedText?.attributedString.string == "swift")
        #expect(node.languageNode.defaultAccessibilityLabel == "Code block, swift")
        #expect(node.copyButton.accessibilityLabel == "Copy code")
        #if os(iOS)
            #expect(node.showsCopyButton)
        #endif
    }

    // new: long lines scroll horizontally by default, or wrap when the style says so
    @Test func codeBlockScrollsOrWraps() throws {
        let longLine = String(repeating: "abcdefghij", count: 20)
        let scrolling = try #require(make(code(1, longLine)) as? MarkdownCodeBlockNode)
        let size = layOut(scrolling, width: 300)
        #expect(size.width == 300)
        layOut(scrolling.scrollNode.content, width: 2000)
        #expect(scrolling.codeNode.measure(sizeRange: SizeRange(
            min: .zero,
            max: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        )).size.width > 1000)
        #expect(scrolling.scrollNode.scrollableDirections == .horizontal)

        var style = MarkdownStyle.default
        style.codeBlock.wrapsLines = true
        let wrapping = try #require(make(
            code(1, longLine),
            environment: MarkdownEnvironment(style: style)
        ) as? MarkdownCodeBlockNode)
        #expect(layOut(wrapping, width: 300).height > size.height * 2)
    }

    // new: highlighter tokens colour the code; tokenising runs off the main thread; unknown languages are plain
    @Test @MainActor func codeHighlighting() async throws {
        let highlighter = WordHighlighter()
        let environment = MarkdownEnvironment(highlighter: highlighter)
        let node = try #require(make(
            code(1, "let greeting = \"hi\"", language: "swift"),
            environment: environment
        ) as? MarkdownCodeBlockNode)
        await environment.waitForPendingWork()
        let string = try #require(node.codeNode.attributedText?.attributedString)
        let keyword: UIColor? = attribute(.foregroundColor, in: string, of: "let")
        let literal: UIColor? = attribute(.foregroundColor, in: string, of: "\"hi\"")
        let plain: UIColor? = attribute(.foregroundColor, in: string, of: "greeting")
        #expect(keyword == MarkdownCodeTheme.default[.keyword])
        #expect(literal == MarkdownCodeTheme.default[.string])
        #expect(plain == MarkdownStyle.default.codeBlock.color)
        #expect(highlighter.calls.withLock { $0 }.allSatisfy { !$0.isMainThread })

        let unknown = try #require(make(
            code(2, "let x", language: "cobol"),
            environment: environment
        ) as? MarkdownCodeBlockNode)
        await environment.waitForPendingWork()
        let unknownColor: UIColor? = attribute(
            .foregroundColor,
            in: unknown.codeNode.attributedText!.attributedString,
            of: "let"
        )
        #expect(unknownColor == MarkdownStyle.default.codeBlock.color)
    }

    // new: the copy button calls `onCopyCode` with the code and language (and uses the pasteboard on iOS)
    @Test @MainActor func copyCode() throws {
        let copied = Mutex<[(String, String?)]>([])
        environment.copiesToPasteboard.store(false, ordering: .relaxed)
        environment.onCopyCode = { code, language in copied.withLock { $0.append((code, language)) } }
        let node = try #require(make(code(1, "print(1)\n", language: "python")) as? MarkdownCodeBlockNode)
        node.copyCode()
        #expect(copied.withLock { $0 }.map(\.0) == ["print(1)"])
        #expect(copied.withLock { $0 }.map(\.1) == ["python"])
        // The button shows the "copied" title for a moment.
        #expect(node.copyButton.attributedTitle(state: .normal)?.attributedString.string == MarkdownStyle.default
            .codeBlock.copiedTitle)
    }

    // MARK: Tables

    // new: a table is a grid with a styled header row and per-column alignment
    @Test func tableLayout() throws {
        let node = try #require(make(table(
            1,
            alignments: [.left, .center, .right],
            header: ["Name", "Qty", "Price"],
            rows: [
                ["Apple", "3", "1.20"],
                ["Banana", "12", "0.50"],
            ]
        )) as? MarkdownTableBlockNode)
        layOut(node, width: 320)
        let cells = node.gridNode.cells
        #expect(cells.count == 3)
        #expect(cells.allSatisfy { $0.count == 3 })
        let header = cells[0][0].attributedText.attributedString
        #expect(font(in: header, of: "Name")?.fontDescriptor.symbolicTraits.contains(.traitBold) == true)
        #expect(cells[0][0].backgroundColor == MarkdownStyle.default.table.headerBackgroundColor)
        func alignment(_ cell: MarkdownTableCellNode) -> NSTextAlignment? {
            (cell.attributedText.attributedString.attribute(
                .paragraphStyle,
                at: 0,
                effectiveRange: nil
            ) as? NSParagraphStyle)?.alignment
        }
        #expect(alignment(cells[1][0]) == .left)
        #expect(alignment(cells[1][1]) == .center)
        #expect(alignment(cells[1][2]) == .right)
        // Cells of a column share a width; header cells are header elements to VoiceOver, body cells
        // carry their column's header.
        let group = try #require(node.gridNode.backedChildren.first as? MarkdownTableRowGroupNode)
        #expect(group.cellFrame(row: 1, col: 0)?.width == group.cellFrame(row: 2, col: 0)?.width)
        #expect(cells[0][1].isHeader)
        #expect(cells[1][2].accessibilityValue == "Price")
    }

    // new: a table wider than the space shrinks columns to their minimum, wraps cells and then scrolls
    @Test func wideTableScrolls() throws {
        let words = "a fairly long cell text that would like a lot of width"
        let node = try #require(make(table(
            1,
            header: ["One", "Two", "Three", "Four", "Five"],
            rows: [[words, words, words, words, words]]
        )) as? MarkdownTableBlockNode)
        let size = layOut(node, width: 320)
        #expect(size.width == 320)
        let widths = node.gridNode.columnWidths
        #expect(widths.allSatisfy { $0 >= MarkdownStyle.default.table.minimumColumnWidth - 0.5 })
        // No column is narrower than its widest word.
        for (column, width) in widths.enumerated() {
            #expect(width >= node.gridNode.cells.map { $0[column].minimumWidth }.max()! - 0.5)
        }
        #expect(widths.reduce(0, +) > 320)
        #expect(node.scrollNode.scrollableDirections == .horizontal)
        // A narrow table keeps natural widths.
        let small = try #require(make(table(2, header: ["A", "B"], rows: [["1", "2"]])) as? MarkdownTableBlockNode)
        layOut(small, width: 320)
        #expect(small.gridNode.columnWidths.reduce(0, +) < 200)
    }

    // new: column widths — natural when they fit, shrunk proportionally above the minimum otherwise
    @Test func columnWidthArithmetic() {
        #expect(MarkdownTableGridNode.columnWidths(natural: [50, 60], minimums: [40, 40], availableWidth: 300) == [
            50,
            60,
        ])
        let shrunk = MarkdownTableGridNode.columnWidths(natural: [100, 300], minimums: [50, 50], availableWidth: 200)
        #expect(shrunk.reduce(0, +) <= 200)
        #expect(shrunk[0] >= 50 && shrunk[1] > shrunk[0])
        #expect(MarkdownTableGridNode.columnWidths(natural: [100, 300], minimums: [80, 90], availableWidth: 100) == [
            80,
            90,
        ])
    }

    // new: striped rows and borders are style options
    @Test func tableStripesAndBorders() throws {
        var style = MarkdownStyle.default
        style.table.stripeColor = .systemYellow
        style.table.borderColor = .systemRed
        let environment = MarkdownEnvironment(style: style)
        let node = try #require(make(
            table(1, header: ["A"], rows: [["1"], ["2"], ["3"]]),
            environment: environment
        ) as? MarkdownTableBlockNode)
        layOut(node, width: 300)
        #expect(node.gridNode.backgroundColor == .systemRed)
        let cells = node.gridNode.cells
        #expect(cells[2][0].stripeColor == .systemYellow)
        #expect(cells[1][0].stripeColor == nil)
    }

    // MARK: Images, math, details, HTML

    // new: a block image fills the width at its aspect ratio once loaded, and has a placeholder size before
    @Test @MainActor func blockImage() async throws {
        let loader = FakeImageLoader(size: CGSize(width: 400, height: 300))
        let environment = MarkdownEnvironment(baseURL: URL(string: "https://example.com/post/")!, imageLoader: loader)
        let tapped = Mutex<[String]>([])
        environment.onImageTap = { image, _ in tapped.withLock { $0.append(image.source) } }
        let node = try #require(make(
            image(1, source: "cat.png", alt: "A cat"),
            environment: environment
        ) as? MarkdownImageBlockNode)
        #expect(layOut(node, width: 300).height == MarkdownStyle.default.image.placeholderHeight)
        #expect(node.imageNode.accessibilityLabel == "A cat")
        #expect(node.imageNode.accessibilityTraits.contains(.image))
        #expect(node.imageNode.url?.absoluteString == "https://example.com/post/cat.png")

        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 600))
        let host = MarkdownNode(document: doc(image(1, source: "cat.png", alt: "A cat")), environment: environment)
        host.frame = CGRect(x: 0, y: 0, width: 300, height: 600)
        window.addSubview(host.view)
        host.layoutIfNeeded()
        let loaded = await waitUntil {
            environment.imageSize(url: URL(string: "https://example.com/post/cat.png")!) != nil
        }
        #expect(loaded)
        #expect(node.displaySize(availableWidth: 300) == CGSize(width: 300, height: 225))
        let hosted = try #require(host.blockNodes[0] as? MarkdownImageBlockNode)
        #expect(frame(of: hosted.imageNode, in: host, width: 300) == CGRect(x: 0, y: 0, width: 300, height: 225))
        // The on-screen frames follow once the layout pass runs.
        host.frame = CGRect(origin: .zero, size: layOut(host, width: 300))
        host.layoutIfNeeded()
        print("PROBE", hosted.frame, hosted.imageNode.frame, hosted.imageNode.bounds)
        #expect(hosted.imageNode.frame.size == CGSize(width: 300, height: 225))
        host.view.removeFromSuperview()

        (host.blockNodes[0] as? MarkdownImageBlockNode)?.imageNode.sendActions(events: .touchUpInside, event: nil)
        #expect(tapped.withLock { $0 } == ["cat.png"])
    }

    // new: display math shows the source in the code font without a renderer, the renderer's image with one
    @Test @MainActor func displayMath() async throws {
        let source = try #require(make(math(1, "E = mc^2")) as? MarkdownMathBlockNode)
        #expect(source.sourceNode.attributedText?.attributedString.string == "E = mc^2")
        #expect(!source.textSegments.isEmpty)

        let renderer = BoxMathRenderer()
        let environment = MarkdownEnvironment(mathRenderer: renderer)
        let node = try #require(make(math(1, "E = mc^2"), environment: environment) as? MarkdownMathBlockNode)
        await environment.waitForPendingWork()
        let rendered = await waitUntil { node.imageNode.image != nil }
        #expect(rendered)
        #expect(node.imageNode.accessibilityLabel == "E = mc^2")
        // Centred: the scroll node sits in the middle of the width.
        let scrollFrame = try #require(frame(of: node.scrollNode, in: node, width: 300))
        #expect(abs(scrollFrame.midX - 150) <= 1)
        // A second block with the same formula uses the cached image.
        _ = make(math(2, "E = mc^2"), environment: environment)
        await environment.waitForPendingWork()
        #expect(renderer.calls.withLock { $0 } == 1)
    }

    // new: inline math becomes an attachment once the renderer has drawn it
    @Test @MainActor func inlineMath() async {
        let environment = MarkdownEnvironment(mathRenderer: BoxMathRenderer())
        let node = make(paragraph(1, inlines: [text("so "), .math("x^2"), text(" holds")]), environment: environment)
        await environment.waitForPendingWork()
        let done = await waitUntil { attributedText(node).string.contains("\u{FFFC}") }
        #expect(done)
        #expect(attributedText(node)
            .plainText(range: NSRange(location: 0, length: attributedText(node).length)) == "so $x^2$ holds")
    }

    // new: details toggle on tap, and stay open across document updates
    @Test @MainActor func detailsToggle() throws {
        let node = MarkdownNode(document: doc(details(1, summary: "More", paragraph(2, "hidden body"))))
        let detailsNode = try #require(node.blockNodes[0] as? MarkdownDetailsBlockNode)
        let closed = layOut(node, width: 300)
        #expect(!detailsNode.isOpen)
        #expect(detailsNode.summaryRow.accessibilityValue == "Collapsed")
        detailsNode.toggle()
        #expect(detailsNode.isOpen)
        #expect(detailsNode.summaryRow.accessibilityValue == "Expanded")
        #expect(layOut(node, width: 300).height > closed.height)
        node.document = doc(details(1, summary: "More", paragraph(2, "hidden body, now longer")))
        #expect((node.blockNodes[0] as? MarkdownDetailsBlockNode)?.isOpen == true)
        #expect(node.blockNodes[0] === detailsNode)
        // `open` in the source opens it initially.
        let open = try #require(make(details(
            5,
            summary: "Open",
            open: true,
            paragraph(6, "x")
        )) as? MarkdownDetailsBlockNode)
        #expect(open.isOpen)
    }

    // new: HTML blocks show their source, or nothing for comments and with `.hidden`
    @Test func htmlBlocks() throws {
        let shown = try #require(make(html(1, "<div>hi</div>")) as? MarkdownHTMLBlockNode)
        #expect(shown.textNode.attributedText?.attributedString.string == "<div>hi</div>")
        #expect(layOut(shown, width: 300).height > 0)
        let comment = make(html(2, "<!-- secret -->"))
        #expect(comment.isCollapsed)
        #expect(layOut(comment, width: 300).height == 0)
        var style = MarkdownStyle.default
        style.html.display = .hidden
        let hidden = make(html(3, "<div>hi</div>"), environment: MarkdownEnvironment(style: style))
        #expect(layOut(hidden, width: 300).height == 0)
        // Collapsed blocks take no spacing.
        let document = MarkdownNode(document: doc(paragraph(1, "a"), html(2, "<!-- x -->"), paragraph(3, "b")))
        #expect(document.blockNodes[1].style.spacingBefore == 0)
        #expect(document.blockNodes[2].style.spacingBefore == MarkdownStyle.default.blockSpacing)
    }

    // new: thematic breaks draw a line
    @Test func thematicBreak() throws {
        let node = try #require(make(rule(1)) as? MarkdownRuleBlockNode)
        let size = layOut(node, width: 300)
        let line = try #require(frame(of: node.line, in: node, width: 300))
        #expect(line.width == 300)
        #expect(line.height == MarkdownStyle.default.thematicBreak.thickness)
        #expect(size.height > line.height)
    }

    // new: a block node provider replaces chosen blocks with app nodes, keeps them across updates and falls
    // back to the standard rendering when it returns nil
    @Test func blockNodeProvider() throws {
        let node = MarkdownNode(document: doc(paragraph(1, "standard"), code(2, "chart data", language: "chart")))
        let custom = Node()
        custom.style.preferredSize = CGSize(width: 100, height: 80)
        node.blockNodeProvider = { block in
            if case .codeBlock(let code) = block.content, code.language == "chart" {
                return custom
            }
            return nil
        }
        let host = try #require(node.blockNodes[1] as? MarkdownCustomBlockNode)
        #expect(host.providedNode === custom)
        #expect(node.blockNodes[0] is MarkdownTextBlockNode)
        #expect(frame(of: host, in: node, width: 300)?.height == 80)
        node.document = doc(paragraph(1, "standard"), code(2, "chart data 2", language: "chart"))
        #expect(node.blockNodes[1] === host)
        #expect(host.block.content == code(2, "chart data 2", language: "chart").content)
    }
}
