import KimeData
import KimeDisplay
import KimeLayout
import KimeLists
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

/// `MarkdownDocumentNode` in a window: same layout as `MarkdownNode`, in-place updates, streaming, tail
/// following, scrolling, traits and accessibility.
@Suite(.serialized) @MainActor struct MarkdownDocumentNodeTests {
    func environment() -> MarkdownEnvironment {
        let environment = MarkdownEnvironment(
            highlighter: WordHighlighter(),
            imageLoader: FakeImageLoader(),
            imageCache: nil
        )
        environment.copiesToPasteboard.store(false, ordering: .relaxed)
        return environment
    }

    /// The showcase without its image (an image's height depends on when it loads).
    static func showcaseWithoutImages() -> MarkdownDocument {
        MarkdownDocument(blocks: Showcase.document().blocks.filter { MarkdownBlockKind(content: $0.content) != .image })
    }

    // MARK: Layout parity

    // new: for several documents, every block's frame in the document node equals its frame in a
    // `MarkdownNode` of the same width, offset by the content insets
    @Test(arguments: [320.0, 700.0]) func blockFramesMatchMarkdownNode(width: CGFloat) async throws {
        var hidden = MarkdownStyle.default
        hidden.html.display = .hidden
        let cases: [(name: String, document: MarkdownDocument, style: MarkdownStyle)] = [
            ("showcase", Self.showcaseWithoutImages(), .default),
            ("paragraphs", paragraphs(30), .default),
            ("headings", doc(
                heading(1, level: 1, "Title"), heading(2, level: 2, "Right after"), paragraph(3, "Body"),
                html(4, "<b>hidden</b>"), heading(5, level: 3, "After hidden HTML"), rule(6), html(7, "<!-- c -->"),
                quote(8, paragraph(9, "Quoted")), code(10, "let x = 1", language: "swift"), heading(
                    11,
                    level: 6,
                    "Last"
                )
            ), hidden),
            (
                "leading-html",
                doc(html(1, "<!-- first -->"), heading(2, level: 2, "First shown"), paragraph(3, "x")),
                .default
            ),
        ]
        let insets = UIEdgeInsets(top: 20, left: 16, bottom: 30, right: 12)
        for testCase in cases {
            let markdownEnvironment = environment()
            markdownEnvironment.style = testCase.style
            let reference = MarkdownNode(document: testCase.document, environment: markdownEnvironment)
            let contentWidth = width - insets.left - insets.right
            let expected = markdownNodeFrames(reference, width: contentWidth)

            let documentEnvironment = environment()
            documentEnvironment.style = testCase.style
            let node = MarkdownDocumentNode(document: testCase.document, environment: documentEnvironment)
            let host = DocumentHost(node, size: CGSize(width: width, height: 600))
            node.contentInsets = insets
            await host.update()
            for block in testCase.document.blocks {
                let actual = try #require(host.blockFrame(block.id), "\(testCase.name): no cell for \(block.id)")
                let reference = try #require(expected[block.id])
                // Content coordinates: the insets are outside the content, so the frames are equal there.
                let shifted = reference
                #expect(
                    abs(actual.minX - shifted.minX) < 0.01 && abs(actual.minY - shifted.minY) < 0.01
                        && abs(actual.width - shifted.width) < 0.01 && abs(actual.height - shifted.height) < 0.01,
                    "\(testCase.name) at \(width): block \(block.id) \(actual) != \(shifted)"
                )
            }
            #expect(abs(host.view.contentSize.height - (expected.values.map(\.maxY).max() ?? 0)) < 0.01)
            // On screen, the content starts after the insets.
            host.scroll(toY: -insets.top)
            let first = try #require(host.blockFrame(testCase.document.blocks[0].id))
            #expect(first.minX - host.view.contentOffset.x == insets.left)
            #expect(first.minY - host.view.contentOffset.y == insets.top)
        }
    }

    // MARK: Updates

    // new: a changed block updates its cell in place; the other cells keep their nodes, are not measured
    // again, and the list submits no batch (no reload)
    @Test func changedBlockUpdatesItsCellInPlace() async throws {
        let node = MarkdownDocumentNode(document: paragraphs(40), environment: environment())
        let host = DocumentHost(node)
        await host.update()
        let ids = node.document.blocks.map(\.id)
        let cells = try ids.map { try #require(host.cell($0)) }
        let cellCounts = cells.map { $0.layoutComputations.load(ordering: .relaxed) }
        let blockCounts = cells.map { $0.blockNode.layoutComputations.load(ordering: .relaxed) }
        let blockNodes = cells.map(\.blockNode)
        let batches = node.listBatchCount
        let heightBefore = try #require(host.cellFrame(ids[3])).height

        var blocks = node.document.blocks
        blocks[3] = paragraph(4, "Paragraph 4, now much longer: " + String(repeating: "more words ", count: 30))
        node.document = MarkdownDocument(blocks: blocks)
        await host.update()

        for (index, id) in ids.enumerated() {
            #expect(host.cell(id) === cells[index])
            #expect(cells[index].blockNode === blockNodes[index])
            if index != 3 {
                #expect(cells[index].layoutComputations.load(ordering: .relaxed) == cellCounts[index], "cell \(index)")
                #expect(cells[index].blockNode.layoutComputations.load(ordering: .relaxed) == blockCounts[index])
            }
        }
        #expect(cells[3].blockNode.layoutComputations.load(ordering: .relaxed) > blockCounts[3])
        #expect(try #require(host.cellFrame(ids[3])).height > heightBefore + 50)
        #expect(node.listBatchCount == batches)
        #expect(node.collectionNode.node(indexPath: IndexPath(item: 3, section: 0)) === cells[3])
    }

    // new: a block whose kind changes (same identifier) gets a new block node in the same cell; inserted
    // blocks get cells and removed ones are deleted
    @Test func kindChangesInsertionsAndRemovals() async throws {
        let node = MarkdownDocumentNode(document: doc(paragraph(1, "a"), paragraph(2, "b"), paragraph(3, "c")))
        let host = DocumentHost(node)
        await host.update()
        let cell = try #require(host.cell(id(2)))
        node.document = doc(paragraph(1, "a"), code(2, "b()", language: "swift"), paragraph(4, "d"))
        await host.update()
        #expect(host.cell(id(2)) === cell)
        #expect(cell.blockNode is MarkdownCodeBlockNode)
        #expect(host.view.numberOfItems(inSection: 0) == 3)
        #expect(host.cell(id(4)) != nil)
        #expect(node.visibleBlockIDs == [id(1), id(2), id(4)])
        #expect(node.blockNode(id: id(3)) == nil)
    }

    // new: with animatesUpdates, cells animate their size changes and insertions still apply
    @Test func animatedUpdates() async throws {
        let node = MarkdownDocumentNode(document: doc(paragraph(1, "a")))
        let host = DocumentHost(node)
        await host.update()
        #expect(try #require(host.cell(id(1))).animatesSizeChanges == false)
        node.animatesUpdates = true
        #expect(try #require(host.cell(id(1))).animatesSizeChanges)
        node.document = doc(paragraph(1, "a, longer"), paragraph(2, "b"))
        await host.update()
        #expect(host.view.numberOfItems(inSection: 0) == 2)
        #expect(try #require(host.cell(id(2))).animatesSizeChanges)
    }

    // new: the content offset does not move when blocks above the viewport do not change, and the first
    // visible block keeps its place on screen when a block above it grows
    @Test func contentOffsetIsStable() async throws {
        let node = MarkdownDocumentNode(document: paragraphs(60), environment: environment())
        let host = DocumentHost(node)
        await host.update()
        host.scroll(toY: 1500)
        let first = try #require(node.visibleBlockIDs.first)
        let firstY = try #require(host.screenY(first))

        // Below the viewport: nothing moves.
        var blocks = node.document.blocks
        blocks[59] = paragraph(60, String(repeating: "Last paragraph grows. ", count: 20))
        node.document = MarkdownDocument(blocks: blocks)
        await host.update()
        #expect(host.view.contentOffset.y == 1500)
        #expect(host.screenY(first) == firstY)

        // Above the viewport: the offset moves by the growth, the visible blocks stay.
        blocks[1] = paragraph(2, String(repeating: "Second paragraph grows. ", count: 20))
        node.document = MarkdownDocument(blocks: blocks)
        await host.update()
        #expect(host.view.contentOffset.y > 1500)
        #expect(try abs(#require(host.screenY(first)) - firstY) < 0.5)
    }

    // new: an update that lands while the reader is scrolling does not make the content jump: scrolling
    // 20 points per step (as a drag does), a visible block moves exactly 20 points per step, including the
    // step in which a block far above it grows by hundreds of points
    @Test func updateWhileScrollingDoesNotJump() async throws {
        let node = MarkdownDocumentNode(document: paragraphs(80), environment: environment())
        let host = DocumentHost(node)
        await host.update()
        host.scroll(toY: 1200)
        let tracked = try #require(node.visibleBlockIDs.dropFirst().first)
        var blocks = node.document.blocks
        blocks[2] = paragraph(3, String(repeating: "A block far above grows a lot. ", count: 40))
        let grown = MarkdownDocument(blocks: blocks)
        let growthBefore = try #require(host.cellFrame(id(3))).height
        var positions: [CGFloat] = []
        var stepsAfterUpdate = 0
        // Keep scrolling until the update has landed and a few steps after (however slow the machine).
        for step in 0..<1000 where stepsAfterUpdate < 5 {
            if step == 5 {
                node.document = grown
            }
            host.view.contentOffset.y += 20
            host.window.layoutIfNeeded()
            try positions.append(#require(host.screenY(tracked)))
            if try #require(host.cellFrame(id(3))).height > growthBefore + 200 {
                stepsAfterUpdate += 1
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(stepsAfterUpdate == 5, "the update was applied while scrolling")
        let steps = zip(positions, positions.dropFirst()).map { $1 - $0 }
        #expect(steps.allSatisfy { abs($0 + 20) < 0.5 }, "steps \(steps)")
    }

    // MARK: Streaming

    // new: a stream of small appends ends with the stream's document; finished blocks keep their cells
    // and are not measured again while later blocks grow
    @Test func streamingAppendsUpdateOnlyChangedBlocks() async throws {
        let source = longMarkdown(blocks: 40)
        let node = MarkdownDocumentNode(environment: environment())
        let host = DocumentHost(node)
        let chunks = stride(from: 0, to: source.count, by: 25).map { start -> String in
            let from = source.index(source.startIndex, offsetBy: start)
            let to = source.index(from, offsetBy: min(25, source.distance(from: from, to: source.endIndex)))
            return String(source[from..<to])
        }
        let half = chunks.count / 2
        for chunk in chunks[..<half] {
            node.append(markdown: chunk)
            await host.update()
        }
        let firstID = try #require(node.document.blocks.first?.id)
        let firstCell = try #require(host.cell(firstID))
        let firstCount = firstCell.layoutComputations.load(ordering: .relaxed)
        for chunk in chunks[half...] {
            node.append(markdown: chunk)
            await host.update()
        }
        var expected = MarkdownStream()
        expected.append(source)
        #expect(node.document == expected.document)
        #expect(host.view.numberOfItems(inSection: 0) == expected.document.blocks.count)
        #expect(host.cell(firstID) === firstCell)
        #expect(firstCell.layoutComputations.load(ordering: .relaxed) == firstCount)
    }

    // new: a cell that a stream inserts shows its small text in the commit it appears in (its first display is
    // synchronous); cells of a document set at once draw asynchronously as before
    @Test func aStreamedNewCellDrawsItsTextInTheFrameItAppears() async throws {
        let node = MarkdownDocumentNode(environment: environment())
        let host = DocumentHost(node)
        node.append(markdown: "The first paragraph of a streamed reply.\n\n")
        await host.update()
        for index in 2...6 {
            node.append(markdown: "Paragraph \(index) arrives in a new cell.\n\n")
            await host.update()
            let id = try #require(node.document.blocks.last?.id)
            let text = try #require((node.blockNode(id: id) as? MarkdownTextBlockNode)?.textNode)
            CATransaction.flush()
            #expect(text.layer.contents != nil, "paragraph \(index)")
        }

        let document = MarkdownDocumentNode(document: doc(paragraph(1, "a"), paragraph(2, "b")))
        _ = DocumentHost(document)
        await document.waitForUpdates()
        let text = try #require((document.blockNode(id: id(2)) as? MarkdownTextBlockNode)?.textNode)
        #expect(text.displaysAsynchronously)
    }

    // new: many appends in one turn of the main thread make one update pass; appends from a background
    // thread are applied at most once per frame, with at most one list batch per pass
    @Test func appendsAreCoalescedToOncePerFrame() async {
        let node = MarkdownDocumentNode(environment: environment())
        let host = DocumentHost(node)
        await host.update()
        let passes = node.updatePassCount.load(ordering: .relaxed)
        let source = longMarkdown(blocks: 30)
        for character in source {
            node.append(markdown: String(character))
        }
        await host.update()
        #expect(node.updatePassCount.load(ordering: .relaxed) - passes == 1)
        #expect(host.view.numberOfItems(inSection: 0) == 30)

        let framesBefore = node.frameCallCount
        let passesBefore = node.updatePassCount.load(ordering: .relaxed)
        let batchesBefore = node.listBatchCount
        let more = longMarkdown(blocks: 60)
        await Task.detached {
            for character in more {
                node.append(markdown: String(character))
            }
        }.value
        await host.update()
        let frames = node.frameCallCount - framesBefore
        let passCount = node.updatePassCount.load(ordering: .relaxed) - passesBefore
        #expect(passCount >= 1)
        #expect(passCount <= frames, "\(passCount) passes in \(frames) frames")
        #expect(node.listBatchCount - batchesBefore <= passCount)
        #expect(passCount < more.count / 10)
    }

    // new: followsTail keeps the view at the end while text arrives, stops when the reader scrolls up,
    // and resumes when they return to the end
    @Test func followsTail() async {
        let node = MarkdownDocumentNode(environment: environment())
        node.followsTail = true
        let host = DocumentHost(node)
        for index in 0..<30 {
            node.append(markdown: "Streamed paragraph \(index) with words enough to wrap onto two lines.\n\n")
            await host.update()
            #expect(abs(host.view.contentOffset.y - host.maximumOffsetY) < 0.5, "append \(index)")
        }
        #expect(host.view.contentSize.height > 1000)
        #expect(node.isFollowingTail)

        host.scroll(toY: 300)
        #expect(!node.isFollowingTail)
        for index in 0..<5 {
            node.append(markdown: "Text while the reader is up \(index), long enough to wrap onto two lines.\n\n")
            await host.update()
            #expect(host.view.contentOffset.y == 300)
        }

        host.scroll(toY: host.maximumOffsetY)
        #expect(node.isFollowingTail)
        for index in 0..<5 {
            node.append(markdown: "Back at the end \(index), long enough to wrap onto two lines of text.\n\n")
            await host.update()
            #expect(abs(host.view.contentOffset.y - host.maximumOffsetY) < 0.5)
        }
        // Growth of the last open block (no new block) is followed too.
        node.append(markdown: "An open paragraph")
        await host.update()
        for _ in 0..<5 {
            node.append(markdown: " that keeps growing with more and more words")
            await host.update()
            #expect(abs(host.view.contentOffset.y - host.maximumOffsetY) < 0.5)
        }
    }

    // new: load(markdown:) parses off the main thread and returns with the document on screen; a long
    // first load shows its first blocks before the rest
    @Test func asyncLoad() async {
        let node = MarkdownDocumentNode(environment: environment())
        let host = DocumentHost(node)
        let source = longMarkdown(blocks: 300)
        await node.load(markdown: source)
        host.settle()
        #expect(node.document.blocks.count == 300)
        #expect(host.view.numberOfItems(inSection: 0) == 300)
        #expect(!node.visibleBlockIDs.isEmpty)
        node.append(markdown: "\nOne more paragraph.\n")
        await host.update()
        #expect(host.view.numberOfItems(inSection: 0) == 301)
    }

    // MARK: Scrolling

    // new: scrolling to a block, to a heading by index and by text or anchor, and the visible blocks
    @Test func scrollAPI() async throws {
        let node = MarkdownDocumentNode(markdown: longMarkdown(blocks: 120))
        let host = DocumentHost(node)
        await host.update()
        let target = node.document.blocks[50].id
        #expect(node.scrollTo(block: target))
        host.settle()
        #expect(node.visibleBlockIDs.first == target)
        #expect(try abs(#require(host.screenY(target))) < 0.5)

        #expect(node.scrollTo(headingAt: 3)) // "Section 4" is block 24
        host.settle()
        #expect(node.visibleBlockIDs.first == node.document.blocks[24].id)

        #expect(node.scrollTo(heading: "section 2"))
        host.settle()
        #expect(node.visibleBlockIDs.first == node.document.blocks[8].id)

        #expect(node.scrollTo(heading: "#section-3"))
        host.settle()
        #expect(node.visibleBlockIDs.first == node.document.blocks[16].id)

        #expect(!node.scrollTo(heading: "No such heading"))
        #expect(!node.scrollTo(headingAt: 99))
        #expect(!node.scrollTo(block: MarkdownBlockID(999_999)))
        #expect(MarkdownDocumentNode.anchor("Getting Started: the *Basics*!") == "getting-started-the-basics")
    }

    // MARK: Traits

    // new: a larger Dynamic Type size restyles and re-measures every cell in place; rotation (a width
    // change) keeps the same block at the top
    @Test func traitChangesAndRotation() async throws {
        let node = MarkdownDocumentNode(document: paragraphs(40), environment: environment())
        let host = DocumentHost(node)
        await host.update()
        let id5 = id(5)
        let cell = try #require(host.cell(id5))
        let height = try #require(host.cellFrame(id5)).height

        node.traitCollection = TraitCollection(uiTraitCollection: UITraitCollection { traits in
            traits.preferredContentSizeCategory = .accessibilityLarge
        })
        await host.update()
        #expect(host.cell(id5) === cell)
        #expect(try #require(host.cellFrame(id5)).height > height * 1.3)

        node.traitCollection = TraitCollection(uiTraitCollection: UITraitCollection { traits in
            traits.preferredContentSizeCategory = .large
            traits.userInterfaceStyle = .dark
        })
        await host.update()
        #expect(try abs(#require(host.cellFrame(id5)).height - height) < 0.5)

        host.scroll(toY: 900)
        let top = try #require(node.visibleBlockIDs.first)
        let topY = try #require(host.screenY(top))
        host.resize(to: CGSize(width: 600, height: 320))
        await host.update()
        #expect(try #require(host.cellFrame(top)).width == 600)
        #expect(try abs(#require(host.screenY(top)) - topY) < 0.5)
        host.resize(to: CGSize(width: 320, height: 480))
        await host.update()
        #expect(try abs(#require(host.screenY(top)) - topY) < 0.5)
    }

    // MARK: Accessibility

    // new: cells come in document order, and a heading's text keeps the header trait
    @Test func accessibility() async throws {
        let node = MarkdownDocumentNode(document: doc(
            heading(1, level: 1, "Title"),
            paragraph(2, "First paragraph."),
            heading(3, level: 2, "Section"),
            paragraph(4, "Second paragraph.")
        ))
        let host = DocumentHost(node)
        await host.update()
        let order = (0..<4).compactMap { item in
            (node.collectionNode.node(indexPath: IndexPath(item: item, section: 0)) as? MarkdownDocumentCellNode)?
                .blockID
        }
        #expect(order == [id(1), id(2), id(3), id(4)])
        for headingID in [id(1), id(3)] {
            let heading = try #require(node.blockNode(id: headingID) as? MarkdownTextBlockNode)
            #expect(heading.textNode.accessibilityTraits.contains(.header))
        }
        let paragraphBlock = try #require(node.blockNode(id: id(2)) as? MarkdownTextBlockNode)
        #expect(!paragraphBlock.textNode.accessibilityTraits.contains(.header))
        #expect(paragraphBlock.textNode.accessibilityLabel == "First paragraph.")
    }

    // MARK: Shared API

    // new: the style and handler properties are shared with MarkdownNode through MarkdownRendering and
    // restyle the cells
    @Test func sharedProperties() async throws {
        let node = MarkdownDocumentNode(document: doc(paragraph(1, "Some text")))
        let host = DocumentHost(node)
        await host.update()
        let height = try #require(host.cellFrame(id(1))).height
        var style = MarkdownStyle.default
        style.body.font = .system(size: 30)
        node.markdownStyle = style
        await host.update()
        #expect(try #require(host.cellFrame(id(1))).height > height * 1.5)

        func renderers(_ nodes: [any MarkdownRendering]) -> Int {
            nodes.count(where: { $0.markdownStyle == style })
        }
        let markdownNode = MarkdownNode()
        markdownNode.markdownStyle = style
        #expect(renderers([node, markdownNode]) == 2)
    }
}
