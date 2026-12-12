import Foundation
import KimeCore
import KimeData
import KimeDisplay
import KimeLayout
import Synchronization
import UIKit

/// A node that displays cell nodes as rows of a `UITableView`.
open class TableNode: Node, RangeManagingNode, RangeModeUpdating {
    /// The table style.
    public let tableStyle: UITableView.Style

    public weak var dataSource: (any TableDataSource)? {
        didSet { tableViewIfLoaded?.setDataSourceTarget(dataSource) }
    }

    /// Optional UIKit delegate for non-intercepted `UITableViewDelegate` / `UIScrollViewDelegate` callbacks
    /// (headers, footers, editing actions, swipe actions, zoom). Weak.
    public weak var uiKitDelegate: (any UITableViewDelegate)? {
        didSet { tableViewIfLoaded?.setUIKitDelegateTarget(uiKitDelegate) }
    }

    /// Called instead of trapping when a completion-handler batch update is invalid.
    public var invalidUpdateHandler: InvalidBatchUpdateHandler?

    // MARK: - Event & sizing handlers

    public var rowSizeRange: (@MainActor (IndexPath) -> SizeRange?)?

    public var onWillDisplayRow: (@MainActor (CellNode) -> Void)?
    public var onDidEndDisplayingRow: (@MainActor (CellNode) -> Void)?

    public var willSelectRow: (@MainActor (IndexPath) -> IndexPath?)?
    public var onSelectRow: (@MainActor (IndexPath) -> Void)?
    public var willDeselectRow: (@MainActor (IndexPath) -> IndexPath?)?
    public var onDeselectRow: (@MainActor (IndexPath) -> Void)?

    public var shouldHighlightRow: (@MainActor (IndexPath) -> Bool)?
    public var onHighlightRow: (@MainActor (IndexPath) -> Void)?
    public var onUnhighlightRow: (@MainActor (IndexPath) -> Void)?

    public var shouldShowMenu: (@MainActor (IndexPath) -> Bool)?
    public var canPerformAction: (@MainActor (Selector, IndexPath, Any?) -> Bool)?
    public var onPerformAction: (@MainActor (Selector, IndexPath, Any?) -> Void)?

    public var shouldFetchBatch: (@MainActor () -> Bool)?
    public var onFetchBatch: (@MainActor (BatchContext) async throws -> Bool)? {
        didSet { tableViewIfLoaded?.batchFetching.cancel() }
    }

    public var batchFetchCondition: (@MainActor (TimeInterval, Bool) -> Bool)?

    public var onScroll: (@MainActor (UIScrollView) -> Void)?
    public var onWillBeginDragging: (@MainActor (UIScrollView) -> Void)?
    public var onWillEndDragging: (@MainActor (UIScrollView, CGPoint, inout CGPoint) -> Void)?
    public var onDidEndDragging: (@MainActor (UIScrollView, Bool) -> Void)?
    public var onDidEndDecelerating: (@MainActor (UIScrollView) -> Void)?

    // MARK: - Pending state

    nonisolated package let dataControllerBox = Mutex<WeakReference<DataController>>(WeakReference(nil))

    package var pendingTuningParameters: RangeTuningTable = .default
    package var pendingRangeMode: LayoutRangeMode = .unspecified
    package var pendingContentInset: UIEdgeInsets = .zero
    package var pendingContentOffset: CGPoint = .zero
    package var pendingAnimatesContentOffset = false
    package var pendingAllowsSelection = true
    package var pendingAllowsSelectionDuringEditing = false
    package var pendingAllowsMultipleSelection = false
    package var pendingAllowsMultipleSelectionDuringEditing = false
    package var pendingAdjustsContentOffset = false
    package var pendingPagingEnabled = false
    package var pendingInverted = false
    package var pendingLeadingScreensForBatching: CGFloat = 2

    package var pendingListRangeMode: LayoutRangeMode {
        get { pendingRangeMode }
        set { pendingRangeMode = newValue }
    }

    package var pendingListAnimatesContentOffset: Bool {
        get { pendingAnimatesContentOffset }
        set { pendingAnimatesContentOffset = newValue }
    }

    // MARK: Initialisation

    /// Creates a plain-style table node. Callable from any task.
    nonisolated public convenience override init() {
        self.init(style: .plain)
    }

    /// Creates a table node with `style`. Callable from any task.
    nonisolated public init(style: UITableView.Style) {
        tableStyle = style
        super.init()
        set(viewProvider: { [weak self] in
            TableNodeView(frame: .zero, style: style, owningNode: self)
        })
    }

    // MARK: View

    public var tableView: TableNodeView {
        guard let tableView = view as? TableNodeView else {
            fatalError("TableNode's view must be a TableNodeView")
        }
        return tableView
    }

    package var tableViewIfLoaded: TableNodeView? {
        isLoaded ? tableView : nil
    }

    package var listView: TableNodeView {
        tableView
    }

    package var listViewIfLoaded: TableNodeView? {
        tableViewIfLoaded
    }

    // MARK: Configuration

    public var leadingScreensForBatching: CGFloat {
        get { tableViewIfLoaded?.leadingScreensForBatching ?? pendingLeadingScreensForBatching }
        set {
            pendingLeadingScreensForBatching = newValue
            tableViewIfLoaded?.leadingScreensForBatching = newValue
        }
    }

    public var inverted: Bool {
        get { tableViewIfLoaded?.inverted ?? pendingInverted }
        set {
            pendingInverted = newValue
            transform = newValue ? listInvertedTransform : CATransform3DIdentity
            tableViewIfLoaded?.inverted = newValue
        }
    }

    public var contentInset: UIEdgeInsets {
        get { tableViewIfLoaded?.contentInset ?? pendingContentInset }
        set {
            pendingContentInset = newValue
            tableViewIfLoaded?.contentInset = newValue
        }
    }

    public var contentOffset: CGPoint {
        get { tableViewIfLoaded?.contentOffset ?? pendingContentOffset }
        set { set(contentOffset: newValue, animated: false) }
    }

    public func set(contentOffset: CGPoint, animated: Bool) {
        setListContentOffset(contentOffset, animated: animated)
    }

    public var adjustsContentOffset: Bool {
        get { tableViewIfLoaded?.adjustsContentOffset ?? pendingAdjustsContentOffset }
        set {
            pendingAdjustsContentOffset = newValue
            tableViewIfLoaded?.adjustsContentOffset = newValue
        }
    }

    #if !os(tvOS)
        public var isPagingEnabled: Bool {
            get { tableViewIfLoaded?.isPagingEnabled ?? pendingPagingEnabled }
            set {
                pendingPagingEnabled = newValue
                tableViewIfLoaded?.isPagingEnabled = newValue
            }
        }
    #endif

    public var allowsSelection: Bool {
        get { tableViewIfLoaded?.allowsSelection ?? pendingAllowsSelection }
        set {
            pendingAllowsSelection = newValue
            tableViewIfLoaded?.allowsSelection = newValue
        }
    }

    public var allowsSelectionDuringEditing: Bool {
        get { tableViewIfLoaded?.allowsSelectionDuringEditing ?? pendingAllowsSelectionDuringEditing }
        set {
            pendingAllowsSelectionDuringEditing = newValue
            tableViewIfLoaded?.allowsSelectionDuringEditing = newValue
        }
    }

    public var allowsMultipleSelection: Bool {
        get { tableViewIfLoaded?.allowsMultipleSelection ?? pendingAllowsMultipleSelection }
        set {
            pendingAllowsMultipleSelection = newValue
            tableViewIfLoaded?.allowsMultipleSelection = newValue
        }
    }

    public var allowsMultipleSelectionDuringEditing: Bool {
        get { tableViewIfLoaded?.allowsMultipleSelectionDuringEditing ?? pendingAllowsMultipleSelectionDuringEditing }
        set {
            pendingAllowsMultipleSelectionDuringEditing = newValue
            tableViewIfLoaded?.allowsMultipleSelectionDuringEditing = newValue
        }
    }

    // MARK: Ranges

    public func tuning(type: LayoutRangeType) -> RangeTuningParameters {
        tuning(mode: .full, type: type)
    }

    public func set(tuning: RangeTuningParameters, type: LayoutRangeType) {
        set(tuning: tuning, mode: .full, type: type)
    }

    public func tuning(mode: LayoutRangeMode, type: LayoutRangeType) -> RangeTuningParameters {
        listTuningParameters(for: mode, rangeType: type)
    }

    public func set(
        tuning: RangeTuningParameters,
        mode: LayoutRangeMode,
        type: LayoutRangeType
    ) {
        setListTuningParameters(tuning, for: mode, rangeType: type)
    }

    public func update(rangeMode: LayoutRangeMode) {
        updateListCurrentRange(with: rangeMode)
    }

    public func scrollTo(row: IndexPath, position: UITableView.ScrollPosition, animated: Bool) {
        guard let tableView = tableViewIfLoaded else { return }
        if let viewIndexPath = tableView.convertIndexPathFromTableNode(row, waitingIfNeeded: true) {
            tableView.scrollToRow(at: viewIndexPath, at: position, animated: animated)
        } else {
            NonFatalAssertion.check(false, "TableNode.scrollTo: index path \(row) is not in the table")
        }
    }

    // MARK: Editing

    public func reloadData() async {
        await reloadListDataAsync(onlyIfLoaded: false)
    }

    public func reloadData(completion: (@MainActor () -> Void)?) {
        tableView.reloadDataThroughDataController(completion: completion)
    }

    public func reloadData() {
        reloadData(completion: nil)
    }

    public func relayoutItems() {
        tableViewIfLoaded?.relayoutItems()
    }

    @discardableResult
    public func performBatchUpdates(animated: Bool = true, updates: () -> Void) async throws -> Bool {
        try await performListBatchUpdates(animated: animated, unloadedResult: false, reloadAsyncOnError: false, updates)
    }

    public func performBatchUpdates(
        animated: Bool = true,
        updates: (() -> Void)?,
        completion: (@MainActor (Bool) -> Void)?
    ) {
        performListBatch(animated: animated, callCompletionIfUnloaded: false, updates: updates, completion: completion)
    }

    public var isProcessingUpdates: Bool {
        tableViewIfLoaded?.dataController.isProcessingUpdates ?? false
    }

    public func whenUpdatesFinish(completion: @escaping @MainActor @Sendable () -> Void) {
        listOnDidFinishProcessingUpdates(completion)
    }

    public func whenUpdatesFinish() async throws {
        try await listOnDidFinishProcessingUpdates()
    }

    /// Suspend until processing finishes. Cancelling the waiter leaves submitted updates intact.
    public func waitUntilUpdated() async throws {
        try await whenUpdatesFinish()
    }

    /// Synchronously commit pending updates. Prefer `waitUntilUpdated()` from async code.
    public func flushPendingUpdates() {
        waitForUpdates()
    }

    /// Synchronous compatibility entry point. See `flushPendingUpdates()`.
    public func waitForUpdates() {
        tableViewIfLoaded?.waitUntilAllUpdatesAreCommitted()
    }

    public func insert(sections: IndexSet, animation: UITableView.RowAnimation) {
        guard !sections.isEmpty else { return }
        edit { $0.insertSections(sections, animationOptions: UInt(animation.rawValue)) }
    }

    public func delete(sections: IndexSet, animation: UITableView.RowAnimation) {
        guard !sections.isEmpty else { return }
        edit { $0.deleteSections(sections, animationOptions: UInt(animation.rawValue)) }
    }

    public func reload(sections: IndexSet, animation: UITableView.RowAnimation) {
        guard !sections.isEmpty else { return }
        edit { $0.reloadSections(sections, animationOptions: UInt(animation.rawValue)) }
    }

    public func move(section: Int, destination: Int) {
        edit { $0.moveSection(
            section,
            toSection: destination,
            animationOptions: UInt(UITableView.RowAnimation.none.rawValue)
        ) }
    }

    public func insert(rows: [IndexPath], animation: UITableView.RowAnimation) {
        guard !rows.isEmpty else { return }
        edit { $0.insertItems(at: rows, animationOptions: UInt(animation.rawValue)) }
    }

    public func delete(rows: [IndexPath], animation: UITableView.RowAnimation) {
        guard !rows.isEmpty else { return }
        edit { $0.deleteItems(at: rows, animationOptions: UInt(animation.rawValue)) }
    }

    public func reload(rows: [IndexPath], animation: UITableView.RowAnimation) {
        guard !rows.isEmpty else { return }
        edit { $0.reloadItems(at: rows, animationOptions: UInt(animation.rawValue)) }
    }

    public func move(row: IndexPath, destination: IndexPath) {
        edit { $0.moveItem(
            at: row,
            to: destination,
            animationOptions: UInt(UITableView.RowAnimation.none.rawValue)
        ) }
    }

    private func edit(_ change: (inout HierarchyChangeSet) -> Void) {
        guard let tableView = tableViewIfLoaded else { return }
        do {
            try tableView.editInBatch(change)
        } catch {
            handleInvalidBatchUpdate(error)
        }
    }

    // MARK: Querying

    public func select(row: IndexPath?, animated: Bool, position: UITableView.ScrollPosition) {
        let tableView = tableView
        guard let row else {
            tableView.selectRow(at: nil, animated: animated, scrollPosition: position)
            return
        }
        if let viewIndexPath = tableView.convertIndexPathFromTableNode(row, waitingIfNeeded: true) {
            tableView.selectRow(at: viewIndexPath, animated: animated, scrollPosition: position)
        } else {
            NonFatalAssertion.check(
                false,
                "Failed to select row at index path \(row) because the row never reached the view."
            )
        }
    }

    public func deselect(row: IndexPath, animated: Bool) {
        let tableView = tableView
        if let viewIndexPath = tableView.convertIndexPathFromTableNode(row, waitingIfNeeded: true) {
            tableView.deselectRow(at: viewIndexPath, animated: animated)
        } else {
            NonFatalAssertion.check(
                false,
                "Failed to deselect row at index path \(row) because the row never reached the view."
            )
        }
    }

    public func rowCount(section: Int) -> Int {
        listItemCount(section: section)
    }

    public var sectionCount: Int {
        listSectionCount
    }

    public var visibleNodes: [CellNode] {
        tableViewIfLoaded?.visibleNodes ?? []
    }

    public func node(indexPath: IndexPath) -> CellNode? {
        listNode(indexPath: indexPath)
    }

    nonisolated public func indexPath(node: CellNode) -> IndexPath? {
        listIndexPath(for: node)
    }

    public func rect(row: IndexPath) -> CGRect {
        let tableView = tableView
        guard let viewIndexPath = tableView.convertIndexPathFromTableNode(row, waitingIfNeeded: true) else {
            return .zero
        }
        return tableView.rectForRow(at: viewIndexPath)
    }

    public func cell(indexPath: IndexPath) -> UITableViewCell? {
        let tableView = tableView
        guard let viewIndexPath = tableView.convertIndexPathFromTableNode(indexPath, waitingIfNeeded: true) else {
            return nil
        }
        return tableView.cellForRow(at: viewIndexPath)
    }

    public var indexPathForSelectedRow: IndexPath? {
        let tableView = tableView
        return tableView.indexPathForSelectedRow.flatMap { tableView.convertIndexPathToTableNode($0) }
    }

    public var indexPathsForSelectedRows: [IndexPath]? {
        let tableView = tableView
        return tableView.convertIndexPathsToTableNode(tableView.indexPathsForSelectedRows)
    }

    public func indexPath(point: CGPoint) -> IndexPath? {
        let tableView = tableView
        return tableView.indexPathForRow(at: point).flatMap { tableView.convertIndexPathToTableNode($0) }
    }

    public func indexPaths(rect: CGRect) -> [IndexPath]? {
        let tableView = tableView
        return tableView.convertIndexPathsToTableNode(tableView.indexPathsForRows(in: rect))
    }

    public var indexPathsForVisibleRows: [IndexPath] {
        visibleNodes.compactMap { indexPath(node: $0) }
    }

    // MARK: Batch fetching

    public func forceCheckForBatchFetching() {
        tableView.forceCheckForBatchFetching()
    }

    public func cancelBatchFetching() {
        tableViewIfLoaded?.batchFetching.cancel()
    }

    public var batchContext: BatchContext {
        tableView.batchFetching.context
    }

    // MARK: Overrides

    open override func didLoad() {
        super.didLoad()
        let tableView = tableView
        applyCommonPendingState(to: tableView) {
            tableView.setUIKitDelegateTarget(uiKitDelegate)
            tableView.setDataSourceTarget(dataSource)
            tableView.allowsSelection = pendingAllowsSelection
            tableView.allowsSelectionDuringEditing = pendingAllowsSelectionDuringEditing
            tableView.allowsMultipleSelection = pendingAllowsMultipleSelection
            tableView.allowsMultipleSelectionDuringEditing = pendingAllowsMultipleSelectionDuringEditing
            tableView.adjustsContentOffset = pendingAdjustsContentOffset
        }
    }

    open override func layout() {
        super.layout()
        RangeController.layoutDebugOverlayIfNeeded()
    }

    open override func didEnterPreload() {
        super.didEnterPreload()
        tableViewIfLoaded?.layoutIfNeeded()
    }

    open override func didExitPreload() {
        super.didExitPreload()
        tableViewIfLoaded?.rangeController.clearPreloadedData()
    }

    open override func interfaceStateDidChange(newState: InterfaceState, oldState: InterfaceState) {
        super.interfaceStateDidChange(newState: newState, oldState: oldState)
        RangeController.layoutDebugOverlayIfNeeded()
    }

    open override func clearContents() {
        super.clearContents()
        tableViewIfLoaded?.rangeController.clearContents()
    }

    nonisolated open override func asyncTraitCollectionDidChange(previous: TraitCollection) {
        super.asyncTraitCollectionDidChange(previous: previous)
        listTraitCollectionDidChange()
    }
}

extension TableNode: ManagedListNode {}
