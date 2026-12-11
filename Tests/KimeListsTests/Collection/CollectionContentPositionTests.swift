import Foundation
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLists
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// new: `CollectionNode.pinsToEnd` and `maintainsVisibleContentPosition` with real collection nodes in a
// window. Cells change height in place (as a reply streaming into a cell does) or are inserted through a
// diffable data source.

/// A cell whose height can be changed after it is shown; the change is reported the way a node inside a
/// cell reports one (`setNeedsLayoutFromAbove`).
final class ResizableCellNode: CellNode {
    nonisolated let height: Mutex<CGFloat>
    nonisolated let computations = Atomic<Int>(0)

    nonisolated init(height: CGFloat) {
        self.height = Mutex(height)
        super.init()
    }

    nonisolated override func size(fitting constrainedSize: CGSize) -> CGSize {
        computations.add(1, ordering: .relaxed)
        return CGSize(width: constrainedSize.width, height: height.withLock { $0 })
    }

    func resize(to newHeight: CGFloat) {
        height.withLock { $0 = newHeight }
        invalidateLayout()
        setNeedsLayoutFromAbove()
    }
}

/// The cells by item identifier, shared with the cell provider.
final class ResizableCellTable: Sendable {
    let storage = Mutex<[Int: ResizableCellNode]>([:])

    func withLock<R>(_ body: (inout [Int: ResizableCellNode]) -> R) -> R {
        storage.withLock { body(&$0) }
    }
}

@Suite(.serialized) @MainActor struct CollectionContentPositionTests {
    let collectionNode: CollectionNode
    let window: UIWindow
    let dataSource: CollectionDiffableDataSource<Int, Int>
    let cells = ResizableCellTable()
    let errors = CallRecorder<String>()

    /// 30 cells of 40 points in a 320 × 480 window (content 1,200 points).
    init() async {
        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = 0
        collectionNode = CollectionNode(layout: layout)
        let cells = cells
        dataSource = CollectionDiffableDataSource(collectionNode: collectionNode) { _, _, id in
            { cells.withLock { $0[id] ?? ResizableCellNode(height: 40) } }
        }
        let errors = errors
        collectionNode.invalidUpdateHandler = { errors.append($0.message) }
        (window, _) = hostInWindow(collectionNode)
        // No safe-area insets, so offsets in the tests are plain item positions.
        collectionNode.collectionView.contentInsetAdjustmentBehavior = .never
        for id in 0..<30 {
            cells.withLock { $0[id] = ResizableCellNode(height: 40) }
        }
        await apply(items: Array(0..<30))
    }

    var view: CollectionNodeView {
        collectionNode.collectionView
    }

    var maximumOffsetY: CGFloat {
        max(
            -view.adjustedContentInset.top,
            view.contentSize.height + view.adjustedContentInset.bottom - view.bounds.height
        )
    }

    func cell(_ id: Int) -> ResizableCellNode {
        cells.withLock { $0[id] ?? ResizableCellNode(height: 0) }
    }

    func apply(items: [Int]) async {
        var snapshot = ListSnapshot<Int, Int>()
        snapshot.append(sections: [0])
        snapshot.append(items: items)
        await dataSource.apply(snapshot: snapshot, animatingDifferences: false)
        settle()
    }

    /// Runs the layout passes a frame would.
    func settle() {
        collectionNode.waitForUpdates()
        window.layoutIfNeeded()
        view.layoutIfNeeded()
    }

    func scroll(toY y: CGFloat) {
        view.contentOffset.y = y
        settle()
    }

    /// The top of item `id` on screen (relative to the top of the view's bounds).
    func screenY(_ id: Int) -> CGFloat? {
        guard let indexPath = dataSource.indexPath(item: id),
              let frame = view.layoutAttributesForItem(at: indexPath)?.frame else { return nil }
        return frame.minY - view.contentOffset.y
    }

    // new: at the end, a growing last cell and items inserted at the end keep the list at the end
    @Test func pinsToEndFollowsGrowthAndInsertions() async {
        collectionNode.pinsToEnd = true
        scroll(toY: maximumOffsetY)
        for step in 1...5 {
            cell(29).resize(to: 40 + CGFloat(step) * 30)
            settle()
            #expect(abs(view.contentOffset.y - maximumOffsetY) < 0.5, "growth step \(step)")
        }
        let grownEnd = view.contentOffset.y
        cells.withLock { $0[30] = ResizableCellNode(height: 100) }
        await apply(items: Array(0...30))
        #expect(view.contentOffset.y > grownEnd)
        #expect(abs(view.contentOffset.y - maximumOffsetY) < 0.5)
        #expect(errors.count == 0)
    }

    // new: content that gets shorter and then longer again (a streamed reply changing form) is followed.
    // UIKit adjusts the offset itself when the content shrinks under it, with a scroll animation that
    // would go on moving the list after the pass; a list that follows the end gets it without animation.
    @Test func pinsToEndFollowsContentThatShrinks() {
        collectionNode.pinsToEnd = true
        cell(29).animatesSizeChanges = false
        cell(29).resize(to: 600)
        settle()
        scroll(toY: maximumOffsetY)
        view.superUpdateCallLog = []
        var height: CGFloat = 600
        for step in 0..<12 {
            height += step % 4 == 1 ? -69 : 23
            cell(29).resize(to: height)
            settle()
            #expect(abs(view.contentOffset.y - maximumOffsetY) < 0.5, "step \(step)")
        }
        let log = view.superUpdateCallLog ?? []
        #expect(!log.contains("setContentOffset(animated: true)"), "\(log)")
        #expect(log.contains("setContentOffset(animated: false)"), "\(log)")
    }

    // new: without the option UIKit's own adjustment stays animated
    @Test func shrinkingContentIsAdjustedByUIKitWithoutTheOption() {
        cell(29).animatesSizeChanges = false
        cell(29).resize(to: 600)
        settle()
        scroll(toY: maximumOffsetY)
        view.superUpdateCallLog = []
        cell(29).resize(to: 500)
        settle()
        let log = view.superUpdateCallLog ?? []
        #expect(log.contains("setContentOffset(animated: true)"), "\(log)")
    }

    // new: scroll callbacks that run while the list moves itself can read and set the options
    @Test func scrollCallbacksCanUseTheOptionsWhileTheListMovesItself() {
        collectionNode.pinsToEnd = true
        collectionNode.maintainsVisibleContentPosition = true
        scroll(toY: maximumOffsetY)
        var calls = 0
        collectionNode.onScroll = { [collectionNode] _ in
            calls += 1
            #expect(collectionNode.pinsToEnd)
            collectionNode.maintainsVisibleContentPosition = false
        }
        cell(29).resize(to: 200)
        settle()
        #expect(calls > 0)
        #expect(!collectionNode.maintainsVisibleContentPosition)
        #expect(abs(view.contentOffset.y - maximumOffsetY) < 0.5)
    }

    // new: scrolled away from the end, growth leaves the offset alone; back at the end, following resumes
    @Test func pinsToEndStopsAwayFromTheEndAndResumes() {
        collectionNode.pinsToEnd = true
        scroll(toY: 300)
        cell(29).resize(to: 200)
        settle()
        #expect(view.contentOffset.y == 300)

        scroll(toY: maximumOffsetY)
        cell(29).resize(to: 300)
        settle()
        #expect(abs(view.contentOffset.y - maximumOffsetY) < 0.5)
    }

    // new: without the option, a growing last cell leaves the offset where it was
    @Test func offByDefault() {
        #expect(!collectionNode.pinsToEnd)
        #expect(!collectionNode.maintainsVisibleContentPosition)
        scroll(toY: maximumOffsetY)
        let end = view.contentOffset.y
        cell(29).resize(to: 200)
        settle()
        #expect(view.contentOffset.y == end)
    }

    // new: a cell above the visible area that grows keeps the first visible item where it is on screen
    @Test func maintainsVisibleContentPositionWhenItemsAboveGrow() async {
        collectionNode.maintainsVisibleContentPosition = true
        scroll(toY: 400) // item 10 at the top
        let before = screenY(10)
        #expect(before == 0)
        cell(2).resize(to: 140)
        settle()
        #expect(screenY(10) == before)
        #expect(view.contentOffset.y == 500)

        // An insertion above as well.
        cells.withLock { $0[100] = ResizableCellNode(height: 60) }
        await apply(items: [100] + Array(0..<30))
        #expect(screenY(10) == before)
        #expect(view.contentOffset.y == 560)
        #expect(errors.count == 0)
    }

    // new: without the option, a cell above that grows without animation (`animatesSizeChanges` off, the
    // streaming case) moves the visible items: the offset stays
    @Test func visibleItemsMoveWithoutTheOption() {
        cell(2).animatesSizeChanges = false
        scroll(toY: 400)
        cell(2).resize(to: 140)
        settle()
        #expect(screenY(10) == 100)
        #expect(view.contentOffset.y == 400)
    }

    // new: with the option, the same unanimated growth keeps the first visible item in place
    @Test func maintainsVisibleContentPositionWithoutAnimation() {
        collectionNode.maintainsVisibleContentPosition = true
        cell(2).animatesSizeChanges = false
        scroll(toY: 400)
        cell(2).resize(to: 140)
        settle()
        #expect(screenY(10) == 0)
        #expect(view.contentOffset.y == 500)
    }

    // new: a change of width that re-measures every item keeps the first visible item at the top
    @Test func maintainsVisibleContentPositionAcrossWidthChanges() {
        collectionNode.maintainsVisibleContentPosition = true
        for id in 0..<30 {
            // Taller when narrower, like wrapping text.
            let node = cell(id)
            node.height.withLock { $0 = 40 }
        }
        scroll(toY: 400)
        #expect(screenY(10) == 0)
        for id in 0..<30 {
            cell(id).height.withLock { $0 = 25 }
        }
        window.frame = CGRect(x: 0, y: 0, width: 480, height: 320)
        settle()
        #expect(cell(0).frame.height == 25)
        #expect(screenY(10) == 0)
    }

    // new: a scroll and a change above the visible items that reach the same layout pass both count: the
    // visible items move by the scroll and not by the change (a drag while content above streams in)
    @Test func scrollAndGrowthAboveInTheSamePassKeepTheScroll() throws {
        collectionNode.maintainsVisibleContentPosition = true
        cell(2).animatesSizeChanges = false
        cell(3).animatesSizeChanges = false
        scroll(toY: 400)
        let before = try #require(screenY(12))

        // The change first, then the scroll, then one layout pass.
        cell(2).resize(to: 240)
        view.contentOffset.y += 20
        window.layoutIfNeeded()
        #expect(try abs(#require(screenY(12)) - (before - 20)) < 0.5)
        settle()
        #expect(try abs(#require(screenY(12)) - (before - 20)) < 0.5)

        // And in the other order.
        view.contentOffset.y += 20
        cell(3).resize(to: 240)
        window.layoutIfNeeded()
        #expect(try abs(#require(screenY(12)) - (before - 40)) < 0.5)
        settle()
        #expect(try abs(#require(screenY(12)) - (before - 40)) < 0.5)

        // A scroll alone between two changes is not counted twice.
        view.contentOffset.y -= 40
        window.layoutIfNeeded()
        cell(2).resize(to: 300)
        window.layoutIfNeeded()
        settle()
        #expect(try abs(#require(screenY(12)) - before) < 0.5)
    }

    // new: only the changed cell is measured again
    @Test func growthMeasuresOnlyTheChangedCell() {
        collectionNode.pinsToEnd = true
        collectionNode.maintainsVisibleContentPosition = true
        let counts = (0..<30).map { cell($0).computations.load(ordering: .relaxed) }
        cell(29).resize(to: 90)
        settle()
        let after = (0..<30).map { cell($0).computations.load(ordering: .relaxed) }
        #expect(Array(after.prefix(29)) == Array(counts.prefix(29)))
        #expect(after[29] > counts[29])
    }
}
