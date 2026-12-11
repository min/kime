import Foundation
import KimeCore
import KimeData
import KimeLayout
import UIKit

// Explicit UIKit delegate/data-source forwarders replacing upstream NSProxy/forwardingTarget.
// Intercepted callbacks route to the list view; non-intercepted callbacks forward to `target` or
// `dataSourceTarget`, and `responds(to:)` reflects only what the target implements.

@MainActor package protocol ScrollViewInterceptor: AnyObject {
    func scrollViewDidScroll(_ scrollView: UIScrollView)
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView)
    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    )
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool)
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView)
    func modelIdentifierForElement(at indexPath: IndexPath, in view: UIView) -> String?
    func indexPathForElement(withModelIdentifier identifier: String, in view: UIView) -> IndexPath?
}

@MainActor package class ScrollViewDelegateForwarder: NSObject, UIScrollViewDelegate, UIDataSourceModelAssociation {
    package static let forwardedScrollViewSelectors: Set<Selector> = [
        #selector(UIScrollViewDelegate.scrollViewDidZoom(_:)),
        #selector(UIScrollViewDelegate.scrollViewWillBeginDecelerating(_:)),
        #selector(UIScrollViewDelegate.scrollViewDidEndScrollingAnimation(_:)),
        #selector(UIScrollViewDelegate.viewForZooming(in:)),
        #selector(UIScrollViewDelegate.scrollViewWillBeginZooming(_:with:)),
        #selector(UIScrollViewDelegate.scrollViewDidEndZooming(_:with:atScale:)),
        #selector(UIScrollViewDelegate.scrollViewShouldScrollToTop(_:)),
        #selector(UIScrollViewDelegate.scrollViewDidScrollToTop(_:)),
        #selector(UIScrollViewDelegate.scrollViewDidChangeAdjustedContentInset(_:)),
    ]

    package weak var target: AnyObject?
    package weak var dataSourceTarget: AnyObject?

    package init(target: AnyObject?) {
        self.target = target
        super.init()
    }

    package class var forwardedSelectors: Set<Selector> {
        forwardedScrollViewSelectors
    }

    package class var forwardedDataSourceSelectors: Set<Selector> {
        []
    }

    package var scrollInterceptor: (any ScrollViewInterceptor)? {
        nil
    }

    nonisolated package override func responds(to aSelector: Selector!) -> Bool {
        guard let aSelector else { return false }
        guard Thread.isMainThread else { return super.responds(to: aSelector) }
        let forwarded = MainActor.assumeIsolated { () -> Bool? in
            guard type(of: self).forwardedSelectors.contains(aSelector) else { return nil }
            return receiver(for: aSelector) != nil
        }
        return forwarded ?? super.responds(to: aSelector)
    }

    package func receiver(for selector: Selector) -> NSObjectProtocol? {
        if type(of: self).forwardedDataSourceSelectors.contains(selector),
           let dataSource = dataSourceTarget as? NSObjectProtocol, dataSource.responds(to: selector) {
            return dataSource
        }
        if let delegate = target as? NSObjectProtocol, delegate.responds(to: selector) {
            return delegate
        }
        return nil
    }

    private var scrollTarget: (any UIScrollViewDelegate)? {
        target as? any UIScrollViewDelegate
    }
}

package extension ScrollViewDelegateForwarder {
    // MARK: Intercepted

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        scrollInterceptor?.scrollViewDidScroll(scrollView)
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        scrollInterceptor?.scrollViewWillBeginDragging(scrollView)
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        scrollInterceptor?.scrollViewWillEndDragging(
            scrollView,
            withVelocity: velocity,
            targetContentOffset: targetContentOffset
        )
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        scrollInterceptor?.scrollViewDidEndDragging(scrollView, willDecelerate: decelerate)
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        scrollInterceptor?.scrollViewDidEndDecelerating(scrollView)
    }

    func modelIdentifierForElement(at idx: IndexPath, in view: UIView) -> String? {
        scrollInterceptor?.modelIdentifierForElement(at: idx, in: view)
    }

    func indexPathForElement(withModelIdentifier identifier: String, in view: UIView) -> IndexPath? {
        scrollInterceptor?.indexPathForElement(withModelIdentifier: identifier, in: view)
    }

    // MARK: Forwarded

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        scrollTarget?.scrollViewDidZoom?(scrollView)
    }

    func scrollViewWillBeginDecelerating(_ scrollView: UIScrollView) {
        scrollTarget?.scrollViewWillBeginDecelerating?(scrollView)
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        scrollTarget?.scrollViewDidEndScrollingAnimation?(scrollView)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        scrollTarget?.viewForZooming?(in: scrollView) ?? nil
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        scrollTarget?.scrollViewWillBeginZooming?(scrollView, with: view)
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        scrollTarget?.scrollViewDidEndZooming?(scrollView, with: view, atScale: scale)
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        scrollTarget?.scrollViewShouldScrollToTop?(scrollView) ?? true
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        scrollTarget?.scrollViewDidScrollToTop?(scrollView)
    }

    func scrollViewDidChangeAdjustedContentInset(_ scrollView: UIScrollView) {
        scrollTarget?.scrollViewDidChangeAdjustedContentInset?(scrollView)
    }
}

// MARK: - Table

@MainActor package protocol TableViewInterceptor: ScrollViewInterceptor {
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell
    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat
    func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath?
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath)
    func tableView(_ tableView: UITableView, willDeselectRowAt indexPath: IndexPath) -> IndexPath?
    func tableView(_ tableView: UITableView, didDeselectRowAt indexPath: IndexPath)
    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool
    func tableView(_ tableView: UITableView, didHighlightRowAt indexPath: IndexPath)
    func tableView(_ tableView: UITableView, didUnhighlightRowAt indexPath: IndexPath)
    func tableView(_ tableView: UITableView, shouldShowMenuForRowAt indexPath: IndexPath) -> Bool
    func tableView(
        _ tableView: UITableView,
        canPerformAction action: Selector,
        forRowAt indexPath: IndexPath,
        withSender sender: Any?
    ) -> Bool
    func tableView(
        _ tableView: UITableView,
        performAction action: Selector,
        forRowAt indexPath: IndexPath,
        withSender sender: Any?
    )
    func numberOfSections(in tableView: UITableView) -> Int
    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int
    func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool
    func tableView(_ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath)
    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath)
    func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath)
}

@MainActor
package final class TableViewForwarder: ScrollViewDelegateForwarder, UITableViewDataSource, UITableViewDelegate,
    UITableViewDataSourcePrefetching {
    package static let forwardedTableDataSourceSelectors: Set<Selector> = [
        #selector(UITableViewDataSource.tableView(_:titleForHeaderInSection:)),
        #selector(UITableViewDataSource.tableView(_:titleForFooterInSection:)),
        #selector(UITableViewDataSource.tableView(_:canEditRowAt:)),
        #selector(UITableViewDataSource.tableView(_:commit:forRowAt:)),
        #selector(UITableViewDataSource.sectionIndexTitles(for:)),
        #selector(UITableViewDataSource.tableView(_:sectionForSectionIndexTitle:at:)),
        #selector(UITableViewDataSourcePrefetching.tableView(_:prefetchRowsAt:)),
        #selector(UITableViewDataSourcePrefetching.tableView(_:cancelPrefetchingForRowsAt:)),
    ]

    package static let forwardedTableSelectors: Set<Selector> = forwardedTableDataSourceSelectors.union([
        #selector(UITableViewDelegate.tableView(_:viewForHeaderInSection:)),
        #selector(UITableViewDelegate.tableView(_:viewForFooterInSection:)),
        #selector(UITableViewDelegate.tableView(_:heightForHeaderInSection:)),
        #selector(UITableViewDelegate.tableView(_:heightForFooterInSection:)),
        #selector(UITableViewDelegate.tableView(_:estimatedHeightForRowAt:)),
        #selector(UITableViewDelegate.tableView(_:estimatedHeightForHeaderInSection:)),
        #selector(UITableViewDelegate.tableView(_:estimatedHeightForFooterInSection:)),
        #selector(UITableViewDelegate.tableView(_:willDisplayHeaderView:forSection:)),
        #selector(UITableViewDelegate.tableView(_:willDisplayFooterView:forSection:)),
        #selector(UITableViewDelegate.tableView(_:didEndDisplayingHeaderView:forSection:)),
        #selector(UITableViewDelegate.tableView(_:didEndDisplayingFooterView:forSection:)),
        #selector(UITableViewDelegate.tableView(_:accessoryButtonTappedForRowWith:)),
        #selector(UITableViewDelegate.tableView(_:canPerformPrimaryActionForRowAt:)),
        #selector(UITableViewDelegate.tableView(_:performPrimaryActionForRowAt:)),
        #selector(UITableViewDelegate.tableView(_:editingStyleForRowAt:)),
        #selector(UITableViewDelegate.tableView(_:shouldIndentWhileEditingRowAt:)),
        #selector(UITableViewDelegate.tableView(_:targetIndexPathForMoveFromRowAt:toProposedIndexPath:)),
        #selector(UITableViewDelegate.tableView(_:indentationLevelForRowAt:)),
        #selector(UITableViewDelegate.tableView(_:canFocusRowAt:)),
        #selector(UITableViewDelegate.tableView(_:shouldUpdateFocusIn:)),
        #selector(UITableViewDelegate.tableView(_:didUpdateFocusIn:with:)),
        #selector(UITableViewDelegate.indexPathForPreferredFocusedView(in:)),
        #selector(UITableViewDelegate.tableView(_:contextMenuConfigurationForRowAt:point:)),
        #selector(UITableViewDelegate.tableView(_:previewForHighlightingContextMenuWithConfiguration:)),
        #selector(UITableViewDelegate.tableView(_:previewForDismissingContextMenuWithConfiguration:)),
        #selector(UITableViewDelegate.tableView(_:willDisplayContextMenu:animator:)),
        #selector(UITableViewDelegate.tableView(_:willEndContextMenuInteraction:animator:)),
    ]).union(iOSOnlyTableSelectors)

    private static let iOSOnlyTableSelectors: Set<Selector> = {
        #if os(tvOS)
            return []
        #else
            return [
                #selector(UITableViewDelegate.tableView(_:titleForDeleteConfirmationButtonForRowAt:)),
                #selector(UITableViewDelegate.tableView(_:leadingSwipeActionsConfigurationForRowAt:)),
                #selector(UITableViewDelegate.tableView(_:trailingSwipeActionsConfigurationForRowAt:)),
                #selector(UITableViewDelegate.tableView(_:willBeginEditingRowAt:)),
                #selector(UITableViewDelegate.tableView(_:didEndEditingRowAt:)),
                #selector(UITableViewDelegate.tableView(_:selectionFollowsFocusForRowAt:)),
                #selector(UITableViewDelegate.tableView(_:shouldSpringLoadRowAt:with:)),
                #selector(UITableViewDelegate.tableView(_:shouldBeginMultipleSelectionInteractionAt:)),
                #selector(UITableViewDelegate.tableView(_:didBeginMultipleSelectionInteractionAt:)),
                #selector(UITableViewDelegate.tableViewDidEndMultipleSelectionInteraction(_:)),
                #selector(UITableViewDelegate.tableView(_:willPerformPreviewActionForMenuWith:animator:)),
            ]
        #endif
    }()

    package weak var interceptor: (any TableViewInterceptor)?

    package init(target: AnyObject?, interceptor: any TableViewInterceptor) {
        self.interceptor = interceptor
        super.init(target: target)
    }

    package override class var forwardedSelectors: Set<Selector> {
        forwardedScrollViewSelectors.union(forwardedTableSelectors)
    }

    package override class var forwardedDataSourceSelectors: Set<Selector> {
        forwardedTableDataSourceSelectors
    }

    package override var scrollInterceptor: (any ScrollViewInterceptor)? {
        interceptor
    }

    private var delegate: (any UITableViewDelegate)? {
        target as? any UITableViewDelegate
    }

    private func dataSource(_ selector: Selector) -> (any UITableViewDataSource)? {
        receiver(for: selector) as? any UITableViewDataSource
    }

    private func prefetcher(_ selector: Selector) -> (any UITableViewDataSourcePrefetching)? {
        receiver(for: selector) as? any UITableViewDataSourcePrefetching
    }
}

package extension TableViewForwarder {
    // MARK: Intercepted

    func numberOfSections(in tableView: UITableView) -> Int {
        interceptor?.numberOfSections(in: tableView) ?? 0
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        interceptor?.tableView(tableView, numberOfRowsInSection: section) ?? 0
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        interceptor?.tableView(tableView, cellForRowAt: indexPath) ?? UITableViewCell()
    }

    func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        interceptor?.tableView(tableView, canMoveRowAt: indexPath) ?? false
    }

    func tableView(_ tableView: UITableView, moveRowAt source: IndexPath, to destination: IndexPath) {
        interceptor?.tableView(tableView, moveRowAt: source, to: destination)
    }

    func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        interceptor?.tableView(tableView, heightForRowAt: indexPath) ?? 0
    }

    func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        interceptor?.tableView(tableView, willSelectRowAt: indexPath) ?? indexPath
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        interceptor?.tableView(tableView, didSelectRowAt: indexPath)
    }

    func tableView(_ tableView: UITableView, willDeselectRowAt indexPath: IndexPath) -> IndexPath? {
        interceptor?.tableView(tableView, willDeselectRowAt: indexPath) ?? indexPath
    }

    func tableView(_ tableView: UITableView, didDeselectRowAt indexPath: IndexPath) {
        interceptor?.tableView(tableView, didDeselectRowAt: indexPath)
    }

    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        interceptor?.tableView(tableView, shouldHighlightRowAt: indexPath) ?? true
    }

    func tableView(_ tableView: UITableView, didHighlightRowAt indexPath: IndexPath) {
        interceptor?.tableView(tableView, didHighlightRowAt: indexPath)
    }

    func tableView(_ tableView: UITableView, didUnhighlightRowAt indexPath: IndexPath) {
        interceptor?.tableView(tableView, didUnhighlightRowAt: indexPath)
    }

    func tableView(_ tableView: UITableView, shouldShowMenuForRowAt indexPath: IndexPath) -> Bool {
        interceptor?.tableView(tableView, shouldShowMenuForRowAt: indexPath) ?? false
    }

    func tableView(
        _ tableView: UITableView,
        canPerformAction action: Selector,
        forRowAt indexPath: IndexPath,
        withSender sender: Any?
    ) -> Bool {
        interceptor?.tableView(tableView, canPerformAction: action, forRowAt: indexPath, withSender: sender) ?? false
    }

    func tableView(
        _ tableView: UITableView,
        performAction action: Selector,
        forRowAt indexPath: IndexPath,
        withSender sender: Any?
    ) {
        interceptor?.tableView(tableView, performAction: action, forRowAt: indexPath, withSender: sender)
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        interceptor?.tableView(tableView, willDisplay: cell, forRowAt: indexPath)
    }

    func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        interceptor?.tableView(tableView, didEndDisplaying: cell, forRowAt: indexPath)
    }

    // MARK: Forwarded

    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        delegate?.tableView?(tableView, viewForHeaderInSection: section) ?? nil
    }

    func tableView(_ tableView: UITableView, viewForFooterInSection section: Int) -> UIView? {
        delegate?.tableView?(tableView, viewForFooterInSection: section) ?? nil
    }

    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        delegate?.tableView?(tableView, heightForHeaderInSection: section) ?? tableView.sectionHeaderHeight
    }

    func tableView(_ tableView: UITableView, heightForFooterInSection section: Int) -> CGFloat {
        delegate?.tableView?(tableView, heightForFooterInSection: section) ?? tableView.sectionFooterHeight
    }

    func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
        delegate?.tableView?(tableView, estimatedHeightForRowAt: indexPath) ?? tableView.estimatedRowHeight
    }

    func tableView(_ tableView: UITableView, estimatedHeightForHeaderInSection section: Int) -> CGFloat {
        delegate?.tableView?(tableView, estimatedHeightForHeaderInSection: section) ?? tableView
            .estimatedSectionHeaderHeight
    }

    func tableView(_ tableView: UITableView, estimatedHeightForFooterInSection section: Int) -> CGFloat {
        delegate?.tableView?(tableView, estimatedHeightForFooterInSection: section) ?? tableView
            .estimatedSectionFooterHeight
    }

    func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        delegate?.tableView?(tableView, willDisplayHeaderView: view, forSection: section)
    }

    func tableView(_ tableView: UITableView, willDisplayFooterView view: UIView, forSection section: Int) {
        delegate?.tableView?(tableView, willDisplayFooterView: view, forSection: section)
    }

    func tableView(_ tableView: UITableView, didEndDisplayingHeaderView view: UIView, forSection section: Int) {
        delegate?.tableView?(tableView, didEndDisplayingHeaderView: view, forSection: section)
    }

    func tableView(_ tableView: UITableView, didEndDisplayingFooterView view: UIView, forSection section: Int) {
        delegate?.tableView?(tableView, didEndDisplayingFooterView: view, forSection: section)
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        dataSource(#selector(UITableViewDataSource.tableView(_:titleForHeaderInSection:)))?
            .tableView?(tableView, titleForHeaderInSection: section) ?? nil
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        dataSource(#selector(UITableViewDataSource.tableView(_:titleForFooterInSection:)))?
            .tableView?(tableView, titleForFooterInSection: section) ?? nil
    }

    func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        dataSource(#selector(UITableViewDataSource.tableView(_:canEditRowAt:)))?
            .tableView?(tableView, canEditRowAt: indexPath) ?? false
    }

    func tableView(
        _ tableView: UITableView,
        commit style: UITableViewCell.EditingStyle,
        forRowAt indexPath: IndexPath
    ) {
        dataSource(#selector(UITableViewDataSource.tableView(_:commit:forRowAt:)))?
            .tableView?(tableView, commit: style, forRowAt: indexPath)
    }

    func sectionIndexTitles(for tableView: UITableView) -> [String]? {
        dataSource(#selector(UITableViewDataSource.sectionIndexTitles(for:)))?
            .sectionIndexTitles?(for: tableView) ?? nil
    }

    func tableView(_ tableView: UITableView, sectionForSectionIndexTitle title: String, at index: Int) -> Int {
        dataSource(#selector(UITableViewDataSource.tableView(_:sectionForSectionIndexTitle:at:)))?
            .tableView?(tableView, sectionForSectionIndexTitle: title, at: index) ?? index
    }

    func tableView(_ tableView: UITableView, prefetchRowsAt indexPaths: [IndexPath]) {
        prefetcher(#selector(UITableViewDataSourcePrefetching.tableView(_:prefetchRowsAt:)))?
            .tableView(tableView, prefetchRowsAt: indexPaths)
    }

    func tableView(_ tableView: UITableView, cancelPrefetchingForRowsAt indexPaths: [IndexPath]) {
        prefetcher(#selector(UITableViewDataSourcePrefetching.tableView(_:cancelPrefetchingForRowsAt:)))?
            .tableView?(tableView, cancelPrefetchingForRowsAt: indexPaths)
    }

    func tableView(_ tableView: UITableView, accessoryButtonTappedForRowWith indexPath: IndexPath) {
        delegate?.tableView?(tableView, accessoryButtonTappedForRowWith: indexPath)
    }

    func tableView(_ tableView: UITableView, canPerformPrimaryActionForRowAt indexPath: IndexPath) -> Bool {
        delegate?.tableView?(tableView, canPerformPrimaryActionForRowAt: indexPath) ?? true
    }

    func tableView(_ tableView: UITableView, performPrimaryActionForRowAt indexPath: IndexPath) {
        delegate?.tableView?(tableView, performPrimaryActionForRowAt: indexPath)
    }

    func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell
        .EditingStyle {
        delegate?.tableView?(tableView, editingStyleForRowAt: indexPath) ?? .delete
    }

    func tableView(_ tableView: UITableView, shouldIndentWhileEditingRowAt indexPath: IndexPath) -> Bool {
        delegate?.tableView?(tableView, shouldIndentWhileEditingRowAt: indexPath) ?? true
    }

    func tableView(
        _ tableView: UITableView,
        targetIndexPathForMoveFromRowAt source: IndexPath,
        toProposedIndexPath proposed: IndexPath
    ) -> IndexPath {
        delegate?
            .tableView?(tableView, targetIndexPathForMoveFromRowAt: source, toProposedIndexPath: proposed) ?? proposed
    }

    func tableView(_ tableView: UITableView, indentationLevelForRowAt indexPath: IndexPath) -> Int {
        delegate?.tableView?(tableView, indentationLevelForRowAt: indexPath) ?? 0
    }

    func tableView(_ tableView: UITableView, canFocusRowAt indexPath: IndexPath) -> Bool {
        delegate?.tableView?(tableView, canFocusRowAt: indexPath) ?? true
    }

    func tableView(_ tableView: UITableView, shouldUpdateFocusIn context: UITableViewFocusUpdateContext) -> Bool {
        delegate?.tableView?(tableView, shouldUpdateFocusIn: context) ?? true
    }

    func tableView(
        _ tableView: UITableView,
        didUpdateFocusIn context: UITableViewFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        delegate?.tableView?(tableView, didUpdateFocusIn: context, with: coordinator)
    }

    func indexPathForPreferredFocusedView(in tableView: UITableView) -> IndexPath? {
        delegate?.indexPathForPreferredFocusedView?(in: tableView) ?? nil
    }

    func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        delegate?.tableView?(tableView, contextMenuConfigurationForRowAt: indexPath, point: point) ?? nil
    }

    func tableView(
        _ tableView: UITableView,
        previewForHighlightingContextMenuWithConfiguration config: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        delegate?.tableView?(tableView, previewForHighlightingContextMenuWithConfiguration: config) ?? nil
    }

    func tableView(
        _ tableView: UITableView,
        previewForDismissingContextMenuWithConfiguration config: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        delegate?.tableView?(tableView, previewForDismissingContextMenuWithConfiguration: config) ?? nil
    }

    func tableView(
        _ tableView: UITableView,
        willDisplayContextMenu config: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        delegate?.tableView?(tableView, willDisplayContextMenu: config, animator: animator)
    }

    func tableView(
        _ tableView: UITableView,
        willEndContextMenuInteraction config: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        delegate?.tableView?(tableView, willEndContextMenuInteraction: config, animator: animator)
    }

    #if !os(tvOS)
        func tableView(
            _ tableView: UITableView,
            titleForDeleteConfirmationButtonForRowAt indexPath: IndexPath
        ) -> String? {
            delegate?.tableView?(tableView, titleForDeleteConfirmationButtonForRowAt: indexPath) ?? nil
        }

        func tableView(
            _ tableView: UITableView,
            leadingSwipeActionsConfigurationForRowAt indexPath: IndexPath
        ) -> UISwipeActionsConfiguration? {
            delegate?.tableView?(tableView, leadingSwipeActionsConfigurationForRowAt: indexPath) ?? nil
        }

        func tableView(
            _ tableView: UITableView,
            trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
        ) -> UISwipeActionsConfiguration? {
            delegate?.tableView?(tableView, trailingSwipeActionsConfigurationForRowAt: indexPath) ?? nil
        }

        func tableView(_ tableView: UITableView, willBeginEditingRowAt indexPath: IndexPath) {
            delegate?.tableView?(tableView, willBeginEditingRowAt: indexPath)
        }

        func tableView(_ tableView: UITableView, didEndEditingRowAt indexPath: IndexPath?) {
            delegate?.tableView?(tableView, didEndEditingRowAt: indexPath)
        }

        func tableView(_ tableView: UITableView, selectionFollowsFocusForRowAt indexPath: IndexPath) -> Bool {
            delegate?.tableView?(tableView, selectionFollowsFocusForRowAt: indexPath) ?? tableView.selectionFollowsFocus
        }

        func tableView(
            _ tableView: UITableView,
            shouldSpringLoadRowAt indexPath: IndexPath,
            with context: any UISpringLoadedInteractionContext
        ) -> Bool {
            delegate?.tableView?(tableView, shouldSpringLoadRowAt: indexPath, with: context) ?? true
        }

        func tableView(
            _ tableView: UITableView,
            shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath
        ) -> Bool {
            delegate?.tableView?(tableView, shouldBeginMultipleSelectionInteractionAt: indexPath) ?? false
        }

        func tableView(_ tableView: UITableView, didBeginMultipleSelectionInteractionAt indexPath: IndexPath) {
            delegate?.tableView?(tableView, didBeginMultipleSelectionInteractionAt: indexPath)
        }

        func tableViewDidEndMultipleSelectionInteraction(_ tableView: UITableView) {
            delegate?.tableViewDidEndMultipleSelectionInteraction?(tableView)
        }

        func tableView(
            _ tableView: UITableView,
            willPerformPreviewActionForMenuWith config: UIContextMenuConfiguration,
            animator: any UIContextMenuInteractionCommitAnimating
        ) {
            delegate?.tableView?(tableView, willPerformPreviewActionForMenuWith: config, animator: animator)
        }
    #endif
}

// MARK: - Collection

@MainActor package protocol CollectionViewInterceptor: ScrollViewInterceptor {
    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell
    func collectionView(
        _ collectionView: UICollectionView,
        layout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize
    func collectionView(
        _ collectionView: UICollectionView,
        layout: UICollectionViewLayout,
        insetForSectionAt section: Int
    ) -> UIEdgeInsets
    func collectionView(
        _ collectionView: UICollectionView,
        layout: UICollectionViewLayout,
        minimumLineSpacingForSectionAt section: Int
    ) -> CGFloat
    func collectionView(
        _ collectionView: UICollectionView,
        layout: UICollectionViewLayout,
        minimumInteritemSpacingForSectionAt section: Int
    ) -> CGFloat
    func collectionView(
        _ collectionView: UICollectionView,
        layout: UICollectionViewLayout,
        referenceSizeForHeaderInSection section: Int
    ) -> CGSize
    func collectionView(
        _ collectionView: UICollectionView,
        layout: UICollectionViewLayout,
        referenceSizeForFooterInSection section: Int
    ) -> CGSize
    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView
    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool
    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath)
    func collectionView(_ collectionView: UICollectionView, shouldDeselectItemAt indexPath: IndexPath) -> Bool
    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath)
    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool
    func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath)
    func collectionView(_ collectionView: UICollectionView, didUnhighlightItemAt indexPath: IndexPath)
    func collectionView(_ collectionView: UICollectionView, shouldShowMenuForItemAt indexPath: IndexPath) -> Bool
    func collectionView(
        _ collectionView: UICollectionView,
        canPerformAction action: Selector,
        forItemAt indexPath: IndexPath,
        withSender sender: Any?
    ) -> Bool
    func collectionView(
        _ collectionView: UICollectionView,
        performAction action: Selector,
        forItemAt indexPath: IndexPath,
        withSender sender: Any?
    )
    func numberOfSections(in collectionView: UICollectionView) -> Int
    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int
    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    )
    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    )
    func collectionView(
        _ collectionView: UICollectionView,
        willDisplaySupplementaryView view: UICollectionReusableView,
        forElementKind elementKind: String,
        at indexPath: IndexPath
    )
    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplayingSupplementaryView view: UICollectionReusableView,
        forElementOfKind elementKind: String,
        at indexPath: IndexPath
    )
    func collectionView(_ collectionView: UICollectionView, canMoveItemAt indexPath: IndexPath) -> Bool
    func collectionView(
        _ collectionView: UICollectionView,
        moveItemAt sourceIndexPath: IndexPath,
        to destinationIndexPath: IndexPath
    )
}

@MainActor package final class CollectionViewForwarder: ScrollViewDelegateForwarder, UICollectionViewDataSource,
    UICollectionViewDelegateFlowLayout, UICollectionViewDataSourcePrefetching {
    package static let forwardedCollectionDataSourceSelectors: Set<Selector> = [
        #selector(UICollectionViewDataSource.indexTitles(for:)),
        #selector(UICollectionViewDataSource.collectionView(_:indexPathForIndexTitle:at:)),
        #selector(UICollectionViewDataSourcePrefetching.collectionView(_:prefetchItemsAt:)),
        #selector(UICollectionViewDataSourcePrefetching.collectionView(_:cancelPrefetchingForItemsAt:)),
    ]

    package static let forwardedCollectionSelectors: Set<Selector> = forwardedCollectionDataSourceSelectors.union([
        #selector(UICollectionViewDelegate.collectionView(_:transitionLayoutForOldLayout:newLayout:)),
        #selector(UICollectionViewDelegate.collectionView(_:targetContentOffsetForProposedContentOffset:)),
        #selector(UICollectionViewDelegate
            .collectionView(
                _:targetIndexPathForMoveOfItemFromOriginalIndexPath:atCurrentIndexPath:toProposedIndexPath:
            )),
        #selector(UICollectionViewDelegate.collectionView(_:canPerformPrimaryActionForItemAt:)),
        #selector(UICollectionViewDelegate.collectionView(_:performPrimaryActionForItemAt:)),
        #selector(UICollectionViewDelegate.collectionView(_:canEditItemAt:)),
        #selector(UICollectionViewDelegate.collectionView(_:canFocusItemAt:)),
        #selector(UICollectionViewDelegate.collectionView(_:shouldUpdateFocusIn:)),
        #selector(UICollectionViewDelegate.collectionView(_:didUpdateFocusIn:with:)),
        #selector(UICollectionViewDelegate.indexPathForPreferredFocusedView(in:)),
        #selector(UICollectionViewDelegate.collectionView(_:contextMenuConfigurationForItemsAt:point:)),
        #selector(UICollectionViewDelegate.collectionView(_:contextMenuConfiguration:highlightPreviewForItemAt:)),
        #selector(UICollectionViewDelegate.collectionView(_:contextMenuConfiguration:dismissalPreviewForItemAt:)),
        #selector(UICollectionViewDelegate.collectionView(_:willDisplayContextMenu:animator:)),
        #selector(UICollectionViewDelegate.collectionView(_:willEndContextMenuInteraction:animator:)),
    ]).union(iOSOnlyCollectionSelectors)

    private static let iOSOnlyCollectionSelectors: Set<Selector> = {
        #if os(tvOS)
            return []
        #else
            return [
                #selector(UICollectionViewDelegate.collectionView(_:selectionFollowsFocusForItemAt:)),
                #selector(UICollectionViewDelegate.collectionView(_:shouldSpringLoadItemAt:with:)),
                #selector(UICollectionViewDelegate.collectionViewDidEndMultipleSelectionInteraction(_:)),
                #selector(UICollectionViewDelegate.collectionView(_:sceneActivationConfigurationForItemAt:point:)),
                #selector(UICollectionViewDelegate.collectionView(_:shouldBeginMultipleSelectionInteractionAt:)),
                #selector(UICollectionViewDelegate.collectionView(_:didBeginMultipleSelectionInteractionAt:)),
                #selector(UICollectionViewDelegate.collectionView(_:willPerformPreviewActionForMenuWith:animator:)),
            ]
        #endif
    }()

    package weak var interceptor: (any CollectionViewInterceptor)?

    package init(target: AnyObject?, interceptor: any CollectionViewInterceptor) {
        self.interceptor = interceptor
        super.init(target: target)
    }

    package override class var forwardedSelectors: Set<Selector> {
        forwardedScrollViewSelectors.union(forwardedCollectionSelectors)
    }

    package override class var forwardedDataSourceSelectors: Set<Selector> {
        forwardedCollectionDataSourceSelectors
    }

    package override var scrollInterceptor: (any ScrollViewInterceptor)? {
        interceptor
    }

    private var delegate: (any UICollectionViewDelegate)? {
        target as? any UICollectionViewDelegate
    }

    private func dataSource(_ selector: Selector) -> (any UICollectionViewDataSource)? {
        receiver(for: selector) as? any UICollectionViewDataSource
    }

    private func prefetcher(_ selector: Selector) -> (any UICollectionViewDataSourcePrefetching)? {
        receiver(for: selector) as? any UICollectionViewDataSourcePrefetching
    }
}

package extension CollectionViewForwarder {
    // MARK: Intercepted

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        interceptor?.numberOfSections(in: collectionView) ?? 0
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        interceptor?.collectionView(collectionView, numberOfItemsInSection: section) ?? 0
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        interceptor?.collectionView(collectionView, cellForItemAt: indexPath) ?? UICollectionViewCell()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        interceptor?
            .collectionView(collectionView, viewForSupplementaryElementOfKind: kind, at: indexPath) ??
            UICollectionReusableView()
    }

    func collectionView(_ collectionView: UICollectionView, canMoveItemAt indexPath: IndexPath) -> Bool {
        interceptor?.collectionView(collectionView, canMoveItemAt: indexPath) ?? false
    }

    func collectionView(_ collectionView: UICollectionView, moveItemAt source: IndexPath, to destination: IndexPath) {
        interceptor?.collectionView(collectionView, moveItemAt: source, to: destination)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        interceptor?.collectionView(collectionView, layout: layout, sizeForItemAt: indexPath) ?? .zero
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout: UICollectionViewLayout,
        insetForSectionAt section: Int
    ) -> UIEdgeInsets {
        interceptor?.collectionView(collectionView, layout: layout, insetForSectionAt: section) ?? .zero
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout: UICollectionViewLayout,
        minimumLineSpacingForSectionAt section: Int
    ) -> CGFloat {
        interceptor?.collectionView(collectionView, layout: layout, minimumLineSpacingForSectionAt: section) ?? 0
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout: UICollectionViewLayout,
        minimumInteritemSpacingForSectionAt section: Int
    ) -> CGFloat {
        interceptor?.collectionView(collectionView, layout: layout, minimumInteritemSpacingForSectionAt: section) ?? 0
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout: UICollectionViewLayout,
        referenceSizeForHeaderInSection section: Int
    ) -> CGSize {
        interceptor?.collectionView(collectionView, layout: layout, referenceSizeForHeaderInSection: section) ?? .zero
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout: UICollectionViewLayout,
        referenceSizeForFooterInSection section: Int
    ) -> CGSize {
        interceptor?.collectionView(collectionView, layout: layout, referenceSizeForFooterInSection: section) ?? .zero
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        interceptor?.collectionView(collectionView, shouldSelectItemAt: indexPath) ?? true
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        interceptor?.collectionView(collectionView, didSelectItemAt: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, shouldDeselectItemAt indexPath: IndexPath) -> Bool {
        interceptor?.collectionView(collectionView, shouldDeselectItemAt: indexPath) ?? true
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        interceptor?.collectionView(collectionView, didDeselectItemAt: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        interceptor?.collectionView(collectionView, shouldHighlightItemAt: indexPath) ?? true
    }

    func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        interceptor?.collectionView(collectionView, didHighlightItemAt: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, didUnhighlightItemAt indexPath: IndexPath) {
        interceptor?.collectionView(collectionView, didUnhighlightItemAt: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, shouldShowMenuForItemAt indexPath: IndexPath) -> Bool {
        interceptor?.collectionView(collectionView, shouldShowMenuForItemAt: indexPath) ?? false
    }

    func collectionView(
        _ collectionView: UICollectionView,
        canPerformAction action: Selector,
        forItemAt indexPath: IndexPath,
        withSender sender: Any?
    ) -> Bool {
        interceptor?
            .collectionView(collectionView, canPerformAction: action, forItemAt: indexPath, withSender: sender) ?? false
    }

    func collectionView(
        _ collectionView: UICollectionView,
        performAction action: Selector,
        forItemAt indexPath: IndexPath,
        withSender sender: Any?
    ) {
        interceptor?.collectionView(collectionView, performAction: action, forItemAt: indexPath, withSender: sender)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        interceptor?.collectionView(collectionView, willDisplay: cell, forItemAt: indexPath)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        interceptor?.collectionView(collectionView, didEndDisplaying: cell, forItemAt: indexPath)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplaySupplementaryView view: UICollectionReusableView,
        forElementKind kind: String,
        at indexPath: IndexPath
    ) {
        interceptor?.collectionView(
            collectionView,
            willDisplaySupplementaryView: view,
            forElementKind: kind,
            at: indexPath
        )
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplayingSupplementaryView view: UICollectionReusableView,
        forElementOfKind kind: String,
        at indexPath: IndexPath
    ) {
        interceptor?.collectionView(
            collectionView,
            didEndDisplayingSupplementaryView: view,
            forElementOfKind: kind,
            at: indexPath
        )
    }

    // MARK: Forwarded

    func collectionView(
        _ collectionView: UICollectionView,
        transitionLayoutForOldLayout fromLayout: UICollectionViewLayout,
        newLayout toLayout: UICollectionViewLayout
    ) -> UICollectionViewTransitionLayout {
        delegate?.collectionView?(collectionView, transitionLayoutForOldLayout: fromLayout, newLayout: toLayout)
            ?? UICollectionViewTransitionLayout(currentLayout: fromLayout, nextLayout: toLayout)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        targetContentOffsetForProposedContentOffset proposed: CGPoint
    ) -> CGPoint {
        delegate?.collectionView?(collectionView, targetContentOffsetForProposedContentOffset: proposed) ?? proposed
    }

    func collectionView(
        _ collectionView: UICollectionView,
        targetIndexPathForMoveOfItemFromOriginalIndexPath original: IndexPath,
        atCurrentIndexPath current: IndexPath,
        toProposedIndexPath proposed: IndexPath
    ) -> IndexPath {
        delegate?.collectionView?(
            collectionView,
            targetIndexPathForMoveOfItemFromOriginalIndexPath: original,
            atCurrentIndexPath: current,
            toProposedIndexPath: proposed
        ) ?? proposed
    }

    func indexTitles(for collectionView: UICollectionView) -> [String]? {
        dataSource(#selector(UICollectionViewDataSource.indexTitles(for:)))?.indexTitles?(for: collectionView) ?? nil
    }

    func collectionView(
        _ collectionView: UICollectionView,
        indexPathForIndexTitle title: String,
        at index: Int
    ) -> IndexPath {
        dataSource(#selector(UICollectionViewDataSource.collectionView(_:indexPathForIndexTitle:at:)))?
            .collectionView?(collectionView, indexPathForIndexTitle: title, at: index) ?? IndexPath(
                item: 0,
                section: index
            )
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        prefetcher(#selector(UICollectionViewDataSourcePrefetching.collectionView(_:prefetchItemsAt:)))?
            .collectionView(collectionView, prefetchItemsAt: indexPaths)
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        prefetcher(#selector(UICollectionViewDataSourcePrefetching.collectionView(_:cancelPrefetchingForItemsAt:)))?
            .collectionView?(collectionView, cancelPrefetchingForItemsAt: indexPaths)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        canPerformPrimaryActionForItemAt indexPath: IndexPath
    ) -> Bool {
        delegate?.collectionView?(collectionView, canPerformPrimaryActionForItemAt: indexPath) ?? true
    }

    func collectionView(_ collectionView: UICollectionView, performPrimaryActionForItemAt indexPath: IndexPath) {
        delegate?.collectionView?(collectionView, performPrimaryActionForItemAt: indexPath)
    }

    func collectionView(_ collectionView: UICollectionView, canEditItemAt indexPath: IndexPath) -> Bool {
        delegate?.collectionView?(collectionView, canEditItemAt: indexPath) ?? false
    }

    func collectionView(_ collectionView: UICollectionView, canFocusItemAt indexPath: IndexPath) -> Bool {
        delegate?.collectionView?(collectionView, canFocusItemAt: indexPath) ?? true
    }

    func collectionView(
        _ collectionView: UICollectionView,
        shouldUpdateFocusIn context: UICollectionViewFocusUpdateContext
    ) -> Bool {
        delegate?.collectionView?(collectionView, shouldUpdateFocusIn: context) ?? true
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        delegate?.collectionView?(collectionView, didUpdateFocusIn: context, with: coordinator)
    }

    func indexPathForPreferredFocusedView(in collectionView: UICollectionView) -> IndexPath? {
        delegate?.indexPathForPreferredFocusedView?(in: collectionView) ?? nil
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        delegate?.collectionView?(collectionView, contextMenuConfigurationForItemsAt: indexPaths, point: point) ?? nil
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfiguration config: UIContextMenuConfiguration,
        highlightPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        delegate?.collectionView?(
            collectionView,
            contextMenuConfiguration: config,
            highlightPreviewForItemAt: indexPath
        ) ?? nil
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfiguration config: UIContextMenuConfiguration,
        dismissalPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        delegate?.collectionView?(
            collectionView,
            contextMenuConfiguration: config,
            dismissalPreviewForItemAt: indexPath
        ) ?? nil
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplayContextMenu config: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        delegate?.collectionView?(collectionView, willDisplayContextMenu: config, animator: animator)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willEndContextMenuInteraction config: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        delegate?.collectionView?(collectionView, willEndContextMenuInteraction: config, animator: animator)
    }

    #if !os(tvOS)
        func collectionView(
            _ collectionView: UICollectionView,
            selectionFollowsFocusForItemAt indexPath: IndexPath
        ) -> Bool {
            delegate?.collectionView?(collectionView, selectionFollowsFocusForItemAt: indexPath) ?? collectionView
                .selectionFollowsFocus
        }

        func collectionView(
            _ collectionView: UICollectionView,
            shouldSpringLoadItemAt indexPath: IndexPath,
            with context: any UISpringLoadedInteractionContext
        ) -> Bool {
            delegate?.collectionView?(collectionView, shouldSpringLoadItemAt: indexPath, with: context) ?? true
        }

        func collectionView(
            _ collectionView: UICollectionView,
            shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath
        ) -> Bool {
            delegate?.collectionView?(collectionView, shouldBeginMultipleSelectionInteractionAt: indexPath) ?? false
        }

        func collectionView(
            _ collectionView: UICollectionView,
            didBeginMultipleSelectionInteractionAt indexPath: IndexPath
        ) {
            delegate?.collectionView?(collectionView, didBeginMultipleSelectionInteractionAt: indexPath)
        }

        func collectionViewDidEndMultipleSelectionInteraction(_ collectionView: UICollectionView) {
            delegate?.collectionViewDidEndMultipleSelectionInteraction?(collectionView)
        }

        func collectionView(
            _ collectionView: UICollectionView,
            willPerformPreviewActionForMenuWith config: UIContextMenuConfiguration,
            animator: any UIContextMenuInteractionCommitAnimating
        ) {
            delegate?.collectionView?(collectionView, willPerformPreviewActionForMenuWith: config, animator: animator)
        }

        func collectionView(
            _ collectionView: UICollectionView,
            sceneActivationConfigurationForItemAt indexPath: IndexPath,
            point: CGPoint
        ) -> UIWindowScene.ActivationConfiguration? {
            delegate?
                .collectionView?(collectionView, sceneActivationConfigurationForItemAt: indexPath, point: point) ?? nil
        }
    #endif
}
