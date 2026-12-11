import Foundation
import KimeCore
import KimeData
import UIKit

/// The view a list's batch fetching inspects (implemented by `CollectionNodeView` and `TableNodeView`).
@MainActor package protocol BatchFetchingScrollView: AnyObject {
    var batchFetchingScrollView: UIScrollView { get }
    var scrollDirection: ScrollDirection { get }
    var scrollableDirections: ScrollDirection { get }
    var batchFetchingScrollableDirections: ScrollDirection { get }
    var leadingScreensForBatching: CGFloat { get }
    var isListVisible: Bool { get }
    var shouldRenderRTLLayout: Bool { get }
    var flipsHorizontallyInOppositeLayoutDirection: Bool { get }
}

package extension BatchFetchingScrollView {
    var batchFetchingScrollableDirections: ScrollDirection {
        scrollableDirections
    }
}

@MainActor package func shouldFetchBatch(
    for scrollView: some BatchFetchingScrollView,
    context: BatchContext,
    targetOffset: CGPoint,
    velocity: CGPoint,
    condition: (@MainActor (TimeInterval, Bool) -> Bool)?
) -> Bool {
    let view = scrollView.batchFetchingScrollView
    return BatchFetching.shouldFetchBatch(
        context: context,
        scrollDirection: scrollView.scrollDirection,
        scrollableDirections: scrollView.batchFetchingScrollableDirections,
        bounds: view.bounds,
        contentSize: view.contentSize,
        targetOffset: targetOffset,
        leadingScreens: scrollView.leadingScreensForBatching,
        visible: scrollView.isListVisible,
        shouldRenderRTLLayout: scrollView.shouldRenderRTLLayout,
        velocity: velocity,
        flipsHorizontallyInOppositeLayoutDirection: scrollView.flipsHorizontallyInOppositeLayoutDirection,
        delegate: condition
    )
}

/// Starts, tracks, and cancels the batch fetches of one list view.
@MainActor package final class BatchFetchCoordinator {
    package let context = BatchContext()
    package private(set) var fetchTask: Task<Void, Never>?
    package var needsCheckAfterUpdates = false

    package init() {}

    package func begin(_ fetch: @escaping @MainActor (BatchContext) async throws -> Bool) {
        guard !context.isFetching else { return }
        let context = context
        context.begin()
        fetchTask = Task { @MainActor [weak self] in
            try? await context.perform {
                try await fetch(context)
            }
            self?.fetchTask = nil
        }
    }

    package func cancel() {
        guard let fetchTask else {
            if context.isFetching {
                context.cancel()
            }
            return
        }
        fetchTask.cancel()
    }

    package func checkForBatchFetching(
        in scrollView: some BatchFetchingScrollView,
        targetOffset: CGPoint,
        velocity: CGPoint,
        condition: (@MainActor (TimeInterval, Bool) -> Bool)?,
        shouldBatchFetch: () -> Bool,
        fetch: @escaping @MainActor (BatchContext) async throws -> Bool
    ) {
        guard shouldBatchFetch(),
              shouldFetchBatch(
                  for: scrollView,
                  context: context,
                  targetOffset: targetOffset,
                  velocity: velocity,
                  condition: condition
              ) else {
            return
        }
        begin(fetch)
    }

    isolated deinit {
        fetchTask?.cancel()
    }
}
