import Foundation
import KimeCore
import KimeData
import KimeDisplay
import KimeLayout
import UIKit

/// The `UITableView` behind a `TableNode`.
open class TableNodeView: UITableView {
    public package(set) weak var tableNode: TableNode?

    package let rangeController: RangeController
    package let batchFetching = BatchFetchCoordinator()

    package private(set) lazy var dataController: DataController = .init(dataSource: self, node: tableNode)

    package var scrollTracker = ScrollDirectionTracker()
    package var forwarder: TableViewForwarder!
    package var visibleElements: Set<CellElement> = []
    package var cellsForVisibilityUpdates: Set<ObjectIdentifier> = []
    package var leadingScreensForBatching: CGFloat = 2 {
        didSet {
            if leadingScreensForBatching != oldValue {
                checkForBatchFetching()
            }
        }
    }

    package var inverted = false
    package var adjustsContentOffset = false
    package var nodesConstrainedWidth: CGFloat = 0
    package var superUpdateCallLog: [String]?
    package var willDeallocate: (@MainActor (TableNodeView) -> Void)?
    package var listState = ManagedListViewState()

    // MARK: Private state

    private lazy var sharedWeakSelf = SharedWeakReference(self)

    private weak var asyncDataSource: (any TableDataSource)?
    private weak var uiKitDelegateTarget: (any UITableViewDelegate)?

    private var dataSourceHasSectionIndex = false
    private weak var contentOffsetAdjustmentTopVisibleNode: CellNode?
    private var contentOffsetAdjustmentTopVisibleNodeOffset: CGFloat = 0
    private weak var sectionIndexView: UIView?

    /// Creates the view for `owningNode`.
    public required init(frame: CGRect, style: UITableView.Style, owningNode: TableNode?) {
        rangeController = RangeController()
        super.init(frame: frame, style: style)
        tableNode = owningNode

        rangeController.layoutSource = TableRangeLayoutSource(tableView: self)
        rangeController.dataSource = self
        rangeController.delegate = self
        dataController.delegate = rangeController
        nodesConstrainedWidth = bounds.width

        forwarder = TableViewForwarder(target: nil, interceptor: self)
        super.delegate = forwarder
        super.dataSource = forwarder
        prefetchDataSource = forwarder

        register(TableViewCell.self, forCellReuseIdentifier: TableViewCell.reuseIdentifier)
        estimatedRowHeight = 0
        estimatedSectionHeaderHeight = 0
        estimatedSectionFooterHeight = 0
    }

    @available(*, unavailable) public required init?(coder: NSCoder) {
        fatalError("TableNodeView is created by TableNode")
    }

    @available(*, unavailable) public override init(frame: CGRect, style: UITableView.Style) {
        fatalError("TableNodeView is created by TableNode")
    }

    isolated deinit {
        willDeallocate?(self)
    }

    open override class var layerClass: AnyClass {
        NodeLayer.self
    }

    // MARK: Public

    public func node(indexPath: IndexPath) -> CellNode? {
        dataController.visibleMap.element(indexPath: indexPath)?.node
    }

    public func indexPath(node: CellNode) -> IndexPath? {
        indexPath(for: node, waitingIfNeeded: false)
    }

    public func forceCheckForBatchFetching() {
        beginBatchFetchingIfNeeded(contentOffset: contentOffset, velocity: .zero)
    }

    // MARK: Internal API used by the node

    package func setDataSourceTarget(_ dataSource: (any TableDataSource)?) {
        asyncDataSource = dataSource
        forwarder.dataSourceTarget = dataSource
        if let object = dataSource as? NSObjectProtocol {
            dataSourceHasSectionIndex = object.responds(to: #selector(UITableViewDataSource.sectionIndexTitles(for:)))
                && object.responds(to: #selector(UITableViewDataSource.tableView(_:sectionForSectionIndexTitle:at:)))
        } else {
            dataSourceHasSectionIndex = false
        }
        dataController.validationErrorSourceName = dataSource.map { String(describing: type(of: $0)) }
        super.dataSource = nil
        super.dataSource = forwarder
        clearDataIfDisconnected()
    }

    package func setUIKitDelegateTarget(_ delegate: (any UITableViewDelegate)?) {
        uiKitDelegateTarget = delegate
        forwarder.target = delegate
        super.delegate = nil
        super.delegate = forwarder
        clearDataIfDisconnected()
    }

    package func insertSectionsInChangeSet(
        _ sections: IndexSet,
        animation: UITableView.RowAnimation
    ) throws(InvalidBatchUpdateError) {
        guard !sections.isEmpty else { return }
        try editInBatch { $0.insertSections(sections, animationOptions: UInt(animation.rawValue)) }
    }

    package func deleteSectionsInChangeSet(
        _ sections: IndexSet,
        animation: UITableView.RowAnimation
    ) throws(InvalidBatchUpdateError) {
        guard !sections.isEmpty else { return }
        try editInBatch { $0.deleteSections(sections, animationOptions: UInt(animation.rawValue)) }
    }

    package func reloadSectionsInChangeSet(
        _ sections: IndexSet,
        animation: UITableView.RowAnimation
    ) throws(InvalidBatchUpdateError) {
        guard !sections.isEmpty else { return }
        try editInBatch { $0.reloadSections(sections, animationOptions: UInt(animation.rawValue)) }
    }

    package func moveSectionInChangeSet(_ section: Int, to newSection: Int) throws(InvalidBatchUpdateError) {
        try editInBatch {
            $0.moveSection(
                section,
                toSection: newSection,
                animationOptions: UInt(UITableView.RowAnimation.none.rawValue)
            )
        }
    }

    package func insertRowsInChangeSet(
        _ indexPaths: [IndexPath],
        animation: UITableView.RowAnimation
    ) throws(InvalidBatchUpdateError) {
        guard !indexPaths.isEmpty else { return }
        try editInBatch { $0.insertItems(at: indexPaths, animationOptions: UInt(animation.rawValue)) }
    }

    package func deleteRowsInChangeSet(
        _ indexPaths: [IndexPath],
        animation: UITableView.RowAnimation
    ) throws(InvalidBatchUpdateError) {
        guard !indexPaths.isEmpty else { return }
        try editInBatch { $0.deleteItems(at: indexPaths, animationOptions: UInt(animation.rawValue)) }
    }

    package func reloadRowsInChangeSet(
        _ indexPaths: [IndexPath],
        animation: UITableView.RowAnimation
    ) throws(InvalidBatchUpdateError) {
        guard !indexPaths.isEmpty else { return }
        try editInBatch { $0.reloadItems(at: indexPaths, animationOptions: UInt(animation.rawValue)) }
    }

    package func moveRowInChangeSet(
        _ indexPath: IndexPath,
        to newIndexPath: IndexPath
    ) throws(InvalidBatchUpdateError) {
        try editInBatch {
            $0.moveItem(at: indexPath, to: newIndexPath, animationOptions: UInt(UITableView.RowAnimation.none.rawValue))
        }
    }

    package func reloadDataThroughDataController(completion: (@MainActor () -> Void)?) {
        if !dataController.initialReloadDataHasBeenCalled {
            updateNodesConstrainedWidth()
            superReloadData()
        }
        reloadDataInChangeSet(completion: completion)
    }

    package func reloadDataInitiallyIfNeeded() {
        guard !dataController.initialReloadDataHasBeenCalled else { return }
        layoutIfNeeded()
    }

    package func relayoutItems() {
        dataController.relayoutAllNodes(invalidation: nil)
    }

    package var visibleNodes: [CellNode] {
        visibleElements.compactMap(\.nodeIfAllocated)
    }

    package func constrainedSizeForRow(at indexPath: IndexPath) -> SizeRange {
        let width = max(nodesConstrainedWidth, 0)
        if let rowSize = tableNode?.rowSizeRange?(indexPath) {
            return SizeRange(
                uncheckedMin: CGSize(width: width, height: rowSize.min.height),
                max: CGSize(width: width, height: rowSize.max.height)
            )
        }
        return SizeRange(
            uncheckedMin: CGSize(width: width, height: 0),
            max: CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        )
    }

    package func indexPath(for node: CellNode, waitingIfNeeded: Bool) -> IndexPath? {
        let indexPath = node.collectionElement.flatMap { dataController.visibleMap.indexPath(element: $0) }
        let validated = indexPath.flatMap(validateListIndexPath)
        if validated == nil, waitingIfNeeded {
            waitUntilAllUpdatesAreCommitted()
            return self.indexPath(for: node, waitingIfNeeded: false)
        }
        return validated
    }

    package func convertIndexPathFromTableNode(_ indexPath: IndexPath, waitingIfNeeded: Bool) -> IndexPath? {
        convertIndexPathFromListNode(indexPath, waitingIfNeeded: waitingIfNeeded)
    }

    package func convertIndexPathToTableNode(_ indexPath: IndexPath) -> IndexPath? {
        convertIndexPathToListNode(indexPath)
    }

    package func convertIndexPathsToTableNode(_ indexPaths: [IndexPath]?) -> [IndexPath]? {
        indexPaths?.compactMap { convertIndexPathToTableNode($0) }
    }

    package func validateListIndexPath(_ indexPath: IndexPath) -> IndexPath? {
        let section = indexPath.section
        guard section >= 0, section < numberOfSections else { return nil }
        let row = indexPath.row
        if row != NSNotFound, row < 0 || row >= numberOfRows(inSection: section) {
            return nil
        }
        return indexPath
    }

    // MARK: Helpers

    private func superReloadData() {
        superUpdateCallLog?.append("reloadData")
        super.reloadData()
    }

    private func beginAdjustingContentOffset() {
        guard let firstVisible = indexPathsForVisibleRows?.min(),
              let node = node(indexPath: firstVisible) else { return }
        contentOffsetAdjustmentTopVisibleNode = node
        contentOffsetAdjustmentTopVisibleNodeOffset = rectForRow(at: firstVisible).origin.y - bounds.origin.y
    }

    private func endAdjustingContentOffset(animated: Bool) {
        guard !animated, let node = contentOffsetAdjustmentTopVisibleNode,
              let newIndexPath = indexPath(node: node) else { return }
        var newContentOffset = contentOffset
        newContentOffset.y += (rectForRow(at: newIndexPath).origin.y - bounds.origin.y)
            - contentOffsetAdjustmentTopVisibleNodeOffset
        contentOffset = newContentOffset
        contentOffsetAdjustmentTopVisibleNode = nil
    }

    private var currentConstrainedWidth: CGFloat {
        bounds.width - sectionIndexWidth - contentInset.left - contentInset.right
    }

    private func updateNodesConstrainedWidth() {
        let width = currentConstrainedWidth
        if width > 0 {
            nodesConstrainedWidth = width
        }
    }

    private var sectionIndexWidth: CGFloat {
        guard dataSourceHasSectionIndex else { return 0 }
        if let indexView = sectionIndexView, indexView.superview === self {
            return indexView.frame.width
        }
        let bounds = bounds
        for view in subviews where view.frame.maxX == bounds.maxX && view.frame.width * 2 < bounds.width {
            sectionIndexView = view
            return view.frame.width
        }
        return 0
    }

    private static func layerHasAnimations(_ layer: CALayer) -> Bool {
        !(layer.animationKeys()?.isEmpty ?? true)
    }

    private func updateRangeManagedSupplementary(old: UIView?, new: UIView?) {
        if let old {
            NodeLookup.node(for: old)?.exitHierarchyState(.rangeManaged)
        }
        if let new {
            NodeLookup.node(for: new)?.enterHierarchyState(.rangeManaged)
        }
    }

    // MARK: UIKit overrides

    open override func layoutSubviews() {
        let constrainedWidth = currentConstrainedWidth
        if constrainedWidth > 0, nodesConstrainedWidth != constrainedWidth {
            nodesConstrainedWidth = constrainedWidth
            listState.cellsForLayoutUpdates.removeAll()
            if dataController.initialReloadDataHasBeenCalled {
                beginBatchUpdates()
                dataController.relayoutAllNodes(invalidation: nil)
                try? endBatchUpdates(animated: !Self.layerHasAnimations(layer), completion: nil)
            }
        } else if !listState.cellsForLayoutUpdates.isEmpty {
            let nodes = Array(listState.cellsForLayoutUpdates.values)
            listState.cellsForLayoutUpdates.removeAll()
            if !dataController.relayoutNodes(nodes).isEmpty {
                beginUpdates()
                endUpdates()
            }
        }

        if !dataController.initialReloadDataHasBeenCalled {
            reloadDataThroughDataController(completion: nil)
        }

        super.layoutSubviews()
        rangeController.updateIfNeeded()
    }

    open override func didMoveToWindow() {
        super.didMoveToWindow()
        baseDidMoveToWindow()
    }

    open override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        baseWillMoveToWindow(newWindow)
    }

    open override func reloadData() {
        reloadDataThroughDataController(completion: nil)
    }

    open override func beginUpdates() {
        superUpdateCallLog?.append("beginUpdates")
        super.beginUpdates()
    }

    open override func endUpdates() {
        superUpdateCallLog?.append("endUpdates")
        super.endUpdates()
    }

    open override func scrollToRow(
        at indexPath: IndexPath,
        at scrollPosition: UITableView.ScrollPosition,
        animated: Bool
    ) {
        guard validateListIndexPath(indexPath) != nil else { return }
        super.scrollToRow(at: indexPath, at: scrollPosition, animated: animated)
    }

    open override var tableHeaderView: UIView? {
        get { super.tableHeaderView }
        set {
            let old = super.tableHeaderView
            super.tableHeaderView = newValue
            updateRangeManagedSupplementary(old: old, new: newValue)
        }
    }

    open override var tableFooterView: UIView? {
        get { super.tableFooterView }
        set {
            let old = super.tableFooterView
            super.tableFooterView = newValue
            updateRangeManagedSupplementary(old: old, new: newValue)
        }
    }

    open override var accessibilityElements: [Any]? {
        get {
            waitUntilAllUpdatesAreCommitted()
            return super.accessibilityElements
        }
        set { super.accessibilityElements = newValue }
    }

    /// Re-measures a cell on main when its content view width differs from its measured width (e.g. editing controls).
    package func didLayoutSubviews(of cell: TableViewCell) {
        guard let node = cell.hostedCellNode, asyncDataSource != nil else { return }
        let contentViewWidth = cell.contentView.bounds.width
        let constrainedSize = node.measuredSizeRange
        guard node.measuredSize != .zero, contentViewWidth != constrainedSize.max.width else { return }
        let newConstrainedSize = SizeRange(
            uncheckedMin: CGSize(width: contentViewWidth, height: constrainedSize.min.height),
            max: CGSize(width: contentViewWidth, height: constrainedSize.max.height)
        )
        let oldSize = node.bounds.size
        let calculatedSize = node.measure(sizeRange: newConstrainedSize).size
        node.frame = CGRect(origin: .zero, size: calculatedSize)
        node.collectionElement?.payload.constrainedSize = newConstrainedSize
        if oldSize.height != calculatedSize.height {
            beginBatchUpdates()
            try? endBatchUpdates(animated: !Self.layerHasAnimations(layer), completion: nil)
        }
    }
}

// MARK: - ManagedListView

extension TableNodeView: ManagedListView {
    package var owningListNode: Node? {
        tableNode
    }

    package var listDataSourceObject: AnyObject? {
        asyncDataSource
    }

    package var listUIKitDelegateObject: AnyObject? {
        uiKitDelegateTarget
    }

    package var tracksScrollOffsetDelta: Bool {
        true
    }

    package var batchFetchingScrollableDirections: ScrollDirection {
        .vertical
    }

    package func notifyScroll(_ scrollView: UIScrollView) {
        tableNode?.onScroll?(scrollView)
        uiKitDelegateTarget?.scrollViewDidScroll?(scrollView)
    }

    package func notifyWillBeginDragging(_ scrollView: UIScrollView) {
        tableNode?.onWillBeginDragging?(scrollView)
        uiKitDelegateTarget?.scrollViewWillBeginDragging?(scrollView)
    }

    package func notifyWillEndDragging(
        _ scrollView: UIScrollView,
        velocity: CGPoint,
        targetContentOffset: inout CGPoint
    ) {
        tableNode?.onWillEndDragging?(scrollView, velocity, &targetContentOffset)
        uiKitDelegateTarget?.scrollViewWillEndDragging?(
            scrollView,
            withVelocity: velocity,
            targetContentOffset: &targetContentOffset
        )
    }

    package func notifyDidEndDragging(_ scrollView: UIScrollView, willDecelerate: Bool) {
        tableNode?.onDidEndDragging?(scrollView, willDecelerate)
        uiKitDelegateTarget?.scrollViewDidEndDragging?(scrollView, willDecelerate: willDecelerate)
    }

    package func notifyDidEndDecelerating(_ scrollView: UIScrollView) {
        tableNode?.onDidEndDecelerating?(scrollView)
        uiKitDelegateTarget?.scrollViewDidEndDecelerating?(scrollView)
    }

    package var scrollDirection: ScrollDirection {
        let direction: ScrollDirection = if isTracking {
            scrollTracker.scrollDirection
        } else {
            ScrollDirectionTracker.scrollDirection(
                forVelocity: scrollTracker.deceleratingVelocity,
                scrollableDirections: scrollableDirections
            )
        }
        return direction.intersection(.vertical).applying(transform: transform)
    }

    package var scrollableDirections: ScrollDirection {
        ScrollDirectionTracker.scrollableDirections(
            bounds: bounds,
            contentSize: contentSize,
            contentInset: contentInset,
            alwaysBounceHorizontal: alwaysBounceHorizontal,
            alwaysBounceVertical: alwaysBounceVertical
        )
    }

    package func beginBatchFetchingIfNeeded(contentOffset: CGPoint, velocity: CGPoint) {
        guard let node = tableNode, let fetch = node.onFetchBatch else { return }
        batchFetching.checkForBatchFetching(
            in: self,
            targetOffset: contentOffset,
            velocity: velocity,
            condition: node.batchFetchCondition,
            shouldBatchFetch: { node.shouldFetchBatch?() ?? true },
            fetch: { context in
                try await fetch(context)
            }
        )
    }
}

// MARK: - TableViewInterceptor

extension TableNodeView: TableViewInterceptor {
    private func withNodeRow<R>(
        at indexPath: IndexPath,
        missingNode: R,
        missingPath: R,
        _ call: (TableNode, IndexPath) -> R
    ) -> R {
        guard let tableNode else { return missingNode }
        guard let nodeIndexPath = convertIndexPathToTableNode(indexPath) else { return missingPath }
        return call(tableNode, nodeIndexPath)
    }

    package func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = dequeueReusableCell(withIdentifier: TableViewCell.reuseIdentifier, for: indexPath)
        guard let tableCell = cell as? TableViewCell else { return cell }
        tableCell.tableView = self
        let element = dataController.visibleMap.element(indexPath: indexPath)
        tableCell.element = element
        if let node = element?.node {
            rangeController.configureContentView(tableCell.contentView, for: node)
        }
        return tableCell
    }

    package func tableView(_ tableView: UITableView, heightForRowAt indexPath: IndexPath) -> CGFloat {
        var height: CGFloat = 0
        if let element = dataController.visibleMap.element(indexPath: indexPath) {
            height = element.node.measure(sizeRange: element.payload.constrainedSize).size.height
        }
        #if !os(tvOS)
            if tableView.separatorStyle != .none {
                height += 1 / ScreenScale.current
            }
        #endif
        return height
    }

    package func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        withNodeRow(at: indexPath, missingNode: indexPath, missingPath: indexPath) { node, nodeIndexPath in
            guard let handler = node.willSelectRow else { return indexPath }
            return handler(nodeIndexPath).flatMap { convertIndexPathFromTableNode($0, waitingIfNeeded: true) }
        }
    }

    package func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        withNodeRow(at: indexPath, missingNode: (), missingPath: ()) { node, nodeIndexPath in
            node.onSelectRow?(nodeIndexPath)
        }
    }

    package func tableView(_ tableView: UITableView, willDeselectRowAt indexPath: IndexPath) -> IndexPath? {
        withNodeRow(at: indexPath, missingNode: indexPath, missingPath: indexPath) { node, nodeIndexPath in
            guard let handler = node.willDeselectRow else { return indexPath }
            return handler(nodeIndexPath).flatMap { convertIndexPathFromTableNode($0, waitingIfNeeded: true) }
        }
    }

    package func tableView(_ tableView: UITableView, didDeselectRowAt indexPath: IndexPath) {
        withNodeRow(at: indexPath, missingNode: (), missingPath: ()) { node, nodeIndexPath in
            node.onDeselectRow?(nodeIndexPath)
        }
    }

    package func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        withNodeRow(at: indexPath, missingNode: false, missingPath: true) { node, nodeIndexPath in
            node.shouldHighlightRow?(nodeIndexPath) ?? true
        }
    }

    package func tableView(_ tableView: UITableView, didHighlightRowAt indexPath: IndexPath) {
        withNodeRow(at: indexPath, missingNode: (), missingPath: ()) { node, nodeIndexPath in
            node.onHighlightRow?(nodeIndexPath)
        }
    }

    package func tableView(_ tableView: UITableView, didUnhighlightRowAt indexPath: IndexPath) {
        withNodeRow(at: indexPath, missingNode: (), missingPath: ()) { node, nodeIndexPath in
            node.onUnhighlightRow?(nodeIndexPath)
        }
    }

    package func tableView(_ tableView: UITableView, shouldShowMenuForRowAt indexPath: IndexPath) -> Bool {
        withNodeRow(at: indexPath, missingNode: false, missingPath: false) { node, nodeIndexPath in
            node.shouldShowMenu?(nodeIndexPath) ?? false
        }
    }

    package func tableView(
        _ tableView: UITableView,
        canPerformAction action: Selector,
        forRowAt indexPath: IndexPath,
        withSender sender: Any?
    ) -> Bool {
        withNodeRow(at: indexPath, missingNode: false, missingPath: false) { node, nodeIndexPath in
            node.canPerformAction?(action, nodeIndexPath, sender) ?? false
        }
    }

    package func tableView(
        _ tableView: UITableView,
        performAction action: Selector,
        forRowAt indexPath: IndexPath,
        withSender sender: Any?
    ) {
        withNodeRow(at: indexPath, missingNode: (), missingPath: ()) { node, nodeIndexPath in
            node.onPerformAction?(action, nodeIndexPath, sender)
        }
    }

    package func numberOfSections(in tableView: UITableView) -> Int {
        dataController.visibleMap.sectionCount
    }

    package func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        dataController.visibleMap.itemCount(section: section)
    }

    package func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool {
        guard let tableNode, let dataSource = asyncDataSource,
              let nodeIndexPath = convertIndexPathToTableNode(indexPath) else { return false }
        return dataSource.canMoveRow(table: tableNode, indexPath: nodeIndexPath)
    }

    package func tableView(
        _ tableView: UITableView,
        moveRowAt sourceIndexPath: IndexPath,
        to destinationIndexPath: IndexPath
    ) {
        if let tableNode, let dataSource = asyncDataSource {
            dataSource.moveRow(table: tableNode, source: sourceIndexPath, destination: destinationIndexPath)
        }
        waitUntilAllUpdatesAreCommitted()
        listState.updatingInResponseToInteractiveMove = true
        defer { listState.updatingInResponseToInteractiveMove = false }
        do {
            try moveRowInChangeSet(sourceIndexPath, to: destinationIndexPath)
        } catch {
            NonFatalAssertion.check(false, error.message)
        }
        waitUntilAllUpdatesAreCommitted()
    }

    package func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
        guard let tableCell = cell as? TableViewCell, let element = tableCell.element else { return }
        addVisibleElement(element)
        let cellNode = element.node
        cellNode.scrollView = tableView
        tableNode?.onWillDisplayRow?(cellNode)
        rangeController.setNeedsUpdate()
        if tableCell.consumesCellNodeVisibilityEvents {
            registerVisibilityCell(tableCell)
        }
    }

    package func tableView(
        _ tableView: UITableView,
        didEndDisplaying cell: UITableViewCell,
        forRowAt indexPath: IndexPath
    ) {
        guard let tableCell = cell as? TableViewCell, let element = tableCell.element else { return }
        removeVisibleElement(element)
        let cellNode = element.node
        rangeController.setNeedsUpdate()
        tableNode?.onDidEndDisplayingRow?(cellNode)
        unregisterVisibilityCell(tableCell)
        cellNode.scrollView = nil
    }

    package func modelIdentifierForElement(at indexPath: IndexPath, in view: UIView) -> String? {
        guard let tableNode, let dataSource = asyncDataSource,
              let nodeIndexPath = convertIndexPathToTableNode(indexPath) else { return nil }
        return dataSource.modelIdentifier(table: tableNode, indexPath: nodeIndexPath)
    }

    package func indexPathForElement(withModelIdentifier identifier: String, in view: UIView) -> IndexPath? {
        guard let tableNode, let dataSource = asyncDataSource else { return nil }
        return dataSource.indexPath(table: tableNode, modelIdentifier: identifier)
    }
}

// MARK: - DataControllerSource, RangeControllerDelegate, CellNodeInteractionDelegate

package extension TableNodeView {
    func dataController(
        _ dataController: DataController,
        nodeBlockAt indexPath: IndexPath
    ) -> (block: CellFactory, shouldAsyncLayout: Bool) {
        var block: CellFactory?
        var cell: CellNode?
        if let tableNode, let dataSource = asyncDataSource {
            block = dataSource.cellFactory(table: tableNode, indexPath: indexPath)
            if block == nil {
                cell = dataSource.node(table: tableNode, indexPath: indexPath)
            }
        }
        if block == nil, cell == nil {
            NonFatalAssertion.check(false, "TableNode could not get a cell factory for row at index path \(indexPath)")
        }
        let wrapped = makeWrappedCellNodeBlock(
            block: block,
            cell: cell,
            rangeManaged: true,
            inverted: inverted,
            owner: sharedWeakSelf
        )
        return (wrapped, true)
    }

    func dataController(_ dataController: DataController, rowsInSection section: Int) -> Int {
        guard let tableNode, let dataSource = asyncDataSource else { return 0 }
        return dataSource.rowCount(table: tableNode, section: section)
    }

    func numberOfSections(in dataController: DataController) -> Int {
        guard let dataSource = asyncDataSource else { return 1 }
        guard let tableNode else { return 0 }
        return dataSource.sectionCount(table: tableNode)
    }

    func dataController(
        _ dataController: DataController,
        presentedSizeFor element: CellElement,
        matches size: CGSize
    ) -> Bool {
        guard let node = element.nodeIfAllocated, let indexPath = indexPath(node: node) else { return true }
        var rect = rectForRow(at: indexPath)
        #if !os(tvOS)
            if separatorStyle != .none {
                rect.size.height -= 1 / ScreenScale.current
            }
        #endif
        return abs(rect.height - size.height) < CGFloat(Float.ulpOfOne)
    }

    func dataController(
        _ dataController: DataController,
        nodeModelForItemAt indexPath: IndexPath
    ) -> (any Sendable)? {
        guard let tableNode, let dataSource = asyncDataSource else { return nil }
        return dataSource.model(table: tableNode, indexPath: indexPath)
    }

    func dataController(
        _ dataController: DataController,
        constrainedSizeForNodeAt indexPath: IndexPath
    ) -> SizeRange {
        constrainedSizeForRow(at: indexPath)
    }

    func rangeController(
        _ rangeController: RangeController,
        update changeSet: HierarchyChangeSet,
        updates: @escaping @MainActor () -> Void
    ) {
        var changeSet = changeSet
        guard asyncDataSource != nil, !listState.updatingInResponseToInteractiveMove else {
            updates()
            changeSet.executeCompletionHandler(finished: false)
            return
        }

        if changeSet.includesReloadData {
            UIView.performWithoutAnimationIf(!changeSet.animated) {
                updates()
                superReloadData()
                rangeController.updateIfNeeded()
                scheduleCheckForBatchFetching(numberOfChanges: 1)
                changeSet.executeCompletionHandler(finished: true)
            }
            return
        }

        let shouldAdjustContentOffset = adjustsContentOffset
        if shouldAdjustContentOffset {
            beginAdjustingContentOffset()
        }

        var numberOfUpdates = 0
        beginUpdates()
        updates()

        func applyItemChanges(
            _ changes: [ItemChange],
            _ operation: ([IndexPath], UITableView.RowAnimation) -> Void
        ) {
            for change in changes {
                let animation = UITableView.RowAnimation(rawValue: Int(change.animationOptions)) ?? .automatic
                UIView.performWithoutAnimationIf(animation == .none) { operation(change.indexPaths, animation) }
                numberOfUpdates += 1
            }
        }
        func applySectionChanges(
            _ changes: [SectionChange],
            _ operation: (IndexSet, UITableView.RowAnimation) -> Void
        ) {
            for change in changes {
                let animation = UITableView.RowAnimation(rawValue: Int(change.animationOptions)) ?? .automatic
                UIView.performWithoutAnimationIf(animation == .none) { operation(change.indexSet, animation) }
                numberOfUpdates += 1
            }
        }

        applyItemChanges(changeSet.itemChanges(ofType: .reload)) { super.reloadRows(at: $0, with: $1) }
        applySectionChanges(changeSet.sectionChanges(ofType: .reload)) { super.reloadSections($0, with: $1) }
        applyItemChanges(changeSet.itemChanges(ofType: .originalDelete)) { super.deleteRows(at: $0, with: $1) }
        applySectionChanges(changeSet.sectionChanges(ofType: .originalDelete)) { super.deleteSections($0, with: $1) }
        applySectionChanges(changeSet.sectionChanges(ofType: .originalInsert)) { super.insertSections($0, with: $1) }
        applyItemChanges(changeSet.itemChanges(ofType: .originalInsert)) { super.insertRows(at: $0, with: $1) }

        UIView.performWithoutAnimationIf(!changeSet.animated) {
            endUpdates()
            if numberOfUpdates > 0 {
                rangeController.setNeedsUpdate()
            }
            rangeController.updateIfNeeded()
            scheduleCheckForBatchFetching(numberOfChanges: numberOfUpdates)
        }
        if shouldAdjustContentOffset {
            endAdjustingContentOffset(animated: changeSet.animated)
        }
        changeSet.executeCompletionHandler(finished: true)
    }

    func nodeSelectedStateDidChange(_ node: CellNode) {
        guard let indexPath = indexPath(node: node) else { return }
        if node.isSelected {
            selectRow(at: indexPath, animated: false, scrollPosition: .none)
        } else {
            deselectRow(at: indexPath, animated: false)
        }
    }

    func nodeHighlightedStateDidChange(_ node: CellNode) {
        guard let indexPath = indexPath(node: node) else { return }
        cellForRow(at: indexPath)?.isHighlighted = node.isHighlighted
    }
}
