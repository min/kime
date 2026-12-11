import Foundation
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLists
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// Upstream: Tests/ASCollectionModernDataSourceTests.mm.
//
// Upstream drove the collection node with an `OCMStrictProtocolMock` data source whose expectations
// were ordered (`setExpectationOrderMatters:YES`), so any unexpected or out-of-order data-source
// call failed the test. Here `ModernRecordingDataSource` records every call in order and each phase
// compares the calls made since the previous phase with the expected sequence, exactly (upstream's
// strict mock also rejected extra calls; it never verified that all expectations were met, which
// the exact comparison adds).
//
// The node models (`[NSObject new]`) become `ModernTestNodeModel` instances compared by identity.
// `ASTestSection` (a section context that also held the node models) is split into the context
// object, `ModernTestSectionContext`, and the data source's own model array, because section
// contexts are `Sendable` and the node models are mutated by the tests.
//
// Upstream's partial mock of each cell node (to expect `-canUpdateToNodeModel:`) becomes
// `ModernTestCellNode`, which records `canUpdate(toNodeModel:)` calls and returns `canUpdateResult`
// (default false, as upstream's `ASTestCellNode`).

/// Upstream's `[NSObject new]` node models.
private final class ModernTestNodeModel: Sendable {}

/// Upstream `ASTestSection` (the context part).
private final class ModernTestSectionContext: SectionContext {
    let sectionName: String? = nil
}

/// Upstream `ASTestCellNode` plus the partial mock that expected `-canUpdateToNodeModel:`.
private final class ModernTestCellNode: CellNode {
    /// What `canUpdate(toNodeModel:)` returns. Default false.
    let canUpdateResult = Mutex(false)
    /// The node models `canUpdate(toNodeModel:)` was asked about.
    let canUpdateCalls = CallRecorder<ObjectIdentifier>()

    nonisolated override func canUpdate(nodeModel: any Sendable) -> Bool {
        if let model = nodeModel as? ModernTestNodeModel {
            canUpdateCalls.append(ObjectIdentifier(model))
        }
        return canUpdateResult.withLock { $0 }
    }
}

/// One data-source call, as upstream's expectations listed them.
private enum ModernDataSourceCall: Equatable, CustomStringConvertible {
    case numberOfSections
    case numberOfItems(section: Int)
    case nodeModel(IndexPath)
    case nodeBlock(IndexPath)
    case context(section: Int)

    var description: String {
        switch self {
        case .numberOfSections: "numberOfSections"
        case .numberOfItems(let section): "numberOfItems(\(section))"
        case .nodeModel(let indexPath): "nodeModel(\(indexPath))"
        case .nodeBlock(let indexPath): "nodeBlock(\(indexPath))"
        case .context(let section): "context(\(section))"
        }
    }
}

/// A section of the test model: the context object and its node models.
private struct ModernTestSection {
    var context = ModernTestSectionContext()
    var nodeModels: [ModernTestNodeModel] = []
}

/// Replaces upstream's strict OCMock data source: answers from `sections` and records every call.
/// Implements exactly the methods upstream registered with `addImplementedOptionalProtocolMethods:`.
@MainActor private final class ModernRecordingDataSource: CollectionDataSource {
    var sections: [ModernTestSection] = []
    private(set) var calls: [ModernDataSourceCall] = []
    /// Number of recorded calls already checked by the test.
    var checkedCallCount = 0

    func sectionCount(collection: CollectionNode) -> Int {
        calls.append(.numberOfSections)
        return sections.count
    }

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        calls.append(.numberOfItems(section: section))
        return sections[section].nodeModels.count
    }

    func model(collection: CollectionNode, indexPath: IndexPath) -> (any Sendable)? {
        calls.append(.nodeModel(indexPath))
        return sections[indexPath.section].nodeModels[indexPath.item]
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        calls.append(.nodeBlock(indexPath))
        return { ModernTestCellNode() }
    }

    func sectionContext(collection: CollectionNode, section: Int) -> (any SectionContext)? {
        calls.append(.context(section: section))
        return sections[section].context
    }
}

@Suite @MainActor struct CollectionModernDataSourceTests {
    private let window: UIWindow
    private let viewController: UIViewController
    private let collectionNode: CollectionNode
    private let dataSource: ModernRecordingDataSource

    /// Upstream `setUp`.
    init() {
        dataSource = ModernRecordingDataSource()
        // Default is 2 sections: 2 items in first, 1 item in second.
        dataSource.sections = [
            ModernTestSection(nodeModels: [ModernTestNodeModel(), ModernTestNodeModel()]),
            ModernTestSection(nodeModels: [ModernTestNodeModel()]),
        ]
        window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        viewController = UIViewController()
        window.rootViewController = viewController
        window.makeKeyAndVisible()

        collectionNode = CollectionNode(layout: UICollectionViewFlowLayout())
        collectionNode.frame = viewController.view.bounds
        collectionNode.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        viewController.view.add(subnode: collectionNode)
        collectionNode.dataSource = dataSource
    }

    /// Upstream `tearDown`.
    private func tearDown() {
        collectionNode.waitForUpdates()
        withExtendedLifetime(window) {}
    }

    // MARK: Tests

    // upstream: ASCollectionModernDataSourceTests.testInitialDataLoading
    @Test func initialDataLoading() {
        loadInitialData()
        tearDown()
    }

    // upstream: ASCollectionModernDataSourceTests.testReloadingAnItem
    @Test func reloadingAnItem() {
        loadInitialData()

        // Reload at (0, 0)
        let reloadedPath = IndexPath(item: 0, section: 0)

        performUpdate(
            reloadingItems: [reloadedPath: ModernTestNodeModel()],
            reloadMappings: [reloadedPath: reloadedPath]
        )
        tearDown()
    }

    // upstream: ASCollectionModernDataSourceTests.testInsertingAnItem
    @Test func insertingAnItem() {
        loadInitialData()

        // Insert at (1, 0)
        let insertedPath = IndexPath(item: 0, section: 1)

        performUpdate(insertingItems: [insertedPath: ModernTestNodeModel()])
        tearDown()
    }

    // upstream: ASCollectionModernDataSourceTests.testReloadingAnItemWithACompatibleNodeModel
    @Test func reloadingAnItemWithACompatibleNodeModel() throws {
        loadInitialData()

        // Reload and delete together, for good measure.
        let reloadedPath = IndexPath(item: 1, section: 0)
        let deletedPath = IndexPath(item: 0, section: 0)

        let nodeModel = ModernTestNodeModel()

        // Cell node should get canUpdate(nodeModel:) and answer true.
        let cellNode = try #require(collectionNode.node(indexPath: reloadedPath) as? ModernTestCellNode)
        cellNode.canUpdateResult.withLock { $0 = true }

        performUpdate(
            reloadingItems: [reloadedPath: nodeModel],
            reloadMappings: [reloadedPath: IndexPath(item: 0, section: 0)],
            deletingItems: [deletedPath],
            skippedReloadIndexPaths: [reloadedPath]
        )

        #expect(cellNode.canUpdateCalls.values.contains(ObjectIdentifier(nodeModel)))
        // The reused node now sits at the reload's new index path.
        #expect(collectionNode.node(indexPath: IndexPath(item: 0, section: 0)) === cellNode)
        tearDown()
    }

    // upstream: ASCollectionModernDataSourceTests.testReloadingASection
    @Test func reloadingASection() {
        loadInitialData()

        performUpdate(reloadingSections: [0: ModernTestSection()])
        tearDown()
    }

    // MARK: Helpers

    /// Upstream `loadInitialData`.
    private func loadInitialData() {
        var expected: [ModernDataSourceCall] = []
        // Count methods are called twice in a row for first data load: reloadData is routed through
        // the batch update system, which latches the "old data source counts" at beginUpdates and
        // verifies them against the "new data source counts" after the updates.
        for _ in 0..<2 {
            expected += expectedDataSourceCountCalls()
        }

        // It reads each section object.
        for section in dataSource.sections.indices {
            expected.append(.context(section: section))
        }

        // It reads the contents for each item.
        for (section, sectionData) in dataSource.sections.enumerated() {
            for item in sectionData.nodeModels.indices {
                let indexPath = IndexPath(item: item, section: section)
                expected.append(.nodeModel(indexPath))
                expected.append(.nodeBlock(indexPath))
            }
        }

        window.layoutIfNeeded()

        // Assert item counts & content:
        assertCollectionNodeContent()
        expectCalls(expected)
    }

    /// Upstream `expectDataSourceCountMethods`: numberOfSections, then numberOfItems for each section.
    private func expectedDataSourceCountCalls() -> [ModernDataSourceCall] {
        [.numberOfSections] + dataSource.sections.indices.map { .numberOfItems(section: $0) }
    }

    /// Checks that the calls recorded since the last check are exactly `expected`, in order.
    private func expectCalls(_ expected: [ModernDataSourceCall], sourceLocation: SourceLocation = #_sourceLocation) {
        let recorded = Array(dataSource.calls[dataSource.checkedCallCount...])
        #expect(recorded == expected, sourceLocation: sourceLocation)
        dataSource.checkedCallCount = dataSource.calls.count
    }

    /// Upstream `assertCollectionNodeContent`: counts and node models match between the data source
    /// and the collection node.
    private func assertCollectionNodeContent() {
        let sections = dataSource.sections
        // Assert section count
        #expect(collectionNode.sectionCount == sections.count)

        for (section, sectionData) in sections.enumerated() {
            // Assert section object
            #expect(collectionNode.sectionContext(section: section) === sectionData.context)

            // Assert item count
            #expect(collectionNode.itemCount(section: section) == sectionData.nodeModels.count)
            for (item, nodeModel) in sectionData.nodeModels.enumerated() {
                // Assert node model
                let indexPath = IndexPath(item: item, section: section)
                #expect((collectionNode.model(indexPath: indexPath) as? ModernTestNodeModel) === nodeModel)
                let node = collectionNode.node(indexPath: indexPath)
                #expect((node?.nodeModel as? ModernTestNodeModel) === nodeModel)
            }
        }
    }

    /// Upstream `performUpdateReloadingSections:reloadingItems:reloadMappings:insertingItems:deletingItems:skippedReloadIndexPaths:`.
    ///
    /// Updates the data source and the collection node in one batch and checks the data-source calls
    /// and the resulting content. `skippedReloadIndexPaths` are the old index paths of nodes that
    /// should be reused through `canUpdate(nodeModel:)` instead of being refetched.
    private func performUpdate(
        reloadingSections reloadedSections: [Int: ModernTestSection] = [:],
        reloadingItems reloadedItems: [IndexPath: ModernTestNodeModel] = [:],
        reloadMappings: [IndexPath: IndexPath] = [:],
        insertingItems insertedItems: [IndexPath: ModernTestNodeModel] = [:],
        deletingItems deletedItems: [IndexPath] = [],
        skippedReloadIndexPaths: [IndexPath] = []
    ) {
        let dataSource = dataSource
        let collectionNode = collectionNode
        var expected: [ModernDataSourceCall] = []

        collectionNode.performBatchUpdates(updates: {
            // First update our data source.
            for (indexPath, nodeModel) in reloadedItems {
                dataSource.sections[indexPath.section].nodeModels[indexPath.item] = nodeModel
            }
            for (section, sectionData) in reloadedSections {
                dataSource.sections[section] = sectionData
            }

            // Deletion paths, sorted descending.
            for indexPath in deletedItems.sorted().reversed() {
                dataSource.sections[indexPath.section].nodeModels.remove(at: indexPath.item)
            }

            // Insertion paths, sorted ascending.
            for indexPath in insertedItems.keys.sorted() {
                dataSource.sections[indexPath.section].nodeModels.insert(insertedItems[indexPath]!, at: indexPath.item)
            }

            // Then update the collection node.
            let reloadedSectionIndexes = IndexSet(reloadedSections.keys)
            collectionNode.reload(sections: reloadedSectionIndexes)
            collectionNode.reload(items: Array(reloadedItems.keys))
            collectionNode.delete(items: deletedItems)
            collectionNode.insert(items: Array(insertedItems.keys))

            // Before the commit, lay out our expectations.

            // Expect it to load the new counts.
            expected += [.numberOfSections] + dataSource.sections.indices.map { .numberOfItems(section: $0) }

            // Combine reloads + inserts and expect them to load content for all of them, in ascending order.
            var insertsPlusReloads = insertedItems

            // Go through reloaded sections and add all their items into `insertsPlusReloads`.
            for section in reloadedSectionIndexes {
                expected.append(.context(section: section))
                for (item, nodeModel) in dataSource.sections[section].nodeModels.enumerated() {
                    insertsPlusReloads[IndexPath(item: item, section: section)] = nodeModel
                }
            }

            for (indexPath, nodeModel) in reloadedItems {
                insertsPlusReloads[reloadMappings[indexPath]!] = nodeModel
            }

            for indexPath in insertsPlusReloads.keys.sorted() {
                expected.append(.nodeModel(indexPath))
                let oldIndexPath = reloadMappings.first { $0.value == indexPath }?.key
                let isSkippedReload = oldIndexPath.map { skippedReloadIndexPaths.contains($0) } ?? false
                if !isSkippedReload {
                    expected.append(.nodeBlock(indexPath))
                }
            }
        }, completion: nil)

        // Assert that the counts and node models are all correct now.
        assertCollectionNodeContent()
        expectCalls(expected)
    }
}
