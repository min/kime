import KimeDisplay
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeNodes
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

/// Drives the `UITextInput` over a `MarkdownNode` the way UIKit's text interaction does: hit-testing,
/// rectangles, text, tokenizer, selection, copy, and the gates that keep links and buttons working.
@Suite(.serialized) @MainActor struct MarkdownSelectionTextInputTests {
    static let document = doc(
        heading(1, level: 2, "Selecting text"),
        paragraph(2, inlines: [
            text("A paragraph long enough to wrap onto a second line, with "),
            .link(MarkdownLink(destination: "https://example.com", content: [text("a link")])),
            text(" in it."),
        ]),
        list(3, item(31, task: .unchecked, paragraph(311, "First item")), item(32, paragraph(321, "Second item"))),
        code(
            4,
            "let answer = 42 // a comment long enough to scroll sideways in the block\nprint(answer)\n",
            language: "swift"
        ),
        table(5, header: ["Name", "Value"], rows: [["alpha", "1"], ["beta", "2"]]),
        details(6, summary: "Details", paragraph(61, "Body text"))
    )

    func harness() -> SelectionHarness {
        let harness = SelectionHarness(Self.document)
        harness.node.onTaskToggle = { _, _ in }
        harness.layOutInWindow()
        return harness
    }

    // MARK: Hit-testing and geometry

    // new: a point over a text node maps to an offset inside that node's text, at every block kind
    @Test func closestPositionInEveryBlock() throws {
        let harness = harness()
        defer { harness.tearDown() }
        let input = harness.input
        let index = harness.controller.index
        for (entryIndex, entry) in index.entries.enumerated() where entry.length > 0 {
            let frame = harness.frame(of: entry)
            let point = CGPoint(x: frame.minX + 2, y: frame.midY)
            let offset = try #require(harness.offset(input.closestPosition(to: point)))
            #expect(entry.start <= offset && offset <= entry.end, "entry \(entryIndex) '\(entry.text.string)'")
        }
        // Left of a line: its start. Far below everything: the end of the last laid-out text.
        let heading = try #require(firstBlock(MarkdownTextBlockNode.self, in: harness.node))
        let headingFrame = harness.frame(of: heading.textNode)
        #expect(harness.offset(input.closestPosition(to: CGPoint(x: -50, y: headingFrame.midY))) == 0)
        #expect(harness.offset(input.closestPosition(to: CGPoint(x: 10, y: -40))) == 0)
        let bottom = try #require(harness.offset(input.closestPosition(to: CGPoint(x: 300, y: 5000))))
        #expect(bottom == index.length)
    }

    // new: closestPosition(to:within:) stays inside the range
    @Test func closestPositionWithinRange() throws {
        let harness = harness()
        defer { harness.tearDown() }
        let range = harness.range(of: "First item")
        let limited = try #require(harness.offset(harness.input.closestPosition(
            to: CGPoint(x: 0, y: 0),
            within: harness.range(range.lowerBound, range.upperBound)
        )))
        #expect(limited == range.lowerBound)
    }

    // new: the rectangles of a selection from the heading into the code block hug the lines of each
    // text node, do not overlap, and mark exactly one start and one end
    @Test func selectionRectsAcrossBlocks() throws {
        let harness = harness()
        defer { harness.tearDown() }
        let lower = harness.offset(of: "text")
        let upper = harness.offset(of: "answer") + 3
        let rects = harness.input.selectionRects(for: harness.range(lower, upper))
        #expect(rects.count(where: \.containsStart) == 1)
        #expect(rects.count(where: \.containsEnd) == 1)
        let fills = rects.filter { !$0.containsStart && !$0.containsEnd }.map(\.rect)
        #expect(fills.count >= 5)
        for (offset, rect) in fills.enumerated() {
            for other in fills[(offset + 1)...] {
                let overlap = rect.intersection(other)
                #expect(overlap.isNull || overlap.width * overlap.height < 0.5, "\(rect) overlaps \(other)")
            }
        }
        // Every fill lies inside the frame of a selected text node (which excludes markers and headers).
        let index = harness.controller.index
        let frames = index.entries(overlapping: NSRange(location: lower, length: upper - lower))
            .map { harness.frame(of: index.entries[$0]).insetBy(dx: -0.5, dy: -0.5) }
        for rect in fills {
            #expect(frames.contains { $0.contains(rect) }, "\(rect) is outside the selected text")
        }
        let start = try #require(rects.first(where: \.containsStart)?.rect)
        let heading = try #require(firstBlock(MarkdownTextBlockNode.self, in: harness.node))
        #expect(harness.frame(of: heading.textNode).insetBy(dx: -1, dy: -1).contains(start.origin))
        let codeBlock = try #require(firstBlock(MarkdownCodeBlockNode.self, in: harness.node))
        let end = try #require(rects.first(where: \.containsEnd)?.rect)
        #expect(harness.frame(of: codeBlock.codeNode).insetBy(dx: -1, dy: -1).contains(end.origin))
        // The marker column and the code header have no fill.
        let list = try #require(firstBlock(MarkdownListBlockNode.self, in: harness.node))
        let marker: CGRect = if let canvas = list.canvasNode, let row = canvas.drawnRows.first {
            canvas.convert(rect: row.markerFrame, target: harness.node)
        } else {
            harness.frame(of: list.items[0].markerNode)
        }
        #expect(!fills.contains { $0.intersects(marker.insetBy(dx: 1, dy: 1)) })
        #expect(!fills.contains { $0.intersects(harness.frame(of: codeBlock.languageNode).insetBy(dx: 1, dy: 1)) })
    }

    // new: caret and first rects sit on the right line; firstRect of a multi-line range is its first line
    @Test func caretAndFirstRect() throws {
        let harness = harness()
        defer { harness.tearDown() }
        let input = harness.input
        let paragraph = try #require(harness.node.blockNodes[1] as? MarkdownTextBlockNode)
        let frame = harness.frame(of: paragraph.textNode)
        let start = harness.offset(of: "A paragraph")
        let caret = input.caretRect(for: MarkdownTextPosition(offset: start))
        #expect(abs(caret.minX - frame.minX) < 1 && abs(caret.minY - frame.minY) < 2)
        let range = harness.range(of: "A paragraph long enough to wrap onto a second line, with a link in it.")
        let first = input.firstRect(for: harness.range(range.lowerBound, range.upperBound))
        #expect(first.height < frame.height / 1.5, "firstRect \(first) is more than one line of \(frame)")
        #expect(abs(first.minY - frame.minY) < 2)
    }

    // new: the selection inside a horizontally scrolled code block follows the scrolling and is clipped
    // to the visible part
    @Test func scrolledCodeBlock() throws {
        let harness = harness()
        defer { harness.tearDown() }
        let codeBlock = try #require(firstBlock(MarkdownCodeBlockNode.self, in: harness.node))
        let scrollView = codeBlock.scrollNode.scrollView
        #expect(scrollView.delegate is MarkdownScrollObserver)
        #expect(scrollView.contentSize.width > scrollView.bounds.width)
        let range = harness.range(of: "let answer")
        let before = harness.input.selectionRects(for: harness.range(range.lowerBound, range.upperBound))
            .filter { !$0.containsStart && !$0.containsEnd }.map(\.rect)
        harness.node.selectedRange = range
        scrollView.contentOffset = CGPoint(x: 30, y: 0)
        let after = harness.input.selectionRects(for: harness.range(range.lowerBound, range.upperBound))
            .filter { !$0.containsStart && !$0.containsEnd }.map(\.rect)
        let visible = scrollView.convert(scrollView.bounds, to: harness.node.view)
        #expect(before.count == 1 && after.count == 1)
        if let old = before.first, let new = after.first {
            #expect(abs(new.maxX - (old.maxX - 30)) < 0.5, "\(new) did not move with the scroll from \(old)")
            #expect(abs(new.minX - visible.minX) < 0.5, "\(new) is not clipped to \(visible)")
        }
        // Scrolled far enough, the start handle stays at the visible edge.
        scrollView.contentOffset = CGPoint(x: 200, y: 0)
        let caret = harness.input.caretRect(for: MarkdownTextPosition(offset: range.lowerBound))
        #expect(abs(caret.minX - visible.minX) < 0.5)
    }

    // new: table cells hit-test to their own text, and rects of a selection across cells lie in cells
    @Test func tableCells() throws {
        let harness = harness()
        defer { harness.tearDown() }
        let table = try #require(firstBlock(MarkdownTableBlockNode.self, in: harness.node))
        let group = try #require(table.gridNode.backedChildren.first as? MarkdownTableRowGroupNode)
        let localText = try #require(group.cellTextFrame(row: 1, col: 1))
        let groupFrame = harness.frame(of: group)
        let frame = localText.offsetBy(dx: groupFrame.minX, dy: groupFrame.minY)
        let offset = try #require(harness.offset(harness.input.closestPosition(to: CGPoint(
            x: frame.midX,
            y: frame.midY
        ))))
        let range = harness.range(of: "1")
        #expect(offset == range.lowerBound || offset == range.upperBound)
        let lower = harness.offset(of: "Value")
        let upper = harness.range(of: "alpha").upperBound
        let rects = harness.input.selectionRects(for: harness.range(lower, upper))
            .filter { !$0.containsStart && !$0.containsEnd }
        #expect(rects.count == 2)
        harness.node.selectedRange = lower..<upper
        #expect(harness.node.selectedText == "Value\nalpha")
    }

    // MARK: Text, tokenizer and positions

    // new: text(in:), the tokenizer's word ranges and position arithmetic behave as UIKit expects
    @Test func textTokenizerAndPositions() throws {
        let harness = harness()
        defer { harness.tearDown() }
        let input = harness.input
        let all = harness.node.selectableText
        let length = (all as NSString).length
        #expect(input.text(in: harness.range(0, length)) == all)
        #expect(harness.offset(input.endOfDocument) == length)
        #expect(harness.offset(input.beginningOfDocument) == 0)
        let middle = harness.offset(of: "paragraph") + 3
        let word = try #require(input.tokenizer.rangeEnclosingPosition(
            MarkdownTextPosition(offset: middle), with: .word,
            inDirection: UITextDirection(rawValue: UITextStorageDirection.forward.rawValue)
        ))
        #expect(input.text(in: word) == "paragraph")
        // A word at a block's end does not run into the next block.
        let itemEnd = harness.range(of: "First item").upperBound - 1
        let itemWord = try #require(input.tokenizer.rangeEnclosingPosition(
            MarkdownTextPosition(offset: itemEnd), with: .word,
            inDirection: UITextDirection(rawValue: UITextStorageDirection.forward.rawValue)
        ))
        #expect(input.text(in: itemWord) == "item")
        #expect(input.position(from: MarkdownTextPosition(offset: 0), offset: -1) == nil)
        #expect(input.position(from: MarkdownTextPosition(offset: 0), offset: length + 1) == nil)
        #expect(harness.offset(input.position(from: MarkdownTextPosition(offset: 2), offset: 3)) == 5)
        #expect(input
            .compare(MarkdownTextPosition(offset: 2), to: MarkdownTextPosition(offset: 5)) == .orderedAscending)
        #expect(input.offset(from: MarkdownTextPosition(offset: 2), to: MarkdownTextPosition(offset: 9)) == 7)
        // Down from the heading lands in the paragraph; up from the paragraph's first line in the heading.
        let down = try #require(harness.offset(input.position(
            from: MarkdownTextPosition(offset: 3),
            in: .down,
            offset: 1
        )))
        #expect(harness.controller.index.location(of: down)?.entry == 1)
        let up = try #require(harness.offset(input.position(
            from: MarkdownTextPosition(offset: down),
            in: .up,
            offset: 1
        )))
        #expect(harness.controller.index.location(of: up)?.entry == 0)
        #expect(input.hasText)
        #expect(!input.isEditable)
        #expect(input.markedTextRange == nil)
    }

    // new: the system sets and reads the selection through selectedTextRange; the node's API sees it and
    // the change callback fires
    @Test func selectedTextRangeRoundTrip() {
        let harness = harness()
        defer { harness.tearDown() }
        let changes = Mutex(0)
        harness.node.onSelectionChange = { _ in changes.withLock { $0 += 1 } }
        let range = harness.range(of: "Second item")
        harness.input.selectedTextRange = harness.range(range.lowerBound, range.upperBound)
        #expect((harness.input.selectedTextRange as? MarkdownTextRange)?.range == NSRange(
            location: range.lowerBound,
            length: range.count
        ))
        #expect(harness.node.selectedRange == range)
        #expect(harness.node.selectedText == "Second item")
        #expect(changes.withLock { $0 } == 1)
        harness.node.selectedRange = 0..<8
        #expect((harness.input.selectedTextRange as? MarkdownTextRange)?.range == NSRange(location: 0, length: 8))
        #expect(harness.input.isFirstResponder)
        harness.node.clearSelection()
        #expect(harness.node.selectedRange == nil)
        #expect(harness.input.selectedTextRange == nil)
        #expect(changes.withLock { $0 } == 3)
        // Out-of-range values are clamped.
        harness.node.selectedRange = 5..<1_000_000
        #expect(harness.node.selectedRange == 5..<(harness.node.selectableText as NSString).length)
    }

    // MARK: Copy and menu

    // new: copy(_:) puts the plain text of the selection on the (injected) pasteboard; Select All and
    // the menu's validation follow the selection
    @Test func copyAndSelectAll() throws {
        let harness = harness()
        defer { harness.tearDown() }
        let input = harness.input
        #expect(!input.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil))
        let lower = harness.offset(of: "item")
        let upper = harness.range(of: "Second").upperBound
        harness.node.selectedRange = lower..<upper
        #expect(input.canPerformAction(#selector(UIResponderStandardEditActions.copy(_:)), withSender: nil))
        #expect(!input.canPerformAction(#selector(UIResponderStandardEditActions.paste(_:)), withSender: nil))
        #expect(!input.canPerformAction(#selector(UIResponderStandardEditActions.cut(_:)), withSender: nil))
        input.copy(nil)
        #expect(harness.pasteboard.last == "item\n•\tSecond")
        #expect(input.canPerformAction(#selector(UIResponderStandardEditActions.selectAll(_:)), withSender: nil))
        input.selectAll(nil)
        #expect(harness.node.selectedRange == 0..<(harness.node.selectableText as NSString).length)
        #expect(!input.canPerformAction(#selector(UIResponderStandardEditActions.selectAll(_:)), withSender: nil))
        input.copy(nil)
        let copied = try #require(harness.pasteboard.last)
        #expect(copied.hasPrefix("Selecting text\n\nA paragraph"))
        #expect(copied.contains("[ ]\tFirst item\n•\tSecond item"))
        #expect(copied.contains("let answer = 42"))
        #expect(!copied.contains("swift\n"))
        #expect(copied.hasSuffix("Name\tValue\nalpha\t1\nbeta\t2\n\nDetails"))
    }

    // MARK: Coexistence with taps and scrolling

    // new: selection gestures do not start on links, the Copy button, interactive checkboxes or details
    // summaries (they keep their taps), but do on text, code and cells; a handle over a link still drags
    @Test func gesturesYieldToControls() throws {
        let harness = harness()
        defer { harness.tearDown() }
        let input = harness.input
        let interaction = input.textInteraction
        let node = harness.node
        let paragraph = try #require(node.blockNodes[1] as? MarkdownTextBlockNode)
        let linkRange = (paragraph.textNode.attributedText?.string ?? "" as String) as NSString
        let linkRect = paragraph.textNode.frame(range: linkRange.range(of: "a link"))
        let paragraphFrame = harness.frame(of: paragraph.textNode)
        let linkPoint = CGPoint(x: paragraphFrame.minX + linkRect.midX, y: paragraphFrame.minY + linkRect.midY)
        let textPoint = CGPoint(x: paragraphFrame.minX + 10, y: paragraphFrame.minY + 5)
        let codeBlock = try #require(firstBlock(MarkdownCodeBlockNode.self, in: node))
        let copyFrame = harness.frame(of: codeBlock.copyButton)
        let codeFrame = harness.frame(of: codeBlock.codeNode)
        let list = try #require(firstBlock(MarkdownListBlockNode.self, in: node))
        let checkbox = harness.frame(of: list.items[0].checkbox)
        let details = try #require(firstBlock(MarkdownDetailsBlockNode.self, in: node))
        let summary = harness.frame(of: details.summaryRow)
        let center = { (rect: CGRect) in CGPoint(x: rect.midX, y: rect.midY) }

        #expect(!input.interactionShouldBegin(interaction, at: linkPoint))
        #expect(!input.interactionShouldBegin(interaction, at: center(copyFrame)))
        #expect(!input.interactionShouldBegin(interaction, at: center(checkbox)))
        #expect(!input.interactionShouldBegin(interaction, at: center(summary)))
        #expect(input.interactionShouldBegin(interaction, at: textPoint))
        #expect(input.interactionShouldBegin(interaction, at: CGPoint(x: codeFrame.minX + 5, y: codeFrame.midY)))

        // With a selection shown, taps still reach the link and the button (the system's selection views
        // do not take their touches), and a handle sitting on the link can be dragged.
        let linkStart = paragraph.textNode.attributedText
            .map { ($0.string as NSString).range(of: "a link").location } ?? 0
        let start = harness.controller.index.entries[1].start + linkStart
        node.selectedRange = start..<(start + 20)
        harness.layOutInWindow()
        let hitLink = node.view.hitTest(linkPoint, with: nil)
        #expect(hitLink?.node === paragraph.textNode)
        #expect(node.view.hitTest(center(copyFrame), with: nil)?.node === codeBlock.copyButton)
        let caret = input.caretRect(for: MarkdownTextPosition(offset: start))
        #expect(input.interactionShouldBegin(interaction, at: CGPoint(x: caret.midX, y: caret.midY)))
    }

    // new: link taps, the Copy button, checkboxes and details toggles still act with a selection active;
    // scrolling stays enabled
    @Test func controlsStillWork() throws {
        let harness = harness()
        defer { harness.tearDown() }
        let node = harness.node
        let tapped = Mutex<[String]>([])
        node.onLinkTap = { url in tapped.withLock { $0.append(url.absoluteString) } }
        node.onCopyCode = { code, _ in tapped.withLock { $0.append(code) } }
        node.onTaskToggle = { _, checked in tapped.withLock { $0.append("task \(checked)") } }
        harness.layOutInWindow()
        node.selectedRange = harness.range(of: "First item")

        let paragraph = try #require(node.blockNodes[1] as? MarkdownTextBlockNode)
        let text = paragraph.textNode
        let linkRange = ((text.attributedText?.string ?? "") as NSString).range(of: "a link")
        let rect = text.frame(range: linkRange)
        let hit = try #require(text.linkAttribute(point: CGPoint(x: rect.midX, y: rect.midY)))
        text.onLinkTap?(hit, .zero)
        let codeBlock = try #require(firstBlock(MarkdownCodeBlockNode.self, in: node))
        codeBlock.copyCode()
        let list = try #require(firstBlock(MarkdownListBlockNode.self, in: node))
        #expect(list.items[0].checkbox.accessibilityActivate())
        #expect(tapped.withLock { $0 } == [
            "https://example.com",
            "let answer = 42 // a comment long enough to scroll sideways in the block\nprint(answer)",
            "task true",
        ])
        #expect(node.selectedText == "First item")

        // Opening the details adds its body to the selectable text; the selection stays put.
        let details = try #require(firstBlock(MarkdownDetailsBlockNode.self, in: node))
        #expect(!node.selectableText.contains("Body text"))
        details.toggle()
        harness.layOutInWindow()
        #expect(node.selectableText.contains("Body text"))
        #expect(node.selectedText == "First item")
        details.toggle()
        harness.layOutInWindow()
        #expect(!node.selectableText.contains("Body text"))

        #expect(codeBlock.scrollNode.scrollView.isScrollEnabled)
        #expect(codeBlock.scrollNode.scrollView.panGestureRecognizer.isEnabled)
        // None of the selection gestures is attached to (or required by) the scroll view.
        #expect(codeBlock.scrollNode.scrollView.gestureRecognizers?
            .contains { $0.name?.hasPrefix("UITextInteraction") == true } == false)
    }

    // new: inside a vertical scroll view the selection gestures leave the scroll view's pan alone
    @Test func enclosingScrollView() {
        let harness = harness()
        defer { harness.tearDown() }
        let scrollView = UIScrollView(frame: harness.window.bounds)
        harness.window.addSubview(scrollView)
        scrollView.addSubview(harness.node.view)
        scrollView.contentSize = harness.node.view.bounds.size
        harness.node.selectedRange = 0..<5
        #expect(scrollView.panGestureRecognizer.isEnabled)
        // Selection geometry is in the node's coordinates, unaffected by the outer scroll offset.
        let before = harness.input.caretRect(for: MarkdownTextPosition(offset: 0))
        scrollView.contentOffset = CGPoint(x: 0, y: 100)
        #expect(harness.input.caretRect(for: MarkdownTextPosition(offset: 0)) == before)
        scrollView.removeFromSuperview()
    }

    // MARK: Option, cost, accessibility

    // new: isSelectable installs and removes the interaction; turning it off clears the selection
    @Test func isSelectableOption() async {
        let harness = harness()
        defer { harness.tearDown() }
        let node = harness.node
        #expect(node.isSelectable)
        #expect(node.view.interactions.contains { $0 is UITextInteraction })
        node.selectedRange = 0..<4
        node.isSelectable = false
        #expect(!node.view.interactions.contains { $0 is UITextInteraction })
        #expect(node.selectionStorage.inputView.withLock { $0 } == nil)
        #expect(node.selectedRange == nil)
        node.isSelectable = true
        #expect(node.view.interactions.contains { $0 is UITextInteraction })
        // From a background thread.
        await Task.detached { node.isSelectable = false }.value
        await waitUntil { !node.view.interactions.contains { $0 is UITextInteraction } }
        #expect(!node.isSelectable)
        // A node made unselectable before loading never installs anything.
        let other = MarkdownNode(document: Self.document)
        other.isSelectable = false
        #expect(!other.view.interactions.contains { $0 is UITextInteraction })
    }

    // new: nothing is built while nothing is selected: loading, laying out and updating leave no index
    @Test func noIndexWithoutSelection() {
        let harness = harness()
        defer { harness.tearDown() }
        let node = harness.node
        #expect(!harness.controller.hasIndex)
        node.document = doc(paragraph(1, "Changed"), paragraph(2, "Text"))
        harness.layOutInWindow()
        #expect(!harness.controller.hasIndex)
        node.selectedRange = 0..<3
        #expect(harness.controller.hasIndex)
        node.clearSelection()
        node.document = doc(paragraph(1, "Changed again"))
        harness.layOutInWindow()
        #expect(!harness.controller.hasIndex)
        #expect(!harness.controller.isActive)
    }

    // new: on a 2,000-block document, hit-testing stays fast (block search, not a scan) and Select All's
    // rectangles are computed without laying text out
    @Test func largeDocument() {
        let harness = SelectionHarness(paragraphs(2000))
        defer { harness.tearDown() }
        let input = harness.input
        func milliseconds(_ body: () -> Void) -> Double {
            let start = ContinuousClock.now
            body()
            let elapsed = ContinuousClock.now - start
            return Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        }
        let build = milliseconds { _ = harness.controller.index }
        let height = harness.node.view.bounds.height
        var offsets: [Int] = []
        let hits = milliseconds {
            for step in 0..<100 {
                offsets.append(harness.offset(input.closestPosition(to: CGPoint(
                    x: 40,
                    y: height * CGFloat(step) / 100
                ))) ?? -1)
            }
        }
        #expect(offsets == offsets.sorted())
        harness.node.selectAll()
        let length = harness.controller.index.length
        var count = 0
        let rects = milliseconds { count = input.selectionRects(for: harness.range(0, length)).count }
        let again = milliseconds { _ = input.selectionRects(for: harness.range(0, length)) }
        print(String(
            format: "PERF 2000 blocks: index %.2f ms, 100 hit tests %.2f ms, select-all rects %.1f ms (%d rects), again %.1f ms",
            build,
            hits,
            rects,
            count,
            again
        ))
        #expect(count >= 2000)
        #expect(hits < 200)
    }

    // new: the text input adds no accessibility element (VoiceOver reads the blocks as before)
    @Test func accessibilityUnchanged() {
        let harness = harness()
        defer { harness.tearDown() }
        #expect(harness.input.accessibilityElementsHidden)
        #expect(!harness.input.isAccessibilityElement)
    }
}
