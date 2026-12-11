import Foundation
@testable import KimeData
@testable import KimeLayout
@testable import KimeLists
import KimeUITestSupport
import Testing
import UIKit

// Upstream: Tests/ASCollectionViewFlowLayoutInspectorTests.mm.
//
// Upstream created standalone `ASCollectionView`s with `-initWithFrame:collectionViewLayout:` and
// set `asyncDataSource` / `asyncDelegate`; views are created only by nodes here, so every test builds
// a `CollectionNode(frame:collectionViewLayout:)`, sets the node's data source and delegate, and
// reads the default inspector from `node.layoutInspector`.
//
// The OCMock data-source-and-delegate (`mockForProtocol:InspectorTestDataSourceDelegateProtocol`
// stubbing `collectionNode:constrainedSizeForItemAtIndexPath:`) becomes
// `InspectorTestDataSourceDelegateWithNodeConstrainedSize`.

/// Upstream `InspectorTestDataSource`: two empty sections.
@MainActor private final class InspectorTestDataSource: CollectionDataSource {
    func node(collection: CollectionNode, indexPath: IndexPath) -> CellNode? {
        CellNode()
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        { CellNode() }
    }

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        0
    }

    func sectionCount(collection: CollectionNode) -> Int {
        2
    }
}

/// Upstream's per-test setup: a collection node over `layout` with the data source and sizing
/// closures set, and its default layout inspector.
@MainActor private func makeInspectedCollection(
    frame: CGRect,
    layout: UICollectionViewFlowLayout,
    dataSource: (any CollectionDataSource)?,
    headerSizeRange: (@MainActor (Int) -> SizeRange?)? = nil,
    footerSizeRange: (@MainActor (Int) -> SizeRange?)? = nil
) -> (node: CollectionNode, collectionView: CollectionNodeView, inspector: CollectionViewFlowLayoutInspector?) {
    let node = CollectionNode(frame: frame, layout: layout)
    let collectionView = node.collectionView
    node.dataSource = dataSource
    node.headerSizeRange = headerSizeRange
    node.footerSizeRange = footerSizeRange
    return (node, collectionView, node.layoutInspector as? CollectionViewFlowLayoutInspector)
}

@Suite @MainActor struct CollectionViewFlowLayoutInspectorTests {
    private let header = UICollectionView.elementKindSectionHeader
    private let footer = UICollectionView.elementKindSectionFooter
    private static let fixedReferenceSizeRange: @MainActor (Int) -> SizeRange? = { _ in
        SizeRange(size: CGSize(width: 125.0, height: 125.0))
    }

    // MARK: supplementarySizeRange(collectionView:kind:indexPath:) — vertical, handler

    // upstream: ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAVerticalConstrainedSizeFromTheHeaderDelegateImplementation
    @Test func returnsAVerticalConstrainedSizeFromTheHeaderDelegateImplementation() throws {
        let dataSource = InspectorTestDataSource()
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical

        let (node, collectionView, inspector) = makeInspectedCollection(
            frame: CGRect(x: 0, y: 0, width: 100.0, height: 100.0),
            layout: layout,
            dataSource: dataSource,
            headerSizeRange: Self.fixedReferenceSizeRange
        )
        let size = try #require(inspector).supplementarySizeRange(
            collectionView: collectionView,
            kind: header,
            indexPath: ip(0, 0)
        )
        let sizeCompare = SizeRange(size: CGSize(width: collectionView.bounds.size.width, height: 125.0))

        #expect(
            size == sizeCompare,
            "should have a size constrained by the values returned in the delegate implementation"
        )

        node.dataSource = nil
        node.headerSizeRange = nil
        withExtendedLifetime(dataSource) {}
    }

    // upstream: ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAVerticalConstrainedSizeFromTheFooterDelegateImplementation
    @Test func returnsAVerticalConstrainedSizeFromTheFooterDelegateImplementation() throws {
        let dataSource = InspectorTestDataSource()
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical

        let (node, collectionView, inspector) = makeInspectedCollection(
            frame: CGRect(x: 0, y: 0, width: 100.0, height: 100.0),
            layout: layout,
            dataSource: dataSource,
            footerSizeRange: Self.fixedReferenceSizeRange
        )
        let size = try #require(inspector).supplementarySizeRange(
            collectionView: collectionView,
            kind: footer,
            indexPath: ip(0, 0)
        )
        let sizeCompare = SizeRange(size: CGSize(width: collectionView.bounds.size.width, height: 125.0))

        #expect(
            size == sizeCompare,
            "should have a size constrained by the values returned in the delegate implementation"
        )

        node.dataSource = nil
        node.footerSizeRange = nil
        withExtendedLifetime(dataSource) {}
    }

    // MARK: vertical, layout property

    // upstream: ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAVerticalConstrainedSizeFromTheHeaderProperty
    @Test func returnsAVerticalConstrainedSizeFromTheHeaderProperty() throws {
        let dataSource = InspectorTestDataSource()
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.headerReferenceSize = CGSize(width: 125.0, height: 125.0)

        let (node, collectionView, inspector) = makeInspectedCollection(
            frame: CGRect(x: 0, y: 0, width: 100.0, height: 100.0),
            layout: layout,
            dataSource: dataSource
        )
        let size = try #require(inspector).supplementarySizeRange(
            collectionView: collectionView,
            kind: header,
            indexPath: ip(0, 0)
        )
        let sizeCompare = SizeRange(size: CGSize(width: collectionView.bounds.size.width, height: 125.0))

        #expect(size == sizeCompare, "should have a size constrained by the size set on the layout")

        node.dataSource = nil
        withExtendedLifetime(dataSource) {}
    }

    // upstream: ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAVerticalConstrainedSizeFromTheFooterProperty
    @Test func returnsAVerticalConstrainedSizeFromTheFooterProperty() throws {
        let dataSource = InspectorTestDataSource()
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.footerReferenceSize = CGSize(width: 125.0, height: 125.0)

        let (node, collectionView, inspector) = makeInspectedCollection(
            frame: CGRect(x: 0, y: 0, width: 100.0, height: 100.0),
            layout: layout,
            dataSource: dataSource
        )
        let size = try #require(inspector).supplementarySizeRange(
            collectionView: collectionView,
            kind: footer,
            indexPath: ip(0, 0)
        )
        let sizeCompare = SizeRange(size: CGSize(width: collectionView.bounds.size.width, height: 125.0))

        #expect(size == sizeCompare, "should have a size constrained by the size set on the layout")

        node.dataSource = nil
        withExtendedLifetime(dataSource) {}
    }

    // MARK: horizontal, handler

    // upstream: ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAHorizontalConstrainedSizeFromTheHeaderDelegateImplementation
    @Test func returnsAHorizontalConstrainedSizeFromTheHeaderDelegateImplementation() throws {
        let dataSource = InspectorTestDataSource()
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal

        let (node, collectionView, inspector) = makeInspectedCollection(
            frame: CGRect(x: 0, y: 0, width: 100.0, height: 100.0),
            layout: layout,
            dataSource: dataSource,
            headerSizeRange: Self.fixedReferenceSizeRange
        )
        let size = try #require(inspector).supplementarySizeRange(
            collectionView: collectionView,
            kind: header,
            indexPath: ip(0, 0)
        )
        let sizeCompare = SizeRange(size: CGSize(width: 125.0, height: collectionView.bounds.size.height))

        #expect(
            size == sizeCompare,
            "should have a size constrained by the values returned in the delegate implementation"
        )

        node.dataSource = nil
        node.headerSizeRange = nil
        withExtendedLifetime(dataSource) {}
    }

    // upstream: ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAHorizontalConstrainedSizeFromTheFooterDelegateImplementation
    @Test func returnsAHorizontalConstrainedSizeFromTheFooterDelegateImplementation() throws {
        let dataSource = InspectorTestDataSource()
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal

        let (node, collectionView, inspector) = makeInspectedCollection(
            frame: CGRect(x: 0, y: 0, width: 100.0, height: 100.0),
            layout: layout,
            dataSource: dataSource,
            footerSizeRange: Self.fixedReferenceSizeRange
        )
        let size = try #require(inspector).supplementarySizeRange(
            collectionView: collectionView,
            kind: footer,
            indexPath: ip(0, 0)
        )
        let sizeCompare = SizeRange(size: CGSize(width: 125.0, height: collectionView.bounds.size.height))

        #expect(
            size == sizeCompare,
            "should have a size constrained by the values returned in the delegate implementation"
        )

        node.dataSource = nil
        node.footerSizeRange = nil
        withExtendedLifetime(dataSource) {}
    }

    // MARK: horizontal, layout property

    // upstream: ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAHorizontalConstrainedSizeFromTheHeaderProperty
    @Test func returnsAHorizontalConstrainedSizeFromTheHeaderProperty() throws {
        let dataSource = InspectorTestDataSource()
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.headerReferenceSize = CGSize(width: 125.0, height: 125.0)

        let (node, collectionView, inspector) = makeInspectedCollection(
            frame: CGRect(x: 0, y: 0, width: 100.0, height: 100.0),
            layout: layout,
            dataSource: dataSource
        )
        let size = try #require(inspector).supplementarySizeRange(
            collectionView: collectionView,
            kind: header,
            indexPath: ip(0, 0)
        )
        // Upstream compares against the bounds' width here (the bounds are square, so it equals the height).
        let sizeCompare = SizeRange(size: CGSize(width: 125.0, height: collectionView.bounds.size.width))

        #expect(size == sizeCompare, "should have a size constrained by the size set on the layout")

        node.dataSource = nil
        withExtendedLifetime(dataSource) {}
    }

    // upstream: ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAHorizontalConstrainedSizeFromTheFooterProperty
    @Test func returnsAHorizontalConstrainedSizeFromTheFooterProperty() throws {
        let dataSource = InspectorTestDataSource()
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.footerReferenceSize = CGSize(width: 125.0, height: 125.0)

        let (node, collectionView, inspector) = makeInspectedCollection(
            frame: CGRect(x: 0, y: 0, width: 100.0, height: 100.0),
            layout: layout,
            dataSource: dataSource
        )
        let size = try #require(inspector).supplementarySizeRange(
            collectionView: collectionView,
            kind: footer,
            indexPath: ip(0, 0)
        )
        let sizeCompare = SizeRange(size: CGSize(width: 125.0, height: collectionView.bounds.size.height))

        #expect(size == sizeCompare, "should have a size constrained by the size set on the layout")

        node.dataSource = nil
        withExtendedLifetime(dataSource) {}
    }

    // upstream: ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsZeroSizeWhenNoReferenceSizeIsImplemented
    @Test func returnsZeroSizeWhenNoReferenceSizeIsImplemented() throws {
        let dataSource = InspectorTestDataSource()
        let layout = UICollectionViewFlowLayout()

        let (node, collectionView, inspector) = makeInspectedCollection(
            frame: .zero,
            layout: layout,
            dataSource: dataSource,
            headerSizeRange: Self.fixedReferenceSizeRange
        )
        let size = try #require(inspector).supplementarySizeRange(
            collectionView: collectionView,
            kind: footer,
            indexPath: ip(0, 0)
        )
        let sizeCompare = SizeRange(min: .zero, max: .zero)

        #expect(size.min == sizeCompare.min && size.max == sizeCompare.max, "should have a zero size")

        node.dataSource = nil
        node.headerSizeRange = nil
        withExtendedLifetime(dataSource) {}
    }

    // MARK: supplementaryCount(collectionView:kind:section:)

    // upstream: ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsOneWhenAValidSizeIsImplementedOnTheDelegate
    @Test func returnsOneWhenAValidSizeIsImplementedOnTheDelegate() throws {
        let dataSource = InspectorTestDataSource()
        let layout = UICollectionViewFlowLayout()

        let (node, collectionView, inspector) = makeInspectedCollection(
            frame: .zero,
            layout: layout,
            dataSource: dataSource,
            headerSizeRange: Self.fixedReferenceSizeRange
        )
        let count = try #require(inspector).supplementaryCount(
            collectionView: collectionView,
            kind: header,
            section: 0
        )

        #expect(count == 1, "should have a header supplementary view")

        node.dataSource = nil
        node.headerSizeRange = nil
        withExtendedLifetime(dataSource) {}
    }

    // upstream: ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsOneWhenAValidSizeIsImplementedOnTheLayout
    @Test func returnsOneWhenAValidSizeIsImplementedOnTheLayout() throws {
        let dataSource = InspectorTestDataSource()
        let layout = UICollectionViewFlowLayout()
        layout.footerReferenceSize = CGSize(width: 125.0, height: 125.0)

        let (node, collectionView, inspector) = makeInspectedCollection(
            frame: .zero,
            layout: layout,
            dataSource: dataSource,
            headerSizeRange: Self.fixedReferenceSizeRange
        )
        let count = try #require(inspector).supplementaryCount(
            collectionView: collectionView,
            kind: footer,
            section: 0
        )

        #expect(count == 1, "should have a footer supplementary view")

        node.dataSource = nil
        node.headerSizeRange = nil
        withExtendedLifetime(dataSource) {}
    }

    // upstream: ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsNoneWhenNoReferenceSizeIsImplemented
    @Test func returnsNoneWhenNoReferenceSizeIsImplemented() throws {
        let dataSource = InspectorTestDataSource()
        let layout = UICollectionViewFlowLayout()

        let (node, collectionView, inspector) = makeInspectedCollection(
            frame: .zero,
            layout: layout,
            dataSource: dataSource,
            headerSizeRange: Self.fixedReferenceSizeRange
        )
        let count = try #require(inspector).supplementaryCount(
            collectionView: collectionView,
            kind: footer,
            section: 0
        )

        #expect(count == 0, "should not have a footer supplementary view")

        node.dataSource = nil
        node.headerSizeRange = nil
        withExtendedLifetime(dataSource) {}
    }

    // MARK: Node constrained size on the node handler, not the data source

    // Upstream asserted (XCTAssertThrows) when the *data source* implemented the 1.x
    // `constrainedSizeForNodeAtIndexPath` but the delegate did not. `CollectionDataSource` has no
    // constrained-size requirement, so that misconfiguration cannot be expressed: the first half checks
    // that the inspector falls back to the scroll-direction size range instead (upstream's return
    // value after the assertion), the second half (XCTAssertNoThrow) that it returns `itemSizeRange`.

    // upstream: ASCollectionViewFlowLayoutInspectorTests.testThatItThrowsIfNodeConstrainedSizeIsImplementedOnDataSourceButNotOnDelegateLayoutInspector
    @Test func usesTheDelegatesNodeConstrainedSizeNotTheDataSourcesLayoutInspector() {
        let layout = UICollectionViewFlowLayout()
        let node = CollectionNode(layout: layout)
        let collectionView = node.collectionView

        let dataSource = InspectorTestDataSource()
        let indexPath = ip(0, 0)
        node.dataSource = dataSource

        let inspector = CollectionViewLayoutInspector()
        node.layoutInspector = inspector

        let fallback = nodeConstrainedSize(
            scrollableDirections: collectionView.scrollableDirections,
            collectionViewSize: collectionView.bounds.size
        )
        #expect(inspector.itemSizeRange(collectionView: collectionView, indexPath: indexPath) == fallback)

        node.itemSizeRange = { _ in SizeRange(min: .zero, max: .zero) }
        #expect(inspector.itemSizeRange(collectionView: collectionView, indexPath: indexPath) == SizeRange(
            min: .zero,
            max: .zero
        ))

        withExtendedLifetime((dataSource, inspector)) {}
    }

    // upstream: ASCollectionViewFlowLayoutInspectorTests.testThatItThrowsIfNodeConstrainedSizeIsImplementedOnDataSourceButNotOnDelegateFlowLayoutInspector
    @Test func usesTheDelegatesNodeConstrainedSizeNotTheDataSourcesFlowLayoutInspector() throws {
        let layout = UICollectionViewFlowLayout()

        let node = CollectionNode(layout: layout)
        let collectionView = node.collectionView
        let dataSource = InspectorTestDataSource()
        let indexPath = ip(0, 0)

        node.dataSource = dataSource
        let inspector = try #require(node.layoutInspector as? CollectionViewFlowLayoutInspector)

        // The layout's item size is UIKit's default, so the fallback is the scroll-direction size range.
        let fallback = nodeConstrainedSize(
            scrollableDirections: collectionView.scrollableDirections,
            collectionViewSize: collectionView.bounds.size
        )
        #expect(inspector.itemSizeRange(collectionView: collectionView, indexPath: indexPath) == fallback)

        node.itemSizeRange = { _ in SizeRange(min: .zero, max: .zero) }
        #expect(inspector.itemSizeRange(collectionView: collectionView, indexPath: indexPath) == SizeRange(
            min: .zero,
            max: .zero
        ))

        withExtendedLifetime(dataSource) {}
    }
}
