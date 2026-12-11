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

/// A chat message cell: a `MarkdownNode` with padding. This is the pattern `Docs/Markdown/DocumentView.md`
/// recommends for Markdown inside an app's own list cells.
final class ChatMessageCellNode: CellNode {
    nonisolated let markdown: MarkdownNode
    nonisolated let computations = Atomic<Int>(0)

    nonisolated init(markdown text: String, environment: MarkdownEnvironment) {
        markdown = MarkdownNode(document: MarkdownDocument(), environment: environment)
        super.init()
        managesSubnodes = true
        // A streamed reply grows many times a second: resize the cell without animating each step.
        animatesSizeChanges = false
        markdown.set(markdown: text)
    }

    nonisolated override func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        computations.add(1, ordering: .relaxed)
        return super.computeLayout(sizeRange: sizeRange)
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        InsetLayout(insets: LayoutInsets(top: 8, left: 16, bottom: 8, right: 16), child: markdown)
    }
}

/// The cells of the chat by message identifier.
final class ChatCellTable: Sendable {
    let storage = Mutex<[Int: ChatMessageCellNode]>([:])

    subscript(id: Int) -> ChatMessageCellNode? {
        storage.withLock { $0[id] }
    }

    func set(_ cell: ChatMessageCellNode, id: Int) {
        storage.withLock { $0[id] = cell }
    }
}

/// Markdown in an app's own list cell (the chat case): a reply streaming into the last cell of a
/// `CollectionNode` re-measures that cell without reloading it, in the same layout pass, once per pass
/// however many appends arrived, and keeps the list at the end when it was there (`pinsToEnd`).
@Suite(.serialized) @MainActor struct MarkdownChatCellTests {
    let collectionNode: CollectionNode
    let dataSource: CollectionDiffableDataSource<Int, Int>
    let window: UIWindow
    let cells = ChatCellTable()
    let displayCount = Counter()
    let environment = MarkdownEnvironment(highlighter: nil)

    init() async {
        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = 0
        collectionNode = CollectionNode(layout: layout)
        collectionNode.pinsToEnd = true
        let cells = cells
        let environment = environment
        dataSource = CollectionDiffableDataSource(collectionNode: collectionNode) { _, _, id in
            { cells[id] ?? ChatMessageCellNode(markdown: "", environment: environment) }
        }
        let displayCount = displayCount
        collectionNode.onWillDisplayItem = { _ in displayCount.increment() }
        window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        collectionNode.collectionView.contentInsetAdjustmentBehavior = .never
        collectionNode.frame = window.bounds
        window.addSubview(collectionNode.view)
        window.makeKeyAndVisible()
        for id in 0..<20 {
            let text = id % 2 == 0
                ? "A question number \(id)?"
                : "An **answer** to question \(id - 1), with a list:\n\n- one\n- two\n\nand a closing line."
            cells.set(ChatMessageCellNode(markdown: text, environment: environment), id: id)
        }
        var snapshot = ListSnapshot<Int, Int>()
        snapshot.append(sections: [0])
        snapshot.append(items: Array(0..<20))
        await dataSource.apply(snapshot: snapshot, animatingDifferences: false)
        collectionNode.waitForUpdates()
        window.layoutIfNeeded()
    }

    var view: CollectionNodeView {
        collectionNode.collectionView
    }

    var maximumOffsetY: CGFloat {
        max(0, view.contentSize.height - view.bounds.height)
    }

    /// One layout pass of the window, as one frame's commit runs.
    func commit() {
        window.layoutIfNeeded()
    }

    func uikitFrame(_ id: Int) -> CGRect? {
        view.layoutAttributesForItem(at: IndexPath(item: id, section: 0))?.frame
    }

    // new: each append grows the streaming cell in the same layout pass (the list's frame for the cell and
    // the Markdown content agree after every pass), the cell is not reloaded, the other cells are not
    // measured again, and the list stays at the end
    @Test func streamingReplyGrowsItsCell() throws {
        let reply = try #require(cells[19])
        view.contentOffset.y = maximumOffsetY
        commit()
        let others = (0..<19).compactMap { cells[$0] }
        let otherCounts = others.map { $0.computations.load(ordering: .relaxed) }
        let displays = displayCount.count
        let batches = dataSource.batchUpdateCount
        var lastHeight = try #require(uikitFrame(19)).height
        for step in 0..<12 {
            reply.markdown.append(markdown: " More streamed words in step \(step), enough to wrap again.")
            commit()
            let frame = try #require(uikitFrame(19))
            let content = reply.markdown.frame.height + 16
            #expect(abs(frame.height - content) < 0.5, "step \(step): cell \(frame.height), content \(content)")
            #expect(abs(reply.frame.height - frame.height) < 0.5)
            #expect(frame.height >= lastHeight)
            lastHeight = frame.height
            #expect(abs(view.contentOffset.y - maximumOffsetY) < 0.5, "step \(step)")
        }
        #expect(lastHeight > 150)
        #expect(collectionNode.node(indexPath: IndexPath(item: 19, section: 0)) === reply)
        #expect(displayCount.count == displays)
        #expect(dataSource.batchUpdateCount == batches)
        #expect(others.map { $0.computations.load(ordering: .relaxed) } == otherCounts)
    }

    // new: many appends between two frames cost one re-measure of the cell in the next layout pass
    @Test func appendsBetweenFramesAreMeasuredOnce() throws {
        let reply = try #require(cells[19])
        let before = reply.computations.load(ordering: .relaxed)
        for step in 0..<50 {
            reply.markdown.append(markdown: " word\(step)")
        }
        commit()
        let measured = reply.computations.load(ordering: .relaxed) - before
        #expect(measured >= 1)
        #expect(measured <= 3, "measured \(measured) times for 50 appends")
        let frame = try #require(uikitFrame(19))
        #expect(abs(frame.height - (reply.markdown.frame.height + 16)) < 0.5)
    }

    // new: scrolled up, the growing reply leaves the offset alone; back at the end, the list follows again
    @Test func scrolledUpTheOffsetStays() throws {
        let reply = try #require(cells[19])
        view.contentOffset.y = 100
        commit()
        for step in 0..<5 {
            reply.markdown.append(markdown: "\n\nA new paragraph \(step) of the reply, which wraps onto two lines.")
            commit()
            #expect(view.contentOffset.y == 100)
        }
        view.contentOffset.y = maximumOffsetY
        commit()
        reply.markdown.append(markdown: "\n\nAnd one more paragraph, now that the reader is back at the end.")
        commit()
        #expect(abs(view.contentOffset.y - maximumOffsetY) < 0.5)
    }

    // new: a reply that grows while its cell is far off screen has the right size when it comes back
    @Test func offscreenGrowthIsMeasured() async throws {
        let reply = try #require(cells[19])
        view.contentOffset.y = 0
        commit()
        for step in 0..<10 {
            reply.markdown.append(markdown: "\n\nOff-screen paragraph \(step), long enough to wrap onto a second line.")
            commit()
        }
        _ = await waitUntil(timeout: 5) {
            abs((uikitFrame(19)?.height ?? 0) - (reply.measuredSize.height)) < 0.5
        }
        view.contentOffset.y = maximumOffsetY
        commit()
        let frame = try #require(uikitFrame(19))
        #expect(abs(frame.height - (reply.markdown.frame.height + 16)) < 0.5)
        #expect(frame.height > 300)
    }
}
