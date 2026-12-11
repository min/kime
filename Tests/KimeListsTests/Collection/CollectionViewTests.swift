import Foundation
@testable import KimeCore
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLayout
@testable import KimeLists
import KimeUITestSupport
import Testing
import UIKit

// Upstream: Tests/ASCollectionViewTests.mm.
//
// Adaptations (see the ledger's "Test changes"):
// - Upstream edited and configured through the deprecated view API (`asyncDataSource`, edits and
//   tuning on `ASCollectionView`, `-[ASCollectionView initWithFrame:collectionViewLayout:]`). Here
//   every edit and configuration goes through `CollectionNode`; views are reached with
//   `collectionNode.collectionView`.
// - `XCTAssertThrows` on an invalid update becomes either the async `performBatchUpdates` form with
//   `#expect(throws: InvalidBatchUpdateError.self)` (upstream wrapped the edits in a batch) or a
//   recording `invalidUpdateHandler` (single edits). `XCTAssertNoThrow` likewise checks that the
//   handler was not called.
// - `ASTextCellNode` is replaced by `TestTextCellNode` (Support); `ASTextCellNodeWithSetSelectedCounter`
//   by `CollectionViewTestCellNode`.
// - The OCMock partial mock of the layout's `prepareLayout` becomes a flow-layout subclass with a hook;
//   the nice protocol mocks become hand-written data sources.
// - `-[ASCollectionNode valueForKeyPath:@"rangeController.currentRangeMode"]` (KVC) reads the
//   package `CollectionNodeView.rangeController.currentRangeMode`.
// - `XCTestExpectation`s become `runRunLoop(until:)` / `waitUntil` conditions.

/// The window / screen size the tests use (upstream used `UIScreen.mainScreen.bounds`).
private let testScreenBounds = CGRect(x: 0, y: 0, width: 320, height: 480)

/// Upstream `ASTextCellNodeWithSetSelectedCounter`: counts `isSelected` sets, layout-attribute
/// applications and preload-state entries.
private final class CollectionViewTestCellNode: TestTextCellNode {
    let setSelectedCounter = Counter()
    let applyLayoutAttributesCounter = Counter()
    let didEnterPreloadStateCounter = Counter()

    nonisolated override var isSelected: Bool {
        get { super.isSelected }
        set {
            super.isSelected = newValue
            setSelectedCounter.increment()
        }
    }

    override func apply(layoutAttributes: UICollectionViewLayoutAttributes) {
        // Upstream did not call super.
        applyLayoutAttributesCounter.increment()
    }

    override func didEnterPreload() {
        super.didEnterPreload()
        didEnterPreloadStateCounter.increment()
    }
}

/// Upstream `ASTestSectionContext`. Upstream also synthesized the `collectionView` back-reference but
/// no test reads it, so this conforms to `SectionContext` only.
private final class CollectionViewTestSectionContext: SectionContext {
    let sectionName: String? = nil
    let sectionIndex: Int
    let sectionGeneration: Int

    init(sectionIndex: Int, sectionGeneration: Int) {
        self.sectionIndex = sectionIndex
        self.sectionGeneration = sectionGeneration
    }
}

/// A main-actor box for state shared with escaping closures.
@MainActor private final class CollectionViewTestBox<Value> {
    var value: Value
    init(_ value: Value) {
        self.value = value
    }
}

/// Upstream `ASCollectionViewTestDelegate`: data source and UIKit flow-layout delegate with
/// `itemCounts[section]` items per section, text cells, a section context per section, 100x100
/// section headers (through `UICollectionViewDelegateFlowLayout`) and a batch-fetch hook that
/// cancels by default.
@MainActor private final class CollectionViewTestDelegate: NSObject, CollectionDataSource,
    UICollectionViewDelegateFlowLayout {
    var itemCounts: [Int]
    var sectionGeneration = 1
    /// Upstream `willBeginBatchFetch`. When nil the batch fetch is cancelled.
    var willBeginBatchFetch: (@MainActor (BatchContext) async throws -> Bool)?

    init(numberOfSections: Int, numberOfItemsInSection: Int) {
        itemCounts = Array(repeating: numberOfItemsInSection, count: numberOfSections)
        super.init()
    }

    /// Upstream implemented both `nodeForItemAtIndexPath:` and `nodeBlockForItemAtIndexPath:`; the
    /// block wins, so only the block is translated.
    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        { CollectionViewTestCellNode(text: "\(indexPath)") }
    }

    func sectionCount(collection: CollectionNode) -> Int {
        itemCounts.count
    }

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        itemCounts[section]
    }

    func sectionContext(collection: CollectionNode, section: Int) -> (any SectionContext)? {
        CollectionViewTestSectionContext(sectionIndex: section, sectionGeneration: sectionGeneration)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        referenceSizeForHeaderInSection section: Int
    ) -> CGSize {
        CGSize(width: 100, height: 100)
    }

    func supplementaryNode(
        collection: CollectionNode,
        kind: String,
        indexPath: IndexPath
    ) -> CellNode? {
        CollectionViewTestCellNode()
    }
}

/// Upstream `ASCollectionViewTestController`: a view controller (`ListHostViewController`) showing a
/// collection node with a flow layout, a 10x10 `CollectionViewTestDelegate` and registered section headers.
@MainActor private final class CollectionViewTestController {
    let asyncDelegate: CollectionViewTestDelegate
    let collectionNode: CollectionNode
    let collectionView: CollectionNodeView
    let viewController: ListHostViewController

    init(layout: UICollectionViewLayout = UICollectionViewFlowLayout()) {
        // Populate these immediately so that they're not unexpectedly nil during tests.
        asyncDelegate = CollectionViewTestDelegate(numberOfSections: 10, numberOfItemsInSection: 10)
        collectionNode = CollectionNode(frame: testScreenBounds, layout: layout)
        viewController = ListHostViewController(node: collectionNode)
        viewController.loadViewIfNeeded()
        viewController.view.frame = testScreenBounds
        collectionView = collectionNode.collectionView
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionNode.dataSource = asyncDelegate
        collectionNode.uiKitDelegate = asyncDelegate
        collectionNode.onFetchBatch = { [weak delegate = asyncDelegate] context in
            guard let willBeginBatchFetch = delegate?.willBeginBatchFetch else {
                throw CancellationError()
            }
            return try await willBeginBatchFetch(context)
        }

        collectionNode.register(supplementaryKind: UICollectionView.elementKindSectionHeader)
    }
}

/// Upstream's nice `ASCollectionDataSource` mock in
/// `testThatDisappearingSupplementariesWithLayerBackedNodesDontFailAssert`: one empty section whose
/// header is a cell node with a layer-backed subnode, sized 100x100 by the flow-layout delegate.
@MainActor private final class LayerBackedSupplementaryDataSource: NSObject, CollectionDataSource,
    UICollectionViewDelegateFlowLayout {
    private(set) var keepaliveNodes: [CellNode] = []
    private var nodeIndex = 0

    func sectionCount(collection: CollectionNode) -> Int {
        1
    }

    func supplementaryNode(
        collection: CollectionNode,
        kind: String,
        indexPath: IndexPath
    ) -> CellNode? {
        guard kind == UICollectionView.elementKindSectionHeader else { return nil }
        let suppNode = CellNode()
        let thisNodeIndex = nodeIndex
        nodeIndex += 1
        suppNode.debugName = "Cell #\(thisNodeIndex)"
        keepaliveNodes.append(suppNode)

        let layerBacked = Node()
        layerBacked.isLayerBacked = true
        layerBacked.debugName = "Subnode #\(thisNodeIndex)"
        suppNode.add(subnode: layerBacked)
        return suppNode
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        referenceSizeForHeaderInSection section: Int
    ) -> CGSize {
        section == 0 ? CGSize(width: 100, height: 100) : .zero
    }
}

/// A data source implementing nothing (upstream's nice protocol mock).
@MainActor private final class EmptyCollectionDataSource: CollectionDataSource {}

/// Replaces upstream's `OCMPartialMock(cv.collectionViewLayout)` expecting `prepareLayout`: runs
/// `onNextPrepareLayout` once, before the real `prepare()`.
private final class PrepareLayoutObservingFlowLayout: UICollectionViewFlowLayout {
    var onNextPrepareLayout: (() -> Void)?

    override func prepare() {
        if let hook = onNextPrepareLayout {
            onNextPrepareLayout = nil
            hook()
        }
        super.prepare()
    }
}

/// Counts `prepare(forCollectionViewUpdates:)` (driven by `performBatchUpdates`) and
/// `invalidateLayout()` calls so tests can verify whether a cell size change animated.
private final class RelayoutInvalidationObservingFlowLayout: UICollectionViewFlowLayout {
    var invalidateLayoutCount = 0
    var prepareForUpdatesCount = 0

    override func invalidateLayout() {
        invalidateLayoutCount += 1
        super.invalidateLayout()
    }

    override func prepare(forCollectionViewUpdates updateItems: [UICollectionViewUpdateItem]) {
        prepareForUpdatesCount += 1
        super.prepare(forCollectionViewUpdates: updateItems)
    }
}

@Suite @MainActor struct CollectionViewTests {
    // MARK: Helpers

    /// Upstream `updateValidationTestPrologue`: a test controller in a key window, fully loaded.
    private func makeUpdateValidationFixture(layout: UICollectionViewLayout = UICollectionViewFlowLayout())
        -> (CollectionViewTestController, UIWindow) {
        let testController = CollectionViewTestController(layout: layout)
        let window = makeTestWindow(frame: testScreenBounds)
        window.makeKeyAndVisible()
        window.rootViewController = testController.viewController

        testController.collectionNode.reloadData(completion: nil)
        testController.collectionNode.waitForUpdates()
        testController.collectionView.layoutIfNeeded()
        return (testController, window)
    }

    /// Installs a handler recording invalid batch updates instead of trapping.
    private func recordInvalidUpdates(of collectionNode: CollectionNode)
        -> CollectionViewTestBox<[InvalidBatchUpdateError]> {
        let errors = CollectionViewTestBox<[InvalidBatchUpdateError]>([])
        collectionNode.invalidUpdateHandler = { errors.value.append($0) }
        return errors
    }

    // MARK: Configuration

    // upstream: ASCollectionViewTests.testDataSourceImplementsNecessaryMethods
    /// Upstream asserted that an object not conforming to the data source protocol is rejected and a
    /// mock implementing nothing optional is accepted. The first half is now enforced by the type
    /// system; the second half: a data source using every default can be set.
    @Test func dataSourceImplementsNecessaryMethods() {
        let collectionNode = CollectionNode(layout: UICollectionViewFlowLayout())
        _ = collectionNode.collectionView

        let dataSource = EmptyCollectionDataSource()
        collectionNode.dataSource = dataSource
        #expect(collectionNode.dataSource === dataSource)
    }

    // upstream: ASCollectionViewTests.testThatItSetsALayoutInspectorForFlowLayouts
    @Test func thatItSetsALayoutInspectorForFlowLayouts() {
        let collectionNode = CollectionNode(frame: .zero, layout: UICollectionViewFlowLayout())
        _ = collectionNode.collectionView
        #expect(collectionNode.layoutInspector != nil, "should automatically set a layout delegate for flow layouts")
        #expect(
            collectionNode.layoutInspector is CollectionViewFlowLayoutInspector,
            "should have a flow layout inspector by default"
        )
    }

    // upstream: ASCollectionViewTests.testThatADefaultLayoutInspectorIsProvidedForCustomLayouts
    @Test func thatADefaultLayoutInspectorIsProvidedForCustomLayouts() {
        let collectionNode = CollectionNode(frame: .zero, layout: UICollectionViewLayout())
        _ = collectionNode.collectionView
        #expect(collectionNode.layoutInspector != nil, "should automatically set a layout delegate for flow layouts")
        #expect(
            collectionNode.layoutInspector is CollectionViewLayoutInspector,
            "should have a default layout inspector by default"
        )
    }

    // upstream: ASCollectionViewTests.testThatRegisteringASupplementaryNodeStoresItForIntrospection
    @Test func thatRegisteringASupplementaryNodeStoresItForIntrospection() {
        let collectionNode = CollectionNode(frame: .zero, layout: UICollectionViewFlowLayout())
        let collectionView = collectionNode.collectionView
        collectionNode.register(supplementaryKind: UICollectionView.elementKindSectionHeader)
        let kinds = collectionView.dataController(
            collectionView.dataController,
            supplementaryNodeKindsIn: IndexSet(integer: 0)
        )
        #expect(kinds == [UICollectionView.elementKindSectionHeader])
    }

    // upstream: ASCollectionViewTests.testReloadIfNeeded
    @Test func reloadIfNeeded() {
        var testController = CollectionViewTestController()
        var del = testController.asyncDelegate
        var cn = testController.collectionNode

        func reset() {
            testController = CollectionViewTestController()
            del = testController.asyncDelegate
            cn = testController.collectionNode
        }

        // Check if the number of sections matches the data source
        #expect(cn.sectionCount == del.itemCounts.count, "Section count doesn't match the data source")

        // Reset everything and then check if numberOfItemsInSection matches the data source
        reset()
        #expect(
            cn.itemCount(section: 0) == del.itemCounts[0],
            "Number of items in Section doesn't match the data source"
        )

        // Reset and check if we can get the node corresponding to a specific indexPath
        reset()
        let indexPath = IndexPath(item: 0, section: 0)
        let node = cn.node(indexPath: indexPath) as? CollectionViewTestCellNode
        #expect(node?.text == "\(indexPath)", "Node's text should match the initial text it was created with")
    }

    // upstream: ASCollectionViewTests.testSelection
    @Test func selection() throws {
        let testController = CollectionViewTestController()
        let window = makeTestWindow(frame: testScreenBounds)
        window.rootViewController = testController.viewController
        window.makeKeyAndVisible()
        defer { withExtendedLifetime(window) {} }

        testController.collectionNode.reloadData(completion: nil)
        testController.collectionNode.waitForUpdates()
        testController.collectionView.layoutIfNeeded()

        let collectionView = testController.collectionView
        let collectionNode = testController.collectionNode
        func selectedItems() -> [IndexPath] {
            collectionView.indexPathsForSelectedItems ?? []
        }

        let indexPath = IndexPath(item: 0, section: 0)
        let node = try #require(collectionView.node(indexPath: indexPath) as? CollectionViewTestCellNode)

        var setSelectedCount = 0
        // selecting node should select cell
        node.isSelected = true
        setSelectedCount += 1
        #expect(selectedItems().contains(indexPath), "Selecting node should update cell selection.")

        // deselecting node should deselect cell
        node.isSelected = false
        setSelectedCount += 1
        #expect(selectedItems().isEmpty, "Deselecting node should update cell selection.")

        // selecting cell via collectionNode should select node
        setSelectedCount += 1
        collectionNode.select(item: indexPath, animated: false, position: [])
        #expect(node.isSelected == true, "Selecting cell should update node selection.")

        // deselecting cell via collectionNode should deselect node
        setSelectedCount += 1
        collectionNode.deselect(item: indexPath, animated: false)
        #expect(node.isSelected == false, "Deselecting cell should update node selection.")

        // select the cell again, scroll down and back up, and check that the state persisted
        collectionNode.select(item: indexPath, animated: false, position: [])
        setSelectedCount += 1
        #expect(node.isSelected == true, "Selecting cell should update node selection.")

        collectionNode.allowsMultipleSelection = true

        let indexPath2 = IndexPath(item: 1, section: 0)
        let node2 = try #require(collectionView.node(indexPath: indexPath2))

        // selecting cell via collectionNode should select node
        collectionNode.select(item: indexPath2, animated: false, position: [])
        #expect(node2.isSelected == true, "Selecting cell should update node selection.")

        #expect(
            selectedItems().contains(indexPath) && selectedItems().contains(indexPath2),
            "Selecting multiple cells should result in those cells being in the array of selectedItems."
        )

        // deselecting node should deselect cell
        node.isSelected = false
        setSelectedCount += 1
        #expect(
            !selectedItems().contains(indexPath) && selectedItems().contains(indexPath2),
            "Deselecting node should update array of selectedItems."
        )

        node.isSelected = true
        setSelectedCount += 1
        #expect(selectedItems().contains(indexPath), "Selecting node should update cell selection.")

        node2.isSelected = false
        #expect(
            selectedItems().contains(indexPath) && !selectedItems().contains(indexPath2),
            "Deselecting node should update array of selectedItems."
        )

        // reload cell (prepareForReuse is called) & check that selected state is preserved
        collectionView.contentOffset = CGPoint(x: 0, y: collectionView.bounds.size.height)
        collectionView.layoutIfNeeded()
        collectionView.contentOffset = .zero
        collectionView.layoutIfNeeded()
        #expect(node.isSelected == true, "Reloaded cell should preserve state.")

        // deselecting cell should deselect node
        let cell = try #require(collectionView.cellForItem(at: indexPath))
        cell.isSelected = false
        #expect(node.isSelected == false, "Deselecting cell should update node selection.")

        // check setSelected not called extra times
        #expect(
            node.setSelectedCounter.count == setSelectedCount + 1,
            "isSelected should not be set on the node multiple times."
        )
    }

    // upstream: ASCollectionViewTests.testTuningParametersWithExplicitRangeMode
    @Test func tuningParametersWithExplicitRangeMode() {
        let collectionNode = CollectionNode(layout: UICollectionViewFlowLayout())

        let minimumRenderParams = RangeTuningParameters(leadingBufferScreenfuls: 0.1, trailingBufferScreenfuls: 0.1)
        let minimumPreloadParams = RangeTuningParameters(leadingBufferScreenfuls: 0.1, trailingBufferScreenfuls: 0.1)
        let fullRenderParams = RangeTuningParameters(leadingBufferScreenfuls: 0.5, trailingBufferScreenfuls: 0.5)
        let fullPreloadParams = RangeTuningParameters(leadingBufferScreenfuls: 1, trailingBufferScreenfuls: 0.5)

        collectionNode.set(tuning: minimumRenderParams, mode: .minimum, type: .display)
        collectionNode.set(tuning: minimumPreloadParams, mode: .minimum, type: .preload)
        collectionNode.set(tuning: fullRenderParams, mode: .full, type: .display)
        collectionNode.set(tuning: fullPreloadParams, mode: .full, type: .preload)

        #expect(collectionNode.tuning(mode: .minimum, type: .display) == minimumRenderParams)
        #expect(collectionNode.tuning(mode: .minimum, type: .preload) == minimumPreloadParams)
        #expect(collectionNode.tuning(mode: .full, type: .display) == fullRenderParams)
        #expect(collectionNode.tuning(mode: .full, type: .preload) == fullPreloadParams)
    }

    // upstream: ASCollectionViewTests.testTuningParameters
    /// Upstream tuned the view (deprecated); the node API is the only tuning surface.
    @Test func tuningParameters() {
        let collectionNode = CollectionNode(frame: .zero, layout: UICollectionViewFlowLayout())
        _ = collectionNode.collectionView

        let renderParams = RangeTuningParameters(leadingBufferScreenfuls: 1.2, trailingBufferScreenfuls: 3.2)
        let preloadParams = RangeTuningParameters(leadingBufferScreenfuls: 4.3, trailingBufferScreenfuls: 2.3)

        collectionNode.set(tuning: renderParams, type: .display)
        collectionNode.set(tuning: preloadParams, type: .preload)

        #expect(collectionNode.tuning(type: .display) == renderParams)
        #expect(collectionNode.tuning(type: .preload) == preloadParams)
    }

    // upstream: ASCollectionViewTests.testThatCollectionNodeCanHandleNilRangeController
    /// https://github.com/TextureGroup/Texture/issues/1094: interface-state changes on a node whose
    /// view (and so range controller) is not loaded must not crash.
    @Test func thatCollectionNodeCanHandleNilRangeController() {
        let collectionNode = CollectionNode(layout: UICollectionViewFlowLayout())
        collectionNode.recursivelySetInterfaceState(.display)
        collectionNode.hierarchyState = .rangeManaged
        collectionNode.recursivelySetInterfaceState([])
        waitForCATransactionQueue()
    }

    // upstream: ASCollectionViewTests.testThatCollectionNodeConformsToExpectedProtocols
    /// Upstream guarded against the ObjC runtime not reporting category conformances; here the
    /// conformance to the range-mode protocol is checked dynamically.
    @Test func thatCollectionNodeConformsToExpectedProtocols() {
        let node: AnyObject = CollectionNode(frame: .zero, layout: UICollectionViewFlowLayout())
        #expect(node is any RangeModeUpdating)
    }

    // upstream: ASCollectionViewTests.testInvertedCollectionViewHitTest
    /// Hit tests are correct when the collection node is inverted.
    @Test func invertedCollectionViewHitTest() throws {
        let testController = CollectionViewTestController()
        let window = makeTestWindow(frame: testScreenBounds)
        window.rootViewController = testController.viewController
        window.makeKeyAndVisible()
        defer { withExtendedLifetime(window) {} }

        testController.collectionNode.inverted = true
        testController.collectionNode.reloadData(completion: nil)
        testController.collectionNode.waitForUpdates()
        testController.collectionView.layoutIfNeeded()

        let indexPath = IndexPath(item: 0, section: 0)
        let cell = try #require(testController.collectionView.cellForItem(at: indexPath))
        let node = try #require(testController.collectionNode.node(indexPath: indexPath))

        let testPointInCollectionView = CGPoint(x: cell.frame.midX, y: cell.frame.midY)
        let hitTestView = testController.collectionView.hitTest(testPointInCollectionView, with: nil)

        #expect(hitTestView === node.view, "Expected node's view to be the result of the hit test.")
    }

    // MARK: Update validations

    // upstream: ASCollectionViewTests.testThatSubmittingAValidInsertDoesNotThrowAnException
    @Test func thatSubmittingAValidInsertDoesNotThrowAnException() {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let del = testController.asyncDelegate
        let cn = testController.collectionNode
        let errors = recordInvalidUpdates(of: cn)
        let sectionCount = del.itemCounts.count

        del.itemCounts[sectionCount - 1] += 1
        cn.insert(items: [IndexPath(item: 0, section: sectionCount - 1)])
        cn.waitForUpdates()
        #expect(errors.value.isEmpty)
    }

    // upstream: ASCollectionViewTests.testThatSubmittingAValidReloadDoesNotThrowAnException
    @Test func thatSubmittingAValidReloadDoesNotThrowAnException() {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let del = testController.asyncDelegate
        let cn = testController.collectionNode
        let errors = recordInvalidUpdates(of: cn)
        let sectionCount = del.itemCounts.count

        cn.reload(items: [IndexPath(item: 0, section: sectionCount - 1)])
        cn.waitForUpdates()
        #expect(errors.value.isEmpty)
    }

    // upstream: ASCollectionViewTests.testThatSubmittingAnInvalidInsertThrowsAnException
    @Test func thatSubmittingAnInvalidInsertThrowsAnException() {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let del = testController.asyncDelegate
        let cn = testController.collectionNode
        let errors = recordInvalidUpdates(of: cn)
        let sectionCount = del.itemCounts.count

        cn.insert(items: [IndexPath(item: 0, section: sectionCount + 1)])
        cn.waitForUpdates()
        #expect(errors.value.count == 1)
    }

    // upstream: ASCollectionViewTests.testThatSubmittingAnInvalidDeleteThrowsAnException
    @Test func thatSubmittingAnInvalidDeleteThrowsAnException() {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let del = testController.asyncDelegate
        let cn = testController.collectionNode
        let errors = recordInvalidUpdates(of: cn)
        let sectionCount = del.itemCounts.count

        cn.delete(items: [IndexPath(item: 0, section: sectionCount + 1)])
        cn.waitForUpdates()
        #expect(errors.value.count == 1)
    }

    // upstream: ASCollectionViewTests.testThatDeletingAndReloadingTheSameItemThrowsAnException
    @Test func thatDeletingAndReloadingTheSameItemThrowsAnException() async {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let cn = testController.collectionNode

        await #expect(throws: InvalidBatchUpdateError.self) {
            try await cn.performBatchUpdates {
                let indexPaths = [IndexPath(item: 0, section: 0)]
                cn.delete(items: indexPaths)
                cn.reload(items: indexPaths)
            }
        }
    }

    // upstream: ASCollectionViewTests.testThatHavingAnIncorrectSectionCountThrowsAnException
    @Test func thatHavingAnIncorrectSectionCountThrowsAnException() {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let cn = testController.collectionNode
        let errors = recordInvalidUpdates(of: cn)

        cn.delete(sections: IndexSet(integer: 0))
        cn.waitForUpdates()
        #expect(errors.value.count == 1)
    }

    // upstream: ASCollectionViewTests.testThatHavingAnIncorrectItemCountThrowsAnException
    @Test func thatHavingAnIncorrectItemCountThrowsAnException() {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let cn = testController.collectionNode
        let errors = recordInvalidUpdates(of: cn)

        cn.delete(items: [IndexPath(item: 0, section: 0)])
        cn.waitForUpdates()
        #expect(errors.value.count == 1)
    }

    // upstream: ASCollectionViewTests.testThatHavingAnIncorrectItemCountWithNoUpdatesThrowsAnException
    @Test func thatHavingAnIncorrectItemCountWithNoUpdatesThrowsAnException() async {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let del = testController.asyncDelegate
        let cn = testController.collectionNode

        await #expect(throws: InvalidBatchUpdateError.self) {
            try await cn.performBatchUpdates {
                del.itemCounts[0] += 1
            }
        }
    }

    // upstream: ASCollectionViewTests.testThatInsertingAnInvalidSectionThrowsAnException
    @Test func thatInsertingAnInvalidSectionThrowsAnException() async {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let del = testController.asyncDelegate
        let cn = testController.collectionNode
        let sectionCount = del.itemCounts.count

        del.itemCounts.append(10)
        await #expect(throws: InvalidBatchUpdateError.self) {
            try await cn.performBatchUpdates {
                cn.insert(sections: IndexSet(integer: sectionCount + 1))
            }
        }
    }

    // upstream: ASCollectionViewTests.testThatDeletingAndReloadingASectionThrowsAnException
    @Test func thatDeletingAndReloadingASectionThrowsAnException() async {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let del = testController.asyncDelegate
        let cn = testController.collectionNode
        let sectionCount = del.itemCounts.count

        del.itemCounts.removeLast()
        await #expect(throws: InvalidBatchUpdateError.self) {
            try await cn.performBatchUpdates {
                let sections = IndexSet(integer: sectionCount - 1)
                cn.reload(sections: sections)
                cn.delete(sections: sections)
            }
        }
    }

    // MARK: Ranges and cell state

    // upstream: ASCollectionViewTests.testItemsInsertedIntoThePreloadRangeGetPreloaded
    @Test func itemsInsertedIntoThePreloadRangeGetPreloaded() async throws {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let cv = testController.collectionView
        let cn = testController.collectionNode
        let del = testController.asyncDelegate

        var minimumPreloadParams = RangeTuningParameters(leadingBufferScreenfuls: 1, trailingBufferScreenfuls: 1)
        cn.set(tuning: minimumPreloadParams, mode: .minimum, type: .preload)
        cn.update(rangeMode: .minimum)

        // Upstream took `indexPathsForVisibleItems.lastObject`; UIKit does not order that array, so
        // the last visible item is its maximum.
        let lastVisibleIndex = try #require(cv.indexPathsForVisibleItems.max())

        let itemCount = del.itemCounts[lastVisibleIndex.section]
        let isLastItemInSection = lastVisibleIndex.item == itemCount - 1
        let nextItemSection = isLastItemInSection ? lastVisibleIndex.section + 1 : lastVisibleIndex.section
        let nextItemRow = isLastItemInSection ? 0 : lastVisibleIndex.item + 1

        try #require(
            del.itemCounts.count > nextItemSection,
            "There is no items after the last visible item. Update the section/row counts so that there is one for this test to work properly."
        )
        try #require(
            del.itemCounts[nextItemSection] > nextItemRow,
            "There is no items after the last visible item. Update the section/row counts so that there is one for this test to work properly."
        )

        let nextItemIndexPath = IndexPath(item: nextItemRow, section: nextItemSection)
        var nodeBeforeUpdate = cv.node(indexPath: nextItemIndexPath) as? CollectionViewTestCellNode

        // Batch update with no changes; tuning params set to 1 screenful.
        try await cn.performBatchUpdates {}
        var nodeAfterUpdate = cv.node(indexPath: nextItemIndexPath) as? CollectionViewTestCellNode

        #expect(nodeBeforeUpdate != nil)
        #expect(nodeBeforeUpdate === nodeAfterUpdate, "Node should not have changed since no updates were made.")
        #expect(nodeAfterUpdate?.didEnterPreloadStateCounter.count == 1, "Node should have been preloaded.")

        // Batch update with changes; tuning params set to 1 screenful.
        try await cn.performBatchUpdates {
            let indexPaths = [nextItemIndexPath]
            cn.delete(items: indexPaths)
            cn.insert(items: indexPaths)
        }
        nodeAfterUpdate = cv.node(indexPath: nextItemIndexPath) as? CollectionViewTestCellNode

        #expect(nodeBeforeUpdate !== nodeAfterUpdate, "Node should have changed after updating.")
        #expect(nodeAfterUpdate?.didEnterPreloadStateCounter.count == 1, "New node should have been preloaded.")

        minimumPreloadParams = RangeTuningParameters(leadingBufferScreenfuls: 0, trailingBufferScreenfuls: 0)
        cn.set(tuning: minimumPreloadParams, mode: .minimum, type: .preload)
        cn.update(rangeMode: .minimum)

        // Batch update with changes; tuning params set to 0 screenfuls.
        nodeBeforeUpdate = nodeAfterUpdate
        try await cn.performBatchUpdates {
            let indexPaths = [nextItemIndexPath]
            cn.delete(items: indexPaths)
            cn.insert(items: indexPaths)
        }
        let nodeAfterUpdateZeroScreenfuls = cv.node(indexPath: nextItemIndexPath) as? CollectionViewTestCellNode

        #expect(nodeBeforeUpdate !== nodeAfterUpdateZeroScreenfuls, "Node should have changed after updating.")
        #expect(
            nodeAfterUpdateZeroScreenfuls?.didEnterPreloadStateCounter.count == 0,
            "New node should NOT have been preloaded."
        )
    }

    // upstream: ASCollectionViewTests.testCellNodeLayoutAttributes
    @Test func cellNodeLayoutAttributes() throws {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let cv = testController.collectionView
        let cn = testController.collectionNode

        let nodeBatch1 = cn.visibleNodes.compactMap { $0 as? CollectionViewTestCellNode }
        let nodeBatch1IDs = Set(nodeBatch1.map(ObjectIdentifier.init))
        #expect(nodeBatch1.count > 0)
        #expect(nodeBatch1.count == cn.visibleNodes.count)

        let visibleLayoutAttributesBatch1 = cv.collectionViewLayout.layoutAttributesForElements(in: cv.bounds) ?? []
        #expect(visibleLayoutAttributesBatch1.count > 0)

        func supplementaryNodes(for attributes: [UICollectionViewLayoutAttributes]) -> [CollectionViewTestCellNode?] {
            attributes
                .filter { $0.representedElementCategory == .supplementaryView }
                .map {
                    cv
                        .supplementaryNode(
                            kind: $0.representedElementKind ?? "",
                            indexPath: $0.indexPath
                        ) as? CollectionViewTestCellNode
                }
        }

        // Expect all visible nodes get 1 applyLayoutAttributes and have a non-nil value.
        for node in nodeBatch1 {
            #expect(
                node.applyLayoutAttributesCounter.count == 1,
                "Expected applyLayoutAttributes to be called exactly once for visible nodes."
            )
            #expect(node.layoutAttributes != nil, "Expected layoutAttributes to be non-nil for visible cell node.")
        }

        for node in supplementaryNodes(for: visibleLayoutAttributesBatch1) {
            #expect(
                node?.applyLayoutAttributesCounter.count == 1,
                "Expected applyLayoutAttributes to be called exactly once for visible supplementary nodes."
            )
            #expect(
                node?.layoutAttributes != nil,
                "Expected layoutAttributes to be non-nil for visible supplementary node."
            )
        }

        // Scroll to next batch of items. Upstream used `IndexPath(item: nodeBatch1.count, section: 0)`,
        // which relied on fewer than 10 `ASTextCellNode`s fitting on screen; the shorter
        // `TestTextCellNode`s fill all 10 items of section 0, so take the item after the last visible one.
        let lastVisibleIP = try #require(cv.indexPathsForVisibleItems.max())
        let nextIP = lastVisibleIP.item + 1 < cv.numberOfItems(inSection: lastVisibleIP.section)
            ? IndexPath(item: lastVisibleIP.item + 1, section: lastVisibleIP.section)
            : IndexPath(item: 0, section: lastVisibleIP.section + 1)
        cv.scrollToItem(at: nextIP, at: .top, animated: false)
        cv.layoutIfNeeded()

        // Ensure we scrolled far enough that all the old ones are offscreen.
        let nodeBatch2IDs = Set(cn.visibleNodes.map(ObjectIdentifier.init))
        #expect(
            nodeBatch1IDs.isDisjoint(with: nodeBatch2IDs),
            "Expected to scroll far away enough that all nodes are replaced."
        )

        // Now the nodes are no longer visible, expect their layout attributes are nil but not another
        // applyLayoutAttributes call.
        for node in nodeBatch1 {
            #expect(
                node.applyLayoutAttributesCounter.count == 1,
                "Expected applyLayoutAttributes to be called exactly once for visible nodes, even after node is removed."
            )
            #expect(node.layoutAttributes == nil, "Expected layoutAttributes to be nil for removed cell node.")
        }

        for node in supplementaryNodes(for: visibleLayoutAttributesBatch1) {
            #expect(
                node?.applyLayoutAttributesCounter.count == 1,
                "Expected applyLayoutAttributes to be called exactly once for visible supplementary nodes, even after node is removed."
            )
            #expect(
                node?.layoutAttributes == nil,
                "Expected layoutAttributes to be nil for removed supplementary node."
            )
        }
    }

    // upstream: ASCollectionViewTests.testCellNodeIndexPathConsistency
    @Test func cellNodeIndexPathConsistency() throws {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let del = testController.asyncDelegate
        let cn = testController.collectionNode

        // Test with a visible cell
        var indexPath = IndexPath(item: 2, section: 0)
        var cell = try #require(cn.node(indexPath: indexPath))

        // Check if cell's indexPath corresponds to the indexPath being tested
        #expect(
            cell.indexPath?.section == indexPath.section && cell.indexPath?.item == indexPath.item,
            "Expected the cell's indexPath to be the same as the indexPath being tested."
        )

        // Remove an item prior to the cell's indexPath from the same section and check for indexPath consistency
        del.itemCounts[indexPath.section] -= 1
        cn.delete(items: [IndexPath(item: 0, section: indexPath.section)])
        #expect(
            cell.indexPath?.section == indexPath.section && cell.indexPath?.item == indexPath.item - 1,
            "Expected the cell's indexPath to be updated once a cell with a lower index is deleted."
        )

        // Remove the section that includes the indexPath and check if the cell's indexPath is now nil
        del.itemCounts.removeFirst()
        cn.delete(sections: IndexSet(integer: indexPath.section))
        #expect(
            cell.indexPath == nil,
            "Expected the cell's indexPath to be nil once the section that contains the node is deleted."
        )

        // Run the same tests but with a non-displayed cell
        indexPath = IndexPath(item: 2, section: del.itemCounts.count - 1)
        cell = try #require(cn.node(indexPath: indexPath))

        // Check if cell's indexPath corresponds to the indexPath being tested
        #expect(
            cell.indexPath?.section == indexPath.section && cell.indexPath?.item == indexPath.item,
            "Expected the cell's indexPath to be the same as the indexPath in question."
        )

        // Remove an item prior to the cell's indexPath from the same section and check for indexPath consistency
        del.itemCounts[indexPath.section] -= 1
        cn.delete(items: [IndexPath(item: 0, section: indexPath.section)])
        #expect(
            cell.indexPath?.section == indexPath.section && cell.indexPath?.item == indexPath.item - 1,
            "Expected the cell's indexPath to be updated once a cell with a lower index is deleted."
        )

        // Remove the section that includes the indexPath and check if the cell's indexPath is now nil
        del.itemCounts.removeLast()
        cn.delete(sections: IndexSet(integer: indexPath.section))
        #expect(
            cell.indexPath == nil,
            "Expected the cell's indexPath to be nil once the section that contains the node is deleted."
        )
    }

    // upstream: ASCollectionViewTests.testThatDisappearingSupplementariesWithLayerBackedNodesDontFailAssert
    /// https://github.com/facebook/AsyncDisplayKit/issues/2011: reloading twice, so the first headers
    /// (with layer-backed subnodes) disappear, must not fail an assertion.
    @Test func thatDisappearingSupplementariesWithLayerBackedNodesDontFailAssert() async {
        let window = makeTestWindow(frame: testScreenBounds)
        defer { withExtendedLifetime(window) {} }
        let layout = UICollectionViewFlowLayout()
        let cn = CollectionNode(frame: window.bounds, layout: layout)
        let cv = cn.collectionView

        // Upstream used a nice data-source mock and a separate nice delegate mock; one object plays both.
        let dataSource = LayerBackedSupplementaryDataSource()
        cn.dataSource = dataSource
        cn.uiKitDelegate = dataSource

        cn.register(supplementaryKind: UICollectionView.elementKindSectionHeader)
        window.addSubview(cv)

        window.makeKeyAndVisible()

        for _ in 0..<2 {
            // NOTE: reloadData and waitForUpdates are not sufficient here!!
            await cn.reloadData()
        }
        withExtendedLifetime(dataSource) {}
    }

    // upstream: ASCollectionViewTests.testThatNodeCalculatedSizesAreUpdatedBeforeFirstPrepareLayoutAfterRotation
    @Test func thatNodeCalculatedSizesAreUpdatedBeforeFirstPrepareLayoutAfterRotation() {
        let layout = PrepareLayoutObservingFlowLayout()
        let (testController, window) = makeUpdateValidationFixture(layout: layout)
        defer { withExtendedLifetime(window) {} }
        let cv = testController.collectionView
        let firstItem = IndexPath(item: 0, section: 0)

        let initialItemSize = cv.node(indexPath: firstItem)?.measuredSize ?? .zero
        let initialCVSize = cv.bounds.size

        // Capture the node size before the first call to prepareLayout after the frame change.
        var itemSizeAtFirstLayout: CGSize?
        var boundsSizeAtFirstLayout: CGSize?
        layout.onNextPrepareLayout = {
            itemSizeAtFirstLayout = cv.node(indexPath: firstItem)?.measuredSize ?? .zero
            boundsSizeAtFirstLayout = cv.bounds.size
        }

        // Rotate the device
        let controllerView = testController.viewController.view!
        controllerView.frame = CGRect(
            x: 0,
            y: 0,
            width: controllerView.frame.size.height,
            height: controllerView.frame.size.width
        )

        let finalItemSize = cv.node(indexPath: firstItem)?.measuredSize ?? .zero
        let finalCVSize = cv.bounds.size
        // Upstream `[collectionViewLayoutMock verify]`: prepareLayout was called.
        #expect(itemSizeAtFirstLayout != nil)
        #expect(initialItemSize != itemSizeAtFirstLayout)
        #expect(initialCVSize != boundsSizeAtFirstLayout)
        #expect(itemSizeAtFirstLayout == finalItemSize)
        #expect(boundsSizeAtFirstLayout == finalCVSize)
    }

    // upstream: ASCollectionViewTests.testThatNestedBatchCompletionsAreCalledInOrder
    /// Unlike UIKit (outer, inner0, inner1; see UICollectionViewTests), the node calls nested
    /// completions as (inner0, inner1, outer): the completion is enqueued when the batch ends, as with
    /// `UITableView`'s begin/end updates. Upstream accepted this deviation.
    @Test func thatNestedBatchCompletionsAreCalledInOrder() {
        let testController = CollectionViewTestController()
        let cn = testController.collectionNode

        let completions = CollectionViewTestBox<[String]>([])
        cn.performBatchUpdates(updates: {
            cn.performBatchUpdates(updates: {}, completion: { _ in completions.value.append("inner0") })
            cn.performBatchUpdates(updates: {}, completion: { _ in completions.value.append("inner1") })
        }, completion: { _ in completions.value.append("outer") })

        #expect(runRunLoop(until: { completions.value.count == 3 }, timeout: 5))
        #expect(completions.value == ["inner0", "inner1", "outer"], "Expected completion order to be correct")
    }

    // MARK: Section contexts

    // upstream: ASCollectionViewTests.testThatSectionContextsAreCorrectAfterTheInitialLayout
    @Test func thatSectionContextsAreCorrectAfterTheInitialLayout() {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let cn = testController.collectionNode
        let sectionCount = testController.asyncDelegate.itemCounts.count

        for section in 0..<sectionCount {
            let context = cn.sectionContext(section: section) as? CollectionViewTestSectionContext
            #expect(context != nil)
            #expect(context?.sectionGeneration == 1)
            #expect(context?.sectionIndex == section)
        }
    }

    // upstream: ASCollectionViewTests.testThatSectionContextsAreCorrectAfterSectionMove
    @Test func thatSectionContextsAreCorrectAfterSectionMove() {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let del = testController.asyncDelegate
        let cn = testController.collectionNode
        let sectionCount = del.itemCounts.count
        let originalSection = sectionCount - 1
        let toSection = 0

        del.sectionGeneration += 1
        cn.move(section: originalSection, destination: toSection)
        cn.waitForUpdates()

        // Only test left moving
        #expect(toSection < originalSection)
        let movedSectionContext = cn.sectionContext(section: toSection) as? CollectionViewTestSectionContext
        #expect(movedSectionContext != nil)
        // The collection view splits a move into a delete and an insert, so this context is newly
        // loaded and thus second generation.
        #expect(movedSectionContext?.sectionGeneration == 2)
        #expect(movedSectionContext?.sectionIndex == toSection)

        var section = toSection + 1
        while section <= originalSection, section < sectionCount {
            let context = cn.sectionContext(section: section) as? CollectionViewTestSectionContext
            #expect(context != nil)
            #expect(context?.sectionGeneration == 1)
            // This section context was shifted to the right
            #expect(context?.sectionIndex == section - 1)
            section += 1
        }
    }

    // upstream: ASCollectionViewTests.testThatSectionContextsAreCorrectAfterReloadData
    @Test func thatSectionContextsAreCorrectAfterReloadData() {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let del = testController.asyncDelegate
        let cn = testController.collectionNode

        del.sectionGeneration += 1
        cn.reloadData(completion: nil)
        cn.waitForUpdates()

        for section in 0..<del.itemCounts.count {
            let context = cn.sectionContext(section: section) as? CollectionViewTestSectionContext
            #expect(context != nil)
            #expect(context?.sectionGeneration == 2)
            #expect(context?.sectionIndex == section)
        }
    }

    // upstream: ASCollectionViewTests.testThatSectionContextsAreCorrectAfterReloadASection
    @Test func thatSectionContextsAreCorrectAfterReloadASection() {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let del = testController.asyncDelegate
        let cn = testController.collectionNode
        let sectionToReload = 0

        del.sectionGeneration += 1
        cn.reload(sections: IndexSet(integer: sectionToReload))
        cn.waitForUpdates()

        for section in 0..<del.itemCounts.count {
            let context = cn.sectionContext(section: section) as? CollectionViewTestSectionContext
            #expect(context != nil)
            #expect(context?.sectionGeneration == (section != sectionToReload ? 1 : 2))
            #expect(context?.sectionIndex == section)
        }
    }

    // MARK: Updates

    // upstream: ASCollectionViewTests.testThatIssuingAnUpdateBeforeInitialReloadIsAcceptable
    /// See UICollectionViewTests for the UIKit behaviour this works around: an insert submitted before
    /// the initial reload is ignored rather than rejected.
    @Test func thatIssuingAnUpdateBeforeInitialReloadIsAcceptable() {
        let del = CollectionViewTestDelegate(numberOfSections: 0, numberOfItemsInSection: 0)
        let cn = CollectionNode(layout: UICollectionViewFlowLayout())
        _ = cn.collectionView
        cn.dataSource = del
        cn.uiKitDelegate = del
        let errors = recordInvalidUpdates(of: cn)

        // Add a section to the data source
        del.itemCounts.append(0)
        // Attempt to insert the section into the collection view; it is ignored to work around the bug
        // demonstrated by UICollectionViewTests' "update before initial reload" case.
        cn.insert(sections: IndexSet(integer: 0))
        cn.waitForUpdates()
        #expect(errors.value.isEmpty)
    }

    // upstream: ASCollectionViewTests.testThatNodeAtIndexPathIsCorrectImmediatelyAfterSubmittingUpdate
    @Test func thatNodeAtIndexPathIsCorrectImmediatelyAfterSubmittingUpdate() {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let del = testController.asyncDelegate
        let cn = testController.collectionNode
        let indexPath = IndexPath(item: 0, section: 0)

        // Insert an item and assert node(indexPath:) immediately returns the new node
        let oldNode = cn.node(indexPath: indexPath)
        #expect(oldNode != nil)
        del.itemCounts[0] += 1
        cn.insert(items: [indexPath])
        let newNode = cn.node(indexPath: indexPath)
        #expect(newNode != nil)
        #expect(oldNode !== newNode)

        // Delete all sections and assert node(indexPath:) immediately returns nil
        let sections = IndexSet(integersIn: 0..<del.itemCounts.count)
        del.itemCounts.removeAll()
        cn.delete(sections: sections)
        #expect(cn.node(indexPath: indexPath) == nil)
    }

    // upstream: ASCollectionViewTests.DISABLED_testThatSupplementaryNodeAtIndexPathIsCorrectImmediatelyAfterSubmittingUpdate
    @Test(
        .disabled(
            "upstream DISABLED_: supplementary nodes are not reloaded immediately when a section reload is submitted"
        )
    ) func thatSupplementaryNodeAtIndexPathIsCorrectImmediatelyAfterSubmittingUpdate() {
        let (testController, window) = makeUpdateValidationFixture()
        defer { withExtendedLifetime(window) {} }
        let cv = testController.collectionView
        let cn = testController.collectionNode
        let indexPath = IndexPath(item: 0, section: 0)
        let oldHeader = cv.supplementaryNode(kind: UICollectionView.elementKindSectionHeader, indexPath: indexPath)
        #expect(oldHeader != nil)

        // Reload the section and ensure that the new header is loaded
        cn.reload(sections: IndexSet(integer: 0))
        let newHeader = cv.supplementaryNode(kind: UICollectionView.elementKindSectionHeader, indexPath: indexPath)
        #expect(newHeader != nil)
        #expect(oldHeader !== newHeader)
    }

    // upstream: ASCollectionViewTests.testThatNilBatchUpdatesCanBeSubmitted
    @Test func thatNilBatchUpdatesCanBeSubmitted() {
        let testController = CollectionViewTestController()
        let cn = testController.collectionNode

        // Passing nil blocks should not crash
        cn.performBatchUpdates(updates: nil, completion: nil)
        cn.performBatchUpdates(animated: false, updates: nil, completion: nil)
    }

    // upstream: ASCollectionViewTests.testThatDeletedItemsAreMarkedInvisible
    @Test func thatDeletedItemsAreMarkedInvisible() async throws {
        let window = makeTestWindow(frame: testScreenBounds)
        defer { withExtendedLifetime(window) {} }
        let testController = CollectionViewTestController()
        window.rootViewController = testController.viewController

        testController.asyncDelegate.itemCounts = [1]
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        let cn = testController.collectionNode
        cn.waitForUpdates()
        cn.view.layoutIfNeeded()
        let node = try #require(cn.node(indexPath: IndexPath(item: 0, section: 0)))
        await waitForCATransactionQueue()
        #expect(node.isVisible)
        testController.asyncDelegate.itemCounts = [0]
        cn.delete(items: [IndexPath(item: 0, section: 0)])
        #expect(await waitUntil(timeout: 3) { !node.isVisible })
    }

    // MARK: Batch fetching

    // upstream: ASCollectionViewTests.disabled_testThatMultipleBatchFetchesDontHappenUnnecessarily
    @Test(
        .disabled(
            "upstream disabled_ (not run by XCTest): only one batch fetch once the content is far beyond the bounds"
        )
    ) func thatMultipleBatchFetchesDontHappenUnnecessarily() async {
        let window = makeTestWindow(frame: testScreenBounds)
        defer { withExtendedLifetime(window) {} }
        let testController = CollectionViewTestController()
        window.rootViewController = testController.viewController

        // Start with 1 item so that our content does not fill bounds.
        let itemCount = CollectionViewTestBox(1)
        testController.asyncDelegate.itemCounts = [itemCount.value]
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        let cn = testController.collectionNode
        cn.waitForUpdates()
        #expect(
            cn.bounds.size.height > testController.collectionView.contentSize.height,
            "Expected initial data not to fill collection view area."
        )

        let batchFetchCount = CollectionViewTestBox(0)
        let done = CollectionViewTestBox(false)
        let delegate = testController.asyncDelegate
        delegate.willBeginBatchFetch = { _ in
            // Ensure only 1 batch fetch happens
            batchFetchCount.value += 1
            if batchFetchCount.value > 1 {
                Issue.record("Too many batch fetches!")
                return false
            }

            // Up the item count to 1000 so that we're well beyond the edge of the collection view and
            // not ready for another batch fetch.
            var indexPaths: [IndexPath] = []
            while itemCount.value < 1000 {
                indexPaths.append(IndexPath(item: itemCount.value, section: 0))
                itemCount.value += 1
            }
            try await cn.performBatchUpdates {
                delegate.itemCounts = [itemCount.value]
                cn.insert(items: indexPaths)
            }
            done.value = true
            return true
        }
        #expect(await waitUntil(timeout: 3) { done.value })
        // Let the run loop turn before we consider the test passed.
        await Task.yield()
        #expect(batchFetchCount.value == 1)
    }

    // upstream: ASCollectionViewTests.testThatBatchFetchHappensForEmptyCollection
    @Test func thatBatchFetchHappensForEmptyCollection() async {
        let window = makeTestWindow(frame: testScreenBounds)
        defer { withExtendedLifetime(window) {} }
        let testController = CollectionViewTestController()
        window.rootViewController = testController.viewController

        testController.asyncDelegate.itemCounts = []
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        let cn = testController.collectionNode
        cn.waitForUpdates()

        let batchFetchCount = CollectionViewTestBox(0)
        testController.asyncDelegate.willBeginBatchFetch = { _ in
            // Ensure only 1 batch fetch happens
            batchFetchCount.value += 1
            if batchFetchCount.value > 1 {
                Issue.record("Too many batch fetches!")
                return false
            }
            // Upstream never completed the context; stay fetching until cancelled.
            try await Task.sleep(for: .seconds(3600))
            return true
        }
        #expect(await waitUntil(timeout: 3) { batchFetchCount.value >= 1 })
        #expect(batchFetchCount.value == 1)
        cn.cancelBatchFetching()
    }

    // upstream: ASCollectionViewTests.testThatWeBatchFetchUntilContentRequirementIsMet_Animated
    @Test func thatWeBatchFetchUntilContentRequirementIsMet_Animated() async {
        await primitiveBatchFetchingFillTest(animated: true, visible: true, controller: nil)
    }

    // upstream: ASCollectionViewTests.testThatWeBatchFetchUntilContentRequirementIsMet_Nonanimated
    @Test func thatWeBatchFetchUntilContentRequirementIsMet_Nonanimated() async {
        await primitiveBatchFetchingFillTest(animated: false, visible: true, controller: nil)
    }

    // upstream: ASCollectionViewTests.testThatWeBatchFetchUntilContentRequirementIsMet_Invisible
    @Test func thatWeBatchFetchUntilContentRequirementIsMet_Invisible() async {
        await primitiveBatchFetchingFillTest(animated: false, visible: false, controller: nil)
    }

    // upstream: ASCollectionViewTests.testThatWhenWeBecomeVisibleWeWillFetchAdditionalContent
    @Test func thatWhenWeBecomeVisibleWeWillFetchAdditionalContent() async {
        let ctrl = CollectionViewTestController()
        // Start with 1 empty section
        ctrl.asyncDelegate.itemCounts = [0]
        await primitiveBatchFetchingFillTest(animated: false, visible: false, controller: ctrl)
        #expect(ctrl.collectionNode.itemCount(section: 0) > 0)
        await primitiveBatchFetchingFillTest(animated: false, visible: true, controller: ctrl)
    }

    /// Upstream `_primitiveBatchFetchingFillTestAnimated:visible:controller:`: each batch fetch adds one
    /// item; once no fetch has happened for a second, the content must be at least the required height
    /// (bounds plus `leadingScreensForBatching` screens when visible, the bounds otherwise) and at most
    /// three items more.
    private func primitiveBatchFetchingFillTest(
        animated: Bool,
        visible: Bool,
        controller: CollectionViewTestController?
    ) async {
        let testController: CollectionViewTestController
        if let controller {
            testController = controller
        } else {
            testController = CollectionViewTestController()
            // Start with 1 empty section
            testController.asyncDelegate.itemCounts = [0]
        }
        let cn = testController.collectionNode
        let delegate = testController.asyncDelegate

        var window: UIWindow?
        let view: UIView
        if visible {
            let newWindow = makeTestWindow(frame: testScreenBounds)
            window = newWindow
            view = newWindow
        } else {
            view = cn.view
            view.frame = testScreenBounds
        }

        let batchFetchCount = CollectionViewTestBox(0)
        let done = CollectionViewTestBox(false)
        delegate.willBeginBatchFetch = { _ in
            let fetchIndex = batchFetchCount.value
            batchFetchCount.value += 1

            let itemCount = delegate.itemCounts[0]
            try await cn.performBatchUpdates(animated: animated) {
                delegate.itemCounts[0] = itemCount + 1
                cn.insert(items: [IndexPath(item: itemCount, section: 0)])
            }

            // If no more batch fetches have happened in 1 second, assume we're done.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1))
                if fetchIndex == batchFetchCount.value - 1 {
                    done.value = true
                }
            }
            return true
        }
        window?.rootViewController = testController.viewController

        window?.makeKeyAndVisible()
        // Trigger the initial reload to start
        view.layoutIfNeeded()

        // Wait for the reload to finish
        cn.waitForUpdates()
        // Force UIKit to read updated data & range controller to update and account for it
        cn.view.layoutIfNeeded()
        #expect(await waitUntil(timeout: 60) { done.value }, "Completed all batch fetches")

        let contentHeight = testController.collectionView.contentSize.height
        let itemHeight = testController.collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: 0))?.size
            .height ?? 0
        let requiredContentHeight: CGFloat = if visible {
            cn.bounds.maxY + cn.bounds.height * cn.leadingScreensForBatching
        } else {
            cn.bounds.maxY
        }
        #expect(batchFetchCount.value > 2)
        #expect(contentHeight >= requiredContentHeight, "Loaded too little content.")
        #expect(contentHeight <= requiredContentHeight + 3 * itemHeight, "Loaded too much content.")

        // The window must outlive the fetches; detach the controller so a later call can reuse it.
        window?.rootViewController = nil
        withExtendedLifetime(window) {}
    }

    // MARK: Initial ranges

    // upstream: ASCollectionViewTests.testInitialRangeBounds
    @Test func initialRangeBounds() {
        testInitialRangeBounds(cellLayoutMode: .none, shouldWaitUntilAllUpdatesAreProcessed: true)
    }

    // upstream: ASCollectionViewTests.testInitialRangeBoundsCellLayoutModeAlwaysAsync
    @Test func initialRangeBoundsCellLayoutModeAlwaysAsync() {
        testInitialRangeBounds(cellLayoutMode: .alwaysAsync, shouldWaitUntilAllUpdatesAreProcessed: true)
    }

    /// Upstream `testInitialRangeBoundsWithCellLayoutMode:shouldWaitUntilAllUpdatesAreProcessed:`: with
    /// a minimum-mode preload range of 2 leading screens, the preloaded items span about 3 screens
    /// before scrolling begins.
    private func testInitialRangeBounds(
        cellLayoutMode: CellLayoutMode,
        shouldWaitUntilAllUpdatesAreProcessed shouldWait: Bool
    ) {
        let window = makeTestWindow(frame: testScreenBounds)
        defer { withExtendedLifetime(window) {} }
        let testController = CollectionViewTestController()
        let cn = testController.collectionNode
        cn.cellLayoutMode = cellLayoutMode
        cn.set(
            tuning: RangeTuningParameters(leadingBufferScreenfuls: 2, trailingBufferScreenfuls: 0),
            mode: .minimum,
            type: .preload
        )
        // The iOS 26 simulator gives the test window a 62pt top safe area, which UIKit adds to the
        // content inset (content offset -62), shifting the preload range up by that much; upstream's
        // environment had no such inset. Turn the adjustment off so the range starts at the content top.
        cn.collectionView.contentInsetAdjustmentBehavior = .never
        window.rootViewController = testController.viewController

        cn.collectionViewLayout.invalidateLayout()
        cn.collectionViewLayout.prepare()

        window.makeKeyAndVisible()
        // Trigger the initial reload to start
        window.layoutIfNeeded()

        if shouldWait {
            #expect(
                cn.isProcessingUpdates,
                "The collection node should still be processing updates after the initial layoutIfNeeded call (reloadData)"
            )

            cn.whenUpdatesFinish {
                #expect(
                    !cn.isProcessingUpdates,
                    "The collection node should no longer be processing updates inside the whenUpdatesFinish block"
                )
            }

            // Wait for the reload to finish
            cn.waitForUpdates()
        }

        #expect(
            !cn.isProcessingUpdates,
            "The collection node should no longer be processing updates after the wait call"
        )

        // Force UIKit to read updated data & range controller to update and account for it
        cn.view.layoutIfNeeded()

        var preloadBounds = CGRect.null
        for s in 0..<cn.sectionCount {
            for i in 0..<cn.itemCount(section: s) {
                let ip = IndexPath(item: i, section: s)
                let node = cn.node(indexPath: ip)
                waitForCATransactionQueue()
                if node?.isPreloading == true,
                   let frame = cn.collectionView.layoutAttributesForItem(at: ip)?.frame {
                    preloadBounds = preloadBounds.union(frame)
                }
            }
        }
        let expectedHeight = cn.bounds.size.height * 3
        #expect(abs(preloadBounds.height - expectedHeight) <= expectedHeight * 0.1)
        #expect(
            cn.collectionView.rangeController.currentRangeMode == .minimum,
            "Expected range mode to be minimum before scrolling begins."
        )
    }

    // MARK: Traits

    // upstream: ASCollectionViewTests.testTraitCollectionChangesMidUpdate
    @Test func traitCollectionChangesMidUpdate() {
        let window = makeTestWindow(frame: testScreenBounds)
        defer { withExtendedLifetime(window) {} }
        let testController = CollectionViewTestController()
        let cn = testController.collectionNode
        window.rootViewController = testController.viewController

        window.makeKeyAndVisible()
        // Trigger the initial reload to start
        window.layoutIfNeeded()

        // The initial reload is async, changing the trait collection here should be "mid-update"
        var traitCollection = TraitCollection.default
        traitCollection.displayScale = cn.traitCollection.displayScale + 1 // Just a dummy change
        traitCollection.containerSize = testScreenBounds.size
        cn.traitCollection = traitCollection

        cn.waitForUpdates()
        cn.view.layoutIfNeeded()

        // Assert that the new trait collection is picked up by all cell nodes, including ones that
        // were not allocated but are forced to allocate now
        for s in 0..<cn.sectionCount {
            for i in 0..<cn.itemCount(section: s) {
                let ip = IndexPath(item: i, section: s)
                let node = cn.collectionView.node(indexPath: ip)
                #expect(node?.traitCollection == traitCollection)
            }
        }
    }

    // upstream: ASCollectionViewTests.testASPrimitiveTraitCollectionToUITraitCollection
    @Test func traitCollectionToUITraitCollection() {
        var collection = TraitCollection.default
        collection.displayGamut = .sRGB
        collection.displayScale = 11
        collection.forceTouchCapability = .available
        collection.horizontalSizeClass = .regular
        collection.layoutDirection = .rightToLeft
        collection.preferredContentSizeCategory = TraitCollection
            .ContentSizeCategory(rawValue: UIContentSizeCategory.medium.rawValue)
        collection.userInterfaceIdiom = .tv
        collection.userInterfaceStyle = .dark
        collection.verticalSizeClass = .regular

        // create `UITraitCollection` from `TraitCollection`
        let uiCollection = collection.uiTraitCollection

        // now convert it back to `TraitCollection`
        let newCollection = TraitCollection(uiTraitCollection: uiCollection)

        // compare
        #expect(collection == newCollection)
    }

    // upstream: ASCollectionViewTests.DISABLED_testThatAutomaticallyManagedSubnodesGetPreloadCallBeforeDisplay
    /// Subnodes of automatically managed cell nodes should share the cell's interface state (so e.g.
    /// network image subnodes preload before the UIKit layout pass), and only display-range nodes are
    /// loaded. Upstream read `ASTextCellNode.textNode`; `TestTextCellNode` has no text subnode, so
    /// every subnode is checked instead.
    @Test(
        .disabled(
            "upstream DISABLED_: subnode insertions of automatically managed cells are applied too late for preloading"
        )
    ) func thatAutomaticallyManagedSubnodesGetPreloadCallBeforeDisplay() {
        let window = makeTestWindow(frame: testScreenBounds)
        defer { withExtendedLifetime(window) {} }
        let testController = CollectionViewTestController()
        window.rootViewController = testController.viewController
        let cn = testController.collectionNode

        let itemCount = 100
        testController.asyncDelegate.itemCounts = [itemCount]
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        cn.waitForUpdates()
        for i in 0..<itemCount {
            guard let node = cn.node(indexPath: IndexPath(item: i, section: 0)) else {
                Issue.record("Missing node at item \(i)")
                continue
            }
            #expect(
                node.managesSubnodes,
                "Expected test cell node to use automatic subnode management. Can modify the test with a different class if needed."
            )
            for subnode in node.subnodes {
                #expect(
                    subnode.interfaceState == node.interfaceState,
                    "Subtree interface state should match cell node interface state for ASM nodes."
                )
            }
            #expect(node.isDisplaying || !node.isLoaded, "Only nodes in the display range should be loaded.")
        }
    }

    // upstream: ASCollectionViewTests.testAllPendingStatePropertiesTransferredToView
    @Test func allPendingStatePropertiesTransferredToView() {
        // Create node without loading view
        let node = CollectionNode(frame: .zero, layout: UICollectionViewFlowLayout())

        #expect(!node.isLoaded, "View should not be loaded before setting properties")

        // Set pending state properties before view loads
        node.leadingScreensForBatching = 3.6
        node.inverted = true
        node.allowsMultipleSelection = true
        node.alwaysBounceVertical = true
        node.alwaysBounceHorizontal = true
        node.isPagingEnabled = true
        node.showsVerticalScrollIndicator = false
        node.showsHorizontalScrollIndicator = false
        let testInsets = UIEdgeInsets(top: 10, left: 20, bottom: 30, right: 40)
        node.contentInset = testInsets
        let testOffset = CGPoint(x: 50, y: 60)
        node.contentOffset = testOffset
        let delegate = CollectionViewTestDelegate(numberOfSections: 10, numberOfItemsInSection: 10)
        node.uiKitDelegate = delegate
        let dataSource = CollectionViewTestDelegate(numberOfSections: 20, numberOfItemsInSection: 20)
        node.dataSource = dataSource

        // Load the view (triggers pending state transfer)
        let view = node.collectionView

        #expect(node.isLoaded, "View should be loaded after accessing node.view")

        // Verify properties were transferred correctly
        #expect(view.leadingScreensForBatching == 3.6, "leadingScreensForBatching should transfer from pending state")
        #expect(view.inverted == true, "inverted should transfer from pending state")
        #expect(view.allowsMultipleSelection == true, "allowsMultipleSelection should transfer from pending state")
        #expect(view.alwaysBounceVertical == true, "alwaysBounceVertical should transfer from pending state")
        #expect(view.alwaysBounceHorizontal == true, "alwaysBounceHorizontal should transfer from pending state")
        #expect(view.contentInset == testInsets, "contentInset should transfer from pending state")
        #expect(view.contentOffset == testOffset, "contentOffset should transfer from pending state")
        #expect(
            view.showsVerticalScrollIndicator == false,
            "showsVerticalScrollIndicator should transfer from pending state"
        )
        #expect(
            view.showsHorizontalScrollIndicator == false,
            "showsHorizontalScrollIndicator should transfer from pending state"
        )
        #expect(view.isPagingEnabled == true, "pagingEnabled should transfer from pending state")
        // Upstream compared the view's `asyncDelegate` / `asyncDataSource` (deprecated, not ported);
        // the view's user targets are read back through the node.
        #expect(node.uiKitDelegate === delegate, "delegate should transfer from pending state")
        #expect(node.dataSource === dataSource, "dataSource should transfer from pending state")
        #expect(view.collectionNode === node)
    }

    @Test func shouldAnimateSizeChangesControlsCellRelayoutInvalidation() {
        let layout = RelayoutInvalidationObservingFlowLayout()
        let (testController, window) = makeUpdateValidationFixture(layout: layout)
        defer { withExtendedLifetime(window) {} }

        let cn = testController.collectionNode
        let cv = testController.collectionView
        let indexPath = IndexPath(item: 0, section: 0)
        guard let cellNode = cn.node(indexPath: indexPath) else {
            Issue.record("Expected cell node at \(indexPath)")
            return
        }

        // Default (`animatesSizeChanges == true`): growing the cell uses performBatchUpdates(nil).
        layout.invalidateLayoutCount = 0
        layout.prepareForUpdatesCount = 0
        cellNode.style.height = Dimension(points: cellNode.measuredSize.height + 40)
        cellNode.setNeedsLayout()
        cv.layoutIfNeeded()
        #expect(layout.prepareForUpdatesCount > 0)

        // With `animatesSizeChanges == false`: growing the cell invalidates layout directly.
        cellNode.animatesSizeChanges = false
        layout.invalidateLayoutCount = 0
        layout.prepareForUpdatesCount = 0
        cellNode.style.height = Dimension(points: cellNode.measuredSize.height + 40)
        cellNode.setNeedsLayout()
        cv.layoutIfNeeded()
        #expect(layout.invalidateLayoutCount > 0)
        #expect(layout.prepareForUpdatesCount == 0)
    }

    @Test func cellsDetachHostedSubviewsOnPrepareForReuse() {
        let collectionCell = CollectionViewCell(frame: CGRect(x: 0, y: 0, width: 100, height: 44))
        let collectionHostedView = UIView(frame: collectionCell.contentView.bounds)
        collectionCell.contentView.addSubview(collectionHostedView)
        collectionCell.prepareForReuse()
        #expect(collectionCell.contentView.subviews.isEmpty)
        #expect(collectionHostedView.superview == nil)

        let tableCell = TableViewCell(style: .default, reuseIdentifier: "cell")
        let tableHostedView = UIView(frame: tableCell.contentView.bounds)
        tableCell.contentView.addSubview(tableHostedView)
        tableCell.prepareForReuse()
        #expect(tableCell.contentView.subviews.isEmpty)
        #expect(tableHostedView.superview == nil)
    }
}
