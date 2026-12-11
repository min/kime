import Foundation
@testable import KimeData
@testable import KimeLayout
@testable import KimeLists
import KimeUITestSupport
import Testing
import UIKit

// New tests (no upstream counterpart): `CollectionNode(layoutDelegate:)` end to end with
// `CollectionGalleryLayoutDelegate` and `CollectionFlowLayoutDelegate`, hosted in a 320 × 480 window.
//
// Expected frames are worked out by hand from the geometry KimeData's `GalleryLayout` documents: a
// wrapping stack (horizontal when scrolling vertically, vertical when scrolling horizontally) with the
// interitem spacing between items in a line and the line spacing between lines, start-justified and
// start-aligned, inset by the section inset, laid out with the non-scrolling axis fixed to the
// viewport. `CollectionFlowLayoutDelegate` is the same wrapping horizontal stack without spacing over
// the measured cell nodes. All values are whole points, so pixel rounding does not change them.
// The collection view's automatic content inset adjustment is turned off so the viewport is the bounds.

/// One section of `itemCount` fixed-size cells.
@MainActor private final class CollectionLayoutTestDataSource: CollectionDataSource {
    let itemCount: Int
    let cellSize: CGSize

    init(itemCount: Int, cellSize: CGSize) {
        self.itemCount = itemCount
        self.cellSize = cellSize
    }

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        itemCount
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        let size = cellSize
        return { FixedSizeCellNode(size: size) }
    }
}

/// Hosts `node` in a 320 × 480 window and waits until its data is on screen.
@MainActor private func hostAndSettle(_ node: CollectionNode) -> UIWindow {
    node.collectionView.contentInsetAdjustmentBehavior = .never
    let (window, _) = hostInWindow(node)
    node.waitForUpdates()
    node.collectionView.layoutIfNeeded()
    return window
}

/// The frames of the visible cells by index path.
@MainActor private func visibleCellFrames(_ node: CollectionNode) -> [IndexPath: CGRect] {
    var frames: [IndexPath: CGRect] = [:]
    for indexPath in node.indexPathsForVisibleItems {
        frames[indexPath] = node.cell(indexPath: indexPath)?.frame
    }
    return frames
}

@Suite @MainActor struct CollectionLayoutTests {
    /// Vertical gallery: items 90 × 50, interitem 10, line 10, inset (5, 10, 5, 10) in a 320-wide
    /// viewport. The line has 300 points: 3 items take 90 + 10 + 90 + 10 + 90 = 290, a 4th would need
    /// 390, so 3 per row. Item (r, c) is at x = 10 + 100c, y = 5 + 60r; 10 items make rows of 3, 3, 3, 1.
    private func verticalGallery()
        -> (
            CollectionNode,
            CollectionGalleryLayoutDelegate,
            CollectionLayoutTestDataSource
        ) {
        let layoutDelegate = CollectionGalleryLayoutDelegate(scrollableDirections: .vertical)
        layoutDelegate.itemSizeProvider = { _ in CGSize(width: 90, height: 50) }
        layoutDelegate.minimumLineSpacingProvider = { _ in 10 }
        layoutDelegate.minimumInteritemSpacingProvider = { _ in 10 }
        layoutDelegate.sectionInsetProvider = { _ in UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10) }
        let dataSource = CollectionLayoutTestDataSource(itemCount: 10, cellSize: CGSize(width: 90, height: 50))
        let node = CollectionNode(layoutDelegate: layoutDelegate)
        node.dataSource = dataSource
        return (node, layoutDelegate, dataSource)
    }

    private func expectedVerticalGalleryFrame(_ item: Int) -> CGRect {
        let row = item / 3
        let column = item % 3
        return CGRect(x: 10 + 100 * CGFloat(column), y: 5 + 60 * CGFloat(row), width: 90, height: 50)
    }

    // new: vertical gallery layout places every visible cell on the hand-computed grid
    @Test func verticalGalleryPlacesVisibleCellsInRows() {
        let (node, layoutDelegate, dataSource) = verticalGallery()
        let window = hostAndSettle(node)

        #expect(node.collectionViewLayout is CollectionLayout)
        #expect(node.layoutDelegate === layoutDelegate)
        #expect(node.scrollableDirections == .vertical)

        // The whole content (240 points) fits in the 480-point viewport, so every item is visible.
        let frames = visibleCellFrames(node)
        #expect(frames.count == 10)
        #expect(node.visibleNodes.count == 10)
        for item in 0..<10 {
            #expect(frames[ip(0, item)] == expectedVerticalGalleryFrame(item), "item \(item)")
        }

        withExtendedLifetime((window, dataSource)) {}
    }

    // new: content size of a vertical gallery = viewport width × (insets + rows + line spacing)
    @Test func verticalGalleryContentSize() {
        let (node, _, dataSource) = verticalGallery()
        let window = hostAndSettle(node)

        // Width fixed to the viewport (320); height 5 + 4 × 50 + 3 × 10 + 5 = 240.
        let expected = CGSize(width: 320, height: 240)
        #expect(node.collectionViewLayout.collectionViewContentSize == expected)
        #expect(node.collectionView.contentSize == expected)

        withExtendedLifetime((window, dataSource)) {}
    }

    // new: CollectionLayout.layoutAttributesForElements(in:) returns only the items intersecting the rect
    @Test func galleryLayoutAttributesForElementsInRect() throws {
        let (node, _, dataSource) = verticalGallery()
        let window = hostAndSettle(node)
        let layout = try #require(node.collectionViewLayout as? CollectionLayout)

        // y 0..<60 holds the first row (y 5...55); the second row starts at y 65.
        let attributes = try #require(layout.layoutAttributesForElements(in: CGRect(
            x: 0,
            y: 0,
            width: 320,
            height: 60
        )))
        let frames = Dictionary(uniqueKeysWithValues: attributes.map { ($0.indexPath, $0.frame) })
        #expect(frames.count == 3)
        for item in 0..<3 {
            #expect(frames[ip(0, item)] == expectedVerticalGalleryFrame(item), "item \(item)")
        }
        #expect(attributes.allSatisfy { $0.representedElementCategory == .cell })

        // A rect covering the whole content returns every item.
        let all = try #require(layout.layoutAttributesForElements(in: CGRect(x: 0, y: 0, width: 320, height: 240)))
        #expect(all.count == 10)
        #expect(layout.layoutAttributesForItem(at: ip(0, 9))?.frame == expectedVerticalGalleryFrame(9))

        withExtendedLifetime((window, dataSource)) {}
    }

    // new: horizontal gallery wraps items into columns along the 480-point viewport height
    @Test func horizontalGalleryPlacesVisibleCellsInColumns() {
        // Items 100 × 100, interitem 10 (within a column), line 20 (between columns), no inset.
        // A column has 480 points: 4 items take 4 × 100 + 3 × 10 = 430, a 5th would need 540, so 4 per
        // column. Item (c, r) is at x = 120c, y = 110r; 6 items make columns of 4 and 2.
        let layoutDelegate = CollectionGalleryLayoutDelegate(scrollableDirections: .horizontal)
        layoutDelegate.itemSizeProvider = { _ in CGSize(width: 100, height: 100) }
        layoutDelegate.minimumLineSpacingProvider = { _ in 20 }
        layoutDelegate.minimumInteritemSpacingProvider = { _ in 10 }
        layoutDelegate.sectionInsetProvider = { _ in .zero }
        let dataSource = CollectionLayoutTestDataSource(itemCount: 6, cellSize: CGSize(width: 100, height: 100))
        let node = CollectionNode(layoutDelegate: layoutDelegate)
        node.dataSource = dataSource
        let window = hostAndSettle(node)

        #expect(node.scrollableDirections == .horizontal)
        let frames = visibleCellFrames(node)
        #expect(frames.count == 6)
        for item in 0..<6 {
            let expected = CGRect(x: 120 * CGFloat(item / 4), y: 110 * CGFloat(item % 4), width: 100, height: 100)
            #expect(frames[ip(0, item)] == expected, "item \(item)")
        }
        // Width 100 + 20 + 100 = 220; height fixed to the viewport (480).
        #expect(node.collectionViewLayout.collectionViewContentSize == CGSize(width: 220, height: 480))

        withExtendedLifetime((window, dataSource)) {}
    }

    // new: a gallery delegate without an item-size provider produces an empty layout
    @Test func galleryWithoutProviderHasEmptyLayout() {
        let layoutDelegate = CollectionGalleryLayoutDelegate(scrollableDirections: .vertical)
        let dataSource = CollectionLayoutTestDataSource(itemCount: 4, cellSize: CGSize(width: 50, height: 50))
        let node = CollectionNode(layoutDelegate: layoutDelegate)
        node.dataSource = dataSource
        let window = hostAndSettle(node)

        #expect(node.itemCount(section: 0) == 4)
        #expect(node.indexPathsForVisibleItems.isEmpty)
        #expect(node.collectionViewLayout.layoutAttributesForElements(in: CGRect(x: 0, y: 0, width: 320, height: 480))?
            .isEmpty ?? true)

        withExtendedLifetime((window, dataSource)) {}
    }

    // new: CollectionFlowLayoutDelegate wraps measured cell nodes into rows with no spacing
    @Test func flowLayoutDelegateWrapsCellsIntoRows() {
        // Cells 100 × 40 in a 320-wide viewport: 3 per row (300 ≤ 320 < 400). Item (r, c) is at
        // x = 100c, y = 40r; 7 items make rows of 3, 3, 1, so the content is 320 × 120.
        let dataSource = CollectionLayoutTestDataSource(itemCount: 7, cellSize: CGSize(width: 100, height: 40))
        let node = CollectionNode(layoutDelegate: CollectionFlowLayoutDelegate())
        node.dataSource = dataSource
        let window = hostAndSettle(node)

        #expect(node.scrollableDirections == .vertical)
        let frames = visibleCellFrames(node)
        #expect(frames.count == 7)
        for item in 0..<7 {
            let expected = CGRect(x: 100 * CGFloat(item % 3), y: 40 * CGFloat(item / 3), width: 100, height: 40)
            #expect(frames[ip(0, item)] == expected, "item \(item)")
        }
        #expect(node.collectionViewLayout.collectionViewContentSize == CGSize(width: 320, height: 120))

        withExtendedLifetime((window, dataSource)) {}
    }
}
