import Foundation
import KimeCore
import KimeData
import KimeDisplay
import KimeLayout
import UIKit

/// A UIKit cell view hosting a `CellNode` (implemented by `CollectionViewCell` and `TableViewCell`).
@MainActor package protocol CellNodeHostingCell: AnyObject {
    var hostedCellNode: CellNode? { get }
}

/// Shared mutable bookkeeping for `CollectionNodeView` and `TableNodeView`.
@MainActor package struct ManagedListViewState {
    package var changeSet: HierarchyChangeSet?
    package var batchUpdateCount = 0
    package var cellsForLayoutUpdates: [ObjectIdentifier: CellNode] = [:]
    /// Content offset at the last range update, used to advance preload/display ranges smoothly
    /// across tall cells while scrolling even between willDisplay / didEndDisplaying.
    package var lastRangeUpdateContentOffset: CGPoint = .zero
    package var visibleElementCounts: [CellElement: Int] = [:]
    package var visibilityCells: [ObjectIdentifier: any CellNodeHostingCell] = [:]
    package var hasEverCheckedForBatchFetchingDueToUpdate = false
    package var updatingInResponseToInteractiveMove = false

    package init() {}
}

/// Shared implementation base for `CollectionNodeView` and `TableNodeView`.
@MainActor package protocol ManagedListView: UIScrollView, ScrollViewInterceptor, DataControllerSource,
    RangeControllerDataSource, RangeControllerDelegate, CellNodeInteractionDelegate, BatchFetchingScrollView {
    var dataController: DataController { get }
    var rangeController: RangeController { get }
    var batchFetching: BatchFetchCoordinator { get }
    var scrollTracker: ScrollDirectionTracker { get set }
    var visibleElements: Set<CellElement> { get set }
    var cellsForVisibilityUpdates: Set<ObjectIdentifier> { get set }
    var inverted: Bool { get set }
    var leadingScreensForBatching: CGFloat { get set }
    var listState: ManagedListViewState { get set }
    var owningListNode: Node? { get }
    var listDataSourceObject: AnyObject? { get }
    var listUIKitDelegateObject: AnyObject? { get }
    var allowsRangeUpdates: Bool { get }
    var tracksScrollOffsetDelta: Bool { get }

    func validateListIndexPath(_ indexPath: IndexPath) -> IndexPath?
    func beginBatchFetchingIfNeeded(contentOffset: CGPoint, velocity: CGPoint)
    func reloadDataThroughDataController(completion: (@MainActor () -> Void)?)
    func reloadDataInitiallyIfNeeded()
    func relayoutItems()
    func notifyScroll(_ scrollView: UIScrollView)
    func notifyWillBeginDragging(_ scrollView: UIScrollView)
    func notifyWillEndDragging(_ scrollView: UIScrollView, velocity: CGPoint, targetContentOffset: inout CGPoint)
    func notifyDidEndDragging(_ scrollView: UIScrollView, willDecelerate: Bool)
    func notifyDidEndDecelerating(_ scrollView: UIScrollView)
}

package extension ManagedListView {
    var allowsRangeUpdates: Bool {
        true
    }

    var tracksScrollOffsetDelta: Bool {
        false
    }

    // MARK: Batch updates & change sets

    func performBatch(
        animated: Bool,
        updates: (() -> Void)?,
        completion: (@MainActor (Bool) -> Void)?
    ) throws(InvalidBatchUpdateError) {
        beginBatchUpdates()
        updates?()
        try endBatchUpdates(animated: animated, completion: completion)
    }

    func beginBatchUpdates() {
        assert(
            (listState.batchUpdateCount > 0) == (listState.changeSet != nil),
            "The change set must exist exactly during a batch update"
        )
        if listState.batchUpdateCount == 0 {
            listState.changeSet = HierarchyChangeSet(oldItemCounts: dataController.itemCountsFromDataSource())
        }
        listState.batchUpdateCount += 1
    }

    func endBatchUpdates(
        animated: Bool,
        completion: (@MainActor (Bool) -> Void)?
    ) throws(InvalidBatchUpdateError) {
        guard var changeSet = listState.changeSet else {
            assertionFailure("endUpdates(animated:completion:) called without a matching beginUpdates()")
            return
        }
        listState.batchUpdateCount -= 1
        changeSet.addCompletionHandler(changeSetCompletion(completion))
        guard listState.batchUpdateCount == 0 else {
            listState.changeSet = changeSet
            return
        }
        // Clear the change set before handing it on so its completion can start another batch.
        listState.changeSet = nil
        changeSet.animated = animated
        do {
            try dataController.update(with: changeSet)
        } catch {
            changeSet.executeCompletionHandler(finished: false)
            throw error
        }
    }

    func mutateChangeSet(_ edit: (inout HierarchyChangeSet) -> Void) {
        assert(listState.changeSet != nil, "Edits must be made inside a batch update")
        guard var current = listState.changeSet else { return }
        listState.changeSet = nil
        edit(&current)
        listState.changeSet = current
    }

    func editInBatch(_ edit: (inout HierarchyChangeSet) -> Void) throws(InvalidBatchUpdateError) {
        beginBatchUpdates()
        if var current = listState.changeSet {
            listState.changeSet = nil
            edit(&current)
            listState.changeSet = current
        }
        try endBatchUpdates(animated: UIView.areAnimationsEnabled, completion: nil)
    }

    func reloadDataInChangeSet(completion: (@MainActor () -> Void)?) {
        let changeSetCompletion: (@MainActor (Bool) -> Void)? = if let completion {
            { _ in completion() }
        } else {
            nil
        }
        do {
            try performBatch(animated: UIView.areAnimationsEnabled, updates: { [self] in
                mutateChangeSet { $0.reloadData() }
            }, completion: changeSetCompletion)
        } catch {
            assertionFailure("Unexpected invalid reload: \(error)")
        }
    }

    func waitUntilAllUpdatesAreCommitted() {
        guard listState.batchUpdateCount == 0 else { return }
        dataController.waitUntilAllUpdatesAreProcessed()
    }

    func clearDataIfDisconnected() {
        if listDataSourceObject == nil, listUIKitDelegateObject == nil {
            dataController.clearData()
        }
    }

    // MARK: Index path conversion

    func convertIndexPathFromListNode(_ indexPath: IndexPath, waitingIfNeeded wait: Bool) -> IndexPath? {
        let viewIndexPath = dataController.visibleMap.convert(indexPath: indexPath, source: dataController.pendingMap)
        if viewIndexPath == nil, wait {
            waitUntilAllUpdatesAreCommitted()
            return convertIndexPathFromListNode(indexPath, waitingIfNeeded: false)
        }
        return viewIndexPath
    }

    func convertIndexPathToListNode(_ indexPath: IndexPath) -> IndexPath? {
        guard let validated = validateListIndexPath(indexPath) else { return nil }
        return dataController.pendingMap.convert(indexPath: validated, source: dataController.visibleMap)
    }

    // MARK: Window & hierarchy lifecycle

    func baseDidMoveToWindow() {
        let visible = window != nil
        let node = owningListNode
        var rangeControllerNeedsUpdate = !(node?.supportsRangeManagedInterfaceState ?? false)
        if !visible, let node, node.isInHierarchy {
            if rangeControllerNeedsUpdate {
                rangeControllerNeedsUpdate = false
                rangeController.updateRanges()
            }
            node.exitHierarchy()
        }
        if rangeControllerNeedsUpdate {
            rangeController.updateRanges()
        }
        if visible {
            checkForBatchFetching()
        }
    }

    func baseWillMoveToWindow(_ window: UIWindow?) {
        if window != nil, let node = owningListNode, !node.isInHierarchy {
            node.enterHierarchy()
        }
    }

    // MARK: Visible elements & visibility events

    func addVisibleElement(_ element: CellElement) {
        listState.visibleElementCounts[element, default: 0] += 1
        visibleElements.insert(element)
    }

    func removeVisibleElement(_ element: CellElement) {
        guard let count = listState.visibleElementCounts[element] else { return }
        if count <= 1 {
            listState.visibleElementCounts[element] = nil
            visibleElements.remove(element)
        } else {
            listState.visibleElementCounts[element] = count - 1
        }
    }

    func registerVisibilityCell(_ cell: any CellNodeHostingCell) {
        let id = ObjectIdentifier(cell)
        listState.visibilityCells[id] = cell
        cellsForVisibilityUpdates.insert(id)
    }

    func unregisterVisibilityCell(_ cell: any CellNodeHostingCell) {
        let id = ObjectIdentifier(cell)
        listState.visibilityCells[id] = nil
        cellsForVisibilityUpdates.remove(id)
    }

    func sendVisibilityEvent(_ event: CellNodeVisibilityEvent, in scrollView: UIScrollView) {
        guard !listState.visibilityCells.isEmpty else { return }
        CellInteractionPlumbing.sendVisibilityEvent(
            event,
            to: listState.visibilityCells.values.compactMap(\.hostedCellNode),
            in: scrollView
        )
    }

    // MARK: Batch fetching

    func scheduleCheckForBatchFetching(numberOfChanges changes: Int) {
        if changes == 0, listState.hasEverCheckedForBatchFetchingDueToUpdate {
            return
        }
        listState.hasEverCheckedForBatchFetchingDueToUpdate = true
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.checkForBatchFetchingAfterRunningFetch() }
        }
    }

    func checkForBatchFetchingAfterRunningFetch() {
        guard let fetchTask = batchFetching.fetchTask else {
            checkForBatchFetching()
            return
        }
        Task { @MainActor [weak self] in
            await fetchTask.value
            guard let self, batchFetching.context.state == .completed else { return }
            checkForBatchFetching()
        }
    }

    func checkForBatchFetching() {
        if isDragging || isTracking {
            return
        }
        beginBatchFetchingIfNeeded(contentOffset: contentOffset, velocity: .zero)
    }

    // MARK: ScrollViewInterceptor defaults

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        // Advance ranges smoothly across tall cells so upcoming cells enter `.preload` / `.display`
        // ahead of cell dequeue even when no cell boundary was crossed yet.
        if window != nil {
            let offset = scrollView.contentOffset
            let viewSize = bounds.size
            let dy = abs(offset.y - listState.lastRangeUpdateContentOffset.y)
            let dx = abs(offset.x - listState.lastRangeUpdateContentOffset.x)
            if (viewSize.height > 0 && dy >= viewSize.height * 0.15)
                || (viewSize.width > 0 && dx >= viewSize.width * 0.15) {
                listState.lastRangeUpdateContentOffset = offset
                rangeController.setNeedsUpdate()
            }
        }
        if tracksScrollOffsetDelta {
            scrollTracker.scrollViewDidScroll(
                contentOffset: scrollView.contentOffset,
                scrollableDirections: scrollableDirections
            )
        }
        if interfaceState(for: rangeController).contains(.visible) {
            checkForBatchFetching()
        }
        sendVisibilityEvent(.visibleRectChanged, in: scrollView)
        notifyScroll(scrollView)
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        rangeController.contentHasBeenScrolled = true
        rangeController.update(rangeMode: .full)
        sendVisibilityEvent(.willBeginDragging, in: scrollView)
        notifyWillBeginDragging(scrollView)
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        scrollTracker.willEndDragging(velocity: velocity, scrollableDirections: scrollableDirections)
        beginBatchFetchingIfNeeded(contentOffset: targetContentOffset.pointee, velocity: velocity)
        notifyWillEndDragging(scrollView, velocity: velocity, targetContentOffset: &targetContentOffset.pointee)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        sendVisibilityEvent(.didEndDragging, in: scrollView)
        notifyDidEndDragging(scrollView, willDecelerate: decelerate)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        scrollTracker.didEndDecelerating()
        sendVisibilityEvent(.didStopScrolling, in: scrollView)
        notifyDidEndDecelerating(scrollView)
    }

    // MARK: DataControllerSource, RangeController, CellNodeInteractionDelegate, BatchFetchingScrollView defaults

    var dataControllerShouldEagerlyLayoutNodes: Bool {
        true
    }

    var dataControllerShouldSerializeNodeCreation: Bool {
        false
    }

    func shouldSynchronouslyProcessByDefault(_ changeSet: HierarchyChangeSet) -> Bool {
        if changeSet.includesReloadData {
            return false
        }
        if changeSet.countForAsyncLayout < 2 {
            return true
        }
        let contentSize = contentSize
        let boundsSize = bounds.size
        return contentSize.height <= boundsSize.height && contentSize.width <= boundsSize.width
    }

    func dataController(
        _ dataController: DataController,
        shouldSynchronouslyProcess changeSet: HierarchyChangeSet
    ) -> Bool {
        shouldSynchronouslyProcessByDefault(changeSet)
    }

    func visibleElements(for rangeController: RangeController) -> Set<CellElement> {
        visibleElements
    }

    func scrollDirection(for rangeController: RangeController) -> ScrollDirection {
        scrollDirection
    }

    func interfaceState(for rangeController: RangeController) -> InterfaceState {
        guard let node = owningListNode else { return [] }
        return RangeController.interfaceState(for: node, window: window)
    }

    func elementMap(for rangeController: RangeController) -> CellElementMap {
        dataController.visibleMap
    }

    var nameForRangeControllerDataSource: String {
        listDataSourceObject.map { String(describing: type(of: $0)) } ?? String(describing: type(of: self))
    }

    func rangeControllerShouldUpdateRanges(_ rangeController: RangeController) -> Bool {
        guard allowsRangeUpdates else { return false }
        listState.lastRangeUpdateContentOffset = contentOffset
        return true
    }

    func nodeDidInvalidateSize(_ node: CellNode) {
        listState.cellsForLayoutUpdates[ObjectIdentifier(node)] = node
        setNeedsLayout()
    }

    var batchFetchingScrollView: UIScrollView {
        self
    }

    var isListVisible: Bool {
        interfaceState(for: rangeController).contains(.visible)
    }

    var shouldRenderRTLLayout: Bool {
        false
    }

    var flipsHorizontallyInOppositeLayoutDirection: Bool {
        false
    }
}
