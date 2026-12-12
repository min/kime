import Dispatch
import Foundation
import KimeCore
import KimeData
import KimeDisplay
import KimeLayout
import Synchronization

// Pipeline: on main, `update(with:)` validates the change set, builds the new pending element map,
// and enqueues a transaction on the serial editing queue to allocate and measure nodes concurrently
// (or run the layout delegate), then delivers the visible map swap on the FIFO `MainSerialQueue`.

@MainActor package protocol DataControllerSource: AnyObject {
    func dataController(
        _ dataController: DataController,
        nodeBlockAt indexPath: IndexPath
    ) -> (block: CellFactory, shouldAsyncLayout: Bool)
    func dataController(_ dataController: DataController, rowsInSection section: Int) -> Int
    func numberOfSections(in dataController: DataController) -> Int
    func dataController(
        _ dataController: DataController,
        presentedSizeFor element: CellElement,
        matches size: CGSize
    ) -> Bool
    func dataController(_ dataController: DataController, nodeModelForItemAt indexPath: IndexPath) -> (any Sendable)?
    func dataController(
        _ dataController: DataController,
        shouldSynchronouslyProcess changeSet: HierarchyChangeSet
    ) -> Bool
    var dataControllerShouldEagerlyLayoutNodes: Bool { get }
    var dataControllerShouldSerializeNodeCreation: Bool { get }
    func dataController(_ dataController: DataController, constrainedSizeForNodeAt indexPath: IndexPath) -> SizeRange
    func dataController(_ dataController: DataController, supplementaryNodeKindsIn sections: IndexSet) -> [String]
    func dataController(
        _ dataController: DataController,
        supplementaryNodesOfKind kind: String,
        inSection section: Int
    ) -> Int
    func dataController(
        _ dataController: DataController,
        supplementaryNodeBlockOfKind kind: String,
        at indexPath: IndexPath
    ) -> (block: CellFactory, shouldAsyncLayout: Bool)?
    func dataController(
        _ dataController: DataController,
        constrainedSizeForSupplementaryNodeOfKind kind: String,
        at indexPath: IndexPath
    ) -> SizeRange
    func dataController(_ dataController: DataController, contextForSection section: Int) -> (any SectionContext)?
    func withBatchSourceContext<R>(_ body: () -> R) -> R
}

package extension DataControllerSource {
    func dataController(_ dataController: DataController, supplementaryNodeKindsIn sections: IndexSet) -> [String] {
        []
    }

    func dataController(
        _ dataController: DataController,
        supplementaryNodesOfKind kind: String,
        inSection section: Int
    ) -> Int {
        0
    }

    func dataController(
        _ dataController: DataController,
        supplementaryNodeBlockOfKind kind: String,
        at indexPath: IndexPath
    ) -> (block: CellFactory, shouldAsyncLayout: Bool)? {
        nil
    }

    func dataController(
        _ dataController: DataController,
        constrainedSizeForSupplementaryNodeOfKind kind: String,
        at indexPath: IndexPath
    ) -> SizeRange {
        .zero
    }

    func dataController(_ dataController: DataController, contextForSection section: Int) -> (any SectionContext)? {
        nil
    }

    func withBatchSourceContext<R>(_ body: () -> R) -> R {
        body()
    }
}

@MainActor package protocol DataControllerDelegate: AnyObject {
    func dataController(
        _ dataController: DataController,
        update changeSet: HierarchyChangeSet,
        updates: @escaping @MainActor () -> Void
    )
}

@MainActor package protocol DataControllerLayoutDelegate: AnyObject {
    func layoutContext(with elements: CellElementMap) -> CellLayoutContext
    var layoutCalculation: @Sendable (CellLayoutContext) -> CellLayoutState { get }
}

/// Turns change sets into element maps, allocating and measuring cell nodes off the main thread.
@MainActor package final class DataController {
    nonisolated package static let rowKind = "_ASDataControllerRowNodeKind"

    package struct TransactionPolicy: Sendable {
        package var eagerlyLayoutNodes: Bool
        package var serializeNodeCreation: Bool

        package init(eagerlyLayoutNodes: Bool, serializeNodeCreation: Bool) {
            self.eagerlyLayoutNodes = eagerlyLayoutNodes
            self.serializeNodeCreation = serializeNodeCreation
        }
    }

    private struct Maps: Sendable {
        var pending = CellElementMap()
        var visible = CellElementMap()
    }

    private struct NodeReference: Sendable {
        weak var node: (any RangeManagingNode)?
    }

    private struct ElementUpdateContext {
        let traitCollection: TraitCollection
        let shouldFetchSizeRanges: Bool
        let previousMap: CellElementMap
    }

    package private(set) weak var dataSource: (any DataControllerSource)?
    package weak var delegate: (any DataControllerDelegate)?
    package weak var layoutDelegate: (any DataControllerLayoutDelegate)?
    package var validationErrorSourceName: String?
    package private(set) var initialReloadDataHasBeenCalled = false
    package private(set) var isSynchronized = true
    package private(set) var relayoutAllNodesCount = 0

    nonisolated private let maps = Mutex(Maps())
    nonisolated private let nodeReference: Mutex<NodeReference>
    nonisolated private let editingQueue = DispatchQueue(label: "org.kime.DataController.editingTransactionQueue")
    nonisolated private let editingGroup = DispatchGroup()
    nonisolated private let editingTransactionCount = Atomic<Int>(0)
    nonisolated private let mainSerialQueue = MainSerialQueue()

    private var nextSectionID = 0
    private var cachedItemCounts: [Int]?
    private var onDidFinishSynchronizingBlocks: [@MainActor () -> Void] = []

    package init(dataSource: any DataControllerSource, node: (any RangeManagingNode)?) {
        self.dataSource = dataSource
        nodeReference = Mutex(NodeReference(node: node))
    }

    // MARK: Maps

    nonisolated package var visibleMap: CellElementMap {
        maps.withLock { $0.visible }
    }

    nonisolated package var pendingMap: CellElementMap {
        maps.withLock { $0.pending }
    }

    nonisolated package var node: (any RangeManagingNode)? {
        nodeReference.withLock { $0.node }
    }

    // MARK: Updates

    package func update(with changeSet: HierarchyChangeSet) throws(InvalidBatchUpdateError) {
        var changeSet = changeSet
        if changeSet.includesReloadData {
            initialReloadDataHasBeenCalled = true
        }
        editingGroup.wait()

        guard initialReloadDataHasBeenCalled else {
            changeSet.executeCompletionHandler(finished: true)
            return
        }

        invalidateDataSourceItemCounts()
        changeSet.addCompletionHandler { [weak self] _ in
            let dataController = self
            MainThread.perform { dataController?.changeSetDidSynchronize() }
        }
        do {
            try changeSet.markCompleted(newItemCounts: itemCountsFromDataSource())
        } catch {
            throw InvalidBatchUpdateError(reason: error, dataSourceTypeName: validationErrorSourceName)
        }
        isSynchronized = false

        let layoutDelegate = layoutDelegate
        let previousMap = pendingMap
        let newMap: CellElementMap
        if changeSet.isEmpty {
            newMap = previousMap
        } else {
            var mutableMap = previousMap.mutableCopy()
            updateSections(in: &mutableMap, changeSet: changeSet)
            let context = ElementUpdateContext(
                traitCollection: node?.traitCollection ?? .default,
                shouldFetchSizeRanges: layoutDelegate == nil,
                previousMap: previousMap
            )
            updateElements(in: &mutableMap, changeSet: &changeSet, context: context)
            newMap = mutableMap.snapshot()
        }
        maps.withLock { $0.pending = newMap }

        let layoutContext = layoutDelegate?.layoutContext(with: newMap)
        let layoutCalculation = layoutDelegate?.layoutCalculation
        let policy = currentTransactionPolicy()
        let hasDataSource = dataSource != nil

        let step3: @Sendable () -> Void = {
            if let layoutCalculation, let layoutContext {
                _ = layoutCalculation(layoutContext)
                return
            }
            guard hasDataSource else { return }
            var elementsToProcess: [CellElement] = []
            for element in newMap {
                let nodeIfAllocated = element.nodeIfAllocated
                if nodeIfAllocated?.shouldUseUIKitCell != true, nodeIfAllocated?.measuredLayout == nil {
                    elementsToProcess.append(element)
                }
            }
            DataController.allocateNodes(for: elementsToProcess, policy: policy, strictlyOnCurrentThread: false)
        }

        let completedChangeSet = changeSet
        editingTransactionCount.add(1, ordering: .sequentiallyConsistent)
        editingQueue.async(group: editingGroup) { [self] in
            step3()
            mainSerialQueue.perform { [self] in
                deliver(completedChangeSet, newMap: newMap)
            }
            editingTransactionCount.subtract(1, ordering: .sequentiallyConsistent)
        }

        if dataSource?.dataController(self, shouldSynchronouslyProcess: completedChangeSet) == true {
            waitUntilAllUpdatesAreProcessed()
        }
    }

    private func deliver(_ changeSet: HierarchyChangeSet, newMap: CellElementMap) {
        let updates: @MainActor () -> Void = { [self] in
            maps.withLock { $0.visible = newMap }
        }
        guard let delegate else {
            updates()
            var changeSet = changeSet
            changeSet.executeCompletionHandler(finished: false)
            return
        }
        delegate.dataController(self, update: changeSet, updates: updates)
    }

    private func changeSetDidSynchronize() {
        isSynchronized = true
        onDidFinishProcessingUpdates { [weak self] in
            guard let self, isSynchronized else { return }
            let blocks = onDidFinishSynchronizingBlocks
            onDidFinishSynchronizingBlocks = []
            for block in blocks {
                block()
            }
        }
    }

    private func currentTransactionPolicy() -> TransactionPolicy {
        TransactionPolicy(
            eagerlyLayoutNodes: dataSource?.dataControllerShouldEagerlyLayoutNodes ?? true,
            serializeNodeCreation: dataSource?.dataControllerShouldSerializeNodeCreation ?? false
        )
    }

    package func itemCountsFromDataSource() -> [Int] {
        if let cachedItemCounts {
            return cachedItemCounts
        }
        var counts: [Int] = []
        if let source = dataSource {
            let sectionCount = source.numberOfSections(in: self)
            counts.reserveCapacity(sectionCount)
            for section in 0..<max(sectionCount, 0) {
                counts.append(source.dataController(self, rowsInSection: section))
            }
        }
        cachedItemCounts = counts
        return counts
    }

    package func invalidateDataSourceItemCounts() {
        cachedItemCounts = nil
    }

    package func relayoutAllNodes(invalidation: (@MainActor () -> Void)? = nil) {
        relayoutAllNodesCount += 1
        guard initialReloadDataHasBeenCalled else { return }
        let box = MainActorBox(invalidation)
        scheduleOnMainSerialQueue { [self] in
            box.value?()
            relayoutAllNodesNow()
        }
    }

    private func relayoutAllNodesNow() {
        let previousMap = pendingMap
        var mutableMap = previousMap.mutableCopy()
        let context = ElementUpdateContext(
            traitCollection: node?.traitCollection ?? .default,
            shouldFetchSizeRanges: true,
            previousMap: previousMap
        )
        updateSupplementaryElements(in: &mutableMap, context: context)
        let newMap = mutableMap.snapshot()
        setMaps(pending: newMap, visible: newMap)

        let policy = currentTransactionPolicy()
        for element in newMap {
            guard let indexPath = newMap.indexPath(element: element) else { continue }
            let newConstrainedSize = constrainedSize(
                forNodeOfKind: element.supplementaryElementKind ?? Self.rowKind,
                at: indexPath
            )
            guard newConstrainedSize.hasSignificantArea else { continue }
            element.payload.constrainedSize = newConstrainedSize
            if let node = element.nodeIfAllocated {
                Self.layoutNode(node, constrainedSize: newConstrainedSize, policy: policy)
            }
        }
    }

    package func relayoutNodes(_ nodes: some Sequence<CellNode>) -> [CellNode] {
        guard initialReloadDataHasBeenCalled, let dataSource else { return [] }
        let visibleMap = visibleMap
        let pendingMap = pendingMap
        let policy = currentTransactionPolicy()
        var changed: [CellNode] = []
        for node in nodes {
            guard let element = node.collectionElement,
                  let indexPathInPendingMap = pendingMap.indexPath(element: element),
                  visibleMap.indexPath(element: element) != nil else { continue }
            let sizeRange = constrainedSize(
                forNodeOfKind: element.supplementaryElementKind ?? Self.rowKind,
                at: indexPathInPendingMap
            )
            Self.layoutNode(node, constrainedSize: sizeRange, policy: policy)
            if !dataSource.dataController(self, presentedSizeFor: element, matches: node.frame.size) {
                changed.append(node)
            }
        }
        return changed
    }

    nonisolated package var isProcessingUpdates: Bool {
        mainSerialQueue.numberOfScheduledBlocks > 0
            || editingTransactionCount.load(ordering: .sequentiallyConsistent) > 0
    }

    package func onDidFinishProcessingUpdates(_ completion: @escaping @MainActor @Sendable () -> Void) {
        guard isProcessingUpdates else {
            completion()
            return
        }
        editingQueue.async {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self.onDidFinishProcessingUpdates(completion) }
            }
        }
    }

    package func onDidFinishProcessingUpdates() async throws {
        try Task.checkCancellation()
        guard isProcessingUpdates else { return }
        let waiter = AsyncResultWaiter<Void>()
        onDidFinishProcessingUpdates { waiter.deliver(()) }
        try await waiter.wait()
    }

    package func waitUntilAllUpdatesAreProcessed() {
        scheduleOnMainSerialQueue {}
    }

    package func onDidFinishSynchronizing(_ completion: @escaping @MainActor () -> Void) {
        if isSynchronized {
            completion()
        } else {
            onDidFinishSynchronizingBlocks.append(completion)
        }
    }

    package func environmentDidChange() {
        guard initialReloadDataHasBeenCalled else { return }
        scheduleOnMainSerialQueue { [self] in
            let traitCollection = node?.traitCollection ?? .default
            for element in visibleMap {
                element.payload.traitCollection = traitCollection
            }
        }
    }

    package func clearData() {
        guard initialReloadDataHasBeenCalled else { return }
        waitUntilAllUpdatesAreProcessed()
        setMaps(pending: CellElementMap(), visible: CellElementMap())
    }

    // MARK: Transaction internals

    nonisolated package static func allocateNodes(
        for elements: [CellElement],
        policy: TransactionPolicy,
        strictlyOnCurrentThread: Bool
    ) {
        guard !elements.isEmpty else { return }
        let work: @Sendable (Int) -> Void = { index in
            let element = elements[index]
            let sizeRange = element.payload.constrainedSize
            let node = CellNodeAllocation.$maxConstrainedSize.withValue(sizeRange.max) { element.node }
            if sizeRange.hasSignificantArea {
                layoutNode(node, constrainedSize: sizeRange, policy: policy)
            }
        }
        if strictlyOnCurrentThread {
            for index in elements.indices {
                work(index)
            }
        } else {
            ParallelDispatch.apply(
                iterations: elements.count,
                threadCount: policy.serializeNodeCreation ? 1 : 0,
                qos: .userInitiated,
                work
            )
        }
    }

    nonisolated package static func layoutNode(
        _ node: CellNode,
        constrainedSize: SizeRange,
        policy: TransactionPolicy
    ) {
        guard policy.eagerlyLayoutNodes, !node.shouldUseUIKitCell else { return }
        let size = node.measure(sizeRange: constrainedSize).size
        node.frame = CGRect(origin: .zero, size: size)
    }

    private func updateSections(in map: inout MutableElementMap<CellElementPayload>, changeSet: HierarchyChangeSet) {
        if changeSet.includesReloadData {
            map.removeAllSections()
            insertSections(into: &map, indexes: IndexSet(integersIn: 0..<itemCountsFromDataSource().count))
            return
        }
        for change in changeSet.sectionChanges(ofType: .delete) {
            map.removeSections(at: change.indexSet)
        }
        for change in changeSet.sectionChanges(ofType: .insert) {
            insertSections(into: &map, indexes: change.indexSet)
        }
    }

    private func insertSections(into map: inout MutableElementMap<CellElementPayload>, indexes: IndexSet) {
        for index in indexes {
            let context = dataSource?.dataController(self, contextForSection: index)
            if let collectionContext = context as? any CollectionSectionContext {
                collectionContext.collectionView = dataSource as? CollectionNodeView
            }
            map.insertSection(Section(sectionID: nextSectionID, context: context), at: index)
            nextSectionID += 1
        }
    }

    private func updateElements(
        in map: inout MutableElementMap<CellElementPayload>,
        changeSet: inout HierarchyChangeSet,
        context: ElementUpdateContext
    ) {
        if changeSet.includesReloadData {
            map.removeAllElements()
            let sectionCount = itemCountsFromDataSource().count
            if sectionCount > 0 {
                insertElements(
                    into: &map,
                    sections: IndexSet(integersIn: 0..<sectionCount),
                    context: context,
                    changeSet: &changeSet
                )
            }
            return
        }

        map.migrateSupplementaryElements(withSectionMapping: changeSet.sectionMapping)

        for change in changeSet.itemChanges(ofType: .delete) {
            map.removeItems(at: change.indexPaths)
            repopulateSupplementaryElements(
                in: &map,
                forSectionsContaining: change.indexPaths,
                indexPathsAreNew: false,
                context: context,
                changeSet: &changeSet
            )
        }
        for change in changeSet.sectionChanges(ofType: .delete) {
            map.removeSectionsOfItems(change.indexSet)
        }
        for change in changeSet.sectionChanges(ofType: .insert) {
            insertElements(into: &map, sections: change.indexSet, context: context, changeSet: &changeSet)
        }
        for change in changeSet.itemChanges(ofType: .insert) {
            var asyncCount = 0
            insertElements(
                into: &map,
                kind: Self.rowKind,
                at: change.indexPaths,
                context: context,
                changeSet: changeSet,
                asyncLayoutCount: &asyncCount
            )
            changeSet.countForAsyncLayout += asyncCount
            repopulateSupplementaryElements(
                in: &map,
                forSectionsContaining: change.indexPaths,
                indexPathsAreNew: true,
                context: context,
                changeSet: &changeSet
            )
        }
    }

    private func insertElements(
        into map: inout MutableElementMap<CellElementPayload>,
        sections: IndexSet,
        context: ElementUpdateContext,
        changeSet: inout HierarchyChangeSet
    ) {
        guard !sections.isEmpty, dataSource != nil else { return }
        map.insertEmptySectionsOfItems(at: sections)
        insertElements(into: &map, kind: Self.rowKind, sections: sections, context: context, changeSet: &changeSet)
        for kind in supplementaryKinds(in: sections) {
            insertElements(into: &map, kind: kind, sections: sections, context: context, changeSet: &changeSet)
        }
    }

    private func insertElements(
        into map: inout MutableElementMap<CellElementPayload>,
        kind: String,
        sections: IndexSet,
        context: ElementUpdateContext,
        changeSet: inout HierarchyChangeSet
    ) {
        guard !sections.isEmpty, dataSource != nil else { return }
        var asyncCount = 0
        insertElements(
            into: &map,
            kind: kind,
            at: allIndexPaths(ofKind: kind, inSections: sections),
            context: context,
            changeSet: changeSet,
            asyncLayoutCount: &asyncCount
        )
        changeSet.countForAsyncLayout += asyncCount
    }

    private func repopulateSupplementaryElements(
        in map: inout MutableElementMap<CellElementPayload>,
        forSectionsContaining indexPaths: [IndexPath],
        indexPathsAreNew: Bool,
        context: ElementUpdateContext,
        changeSet: inout HierarchyChangeSet
    ) {
        guard !indexPaths.isEmpty else { return }
        let oldSections = IndexSet(sectionsOf: indexPaths)
        let newSections = indexPathsAreNew ? oldSections : oldSections
            .mappingIndexes { changeSet.newSection(forOldSection: $0) }
        for kind in supplementaryKinds(in: newSections) {
            insertElements(into: &map, kind: kind, sections: newSections, context: context, changeSet: &changeSet)
        }
    }

    private func insertElements(
        into map: inout MutableElementMap<CellElementPayload>,
        kind: String,
        at indexPaths: [IndexPath],
        context: ElementUpdateContext,
        changeSet: HierarchyChangeSet?,
        asyncLayoutCount: inout Int
    ) {
        guard !indexPaths.isEmpty, let dataSource else { return }
        let isRowKind = kind == Self.rowKind
        let owningNode = node
        var shouldAsyncLayout = true
        dataSource.withBatchSourceContext {
            for indexPath in indexPaths {
                var cellFactory: CellFactory?
                var nodeModel: (any Sendable)?
                if isRowKind {
                    nodeModel = dataSource.dataController(self, nodeModelForItemAt: indexPath)
                    if let nodeModel, let changeSet, !changeSet.includesReloadData,
                       let oldIndexPath = changeSet.oldIndexPath(forNewIndexPath: indexPath),
                       let oldNode = context.previousMap.element(indexPath: oldIndexPath)?.node,
                       oldNode.canUpdate(nodeModel: nodeModel) {
                        oldNode.applyReconfiguration(nodeModel)
                        cellFactory = { oldNode }
                    }
                    if cellFactory == nil {
                        let result = dataSource.dataController(self, nodeBlockAt: indexPath)
                        cellFactory = result.block
                        shouldAsyncLayout = result.shouldAsyncLayout
                    }
                } else {
                    guard let result = dataSource
                        .dataController(self, supplementaryNodeBlockOfKind: kind, at: indexPath) else {
                        continue
                    }
                    cellFactory = result.block
                    shouldAsyncLayout = result.shouldAsyncLayout
                }

                guard let resolvedFactory = cellFactory else { continue }
                let sizeRange = context.shouldFetchSizeRanges
                    ? constrainedSize(forNodeOfKind: kind, at: indexPath)
                    : .unconstrained
                let element = CellElement.make(
                    nodeModel: nodeModel,
                    cellFactory: resolvedFactory,
                    supplementaryElementKind: isRowKind ? nil : kind,
                    constrainedSize: sizeRange,
                    owningNode: owningNode,
                    traitCollection: context.traitCollection
                )
                map.insert(element, at: indexPath)
                asyncLayoutCount += shouldAsyncLayout ? 1 : 0
            }
        }
    }

    private func updateSupplementaryElements(
        in map: inout MutableElementMap<CellElementPayload>,
        context: ElementUpdateContext
    ) {
        guard layoutDelegate == nil else { return }
        let sectionCount = itemCountsFromDataSource().count
        guard sectionCount > 0 else { return }
        let sections = IndexSet(integersIn: 0..<sectionCount)
        for kind in supplementaryKinds(in: sections) {
            var indexPathsToDelete: [IndexPath] = []
            var indexPathsToInsert: [IndexPath] = []
            for indexPath in allIndexPaths(ofKind: kind, inSections: sections) {
                let previousElement = context.previousMap.supplementaryElement(kind: kind, indexPath: indexPath)
                let sizeRangeIsZero = constrainedSize(forNodeOfKind: kind, at: indexPath) == .zero
                if previousElement != nil, sizeRangeIsZero {
                    indexPathsToDelete.append(indexPath)
                } else if previousElement == nil, !sizeRangeIsZero {
                    indexPathsToInsert.append(indexPath)
                }
            }
            map.removeSupplementaryElements(at: indexPathsToDelete, kind: kind)
            var asyncCount = 0
            insertElements(
                into: &map,
                kind: kind,
                at: indexPathsToInsert,
                context: context,
                changeSet: nil,
                asyncLayoutCount: &asyncCount
            )
        }
    }

    private func allIndexPaths(ofKind kind: String, inSections sections: IndexSet) -> [IndexPath] {
        guard !sections.isEmpty, let dataSource else { return [] }
        var indexPaths: [IndexPath] = []
        let counts = kind == Self.rowKind ? itemCountsFromDataSource() : nil
        for section in sections {
            let count = counts.map { $0[section] }
                ?? dataSource.dataController(self, supplementaryNodesOfKind: kind, inSection: section)
            for item in 0..<max(count, 0) {
                indexPaths.append(IndexPath(section: section, item: item))
            }
        }
        return indexPaths
    }

    private func supplementaryKinds(in sections: IndexSet) -> [String] {
        dataSource?.dataController(self, supplementaryNodeKindsIn: sections) ?? []
    }

    private func constrainedSize(forNodeOfKind kind: String, at indexPath: IndexPath) -> SizeRange {
        guard let dataSource else { return .zero }
        return kind == Self.rowKind
            ? dataSource.dataController(self, constrainedSizeForNodeAt: indexPath)
            : dataSource.dataController(self, constrainedSizeForSupplementaryNodeOfKind: kind, at: indexPath)
    }

    private func scheduleOnMainSerialQueue(_ block: @escaping @MainActor @Sendable () -> Void) {
        editingGroup.wait()
        mainSerialQueue.perform(block)
    }

    private func setMaps(pending: CellElementMap, visible: CellElementMap) {
        maps.withLock {
            $0.pending = pending
            $0.visible = visible
        }
    }
}
