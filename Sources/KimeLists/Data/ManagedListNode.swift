import Foundation
import KimeCore
import KimeData
import KimeDisplay
import KimeLayout
import Synchronization
import UIKit

/// Shared implementation base for `CollectionNode` and `TableNode`.
@MainActor package protocol ManagedListNode: Node, RangeManagingNode, RangeModeUpdating {
    associatedtype ListView: ManagedListView

    nonisolated var dataControllerBox: Mutex<WeakReference<DataController>> { get }
    var listView: ListView { get }
    var listViewIfLoaded: ListView? { get }
    var invalidUpdateHandler: InvalidBatchUpdateHandler? { get }
    var pendingTuningParameters: RangeTuningTable { get set }
    var pendingListRangeMode: LayoutRangeMode { get set }
    var pendingContentInset: UIEdgeInsets { get set }
    var pendingContentOffset: CGPoint { get set }
    var pendingListAnimatesContentOffset: Bool { get set }
    var pendingPagingEnabled: Bool { get set }
    var pendingInverted: Bool { get set }
    var pendingLeadingScreensForBatching: CGFloat { get set }

    func reloadData()
    func reloadData(completion: (@MainActor () -> Void)?)
}

package extension ManagedListNode {
    // MARK: Configuration helpers

    func setListContentOffset(_ contentOffset: CGPoint, animated: Bool) {
        if let view = listViewIfLoaded {
            view.setContentOffset(contentOffset, animated: animated)
        } else {
            pendingContentOffset = contentOffset
            pendingListAnimatesContentOffset = animated
        }
    }

    // MARK: Ranges

    func listTuningParameters(for rangeMode: LayoutRangeMode, rangeType: LayoutRangeType) -> RangeTuningParameters {
        if let view = listViewIfLoaded {
            return view.rangeController.tuningParameters(for: rangeMode, rangeType: rangeType)
        }
        guard rangeMode != .unspecified else { return .zero }
        return pendingTuningParameters[rangeMode, rangeType]
    }

    func setListTuningParameters(
        _ parameters: RangeTuningParameters,
        for rangeMode: LayoutRangeMode,
        rangeType: LayoutRangeType
    ) {
        if let view = listViewIfLoaded {
            view.rangeController.setTuningParameters(parameters, for: rangeMode, rangeType: rangeType)
            return
        }
        guard NonFatalAssertion.check(
            rangeMode != .unspecified,
            "Setting a range that is OOB for the configured tuning parameters"
        ) else {
            return
        }
        pendingTuningParameters[rangeMode, rangeType] = parameters
    }

    func updateListCurrentRange(with rangeMode: LayoutRangeMode) {
        if let view = listViewIfLoaded {
            view.rangeController.update(rangeMode: rangeMode)
        } else {
            pendingListRangeMode = rangeMode
        }
    }

    // MARK: Batch updates & reloading

    func performListBatchUpdates(
        animated: Bool,
        unloadedResult: Bool,
        reloadAsyncOnError: Bool,
        _ updates: () -> Void
    ) async throws -> Bool {
        guard let view = listViewIfLoaded else {
            updates()
            return unloadedResult
        }
        let waiter = AsyncResultWaiter<Bool>()
        do {
            try withoutActuallyEscaping(updates) { updates throws(InvalidBatchUpdateError) in
                try view.performBatch(animated: animated, updates: updates, completion: { waiter.deliver($0) })
            }
        } catch {
            if reloadAsyncOnError {
                await reloadListDataAsync(onlyIfLoaded: true)
            } else {
                view.reloadDataThroughDataController(completion: nil)
            }
            throw error
        }
        return try await waiter.wait()
    }

    func performListBatch(
        animated: Bool,
        callCompletionIfUnloaded: Bool,
        updates: (() -> Void)?,
        completion: (@MainActor (Bool) -> Void)?
    ) {
        guard let view = listViewIfLoaded else {
            updates?()
            if callCompletionIfUnloaded {
                completion?(true)
            }
            return
        }
        do {
            try view.performBatch(animated: animated, updates: updates, completion: completion)
        } catch {
            handleInvalidBatchUpdate(error)
        }
    }

    /// Reports an invalid batch to `invalidUpdateHandler` and reloads, or traps without a handler.
    func handleInvalidBatchUpdate(_ error: InvalidBatchUpdateError) {
        guard let invalidUpdateHandler else {
            fatalError(error.message)
        }
        invalidUpdateHandler(error)
        reloadData()
    }

    func reloadListDataAsync(onlyIfLoaded: Bool) async {
        if onlyIfLoaded, !isLoaded {
            return
        }
        let waiter = AsyncResultWaiter<Void>()
        reloadData(completion: { waiter.deliver(()) })
        _ = try? await waiter.wait()
    }

    func listOnDidFinishProcessingUpdates(_ completion: @escaping @MainActor @Sendable () -> Void) {
        guard let view = listViewIfLoaded else {
            completion()
            return
        }
        view.dataController.onDidFinishProcessingUpdates(completion)
    }

    func listOnDidFinishProcessingUpdates() async throws {
        guard let view = listViewIfLoaded else {
            try Task.checkCancellation()
            return
        }
        try await view.dataController.onDidFinishProcessingUpdates()
    }

    // MARK: Querying

    nonisolated func listIndexPath(for cellNode: CellNode) -> IndexPath? {
        guard let element = cellNode.collectionElement,
              let dataController = dataControllerBox.withLock({ $0.object }) else { return nil }
        return dataController.pendingMap.indexPath(element: element)
    }

    var listSectionCount: Int {
        let view = listView
        view.reloadDataInitiallyIfNeeded()
        return view.dataController.pendingMap.sectionCount
    }

    func listItemCount(section: Int) -> Int {
        let view = listView
        view.reloadDataInitiallyIfNeeded()
        return view.dataController.pendingMap.itemCount(section: section)
    }

    func listNode(indexPath: IndexPath) -> CellNode? {
        let view = listView
        view.reloadDataInitiallyIfNeeded()
        return view.dataController.pendingMap.element(indexPath: indexPath)?.node
    }

    // MARK: Lifecycle

    func applyCommonPendingState(to view: ListView, configure: () -> Void) {
        dataControllerBox.withLock { $0 = WeakReference(view.dataController) }
        configure()
        view.inverted = pendingInverted
        view.leadingScreensForBatching = pendingLeadingScreensForBatching
        #if !os(tvOS)
            view.isPagingEnabled = pendingPagingEnabled
        #endif
        if pendingContentInset != .zero {
            view.contentInset = pendingContentInset
        }
        if pendingContentOffset != .zero {
            view.setContentOffset(pendingContentOffset, animated: pendingListAnimatesContentOffset)
        }
        view.rangeController.layoutSource?.tuningParameters = pendingTuningParameters
        if pendingListRangeMode != .unspecified {
            view.rangeController.update(rangeMode: pendingListRangeMode)
        }
    }

    nonisolated func listTraitCollectionDidChange() {
        guard let dataController = dataControllerBox.withLock({ $0.object }) else { return }
        let box = WeakReference(dataController)
        MainThread.perform {
            box.object?.environmentDidChange()
        }
    }
}
