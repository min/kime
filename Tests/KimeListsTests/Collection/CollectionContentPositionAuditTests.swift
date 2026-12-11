import Foundation
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLists
import KimeUITestSupport
import Testing
import UIKit

@Suite(.serialized) @MainActor struct CollectionContentPositionAuditTests {
    let collectionNode: CollectionNode
    let window: UIWindow
    let dataSource: CollectionDiffableDataSource<Int, Int>
    let cells = ResizableCellTable()

    init() async {
        let layout = UICollectionViewFlowLayout()
        layout.minimumLineSpacing = 0
        collectionNode = CollectionNode(layout: layout)
        let cells = cells
        dataSource = CollectionDiffableDataSource(collectionNode: collectionNode) { _, _, id in
            { cells.withLock { $0[id] ?? ResizableCellNode(height: 40) } }
        }
        (window, _) = hostInWindow(collectionNode)
        collectionNode.collectionView.contentInsetAdjustmentBehavior = .never
        for id in 0..<30 {
            cells.withLock { $0[id] = ResizableCellNode(height: 40) }
        }
        var snapshot = ListSnapshot<Int, Int>()
        snapshot.append(sections: [0])
        snapshot.append(items: Array(0..<30))
        await dataSource.apply(snapshot: snapshot, animatingDifferences: false)
        settle()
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

    func settle() {
        collectionNode.waitForUpdates()
        window.layoutIfNeeded()
        view.layoutIfNeeded()
    }

    func scroll(toY y: CGFloat) {
        view.contentOffset.y = y
        settle()
    }

    // B7: keyboard / safe-area bottom inset change keeps a pinsToEnd list pinned even when contentSize.height is unchanged
    @Test func pinsToEndFollowsBottomInsetChangeWithUnchangedContentHeight() {
        collectionNode.pinsToEnd = true
        scroll(toY: maximumOffsetY)
        let heightBefore = view.contentSize.height
        let maxBefore = maximumOffsetY

        view.contentInset.bottom = 260
        view.setNeedsLayout()
        settle()

        #expect(view.contentSize.height == heightBefore)
        #expect(maximumOffsetY == maxBefore + 260)
        #expect(abs(view.contentOffset.y - maximumOffsetY) < 0.5)
    }

    // B7: scrolling up during the same layout pass as streaming content growth must not snap back to the end
    @Test func scrollingUpInSamePassAsGrowthDoesNotSnapBackToEnd() {
        collectionNode.pinsToEnd = true
        cell(29).animatesSizeChanges = false
        scroll(toY: maximumOffsetY)
        let targetY = view.contentOffset.y - 120

        // User scrolls up AND the last cell grows before the next layout pass runs.
        view.contentOffset.y = targetY
        cell(29).resize(to: 200)
        window.layoutIfNeeded()
        settle()

        #expect(abs(view.contentOffset.y - targetY) < 0.5)
        #expect(view.contentOffset.y < maximumOffsetY - 100)
    }

    // B7: offsetDidChange updates wasAtEnd when isScroll is true
    @Test func offsetDidChangeUpdatesFollowsEndOnUserScroll() {
        var position = CollectionContentPosition()
        position.pinsToEnd = true
        scroll(toY: maximumOffsetY)
        position.record(CollectionContentPosition.Observation(view: view, includesAnchor: false))
        #expect(position.followsEnd)

        let viewSize = view.bounds.size
        // Non-scroll offset changes do not alter followsEnd.
        position.offsetDidChange(toOffsetY: maximumOffsetY - 100, viewSize: viewSize, isScroll: false)
        #expect(position.followsEnd)

        // User scroll up clears followsEnd immediately.
        position.offsetDidChange(toOffsetY: maximumOffsetY - 100, viewSize: viewSize, isScroll: true)
        #expect(!position.followsEnd)

        // User scroll back to end restores followsEnd.
        position.offsetDidChange(toOffsetY: maximumOffsetY, viewSize: viewSize, isScroll: true)
        #expect(position.followsEnd)
    }
}
