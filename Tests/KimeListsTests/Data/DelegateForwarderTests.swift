import Foundation
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLayout
@testable import KimeLists
import KimeUITestSupport
import Testing
import UIKit

// New suite (no upstream test file): pins the explicit forwarders that replace upstream
// Details/ASDelegateProxy.mm (`ASTableViewProxy`, `ASCollectionViewProxy`, `ASPagerNodeProxy`).
// Expected routing comes from each proxy's `-interceptsSelector:` list: intercepted selectors go to
// the list view (here a recording fake interceptor) and never to the user's object; the rest go to
// the user's object when it implements them. `responds(to:)` mirrors upstream's
// `-respondsToSelector:` (intercepted → YES, otherwise → whether the target responds), limited by
// Kime to the fixed forwarded list.
//
// UIKit's menu callbacks (`shouldShowMenu…`, `canPerformAction…`, `performAction…`) are deprecated,
// so their selectors are built from strings to keep this file warning-free.

// MARK: - Table fakes

@MainActor private final class DelegateForwarderTestsTableInterceptor: TableViewInterceptor {
    var calls: [String] = []

    func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        calls.append("cellForRowAt"); return UITableViewCell()
    }

    func tableView(
        _ tableView: UITableView,
        heightForRowAt indexPath: IndexPath
    ) -> CGFloat {
        calls.append("heightForRowAt"); return 11
    }

    func tableView(
        _ tableView: UITableView,
        willSelectRowAt indexPath: IndexPath
    ) -> IndexPath? {
        calls.append("willSelectRowAt"); return indexPath
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        calls.append("didSelectRowAt")
    }

    func tableView(
        _ tableView: UITableView,
        willDeselectRowAt indexPath: IndexPath
    ) -> IndexPath? {
        calls.append("willDeselectRowAt"); return indexPath
    }

    func tableView(_ tableView: UITableView, didDeselectRowAt indexPath: IndexPath) {
        calls.append("didDeselectRowAt")
    }

    func tableView(
        _ tableView: UITableView,
        shouldHighlightRowAt indexPath: IndexPath
    ) -> Bool {
        calls.append("shouldHighlightRowAt"); return true
    }

    func tableView(_ tableView: UITableView, didHighlightRowAt indexPath: IndexPath) {
        calls.append("didHighlightRowAt")
    }

    func tableView(_ tableView: UITableView, didUnhighlightRowAt indexPath: IndexPath) {
        calls.append("didUnhighlightRowAt")
    }

    func tableView(
        _ tableView: UITableView,
        shouldShowMenuForRowAt indexPath: IndexPath
    ) -> Bool {
        calls.append("shouldShowMenuForRowAt"); return false
    }

    func tableView(
        _ tableView: UITableView,
        canPerformAction action: Selector,
        forRowAt indexPath: IndexPath,
        withSender sender: Any?
    ) -> Bool {
        calls.append("canPerformAction"); return false
    }

    func tableView(
        _ tableView: UITableView,
        performAction action: Selector,
        forRowAt indexPath: IndexPath,
        withSender sender: Any?
    ) {
        calls.append("performAction")
    }

    func numberOfSections(in tableView: UITableView) -> Int {
        calls.append("numberOfSections"); return 3
    }

    func tableView(
        _ tableView: UITableView,
        numberOfRowsInSection section: Int
    ) -> Int {
        calls.append("numberOfRowsInSection"); return 7
    }

    func tableView(
        _ tableView: UITableView,
        canMoveRowAt indexPath: IndexPath
    ) -> Bool {
        calls.append("canMoveRowAt"); return true
    }

    func tableView(_ tableView: UITableView, moveRowAt sourceIndexPath: IndexPath, to destinationIndexPath: IndexPath) {
        calls.append("moveRowAt")
    }

    func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        calls.append("willDisplay")
    }

    func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        calls.append("didEndDisplaying")
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        calls.append("scrollViewDidScroll")
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        calls.append("scrollViewWillBeginDragging")
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        calls.append("scrollViewWillEndDragging")
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        calls.append("scrollViewDidEndDragging")
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        calls.append("scrollViewDidEndDecelerating")
    }

    func modelIdentifierForElement(
        at indexPath: IndexPath,
        in view: UIView
    ) -> String? {
        calls.append("modelIdentifierForElement"); return "id"
    }

    func indexPathForElement(
        withModelIdentifier identifier: String,
        in view: UIView
    ) -> IndexPath? {
        calls.append("indexPathForElement"); return ip(
            0,
            0
        )
    }
}

/// A user object implementing every forwarded table/scroll callback, a few intercepted ones (which
/// must never be reached) and one callback outside the forwarded list.
@MainActor
private final class DelegateForwarderTestsFullTableTarget: NSObject, UITableViewDelegate, UITableViewDataSource,
    UITableViewDataSourcePrefetching, UITableViewDragDelegate {
    var calls: [String] = []

    /// Intercepted (must not be reached).
    func tableView(
        _ tableView: UITableView,
        numberOfRowsInSection section: Int
    ) -> Int {
        calls.append("numberOfRowsInSection"); return 0
    }

    func tableView(
        _ tableView: UITableView,
        cellForRowAt indexPath: IndexPath
    ) -> UITableViewCell {
        calls.append("cellForRowAt"); return UITableViewCell()
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        calls.append("didSelectRowAt")
    }

    func tableView(
        _ tableView: UITableView,
        heightForRowAt indexPath: IndexPath
    ) -> CGFloat {
        calls.append("heightForRowAt"); return 99
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        calls.append("scrollViewDidScroll")
    }

    /// Not in the forwarded list (drag and drop has its own delegate property).
    func tableView(
        _ tableView: UITableView,
        itemsForBeginning session: any UIDragSession,
        at indexPath: IndexPath
    ) -> [UIDragItem] {
        calls.append("itemsForBeginning"); return []
    }

    /// Forwarded table callbacks added by the impl pass (the full non-deprecated UIKit list).
    func tableView(_ tableView: UITableView, willBeginEditingRowAt indexPath: IndexPath) {
        calls.append("willBeginEditingRowAt")
    }

    func tableView(_ tableView: UITableView, didEndEditingRowAt indexPath: IndexPath?) {
        calls.append("didEndEditingRowAt")
    }

    func tableView(_ tableView: UITableView, willDisplayHeaderView view: UIView, forSection section: Int) {
        calls.append("willDisplayHeaderView")
    }

    func tableView(_ tableView: UITableView, willDisplayFooterView view: UIView, forSection section: Int) {
        calls.append("willDisplayFooterView")
    }

    func tableView(_ tableView: UITableView, didEndDisplayingHeaderView view: UIView, forSection section: Int) {
        calls.append("didEndDisplayingHeaderView")
    }

    func tableView(_ tableView: UITableView, didEndDisplayingFooterView view: UIView, forSection section: Int) {
        calls.append("didEndDisplayingFooterView")
    }

    func tableView(
        _ tableView: UITableView,
        estimatedHeightForRowAt indexPath: IndexPath
    ) -> CGFloat {
        calls.append("estimatedHeightForRowAt"); return 33
    }

    func tableView(
        _ tableView: UITableView,
        estimatedHeightForHeaderInSection section: Int
    ) -> CGFloat {
        calls
            .append("estimatedHeightForHeader"); return 34
    }

    func tableView(
        _ tableView: UITableView,
        estimatedHeightForFooterInSection section: Int
    ) -> CGFloat {
        calls
            .append("estimatedHeightForFooter"); return 35
    }

    func tableView(
        _ tableView: UITableView,
        canPerformPrimaryActionForRowAt indexPath: IndexPath
    ) -> Bool {
        calls
            .append("canPerformPrimaryAction"); return false
    }

    func tableView(_ tableView: UITableView, performPrimaryActionForRowAt indexPath: IndexPath) {
        calls.append("performPrimaryAction")
    }

    func tableView(
        _ tableView: UITableView,
        titleForDeleteConfirmationButtonForRowAt indexPath: IndexPath
    ) -> String? {
        calls
            .append("titleForDeleteConfirmation"); return "remove"
    }

    func tableView(
        _ tableView: UITableView,
        shouldIndentWhileEditingRowAt indexPath: IndexPath
    ) -> Bool {
        calls
            .append("shouldIndentWhileEditing"); return false
    }

    func tableView(
        _ tableView: UITableView,
        targetIndexPathForMoveFromRowAt sourceIndexPath: IndexPath,
        toProposedIndexPath proposedDestinationIndexPath: IndexPath
    ) -> IndexPath {
        calls.append("targetIndexPathForMove"); return ip(3, 3)
    }

    func tableView(
        _ tableView: UITableView,
        indentationLevelForRowAt indexPath: IndexPath
    ) -> Int {
        calls.append("indentationLevel"); return 2
    }

    func tableView(
        _ tableView: UITableView,
        canFocusRowAt indexPath: IndexPath
    ) -> Bool {
        calls.append("canFocusRowAt"); return false
    }

    func tableView(
        _ tableView: UITableView,
        shouldUpdateFocusIn context: UITableViewFocusUpdateContext
    ) -> Bool {
        calls
            .append("shouldUpdateFocusIn"); return false
    }

    func tableView(
        _ tableView: UITableView,
        didUpdateFocusIn context: UITableViewFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        calls.append("didUpdateFocusIn")
    }

    func indexPathForPreferredFocusedView(in tableView: UITableView) -> IndexPath? {
        calls
            .append("indexPathForPreferredFocusedView"); return ip(
                0,
                5
            )
    }

    func tableView(
        _ tableView: UITableView,
        selectionFollowsFocusForRowAt indexPath: IndexPath
    ) -> Bool {
        calls
            .append("selectionFollowsFocus"); return true
    }

    func tableView(
        _ tableView: UITableView,
        shouldSpringLoadRowAt indexPath: IndexPath,
        with context: any UISpringLoadedInteractionContext
    ) -> Bool {
        calls.append("shouldSpringLoad"); return false
    }

    func tableView(
        _ tableView: UITableView,
        shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath
    ) -> Bool {
        calls
            .append("shouldBeginMultipleSelection"); return true
    }

    func tableView(_ tableView: UITableView, didBeginMultipleSelectionInteractionAt indexPath: IndexPath) {
        calls.append("didBeginMultipleSelection")
    }

    func tableViewDidEndMultipleSelectionInteraction(_ tableView: UITableView) {
        calls.append("didEndMultipleSelection")
    }

    func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        calls.append("contextMenuConfiguration"); return nil
    }

    func tableView(
        _ tableView: UITableView,
        previewForHighlightingContextMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        calls.append("previewForHighlighting"); return nil
    }

    func tableView(
        _ tableView: UITableView,
        previewForDismissingContextMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        calls.append("previewForDismissing"); return nil
    }

    func tableView(
        _ tableView: UITableView,
        willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
        animator: any UIContextMenuInteractionCommitAnimating
    ) {
        calls.append("willPerformPreviewAction")
    }

    func tableView(
        _ tableView: UITableView,
        willDisplayContextMenu configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        calls.append("willDisplayContextMenu")
    }

    func tableView(
        _ tableView: UITableView,
        willEndContextMenuInteraction configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        calls.append("willEndContextMenuInteraction")
    }

    func sectionIndexTitles(for tableView: UITableView) -> [String]? {
        calls.append("sectionIndexTitles"); return ["A"]
    }

    func tableView(
        _ tableView: UITableView,
        sectionForSectionIndexTitle title: String,
        at index: Int
    ) -> Int {
        calls.append("sectionForSectionIndexTitle"); return 7
    }

    func tableView(_ tableView: UITableView, prefetchRowsAt indexPaths: [IndexPath]) {
        calls.append("prefetchRowsAt")
    }

    func tableView(_ tableView: UITableView, cancelPrefetchingForRowsAt indexPaths: [IndexPath]) {
        calls.append("cancelPrefetchingForRowsAt")
    }

    /// Forwarded table callbacks.
    func tableView(
        _ tableView: UITableView,
        viewForHeaderInSection section: Int
    ) -> UIView? {
        calls.append("viewForHeaderInSection"); return headerView
    }

    func tableView(
        _ tableView: UITableView,
        viewForFooterInSection section: Int
    ) -> UIView? {
        calls.append("viewForFooterInSection"); return nil
    }

    func tableView(
        _ tableView: UITableView,
        heightForHeaderInSection section: Int
    ) -> CGFloat {
        calls.append("heightForHeaderInSection"); return 42
    }

    func tableView(
        _ tableView: UITableView,
        heightForFooterInSection section: Int
    ) -> CGFloat {
        calls.append("heightForFooterInSection"); return 24
    }

    func tableView(
        _ tableView: UITableView,
        titleForHeaderInSection section: Int
    ) -> String? {
        calls.append("titleForHeaderInSection"); return "header"
    }

    func tableView(
        _ tableView: UITableView,
        titleForFooterInSection section: Int
    ) -> String? {
        calls.append("titleForFooterInSection"); return "footer"
    }

    func tableView(
        _ tableView: UITableView,
        canEditRowAt indexPath: IndexPath
    ) -> Bool {
        calls.append("canEditRowAt"); return true
    }

    func tableView(
        _ tableView: UITableView,
        commit editingStyle: UITableViewCell.EditingStyle,
        forRowAt indexPath: IndexPath
    ) {
        calls.append("commit")
    }

    func tableView(_ tableView: UITableView, editingStyleForRowAt indexPath: IndexPath) -> UITableViewCell
        .EditingStyle {
        calls.append("editingStyleForRowAt"); return .insert
    }

    func tableView(
        _ tableView: UITableView,
        leadingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        calls
            .append("leadingSwipe"); return nil
    }

    func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        calls
            .append("trailingSwipe"); return nil
    }

    func tableView(_ tableView: UITableView, accessoryButtonTappedForRowWith indexPath: IndexPath) {
        calls.append("accessoryButtonTapped")
    }

    /// Forwarded scroll callbacks.
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        calls.append("scrollViewDidZoom")
    }

    func scrollViewWillBeginDecelerating(_ scrollView: UIScrollView) {
        calls.append("scrollViewWillBeginDecelerating")
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        calls.append("scrollViewDidEndScrollingAnimation")
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        calls.append("viewForZooming"); return zoomView
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        calls.append("scrollViewWillBeginZooming")
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        calls.append("scrollViewDidEndZooming")
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        calls
            .append("scrollViewShouldScrollToTop"); return false
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        calls.append("scrollViewDidScrollToTop")
    }

    func scrollViewDidChangeAdjustedContentInset(_ scrollView: UIScrollView) {
        calls.append("scrollViewDidChangeAdjustedContentInset")
    }

    let headerView = UIView()
    let zoomView = UIView()
}

// MARK: - Collection fakes

@MainActor private final class DelegateForwarderTestsCollectionInterceptor: CollectionViewInterceptor {
    var calls: [String] = []

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        calls
            .append("cellForItemAt"); return UICollectionViewCell()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        calls.append("sizeForItemAt"); return CGSize(width: 5, height: 6)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        insetForSectionAt section: Int
    ) -> UIEdgeInsets {
        calls.append("insetForSectionAt"); return .zero
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        minimumLineSpacingForSectionAt section: Int
    ) -> CGFloat {
        calls.append("minimumLineSpacing"); return 0
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        minimumInteritemSpacingForSectionAt section: Int
    ) -> CGFloat {
        calls.append("minimumInteritemSpacing"); return 0
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        referenceSizeForHeaderInSection section: Int
    ) -> CGSize {
        calls.append("referenceSizeForHeader"); return .zero
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        referenceSizeForFooterInSection section: Int
    ) -> CGSize {
        calls.append("referenceSizeForFooter"); return .zero
    }

    func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        calls
            .append("viewForSupplementaryElementOfKind"); return UICollectionReusableView()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        shouldSelectItemAt indexPath: IndexPath
    ) -> Bool {
        calls.append("shouldSelectItemAt"); return true
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        calls.append("didSelectItemAt")
    }

    func collectionView(
        _ collectionView: UICollectionView,
        shouldDeselectItemAt indexPath: IndexPath
    ) -> Bool {
        calls.append("shouldDeselectItemAt"); return true
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        calls.append("didDeselectItemAt")
    }

    func collectionView(
        _ collectionView: UICollectionView,
        shouldHighlightItemAt indexPath: IndexPath
    ) -> Bool {
        calls.append("shouldHighlightItemAt"); return true
    }

    func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        calls.append("didHighlightItemAt")
    }

    func collectionView(_ collectionView: UICollectionView, didUnhighlightItemAt indexPath: IndexPath) {
        calls.append("didUnhighlightItemAt")
    }

    func collectionView(
        _ collectionView: UICollectionView,
        shouldShowMenuForItemAt indexPath: IndexPath
    ) -> Bool {
        calls.append("shouldShowMenuForItemAt"); return false
    }

    func collectionView(
        _ collectionView: UICollectionView,
        canPerformAction action: Selector,
        forItemAt indexPath: IndexPath,
        withSender sender: Any?
    ) -> Bool {
        calls.append("canPerformAction"); return false
    }

    func collectionView(
        _ collectionView: UICollectionView,
        performAction action: Selector,
        forItemAt indexPath: IndexPath,
        withSender sender: Any?
    ) {
        calls.append("performAction")
    }

    func numberOfSections(in collectionView: UICollectionView) -> Int {
        calls.append("numberOfSections"); return 2
    }

    func collectionView(
        _ collectionView: UICollectionView,
        numberOfItemsInSection section: Int
    ) -> Int {
        calls.append("numberOfItemsInSection"); return 9
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        calls.append("willDisplayCell")
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        calls.append("didEndDisplayingCell")
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplaySupplementaryView view: UICollectionReusableView,
        forElementKind elementKind: String,
        at indexPath: IndexPath
    ) {
        calls.append("willDisplaySupplementaryView")
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplayingSupplementaryView view: UICollectionReusableView,
        forElementOfKind elementKind: String,
        at indexPath: IndexPath
    ) {
        calls.append("didEndDisplayingSupplementaryView")
    }

    func collectionView(
        _ collectionView: UICollectionView,
        canMoveItemAt indexPath: IndexPath
    ) -> Bool {
        calls.append("canMoveItemAt"); return true
    }

    func collectionView(
        _ collectionView: UICollectionView,
        moveItemAt sourceIndexPath: IndexPath,
        to destinationIndexPath: IndexPath
    ) {
        calls.append("moveItemAt")
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        calls.append("scrollViewDidScroll")
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        calls.append("scrollViewWillBeginDragging")
    }

    func scrollViewWillEndDragging(
        _ scrollView: UIScrollView,
        withVelocity velocity: CGPoint,
        targetContentOffset: UnsafeMutablePointer<CGPoint>
    ) {
        calls.append("scrollViewWillEndDragging")
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        calls.append("scrollViewDidEndDragging")
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        calls.append("scrollViewDidEndDecelerating")
    }

    func modelIdentifierForElement(
        at indexPath: IndexPath,
        in view: UIView
    ) -> String? {
        calls.append("modelIdentifierForElement"); return "id"
    }

    func indexPathForElement(
        withModelIdentifier identifier: String,
        in view: UIView
    ) -> IndexPath? {
        calls.append("indexPathForElement"); return ip(
            0,
            0
        )
    }
}

@MainActor private final class DelegateForwarderTestsFullCollectionTarget: NSObject, UICollectionViewDelegateFlowLayout,
    UICollectionViewDataSource, UICollectionViewDataSourcePrefetching, UICollectionViewDragDelegate {
    var calls: [String] = []

    /// Intercepted (must not be reached).
    func collectionView(
        _ collectionView: UICollectionView,
        numberOfItemsInSection section: Int
    ) -> Int {
        calls.append("numberOfItemsInSection"); return 0
    }

    func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        calls
            .append("cellForItemAt"); return UICollectionViewCell()
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        calls.append("didSelectItemAt")
    }

    func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        calls.append("sizeForItemAt"); return .zero
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        calls.append("scrollViewDidEndDecelerating")
    }

    /// Not in the forwarded list (drag and drop has its own delegate property).
    func collectionView(
        _ collectionView: UICollectionView,
        itemsForBeginning session: any UIDragSession,
        at indexPath: IndexPath
    ) -> [UIDragItem] {
        calls.append("itemsForBeginning"); return []
    }

    /// Forwarded collection callbacks added by the impl pass (the full non-deprecated UIKit list).
    func collectionView(
        _ collectionView: UICollectionView,
        shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath
    ) -> Bool {
        calls.append("shouldBeginMultipleSelection"); return true
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didBeginMultipleSelectionInteractionAt indexPath: IndexPath
    ) {
        calls.append("didBeginMultipleSelection")
    }

    func collectionViewDidEndMultipleSelectionInteraction(_ collectionView: UICollectionView) {
        calls.append("didEndMultipleSelection")
    }

    func collectionView(
        _ collectionView: UICollectionView,
        canPerformPrimaryActionForItemAt indexPath: IndexPath
    ) -> Bool {
        calls
            .append("canPerformPrimaryAction"); return false
    }

    func collectionView(_ collectionView: UICollectionView, performPrimaryActionForItemAt indexPath: IndexPath) {
        calls.append("performPrimaryAction")
    }

    func collectionView(
        _ collectionView: UICollectionView,
        canEditItemAt indexPath: IndexPath
    ) -> Bool {
        calls.append("canEditItemAt"); return true
    }

    func collectionView(
        _ collectionView: UICollectionView,
        canFocusItemAt indexPath: IndexPath
    ) -> Bool {
        calls.append("canFocusItemAt"); return false
    }

    func collectionView(
        _ collectionView: UICollectionView,
        shouldUpdateFocusIn context: UICollectionViewFocusUpdateContext
    ) -> Bool {
        calls.append("shouldUpdateFocusIn"); return false
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        calls.append("didUpdateFocusIn")
    }

    func indexPathForPreferredFocusedView(in collectionView: UICollectionView) -> IndexPath? {
        calls
            .append("indexPathForPreferredFocusedView"); return ip(
                0,
                5
            )
    }

    func collectionView(
        _ collectionView: UICollectionView,
        selectionFollowsFocusForItemAt indexPath: IndexPath
    ) -> Bool {
        calls
            .append("selectionFollowsFocus"); return true
    }

    func collectionView(
        _ collectionView: UICollectionView,
        shouldSpringLoadItemAt indexPath: IndexPath,
        with context: any UISpringLoadedInteractionContext
    ) -> Bool {
        calls.append("shouldSpringLoad"); return false
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfiguration configuration: UIContextMenuConfiguration,
        highlightPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        calls.append("highlightPreview"); return nil
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfiguration configuration: UIContextMenuConfiguration,
        dismissalPreviewForItemAt indexPath: IndexPath
    ) -> UITargetedPreview? {
        calls.append("dismissalPreview"); return nil
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willPerformPreviewActionForMenuWith configuration: UIContextMenuConfiguration,
        animator: any UIContextMenuInteractionCommitAnimating
    ) {
        calls.append("willPerformPreviewAction")
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willDisplayContextMenu configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        calls.append("willDisplayContextMenu")
    }

    func collectionView(
        _ collectionView: UICollectionView,
        willEndContextMenuInteraction configuration: UIContextMenuConfiguration,
        animator: (any UIContextMenuInteractionAnimating)?
    ) {
        calls.append("willEndContextMenuInteraction")
    }

    func collectionView(
        _ collectionView: UICollectionView,
        sceneActivationConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIWindowScene.ActivationConfiguration? {
        calls.append("sceneActivation"); return nil
    }

    func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        calls.append("prefetchItemsAt")
    }

    func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        calls.append("cancelPrefetchingForItemsAt")
    }

    /// Forwarded collection callbacks.
    func collectionView(
        _ collectionView: UICollectionView,
        transitionLayoutForOldLayout fromLayout: UICollectionViewLayout,
        newLayout toLayout: UICollectionViewLayout
    ) -> UICollectionViewTransitionLayout {
        calls.append("transitionLayout")
        return UICollectionViewTransitionLayout(currentLayout: fromLayout, nextLayout: toLayout)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        targetContentOffsetForProposedContentOffset proposedContentOffset: CGPoint
    ) -> CGPoint {
        calls.append("targetContentOffset"); return CGPoint(x: 1, y: 2)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        targetIndexPathForMoveOfItemFromOriginalIndexPath originalIndexPath: IndexPath,
        atCurrentIndexPath currentIndexPath: IndexPath,
        toProposedIndexPath proposedIndexPath: IndexPath
    ) -> IndexPath {
        calls.append("targetIndexPathForMove"); return ip(4, 4)
    }

    func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        calls.append("contextMenuConfiguration"); return nil
    }

    func indexTitles(for collectionView: UICollectionView) -> [String]? {
        calls
            .append("indexTitles"); return ["A", "B"]
    }

    func collectionView(
        _ collectionView: UICollectionView,
        indexPathForIndexTitle title: String,
        at index: Int
    ) -> IndexPath {
        calls.append("indexPathForIndexTitle"); return ip(
            1,
            0
        )
    }

    /// Forwarded scroll callbacks.
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        calls.append("scrollViewDidZoom")
    }

    func scrollViewWillBeginDecelerating(_ scrollView: UIScrollView) {
        calls.append("scrollViewWillBeginDecelerating")
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        calls.append("scrollViewDidEndScrollingAnimation")
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        calls.append("viewForZooming"); return nil
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        calls.append("scrollViewWillBeginZooming")
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        calls.append("scrollViewDidEndZooming")
    }

    func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        calls
            .append("scrollViewShouldScrollToTop"); return true
    }

    func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        calls.append("scrollViewDidScrollToTop")
    }

    func scrollViewDidChangeAdjustedContentInset(_ scrollView: UIScrollView) {
        calls.append("scrollViewDidChangeAdjustedContentInset")
    }
}

/// A user object that implements nothing.
private final class DelegateForwarderTestsEmptyTarget: NSObject {}

// MARK: - Pager fakes

@MainActor private final class DelegateForwarderTestsPagerDataSource: PagerDataSource {
    var calls: [String] = []
    let pageNode = CellNode()

    func pageCount(pager: PagerNode) -> Int {
        calls.append("pageCount")
        return 4
    }

    func node(pager: PagerNode, index: Int) -> CellNode? {
        calls.append("node")
        return index == 0 ? pageNode : CellNode()
    }
}

// MARK: - Selectors

/// Upstream `ASTableViewProxy -interceptsSelector:`.
private let interceptedTableSelectors: [Selector] = [
    #selector(UITableViewDataSource.tableView(_:cellForRowAt:)),
    #selector(UITableViewDelegate.tableView(_:heightForRowAt:)),
    #selector(UITableViewDelegate.tableView(_:willSelectRowAt:)),
    #selector(UITableViewDelegate.tableView(_:didSelectRowAt:)),
    #selector(UITableViewDelegate.tableView(_:willDeselectRowAt:)),
    #selector(UITableViewDelegate.tableView(_:didDeselectRowAt:)),
    #selector(UITableViewDelegate.tableView(_:shouldHighlightRowAt:)),
    #selector(UITableViewDelegate.tableView(_:didHighlightRowAt:)),
    #selector(UITableViewDelegate.tableView(_:didUnhighlightRowAt:)),
    NSSelectorFromString("tableView:shouldShowMenuForRowAtIndexPath:"),
    NSSelectorFromString("tableView:canPerformAction:forRowAtIndexPath:withSender:"),
    NSSelectorFromString("tableView:performAction:forRowAtIndexPath:withSender:"),
    #selector(UITableViewDataSource.numberOfSections(in:)),
    #selector(UITableViewDataSource.tableView(_:numberOfRowsInSection:)),
    #selector(UITableViewDataSource.tableView(_:canMoveRowAt:)),
    #selector(UITableViewDataSource.tableView(_:moveRowAt:to:)),
    #selector(UITableViewDelegate.tableView(_:willDisplay:forRowAt:)),
    #selector(UITableViewDelegate.tableView(_:didEndDisplaying:forRowAt:)),
] + interceptedScrollSelectors

/// Upstream `ASCollectionViewProxy -interceptsSelector:`.
private let interceptedCollectionSelectors: [Selector] = [
    #selector(UICollectionViewDataSource.collectionView(_:cellForItemAt:)),
    #selector(UICollectionViewDelegateFlowLayout.collectionView(_:layout:sizeForItemAt:)),
    #selector(UICollectionViewDelegateFlowLayout.collectionView(_:layout:insetForSectionAt:)),
    #selector(UICollectionViewDelegateFlowLayout.collectionView(_:layout:minimumLineSpacingForSectionAt:)),
    #selector(UICollectionViewDelegateFlowLayout.collectionView(_:layout:minimumInteritemSpacingForSectionAt:)),
    #selector(UICollectionViewDelegateFlowLayout.collectionView(_:layout:referenceSizeForHeaderInSection:)),
    #selector(UICollectionViewDelegateFlowLayout.collectionView(_:layout:referenceSizeForFooterInSection:)),
    #selector(UICollectionViewDataSource.collectionView(_:viewForSupplementaryElementOfKind:at:)),
    #selector(UICollectionViewDelegate.collectionView(_:shouldSelectItemAt:)),
    #selector(UICollectionViewDelegate.collectionView(_:didSelectItemAt:)),
    #selector(UICollectionViewDelegate.collectionView(_:shouldDeselectItemAt:)),
    #selector(UICollectionViewDelegate.collectionView(_:didDeselectItemAt:)),
    #selector(UICollectionViewDelegate.collectionView(_:shouldHighlightItemAt:)),
    #selector(UICollectionViewDelegate.collectionView(_:didHighlightItemAt:)),
    #selector(UICollectionViewDelegate.collectionView(_:didUnhighlightItemAt:)),
    NSSelectorFromString("collectionView:shouldShowMenuForItemAtIndexPath:"),
    NSSelectorFromString("collectionView:canPerformAction:forItemAtIndexPath:withSender:"),
    NSSelectorFromString("collectionView:performAction:forItemAtIndexPath:withSender:"),
    #selector(UICollectionViewDataSource.numberOfSections(in:)),
    #selector(UICollectionViewDataSource.collectionView(_:numberOfItemsInSection:)),
    #selector(UICollectionViewDelegate.collectionView(_:willDisplay:forItemAt:)),
    #selector(UICollectionViewDelegate.collectionView(_:didEndDisplaying:forItemAt:)),
    #selector(UICollectionViewDelegate.collectionView(_:willDisplaySupplementaryView:forElementKind:at:)),
    #selector(UICollectionViewDelegate.collectionView(_:didEndDisplayingSupplementaryView:forElementOfKind:at:)),
    #selector(UICollectionViewDataSource.collectionView(_:canMoveItemAt:)),
    #selector(UICollectionViewDataSource.collectionView(_:moveItemAt:to:)),
] + interceptedScrollSelectors

/// The scroll and model-association selectors both proxies intercept.
private let interceptedScrollSelectors: [Selector] = [
    #selector(UIScrollViewDelegate.scrollViewDidScroll(_:)),
    #selector(UIScrollViewDelegate.scrollViewWillBeginDragging(_:)),
    #selector(UIScrollViewDelegate.scrollViewWillEndDragging(_:withVelocity:targetContentOffset:)),
    #selector(UIScrollViewDelegate.scrollViewDidEndDragging(_:willDecelerate:)),
    #selector(UIScrollViewDelegate.scrollViewDidEndDecelerating(_:)),
    #selector(UIDataSourceModelAssociation.modelIdentifierForElement(at:in:)),
    #selector(UIDataSourceModelAssociation.indexPathForElement(withModelIdentifier:in:)),
]

@Suite @MainActor struct DelegateForwarderTests {
    // MARK: Table

    // new: every intercepted table callback reaches the interceptor and never the target
    // (upstream `ASTableViewProxy -interceptsSelector:` → `-forwardingTargetForSelector:` returns the
    // interceptor).
    @Test func tableInterceptedCallbacksReachInterceptorOnly() {
        let interceptor = DelegateForwarderTestsTableInterceptor()
        let target = DelegateForwarderTestsFullTableTarget()
        let forwarder = TableViewForwarder(target: target, interceptor: interceptor)
        let tableView = UITableView(frame: .zero, style: .plain)
        let path = ip(0, 1)
        let cell = UITableViewCell()

        #expect(forwarder.numberOfSections(in: tableView) == 3)
        #expect(forwarder.tableView(tableView, numberOfRowsInSection: 0) == 7)
        _ = forwarder.tableView(tableView, cellForRowAt: path)
        #expect(forwarder.tableView(tableView, canMoveRowAt: path))
        forwarder.tableView(tableView, moveRowAt: path, to: ip(0, 2))
        #expect(forwarder.tableView(tableView, heightForRowAt: path) == 11)
        #expect(forwarder.tableView(tableView, willSelectRowAt: path) == path)
        forwarder.tableView(tableView, didSelectRowAt: path)
        #expect(forwarder.tableView(tableView, willDeselectRowAt: path) == path)
        forwarder.tableView(tableView, didDeselectRowAt: path)
        #expect(forwarder.tableView(tableView, shouldHighlightRowAt: path))
        forwarder.tableView(tableView, didHighlightRowAt: path)
        forwarder.tableView(tableView, didUnhighlightRowAt: path)
        #expect(!forwarder.tableView(tableView, shouldShowMenuForRowAt: path))
        #expect(!forwarder.tableView(
            tableView,
            canPerformAction: #selector(UIResponderStandardEditActions.copy(_:)),
            forRowAt: path,
            withSender: nil
        ))
        forwarder.tableView(
            tableView,
            performAction: #selector(UIResponderStandardEditActions.copy(_:)),
            forRowAt: path,
            withSender: nil
        )
        forwarder.tableView(tableView, willDisplay: cell, forRowAt: path)
        forwarder.tableView(tableView, didEndDisplaying: cell, forRowAt: path)
        forwarder.scrollViewDidScroll(tableView)
        forwarder.scrollViewWillBeginDragging(tableView)
        var offset = CGPoint.zero
        withUnsafeMutablePointer(to: &offset) { forwarder.scrollViewWillEndDragging(
            tableView,
            withVelocity: .zero,
            targetContentOffset: $0
        ) }
        forwarder.scrollViewDidEndDragging(tableView, willDecelerate: false)
        forwarder.scrollViewDidEndDecelerating(tableView)
        #expect(forwarder.modelIdentifierForElement(at: path, in: tableView) == "id")
        #expect(forwarder.indexPathForElement(withModelIdentifier: "id", in: tableView) == ip(0, 0))

        #expect(interceptor.calls == [
            "numberOfSections", "numberOfRowsInSection", "cellForRowAt", "canMoveRowAt", "moveRowAt",
            "heightForRowAt", "willSelectRowAt", "didSelectRowAt", "willDeselectRowAt", "didDeselectRowAt",
            "shouldHighlightRowAt", "didHighlightRowAt", "didUnhighlightRowAt", "shouldShowMenuForRowAt",
            "canPerformAction", "performAction", "willDisplay", "didEndDisplaying",
            "scrollViewDidScroll", "scrollViewWillBeginDragging", "scrollViewWillEndDragging",
            "scrollViewDidEndDragging", "scrollViewDidEndDecelerating",
            "modelIdentifierForElement", "indexPathForElement",
        ])
        #expect(target.calls.isEmpty)
    }

    // new: every forwarded table/scroll callback reaches a target that implements it, with its return
    // value passed back (upstream `-forwardingTargetForSelector:` returns the target).
    @Test func tableForwardedCallbacksReachTarget() {
        let interceptor = DelegateForwarderTestsTableInterceptor()
        let target = DelegateForwarderTestsFullTableTarget()
        let forwarder = TableViewForwarder(target: target, interceptor: interceptor)
        let tableView = UITableView(frame: .zero, style: .plain)
        let path = ip(0, 0)

        #expect(forwarder.tableView(tableView, viewForHeaderInSection: 0) === target.headerView)
        #expect(forwarder.tableView(tableView, viewForFooterInSection: 0) == nil)
        #expect(forwarder.tableView(tableView, heightForHeaderInSection: 0) == 42)
        #expect(forwarder.tableView(tableView, heightForFooterInSection: 0) == 24)
        #expect(forwarder.tableView(tableView, titleForHeaderInSection: 0) == "header")
        #expect(forwarder.tableView(tableView, titleForFooterInSection: 0) == "footer")
        #expect(forwarder.tableView(tableView, canEditRowAt: path))
        forwarder.tableView(tableView, commit: .delete, forRowAt: path)
        #expect(forwarder.tableView(tableView, editingStyleForRowAt: path) == .insert)
        #expect(forwarder.tableView(tableView, leadingSwipeActionsConfigurationForRowAt: path) == nil)
        #expect(forwarder.tableView(tableView, trailingSwipeActionsConfigurationForRowAt: path) == nil)
        forwarder.tableView(tableView, accessoryButtonTappedForRowWith: path)
        forwarder.scrollViewDidZoom(tableView)
        forwarder.scrollViewWillBeginDecelerating(tableView)
        forwarder.scrollViewDidEndScrollingAnimation(tableView)
        #expect(forwarder.viewForZooming(in: tableView) === target.zoomView)
        forwarder.scrollViewWillBeginZooming(tableView, with: nil)
        forwarder.scrollViewDidEndZooming(tableView, with: nil, atScale: 2)
        #expect(!forwarder.scrollViewShouldScrollToTop(tableView))
        forwarder.scrollViewDidScrollToTop(tableView)
        forwarder.scrollViewDidChangeAdjustedContentInset(tableView)

        #expect(target.calls == [
            "viewForHeaderInSection", "viewForFooterInSection", "heightForHeaderInSection",
            "heightForFooterInSection", "titleForHeaderInSection", "titleForFooterInSection",
            "canEditRowAt", "commit", "editingStyleForRowAt", "leadingSwipe", "trailingSwipe",
            "accessoryButtonTapped", "scrollViewDidZoom", "scrollViewWillBeginDecelerating",
            "scrollViewDidEndScrollingAnimation", "viewForZooming", "scrollViewWillBeginZooming",
            "scrollViewDidEndZooming", "scrollViewShouldScrollToTop", "scrollViewDidScrollToTop",
            "scrollViewDidChangeAdjustedContentInset",
        ])
        #expect(interceptor.calls.isEmpty)
    }

    // new: `responds(to:)` is true for intercepted selectors whatever the target, true for forwarded
    // selectors only when the target implements them, false otherwise (upstream
    // `-[ASDelegateProxy respondsToSelector:]`; Kime limits forwarding to a fixed list).
    @Test func tableRespondsToSelector() {
        let interceptor = DelegateForwarderTestsTableInterceptor()
        let fullTarget = DelegateForwarderTestsFullTableTarget()
        let emptyTarget = DelegateForwarderTestsEmptyTarget()
        let full = TableViewForwarder(target: fullTarget, interceptor: interceptor)
        let empty = TableViewForwarder(target: emptyTarget, interceptor: interceptor)
        let none = TableViewForwarder(target: nil, interceptor: interceptor)

        for selector in interceptedTableSelectors {
            #expect(full.responds(to: selector), "\(selector)")
            #expect(empty.responds(to: selector), "\(selector)")
            #expect(none.responds(to: selector), "\(selector)")
        }
        #expect(TableViewForwarder.forwardedSelectors.count == 55)
        for selector in TableViewForwarder.forwardedSelectors {
            #expect(full.responds(to: selector), "\(selector)")
            #expect(!empty.responds(to: selector), "\(selector)")
            #expect(!none.responds(to: selector), "\(selector)")
        }
        let unlisted = #selector(UITableViewDragDelegate.tableView(_:itemsForBeginning:at:))
        #expect(fullTarget.responds(to: unlisted))
        #expect(!full.responds(to: unlisted))
    }

    // new: the target is held weakly; once it is gone forwarded selectors stop responding (upstream
    // `ASDelegateProxy` held `_target` weakly).
    @Test func tableTargetIsWeak() {
        let interceptor = DelegateForwarderTestsTableInterceptor()
        var target: DelegateForwarderTestsFullTableTarget? = DelegateForwarderTestsFullTableTarget()
        let forwarder = TableViewForwarder(target: target, interceptor: interceptor)
        let header = #selector(UITableViewDelegate.tableView(_:heightForHeaderInSection:))
        #expect(forwarder.responds(to: header))
        target = nil
        #expect(forwarder.target == nil)
        #expect(!forwarder.responds(to: header))
    }

    // MARK: Collection

    // new: every intercepted collection callback reaches the interceptor and never the target
    // (upstream `ASCollectionViewProxy -interceptsSelector:`).
    @Test func collectionInterceptedCallbacksReachInterceptorOnly() {
        let interceptor = DelegateForwarderTestsCollectionInterceptor()
        let target = DelegateForwarderTestsFullCollectionTarget()
        let forwarder = CollectionViewForwarder(target: target, interceptor: interceptor)
        let layout = UICollectionViewFlowLayout()
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        let path = ip(0, 1)
        let cell = UICollectionViewCell()
        let view = UICollectionReusableView()
        let copy = #selector(UIResponderStandardEditActions.copy(_:))

        #expect(forwarder.numberOfSections(in: collectionView) == 2)
        #expect(forwarder.collectionView(collectionView, numberOfItemsInSection: 0) == 9)
        _ = forwarder.collectionView(collectionView, cellForItemAt: path)
        _ = forwarder.collectionView(collectionView, viewForSupplementaryElementOfKind: "header", at: path)
        #expect(forwarder.collectionView(collectionView, canMoveItemAt: path))
        forwarder.collectionView(collectionView, moveItemAt: path, to: ip(0, 2))
        #expect(forwarder.collectionView(collectionView, layout: layout, sizeForItemAt: path) == CGSize(
            width: 5,
            height: 6
        ))
        _ = forwarder.collectionView(collectionView, layout: layout, insetForSectionAt: 0)
        _ = forwarder.collectionView(collectionView, layout: layout, minimumLineSpacingForSectionAt: 0)
        _ = forwarder.collectionView(collectionView, layout: layout, minimumInteritemSpacingForSectionAt: 0)
        _ = forwarder.collectionView(collectionView, layout: layout, referenceSizeForHeaderInSection: 0)
        _ = forwarder.collectionView(collectionView, layout: layout, referenceSizeForFooterInSection: 0)
        #expect(forwarder.collectionView(collectionView, shouldSelectItemAt: path))
        forwarder.collectionView(collectionView, didSelectItemAt: path)
        #expect(forwarder.collectionView(collectionView, shouldDeselectItemAt: path))
        forwarder.collectionView(collectionView, didDeselectItemAt: path)
        #expect(forwarder.collectionView(collectionView, shouldHighlightItemAt: path))
        forwarder.collectionView(collectionView, didHighlightItemAt: path)
        forwarder.collectionView(collectionView, didUnhighlightItemAt: path)
        #expect(!forwarder.collectionView(collectionView, shouldShowMenuForItemAt: path))
        #expect(!forwarder.collectionView(collectionView, canPerformAction: copy, forItemAt: path, withSender: nil))
        forwarder.collectionView(collectionView, performAction: copy, forItemAt: path, withSender: nil)
        forwarder.collectionView(collectionView, willDisplay: cell, forItemAt: path)
        forwarder.collectionView(collectionView, didEndDisplaying: cell, forItemAt: path)
        forwarder.collectionView(collectionView, willDisplaySupplementaryView: view, forElementKind: "header", at: path)
        forwarder.collectionView(
            collectionView,
            didEndDisplayingSupplementaryView: view,
            forElementOfKind: "header",
            at: path
        )
        forwarder.scrollViewDidScroll(collectionView)
        forwarder.scrollViewWillBeginDragging(collectionView)
        var offset = CGPoint.zero
        withUnsafeMutablePointer(to: &offset) { forwarder.scrollViewWillEndDragging(
            collectionView,
            withVelocity: .zero,
            targetContentOffset: $0
        ) }
        forwarder.scrollViewDidEndDragging(collectionView, willDecelerate: true)
        forwarder.scrollViewDidEndDecelerating(collectionView)
        #expect(forwarder.modelIdentifierForElement(at: path, in: collectionView) == "id")
        #expect(forwarder.indexPathForElement(withModelIdentifier: "id", in: collectionView) == ip(0, 0))

        #expect(interceptor.calls == [
            "numberOfSections", "numberOfItemsInSection", "cellForItemAt", "viewForSupplementaryElementOfKind",
            "canMoveItemAt", "moveItemAt", "sizeForItemAt", "insetForSectionAt", "minimumLineSpacing",
            "minimumInteritemSpacing", "referenceSizeForHeader", "referenceSizeForFooter",
            "shouldSelectItemAt", "didSelectItemAt", "shouldDeselectItemAt", "didDeselectItemAt",
            "shouldHighlightItemAt", "didHighlightItemAt", "didUnhighlightItemAt", "shouldShowMenuForItemAt",
            "canPerformAction", "performAction", "willDisplayCell", "didEndDisplayingCell",
            "willDisplaySupplementaryView", "didEndDisplayingSupplementaryView",
            "scrollViewDidScroll", "scrollViewWillBeginDragging", "scrollViewWillEndDragging",
            "scrollViewDidEndDragging", "scrollViewDidEndDecelerating",
            "modelIdentifierForElement", "indexPathForElement",
        ])
        #expect(target.calls.isEmpty)
    }

    // new: every forwarded collection/scroll callback reaches a target that implements it.
    @Test func collectionForwardedCallbacksReachTarget() {
        let interceptor = DelegateForwarderTestsCollectionInterceptor()
        let target = DelegateForwarderTestsFullCollectionTarget()
        let forwarder = CollectionViewForwarder(target: target, interceptor: interceptor)
        let layout = UICollectionViewFlowLayout()
        let otherLayout = UICollectionViewFlowLayout()
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)

        _ = forwarder.collectionView(collectionView, transitionLayoutForOldLayout: layout, newLayout: otherLayout)
        #expect(forwarder.collectionView(collectionView, targetContentOffsetForProposedContentOffset: .zero) == CGPoint(
            x: 1,
            y: 2
        ))
        #expect(forwarder.collectionView(
            collectionView,
            targetIndexPathForMoveOfItemFromOriginalIndexPath: ip(0, 0),
            atCurrentIndexPath: ip(0, 1),
            toProposedIndexPath: ip(0, 2)
        ) == ip(4, 4))
        #expect(forwarder
            .collectionView(collectionView, contextMenuConfigurationForItemsAt: [ip(0, 0)], point: .zero) == nil)
        #expect(forwarder.indexTitles(for: collectionView) == ["A", "B"])
        #expect(forwarder.collectionView(collectionView, indexPathForIndexTitle: "B", at: 1) == ip(1, 0))
        forwarder.scrollViewDidZoom(collectionView)
        forwarder.scrollViewWillBeginDecelerating(collectionView)
        forwarder.scrollViewDidEndScrollingAnimation(collectionView)
        #expect(forwarder.viewForZooming(in: collectionView) == nil)
        forwarder.scrollViewWillBeginZooming(collectionView, with: nil)
        forwarder.scrollViewDidEndZooming(collectionView, with: nil, atScale: 1)
        #expect(forwarder.scrollViewShouldScrollToTop(collectionView))
        forwarder.scrollViewDidScrollToTop(collectionView)
        forwarder.scrollViewDidChangeAdjustedContentInset(collectionView)

        #expect(target.calls == [
            "transitionLayout", "targetContentOffset", "targetIndexPathForMove", "contextMenuConfiguration",
            "indexTitles", "indexPathForIndexTitle", "scrollViewDidZoom", "scrollViewWillBeginDecelerating",
            "scrollViewDidEndScrollingAnimation", "viewForZooming", "scrollViewWillBeginZooming",
            "scrollViewDidEndZooming", "scrollViewShouldScrollToTop", "scrollViewDidScrollToTop",
            "scrollViewDidChangeAdjustedContentInset",
        ])
        #expect(interceptor.calls.isEmpty)
    }

    // new: `responds(to:)` for the collection forwarder (same rule as the table forwarder).
    @Test func collectionRespondsToSelector() {
        let interceptor = DelegateForwarderTestsCollectionInterceptor()
        let fullTarget = DelegateForwarderTestsFullCollectionTarget()
        let emptyTarget = DelegateForwarderTestsEmptyTarget()
        let full = CollectionViewForwarder(target: fullTarget, interceptor: interceptor)
        let empty = CollectionViewForwarder(target: emptyTarget, interceptor: interceptor)
        let none = CollectionViewForwarder(target: nil, interceptor: interceptor)

        for selector in interceptedCollectionSelectors {
            #expect(full.responds(to: selector), "\(selector)")
            #expect(empty.responds(to: selector), "\(selector)")
            #expect(none.responds(to: selector), "\(selector)")
        }
        #expect(CollectionViewForwarder.forwardedSelectors.count == 35)
        for selector in CollectionViewForwarder.forwardedSelectors {
            #expect(full.responds(to: selector), "\(selector)")
            #expect(!empty.responds(to: selector), "\(selector)")
            #expect(!none.responds(to: selector), "\(selector)")
        }
        let unlisted = #selector(UICollectionViewDragDelegate.collectionView(_:itemsForBeginning:at:))
        #expect(fullTarget.responds(to: unlisted))
        #expect(!full.responds(to: unlisted))
    }

    // new: the callbacks added to the forwarded table list by the impl pass reach a target that
    // implements them, with return values passed back; data-source and prefetching callbacks prefer
    // `dataSourceTarget` (upstream forwarded every non-intercepted selector to the target).
    // Callbacks whose arguments the test cannot build (focus contexts, spring-loading contexts,
    // commit animators) are covered by `tableRespondsToSelector`.
    @Test func tableAdditionalForwardedCallbacksReachTarget() {
        let interceptor = DelegateForwarderTestsTableInterceptor()
        let target = DelegateForwarderTestsFullTableTarget()
        let forwarder = TableViewForwarder(target: target, interceptor: interceptor)
        let tableView = UITableView(frame: .zero, style: .plain)
        let path = ip(0, 0)
        let view = UIView()
        let menu = UIContextMenuConfiguration()

        forwarder.tableView(tableView, willDisplayHeaderView: view, forSection: 0)
        forwarder.tableView(tableView, willDisplayFooterView: view, forSection: 0)
        forwarder.tableView(tableView, didEndDisplayingHeaderView: view, forSection: 0)
        forwarder.tableView(tableView, didEndDisplayingFooterView: view, forSection: 0)
        #expect(forwarder.tableView(tableView, estimatedHeightForRowAt: path) == 33)
        #expect(forwarder.tableView(tableView, estimatedHeightForHeaderInSection: 0) == 34)
        #expect(forwarder.tableView(tableView, estimatedHeightForFooterInSection: 0) == 35)
        #expect(!forwarder.tableView(tableView, canPerformPrimaryActionForRowAt: path))
        forwarder.tableView(tableView, performPrimaryActionForRowAt: path)
        #expect(forwarder.tableView(tableView, titleForDeleteConfirmationButtonForRowAt: path) == "remove")
        #expect(!forwarder.tableView(tableView, shouldIndentWhileEditingRowAt: path))
        forwarder.tableView(tableView, willBeginEditingRowAt: path)
        forwarder.tableView(tableView, didEndEditingRowAt: path)
        #expect(forwarder
            .tableView(tableView, targetIndexPathForMoveFromRowAt: path, toProposedIndexPath: ip(0, 1)) == ip(
                3,
                3
            ))
        #expect(forwarder.tableView(tableView, indentationLevelForRowAt: path) == 2)
        #expect(!forwarder.tableView(tableView, canFocusRowAt: path))
        #expect(forwarder.indexPathForPreferredFocusedView(in: tableView) == ip(0, 5))
        #expect(forwarder.tableView(tableView, selectionFollowsFocusForRowAt: path))
        #expect(forwarder.tableView(tableView, shouldBeginMultipleSelectionInteractionAt: path))
        forwarder.tableView(tableView, didBeginMultipleSelectionInteractionAt: path)
        forwarder.tableViewDidEndMultipleSelectionInteraction(tableView)
        #expect(forwarder.tableView(tableView, contextMenuConfigurationForRowAt: path, point: .zero) == nil)
        #expect(forwarder.tableView(tableView, previewForHighlightingContextMenuWithConfiguration: menu) == nil)
        #expect(forwarder.tableView(tableView, previewForDismissingContextMenuWithConfiguration: menu) == nil)
        forwarder.tableView(tableView, willDisplayContextMenu: menu, animator: nil)
        forwarder.tableView(tableView, willEndContextMenuInteraction: menu, animator: nil)
        #expect(forwarder.sectionIndexTitles(for: tableView) == ["A"])
        #expect(forwarder.tableView(tableView, sectionForSectionIndexTitle: "A", at: 0) == 7)
        forwarder.tableView(tableView, prefetchRowsAt: [path])
        forwarder.tableView(tableView, cancelPrefetchingForRowsAt: [path])

        #expect(target.calls == [
            "willDisplayHeaderView", "willDisplayFooterView", "didEndDisplayingHeaderView",
            "didEndDisplayingFooterView", "estimatedHeightForRowAt", "estimatedHeightForHeader",
            "estimatedHeightForFooter", "canPerformPrimaryAction", "performPrimaryAction",
            "titleForDeleteConfirmation", "shouldIndentWhileEditing", "willBeginEditingRowAt",
            "didEndEditingRowAt", "targetIndexPathForMove", "indentationLevel", "canFocusRowAt",
            "indexPathForPreferredFocusedView", "selectionFollowsFocus", "shouldBeginMultipleSelection",
            "didBeginMultipleSelection", "didEndMultipleSelection", "contextMenuConfiguration",
            "previewForHighlighting", "previewForDismissing", "willDisplayContextMenu",
            "willEndContextMenuInteraction", "sectionIndexTitles", "sectionForSectionIndexTitle",
            "prefetchRowsAt", "cancelPrefetchingForRowsAt",
        ])
        #expect(interceptor.calls.isEmpty)

        // A separate data-source object takes the data-source callbacks; the delegate keeps the rest.
        let dataSource = DelegateForwarderTestsFullTableTarget()
        forwarder.dataSourceTarget = dataSource
        target.calls = []
        _ = forwarder.sectionIndexTitles(for: tableView)
        _ = forwarder.tableView(tableView, titleForHeaderInSection: 0)
        forwarder.tableView(tableView, prefetchRowsAt: [path])
        _ = forwarder.tableView(tableView, viewForHeaderInSection: 0)
        #expect(dataSource.calls == ["sectionIndexTitles", "titleForHeaderInSection", "prefetchRowsAt"])
        #expect(target.calls == ["viewForHeaderInSection"])
    }

    // new: the callbacks added to the forwarded collection list by the impl pass reach a target that
    // implements them (same rule and limits as the table variant).
    @Test func collectionAdditionalForwardedCallbacksReachTarget() {
        let interceptor = DelegateForwarderTestsCollectionInterceptor()
        let target = DelegateForwarderTestsFullCollectionTarget()
        let forwarder = CollectionViewForwarder(target: target, interceptor: interceptor)
        let collectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
        let path = ip(0, 0)
        let menu = UIContextMenuConfiguration()

        #expect(!forwarder.collectionView(collectionView, canPerformPrimaryActionForItemAt: path))
        forwarder.collectionView(collectionView, performPrimaryActionForItemAt: path)
        #expect(forwarder.collectionView(collectionView, canEditItemAt: path))
        #expect(!forwarder.collectionView(collectionView, canFocusItemAt: path))
        #expect(forwarder.indexPathForPreferredFocusedView(in: collectionView) == ip(0, 5))
        #expect(forwarder.collectionView(collectionView, selectionFollowsFocusForItemAt: path))
        #expect(forwarder.collectionView(collectionView, shouldBeginMultipleSelectionInteractionAt: path))
        forwarder.collectionView(collectionView, didBeginMultipleSelectionInteractionAt: path)
        forwarder.collectionViewDidEndMultipleSelectionInteraction(collectionView)
        #expect(forwarder.collectionView(
            collectionView,
            contextMenuConfiguration: menu,
            highlightPreviewForItemAt: path
        ) == nil)
        #expect(forwarder.collectionView(
            collectionView,
            contextMenuConfiguration: menu,
            dismissalPreviewForItemAt: path
        ) == nil)
        forwarder.collectionView(collectionView, willDisplayContextMenu: menu, animator: nil)
        forwarder.collectionView(collectionView, willEndContextMenuInteraction: menu, animator: nil)
        #expect(forwarder
            .collectionView(collectionView, sceneActivationConfigurationForItemAt: path, point: .zero) == nil)
        forwarder.collectionView(collectionView, prefetchItemsAt: [path])
        forwarder.collectionView(collectionView, cancelPrefetchingForItemsAt: [path])

        #expect(target.calls == [
            "canPerformPrimaryAction", "performPrimaryAction", "canEditItemAt", "canFocusItemAt",
            "indexPathForPreferredFocusedView", "selectionFollowsFocus", "shouldBeginMultipleSelection",
            "didBeginMultipleSelection", "didEndMultipleSelection", "highlightPreview", "dismissalPreview",
            "willDisplayContextMenu", "willEndContextMenuInteraction", "sceneActivation",
            "prefetchItemsAt", "cancelPrefetchingForItemsAt",
        ])
        #expect(interceptor.calls.isEmpty)
    }

    // MARK: Pager

    // new: PagerNode routes page counts, page nodes, and default page sizing through its adapter and
    // itemSizeRange closure, while CollectionNode event handlers and uiKitDelegate receive other callbacks.
    @Test func pagerPageCallbacksReachDataSourceAndSizing() {
        let dataSource = DelegateForwarderTestsPagerDataSource()
        let pager = PagerNode()
        pager.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        pager.pagerDataSource = dataSource
        _ = pager.collectionView

        #expect(pager.dataSource?.itemCount(collection: pager, section: 0) == 4)
        let factory = pager.dataSource?.cellFactory(collection: pager, indexPath: ip(0, 0))
        #expect(factory?() === dataSource.pageNode)
        #expect(pager.itemSizeRange?(ip(0, 0)) == SizeRange(size: CGSize(width: 320, height: 480)))
        #expect(dataSource.calls == ["pageCount", "node"])
    }

    // new: scroll, selection, and UIKit delegate callbacks route through PagerNode's CollectionNode
    // handlers and CollectionViewForwarder.
    @Test func pagerOtherCallbacksReachHandlersAndUIKitDelegate() throws {
        @MainActor final class PagerUIKitDelegateSpy: NSObject, UICollectionViewDelegate {
            var calls: [String] = []
            func scrollViewDidScroll(_ scrollView: UIScrollView) {
                calls.append("scrollViewDidScroll")
            }

            func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
                calls.append("scrollViewWillBeginDragging")
            }

            func scrollViewWillEndDragging(
                _ scrollView: UIScrollView,
                withVelocity velocity: CGPoint,
                targetContentOffset: UnsafeMutablePointer<CGPoint>
            ) {
                calls.append("scrollViewWillEndDragging")
            }

            func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
                calls.append("scrollViewDidEndDragging")
            }

            func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
                calls.append("scrollViewDidEndDecelerating")
            }

            func scrollViewDidZoom(_ scrollView: UIScrollView) {
                calls.append("scrollViewDidZoom")
            }
        }

        let dataSource = DelegateForwarderTestsPagerDataSource()
        let uiKitTarget = PagerUIKitDelegateSpy()
        let pager = PagerNode()
        pager.frame = CGRect(x: 0, y: 0, width: 320, height: 480)
        pager.pagerDataSource = dataSource
        pager.uiKitDelegate = uiKitTarget
        let collectionView = pager.collectionView
        pager.reloadData()
        pager.waitForUpdates()

        var calls: [String] = []
        pager.onSelectItem = { _ in calls.append("onSelectItem") }
        pager.onDeselectItem = { _ in calls.append("onDeselectItem") }
        pager.shouldSelectItem = { _ in calls.append("shouldSelectItem"); return false }
        pager.shouldHighlightItem = { _ in calls.append("shouldHighlightItem"); return false }
        pager.onScroll = { _ in calls.append("onScroll") }
        pager.onWillBeginDragging = { _ in calls.append("onWillBeginDragging") }
        pager.onWillEndDragging = { _, _, targetContentOffset in
            calls.append("onWillEndDragging")
            targetContentOffset = CGPoint(x: 640, y: 0)
        }
        pager.onDidEndDragging = { _, _ in calls.append("onDidEndDragging") }
        pager.onDidEndDecelerating = { _ in calls.append("onDidEndDecelerating") }

        let forwarder = try #require(collectionView.forwarder)
        forwarder.collectionView(collectionView, didSelectItemAt: ip(0, 0))
        forwarder.collectionView(collectionView, didDeselectItemAt: ip(0, 0))
        #expect(!forwarder.collectionView(collectionView, shouldSelectItemAt: ip(0, 0)))
        #expect(!forwarder.collectionView(collectionView, shouldHighlightItemAt: ip(0, 0)))
        forwarder.scrollViewDidScroll(collectionView)
        forwarder.scrollViewWillBeginDragging(collectionView)
        var pagerTargetOffset = CGPoint.zero
        withUnsafeMutablePointer(to: &pagerTargetOffset) { pointer in
            forwarder.scrollViewWillEndDragging(collectionView, withVelocity: .zero, targetContentOffset: pointer)
        }
        #expect(pagerTargetOffset == CGPoint(x: 640, y: 0))
        forwarder.scrollViewDidEndDragging(collectionView, willDecelerate: false)
        forwarder.scrollViewDidEndDecelerating(collectionView)
        forwarder.scrollViewDidZoom(collectionView)

        #expect(calls == [
            "onSelectItem", "onDeselectItem", "shouldSelectItem", "shouldHighlightItem",
            "onScroll", "onWillBeginDragging", "onWillEndDragging",
            "onDidEndDragging", "onDidEndDecelerating",
        ])
        #expect(uiKitTarget.calls == [
            "scrollViewDidScroll", "scrollViewWillBeginDragging", "scrollViewWillEndDragging",
            "scrollViewDidEndDragging", "scrollViewDidEndDecelerating", "scrollViewDidZoom",
        ])
        withExtendedLifetime((dataSource, uiKitTarget)) {}
    }
}
