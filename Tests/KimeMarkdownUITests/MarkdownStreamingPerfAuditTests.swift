import Foundation
import KimeDisplay
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
@testable import KimeNodes
import KimeText
import KimeUITestSupport
import Testing
import UIKit

/// Targeted regression and correctness tests for the 120 fps streaming/scrolling performance pass.
@Suite(.serialized) @MainActor struct MarkdownStreamingPerfAuditTests {
    // MARK: - P1 + C3: Lazy readableText & thread-safe MarkdownTextNode updates

    @Test func lazyReadableTextHandlesPlainAndSpecialCharacters() {
        let env = MarkdownEnvironment()
        let resolved = env.resolvedStyle
        let node = MarkdownTextNode(environment: env)

        // Plain ASCII fast path.
        var plainBuilder = MarkdownTextBuilder(environment: env, resolved: resolved)
        plainBuilder.append(
            [.text("Hello plain world")],
            format: InlineFormat(baseFont: resolved.body, color: resolved.style.body.color)
        )
        node.set(text: plainBuilder.finish(paragraph: ParagraphOptions()))
        #expect(node.defaultAccessibilityLabel == "Hello plain world")
        #expect(node.accessibilityLabel == "Hello plain world")

        // Line separator (\u{2028} -> space), hair space (\u{200A} -> dropped), object replacement (\u{FFFC} ->
        // dropped).
        let special = NSAttributedString(string: "Line1\u{2028}\u{200A}code\u{200A}\u{FFFC}End")
        #expect(MarkdownTextNode.readableText(AttributedText(attributedString: special)) == "Line1 codeEnd")

        // Attachment with TextBackedString is replaced by its backing text.
        let backed = NSMutableAttributedString(string: "Formula ")
        let attachment = NSMutableAttributedString(string: "\u{FFFC}")
        attachment.set(
            textAttribute: .backedString,
            value: TextBackedString(string: "$x^2$"),
            range: NSRange(location: 0, length: 1)
        )
        backed.append(attachment)
        backed.append(NSAttributedString(string: "\u{2028}done"))
        #expect(MarkdownTextNode.readableText(AttributedText(attributedString: backed)) == "Formula $x^2$ done")

        // Prefix and explicit label override still work lazily.
        node.updateAccessibility { $0.prefix = "Bullet" }
        #expect(node.defaultAccessibilityLabel == "Bullet, Hello plain world")
        node.updateAccessibility { $0.label = "Custom" }
        #expect(node.defaultAccessibilityLabel == "Custom")
    }

    @Test func offMainStreamingUpdateOnLoadedTextNodeDoesNotAssert() async {
        let env = MarkdownEnvironment()
        let resolved = env.resolvedStyle
        let node = MarkdownTextNode(environment: env)
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        defer { window.isHidden = true }
        window.addSubview(node.view)
        window.makeKeyAndVisible()
        #expect(node.isLoaded)

        await Task.detached {
            MarkdownStreamingUpdate.perform {
                var builder = MarkdownTextBuilder(environment: env, resolved: resolved)
                builder.append(
                    [.text("Streamed off main")],
                    format: InlineFormat(baseFont: resolved.body, color: resolved.style.body.color)
                )
                node.set(text: builder.finish(paragraph: ParagraphOptions()))
                node.updateAccessibility { $0.isHeader = true }
            }
        }.value

        // Let queued MainThread.perform blocks run.
        await Task.yield()
        #expect(node.attributedText?.string == "Streamed off main")
        #expect(node.defaultAccessibilityLabel == "Streamed off main")
    }

    // MARK: - P2: MarkdownStreamingTail (<details>) & incremental MarkdownNode reconciliation

    @Test func streamingTailTrimsDetailsAndReportsDidTrim() {
        let complete = MarkdownDocument(parsing: "Hello world.\n")
        let completeResult = MarkdownStreamingTail.shownResult(complete)
        #expect(!completeResult.didTrim)
        #expect(completeResult.document == complete)

        // Trailing empty heading inside <details> is trimmed while keeping the <details> block itself.
        let detailsWithEmptyHeading = details(
            1,
            summary: "More info",
            open: true,
            paragraph(2, "Visible body"),
            heading(3, level: 2, "")
        )
        let trimmedHeading = MarkdownStreamingTail.shownResult(doc(detailsWithEmptyHeading))
        #expect(trimmedHeading.didTrim)
        #expect(trimmedHeading.document.blocks.count == 1)
        if case .details(let shownDetails) = trimmedHeading.document.blocks[0].content {
            #expect(shownDetails.blocks.count == 1)
            #expect(shownDetails.blocks[0].id == id(2))
        } else {
            Issue.record("expected .details block")
        }

        // Trailing pipe row in progress inside <details> is also trimmed even if it leaves body empty.
        let detailsWithPipe = details(
            1,
            summary: "Table soon",
            open: true,
            paragraph(2, "| Col A | Col B |")
        )
        let trimmedPipe = MarkdownStreamingTail.shownResult(doc(detailsWithPipe))
        #expect(trimmedPipe.didTrim)
        #expect(trimmedPipe.document.blocks.count == 1)
        if case .details(let shownDetails) = trimmedPipe.document.blocks[0].content {
            #expect(shownDetails.blocks.isEmpty)
        } else {
            Issue.record("expected .details block")
        }
    }

    @Test func markdownNodeIncrementalStreamingKeepsPrefixNodesAndExactSpacing() {
        let source = """
        # Title

        First paragraph of the reply.

        <!-- hidden comment -->

        ## Section One

        Second paragraph after heading.

        - Item one
        - Item two

        Final paragraph growing chunk by chunk.
        """
        let streamed = MarkdownNode()
        let prefixChunk = """
        # Title

        First paragraph of the reply.

        <!-- hidden comment -->

        ## Section One

        Second paragraph after heading.

        """
        streamed.append(markdown: prefixChunk)
        let prefixNodesBefore = Array(streamed.blockNodes.prefix(4))
        #expect(prefixNodesBefore.count == 4)

        // Append remaining source in small streaming chunks.
        let remainder = String(source.dropFirst(prefixChunk.count))
        for character in remainder {
            streamed.append(markdown: String(character))
        }
        streamed.finishStreaming()

        // Prefix node identities must never be replaced.
        for (index, oldNode) in prefixNodesBefore.enumerated() {
            #expect(streamed.blockNodes[index] === oldNode)
        }

        // Spacings and block content must match a freshly parsed document exactly.
        let fresh = MarkdownNode(markdown: source)
        #expect(streamed.blockNodes.count == fresh.blockNodes.count)
        for (left, right) in zip(streamed.blockNodes, fresh.blockNodes) {
            #expect(left.block.content == right.block.content)
            #expect(left.style.spacingBefore == right.style.spacingBefore)
        }
    }

    // MARK: - P3 + B2 + B9: MarkdownTableBlockNode widestWord, emojis, accessibilityValue, non-finite widths

    @Test func tableWidestWordDoesNotSplitEmojisAndMatchesSingleLinePerWord() {
        let font = UIFont.systemFont(ofSize: 16)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]

        // Pure emoji string (UTF-16 surrogate pairs) has no whitespace: widestWord == singleLineWidth > 0.
        let emojis = NSAttributedString(string: "🚀🔥✨🎉", attributes: attrs)
        let emojiSingle = MarkdownTableCellNode.singleLineWidth(emojis)
        let emojiWidest = MarkdownTableCellNode.widestWord(emojis)
        #expect(emojiSingle > 40)
        #expect(emojiWidest == emojiSingle)

        // Multi-word string with an emoji word: widestWord must measure the full emoji run.
        let mixed = NSAttributedString(string: "a 🚀🚀🚀🚀 b", attributes: attrs)
        let expectedEmojiWord = MarkdownTableCellNode.singleLineWidth(
            NSAttributedString(string: "🚀🚀🚀🚀", attributes: attrs)
        )
        let mixedWidest = MarkdownTableCellNode.widestWord(mixed)
        #expect(abs(mixedWidest - expectedEmojiWord) <= 1.0, "\(mixedWidest) vs \(expectedEmojiWord)")

        // Multi-word ASCII string matches the widest individual word.
        let words = NSAttributedString(string: "short extraordinarilylongword mid", attributes: attrs)
        let expectedWord = MarkdownTableCellNode.singleLineWidth(
            NSAttributedString(string: "extraordinarilylongword", attributes: attrs)
        )
        let wordsWidest = MarkdownTableCellNode.widestWord(words)
        #expect(abs(wordsWidest - expectedWord) <= 1.0, "\(wordsWidest) vs \(expectedWord)")
    }

    @Test func tableCellClearsAccessibilityValueWhenColumnHeaderBecomesEmpty() {
        let env = MarkdownEnvironment()
        let cell = MarkdownTableCellNode(environment: env)
        _ = cell.update(
            configuration: MarkdownTableCellNode.Configuration(
                content: [.text("42")],
                alignment: nil,
                isHeader: false,
                isStriped: false,
                columnHeader: "Price",
                quoteDepth: 0
            ),
            restyle: false,
            onResourceLoad: {}
        )
        #expect(cell.accessibilityValue == "Price")

        _ = cell.update(
            configuration: MarkdownTableCellNode.Configuration(
                content: [.text("42")],
                alignment: nil,
                isHeader: false,
                isStriped: false,
                columnHeader: nil,
                quoteDepth: 0
            ),
            restyle: false,
            onResourceLoad: {}
        )
        #expect(cell.accessibilityValue == nil)
    }

    @Test func tableResolveColumnWidthsIgnoresNonFiniteWidthForStreamingStability() throws {
        let node = MarkdownNode()
        node.append(markdown: "| First | Second |\n|---|---|\n| alpha beta gamma | delta epsilon |\n")
        layOut(node, width: 220)
        let table = try #require(node.blockNodes.last as? MarkdownTableBlockNode)
        let streamedAt220 = table.gridNode.columnWidths
        #expect(streamedAt220.count == 2)

        // An unbounded probe (e.g. .greatestFiniteMagnitude or .infinity) must not clobber the cached
        // streaming width of 220.
        _ = table.gridNode.resolveColumnWidths(availableWidth: .greatestFiniteMagnitude)
        _ = table.gridNode.resolveColumnWidths(availableWidth: .infinity)

        // Appending a longer row and laying out at 220 again should keep streaming stability intact.
        node.append(markdown: "| short | another fairly long cell value |\n")
        layOut(node, width: 220)
        #expect(table.gridNode.columnWidths.reduce(0, +) <= 220)
    }

    // MARK: - P6: MarkdownCodeBlockNode & MarkdownCodeChunks

    @Test func codeBlockSkipsHeaderUpdatesOnContinuationAndApplyTokensDoesNotInvalidateLayout() async throws {
        let highlighter = WordHighlighter()
        let env = MarkdownEnvironment(highlighter: highlighter)
        let node = MarkdownNode(document: MarkdownDocument(), environment: env)

        node.append(markdown: "```swift\nlet a = 1\n")
        let codeBlock = try #require(node.blockNodes.last as? MarkdownCodeBlockNode)
        #expect(codeBlock.work.withLock { $0.headerUpdates } == 1)

        // Simulate tapping Copy, then streaming more code chunks: header must not reset "Copied" or rebuild.
        codeBlock.copyCode()
        for line in 2...6 {
            node.append(markdown: "let v\(line) = \(line)\n")
        }
        #expect(codeBlock.work.withLock { $0.headerUpdates } == 1)

        // Measure once, then wait for background syntax highlighting (`applyTokens`):
        // highlighting only changes colors and must NOT invalidate the block's layout.
        let layoutsBefore = codeBlock.layoutComputations.load(ordering: .relaxed)
        layOut(node, width: 320)
        let layoutsAfterMeasure = codeBlock.layoutComputations.load(ordering: .relaxed)
        #expect(layoutsAfterMeasure > layoutsBefore)

        await env.waitForPendingWork()
        // Tokens were applied to the code chunk, and measuring at the same width hits the cached layout!
        let highlighted = try #require(codeBlock.codeNode.attributedText?.attributedString)
        let keywordColor: UIColor? = attribute(.foregroundColor, in: highlighted, of: "let")
        #expect(keywordColor == env.style.codeTheme[.keyword])

        let layoutsBeforeSecondMeasure = codeBlock.layoutComputations.load(ordering: .relaxed)
        layOut(node, width: 320)
        #expect(codeBlock.layoutComputations.load(ordering: .relaxed) == layoutsBeforeSecondMeasure)
    }

    @Test func incrementalTokensBinarySearchMatchesFullHighlighting() throws {
        let highlighter = BuiltInCodeHighlighter()
        let lines = (0..<60).map { index in
            "let value\(index) = \(index) // line \(index)"
        }
        let initial = lines.prefix(50).joined(separator: "\n")
        let initialTokens = try #require(highlighter.tokens(code: initial, language: "swift"))
        let grown = lines.joined(separator: "\n")
        let fullTokens = try #require(highlighter.tokens(code: grown, language: "swift"))

        let chunks = MarkdownCodeChunks(code: grown, linesPerChunk: MarkdownCodeLinesNode.linesPerChunk)
        let result = try #require(chunks.incrementalTokens(
            code: grown,
            language: "swift",
            highlighter: highlighter,
            previousTokens: initialTokens,
            previousLength: initial.utf16.count,
            unchangedPrefix: initial.utf16.count
        ))
        #expect(result.tokens == fullTokens)

        // A token spanning the restart point must reject incremental reuse and return nil.
        let restart = chunks.starts[chunks.starts.count - 2]
        let spanningTokens = [CodeToken(kind: .comment, range: (restart - 5)..<(restart + 10))]
        let rejected = chunks.incrementalTokens(
            code: grown,
            language: "swift",
            highlighter: highlighter,
            previousTokens: spanningTokens,
            previousLength: initial.utf16.count,
            unchangedPrefix: initial.utf16.count
        )
        #expect(rejected == nil)
    }

    // MARK: - P7: ResolvedMarkdownStyle paragraph caching & MarkdownTextBuilder fast path

    @Test func paragraphStyleCacheReturnsIdenticalInstancesAndFastPathMatches() throws {
        let env = MarkdownEnvironment()
        let resolved = env.resolvedStyle
        let format = InlineFormat(baseFont: resolved.body, color: resolved.style.body.color)

        // InlineFormat.font short-circuits without allocating a variant when unscaled & regular.
        #expect(format.font === resolved.body)

        // Two plain paragraphs share the exact same NSParagraphStyle pointer (for CFEqual pointer equality).
        var first = MarkdownTextBuilder(environment: env, resolved: resolved)
        first.append([.text("First paragraph")], format: format)
        let firstText = first.finish(paragraph: ParagraphOptions(lineSpacing: resolved.style.body.lineSpacing))

        var second = MarkdownTextBuilder(environment: env, resolved: resolved)
        second.append([.text("Second"), .softBreak, .text("paragraph")], format: format)
        let secondText = second.finish(paragraph: ParagraphOptions(lineSpacing: resolved.style.body.lineSpacing))

        #expect(secondText.string == "Second paragraph")
        let firstStyle = try #require(
            firstText.attributedText.attributedString.attribute(.paragraphStyle, at: 0, effectiveRange: nil)
                as? NSParagraphStyle
        )
        let secondStyle = try #require(
            secondText.attributedText.attributedString.attribute(.paragraphStyle, at: 0, effectiveRange: nil)
                as? NSParagraphStyle
        )
        #expect(firstStyle === secondStyle)
    }

    // MARK: - P4 + P5 + B6: MarkdownDocumentNode partial-load store leak & Entry versioning

    @Test func partialLoadReplacementDoesNotLeakStoreEntries() async {
        let node = MarkdownDocumentNode()
        let host = DocumentHost(node)

        // Load more than `initialBlockCount` (64) blocks, then immediately replace with a tiny document
        // before pass 2 completes.
        let large = reidentified(MarkdownDocument(parsing: longMarkdown(blocks: 120)), offset: 1000)
        node.document = large
        let small = doc(paragraph(1, "One"), paragraph(2, "Two"), paragraph(3, "Three"))
        node.document = small
        await host.update()

        #expect(host.view.numberOfItems(inSection: 0) == 3)
        #expect(node.store.entryCount == 3)
        #expect(node.store.entry(id: id(1)) != nil)
        #expect(node.store.entry(id: id(1100)) == nil)
    }

    @Test func documentStoreVersionSkipsRedundantBlockDiffs() {
        let store = MarkdownDocumentStore()
        let b1 = paragraph(1, "Hello")
        _ = store.update(blocks: [b1], spacings: [0], candidates: nil)
        let v1 = store.entry(id: id(1))?.version ?? -1
        #expect(v1 > 0)

        // Spacing-only change keeps `version` identical so cells skip deep block comparison.
        let spacingChanged = store.update(blocks: [b1], spacings: [12], candidates: nil)
        #expect(spacingChanged == [id(1)])
        #expect(store.entry(id: id(1))?.version == v1)
        #expect(store.entry(id: id(1))?.spacingBefore == 12)

        // Block content change bumps `version`.
        let b1Updated = paragraph(1, "Hello world")
        let blockChanged = store.update(blocks: [b1Updated], spacings: [12], candidates: nil)
        #expect(blockChanged == [id(1)])
        let v2 = store.entry(id: id(1))?.version ?? -1
        #expect(v2 > v1)
    }

    // MARK: - P11: TextNode preserves resumable PlainTypesetter lines across finite-height measures

    @Test func textNodePreservesResumablePlainLinesAcrossFiniteHeightMeasurement() throws {
        let font = UIFont.systemFont(ofSize: 16)
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let baseString = (1...12).map { "Line number \($0) with enough words to wrap nicely across the width." }
            .joined(separator: " ")

        let node = TextNode()
        node.attributedText = AttributedText(attributedString: NSAttributedString(
            string: baseString,
            attributes: attrs
        ))

        // 1. Unbounded height measurement populates `lastLayout` with resumable `PlainTypesetter.Lines`.
        let naturalSize = node.size(fitting: CGSize(width: 240, height: CGFloat.greatestFiniteMagnitude))
        let firstLayout = try #require(node.textStorage.withLock { $0.lastLayout })
        #expect(firstLayout.lines.count >= 6)

        // 2. Follow-up finite-height measurement (same text & width) must NOT clobber the resumable layout.
        _ = node.size(fitting: CGSize(width: 240, height: naturalSize.height))
        let afterFinite = try #require(node.textStorage.withLock { $0.lastLayout })
        #expect(afterFinite === firstLayout)

        // 3. Appending streamed text resumes from the preserved lines!
        let grownString = baseString + " Appended streaming chunk at the end."
        node.attributedText = AttributedText(
            attributedString: NSAttributedString(string: grownString, attributes: attrs)
        )
        _ = node.size(fitting: CGSize(width: 240, height: CGFloat.greatestFiniteMagnitude))
        let grownLayout = try #require(node.textStorage.withLock { $0.lastLayout })
        #expect(grownLayout.resumedLineCount >= firstLayout.lines.count - 2)
    }

    // MARK: - Streaming table row chunking, layer-backed cells, and text area cap

    @Test func streamingTableCellGainingLinkReplacesOnlyCellWithoutRebuildingTable() throws {
        let node = MarkdownNode()
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        defer { window.isHidden = true }
        window.addSubview(node.view)
        window.makeKeyAndVisible()

        node.append(markdown: "| Col A | Col B |\n|---|---|\n| Row 1 | Plain |\n| Row 2 | Start")
        layOut(node, width: 390)
        node.view.layoutIfNeeded()

        let table = try #require(node.blockNodes.last as? MarkdownTableBlockNode)
        let row1Cell0 = table.gridNode.cells[1][0]
        let row2Cell1Before = table.gridNode.cells[2][1]
        #expect(row1Cell0.linkNode == nil)
        #expect(row2Cell1Before.linkNode == nil)
        #expect(!table.gridNode.isLayerBacked)

        // Stream a link into the already-loaded canvas cell.
        node.append(markdown: " [link](https://example.com) |\n")
        layOut(node, width: 390)
        node.view.layoutIfNeeded()

        // The table block and earlier rows stay intact; only the single cell gaining a link gets a view-backed
        // linkNode.
        #expect(node.blockNodes.last === table)
        #expect(table.gridNode.cells[1][0] === row1Cell0)
        #expect(row1Cell0.linkNode == nil)
        let row2Cell1After = table.gridNode.cells[2][1]
        let linkNode = try #require(row2Cell1After.linkNode)
        #expect(!linkNode.isLayerBacked)
        #expect(linkNode.links.count == 1)
    }

    @Test func streamingTableChunksRowsIntoGroupsAndPreservesEarlierGroups() throws {
        let node = MarkdownNode()
        node.append(markdown: "| Index | Value |\n|---|---|\n")
        for row in 1...10 {
            node.append(markdown: "| \(row) | item-\(row) |\n")
        }
        layOut(node, width: 360)

        let table = try #require(node.blockNodes.last as? MarkdownTableBlockNode)
        let groupsBefore = table.gridNode.backedChildren
        // Header + 10 body rows = 11 rows -> ceil(11 / 8) = 2 groups.
        #expect(groupsBefore.count == 2)
        let firstGroup = groupsBefore[0]

        for row in 11...20 {
            node.append(markdown: "| \(row) | item-\(row) |\n")
        }
        layOut(node, width: 360)

        let groupsAfter = table.gridNode.backedChildren
        // Header + 20 body rows = 21 rows -> ceil(21 / 8) = 3 groups.
        #expect(groupsAfter.count == 3)
        #expect(groupsAfter[0] === firstGroup)
        #expect(table.gridNode.cells.count == 21)
    }

    @Test func markdownTextNodeOversizedResizeSkipsSynchronousDisplayWhileFirstDrawStaysSynchronous() {
        let env = MarkdownEnvironment()
        let resolved = env.resolvedStyle
        let node = MarkdownTextNode(environment: env)
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 1200, height: 400))
        defer { window.isHidden = true }
        window.addSubview(node.view)
        window.makeKeyAndVisible()

        func makeText(_ string: String) -> MarkdownText {
            var builder = MarkdownTextBuilder(environment: env, resolved: resolved)
            builder.append(
                [.text(string)],
                format: InlineFormat(baseFont: resolved.body, color: resolved.style.body.color)
            )
            return builder.finish(paragraph: ParagraphOptions())
        }

        // First streamed draw (no previous drawing) stays synchronous even at a large size.
        MarkdownStreamingUpdate.perform {
            node.set(text: makeText("Initial line"))
        }
        node.bounds = CGRect(origin: .zero, size: CGSize(width: 1200, height: 320))
        node.layout()
        #expect(!node.displaysAsynchronously)
        node.displayWillStart(asynchronously: false)
        #expect(node.displaysAsynchronously)

        // Small resize (area <= synchronousDisplayMaxArea) stays synchronous.
        MarkdownStreamingUpdate.perform {
            node.set(text: makeText("Initial line + more"))
        }
        node.bounds = CGRect(origin: .zero, size: CGSize(width: 200, height: 40))
        node.layout()
        #expect(!node.displaysAsynchronously)
        node.displayWillStart(asynchronously: false)
        #expect(node.displaysAsynchronously)

        // Oversized resize on an already-drawn node (1200 * 320 = 384,000 > 90,000) stays asynchronous.
        MarkdownStreamingUpdate.perform {
            node.set(text: makeText("Initial line + more + wide code line"))
        }
        node.bounds = CGRect(origin: .zero, size: CGSize(width: 1200, height: 320))
        node.layout()
        #expect(node.displaysAsynchronously)
    }
}
