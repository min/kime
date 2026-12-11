import Foundation
import KimeCore
import KimeData
import KimeDisplay
import KimeLayout
import UIKit

/// The `UICollectionView` behind a `CollectionNode`.
open class CollectionNodeView: UICollectionView {
    /// The owning node. Weak.
    public package(set) weak var collectionNode: CollectionNode?

    package let rangeController: RangeController
    package let batchFetching = BatchFetchCoordinator()
    package let layoutFacilitator: (any CollectionViewLayoutFacilitator)?

    package private(set) lazy var dataController: DataController = .init(dataSource: self, node: collectionNode)

    package var scrollTracker = ScrollDirectionTracker()
    package var forwarder: CollectionViewForwarder!
    package var visibleElements: Set<CellElement> = []
    package var cellsForVisibilityUpdates: Set<ObjectIdentifier> = []
    package var cellLayoutMode: CellLayoutMode = .none
    package var leadingScreensForBatching: CGFloat = 2 {
        didSet {
            guard leadingScreensForBatching != oldValue else { return }
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated { self?.checkForBatchFetching() }
            }
        }
    }

    package var inverted = false
    package weak var layoutInspector: (any CollectionViewLayoutInspecting)? {
        didSet {
            layoutInspector?.didChange(dataSource: asyncDataSource)
        }
    }

    package var defaultLayoutInspector: (any CollectionViewLayoutInspecting)?
    package var superUpdateCallLog: [String]?
    package var registeredSupplementaryKinds: [String] = []
    package private(set) var isReorderingInteractively = false
    package var listState = ManagedListViewState()
    /// See `CollectionNode.pinsToEnd` and `CollectionNode.maintainsVisibleContentPosition`.
    var contentPosition = CollectionContentPosition()

    // MARK: Private state

    private enum InvalidationStyle {
        case none, withAnimation, withoutAnimation
    }

    private lazy var sharedWeakSelf = SharedWeakReference(self)

    private weak var asyncDataSource: (any CollectionDataSource)? {
        didSet { asyncDataSourceIsInterop = asyncDataSource is any CollectionDataSourceInterop }
    }

    private weak var uiKitDelegateTarget: (any UICollectionViewDelegate)?

    private var asyncDataSourceIsInterop = false
    /// Strong references latched for one `DataController.insertElements` loop to avoid per-item weak reloads.
    private var latchedDataSource: (any CollectionDataSource)?
    private var latchedCollectionNode: CollectionNode?
    private var latchedLayoutInspector: (any CollectionViewLayoutInspecting)?
    private var dataSourceForwarder: CollectionViewForwarder!
    private var superIsPendingDataLoad = false
    private var superBatchUpdateCount = 0
    /// Greater than zero while UIKit lays the collection out or applies a batch update (`super` calls):
    /// content offset changes made meanwhile are UIKit's own, not scrolls.
    private var superLayoutDepth = 0
    /// Set while `keepContentPosition()` moves the content offset itself.
    private var isKeepingContentPosition = false
    private var nextLayoutInvalidationStyle = InvalidationStyle.none
    private var lastBoundsSizeUsedForMeasuringNodes: CGSize = .zero
    private var hasDataControllerLayoutDelegate = false
    private var keepaliveNode: CollectionNode?
    private var didFinishInit = false

    package var resolvedCollectionNode: CollectionNode? {
        latchedCollectionNode ?? keepaliveNode ?? collectionNode
    }

    private var interopDataSource: (any CollectionDataSourceInterop)? {
        asyncDataSourceIsInterop ? asyncDataSource as? any CollectionDataSourceInterop : nil
    }

    private var resolvedInteropDelegate: (any CollectionDelegateInterop)? {
        collectionNode?.interopDelegate ?? (uiKitDelegateTarget as? any CollectionDelegateInterop)
    }

    /// Creates the view for `owningNode`.
    public required init(
        frame: CGRect,
        layout: UICollectionViewLayout,
        layoutFacilitator: (any CollectionViewLayoutFacilitator)?,
        owningNode: CollectionNode?
    ) {
        rangeController = RangeController()
        self.layoutFacilitator = layoutFacilitator
        super.init(frame: frame, collectionViewLayout: layout)
        collectionNode = owningNode

        isPrefetchingEnabled = false
        rangeController.dataSource = self
        rangeController.delegate = self
        rangeController.layoutSource = CollectionRangeLayoutSource(collectionView: self)
        dataController.delegate = rangeController
        lastBoundsSizeUsedForMeasuringNodes = bounds.size

        forwarder = CollectionViewForwarder(target: nil, interceptor: self)
        super.delegate = forwarder
        dataSourceForwarder = CollectionViewForwarder(target: nil, interceptor: self)
        super.dataSource = dataSourceForwarder
        super.prefetchDataSource = dataSourceForwarder

        backgroundColor = .white
        register(CollectionViewCell.self, forCellWithReuseIdentifier: CollectionViewCell.reuseIdentifier)
        configureCollectionViewLayout(layout)
        didFinishInit = true
    }

    @available(*, unavailable) public required init?(coder: NSCoder) {
        fatalError("CollectionNodeView is created by CollectionNode")
    }

    @available(*, unavailable)
    public override init(frame: CGRect, collectionViewLayout layout: UICollectionViewLayout) {
        fatalError("CollectionNodeView is created by CollectionNode")
    }

    /// A display layer that reports changes to the collection view's bounds.
    open override class var layerClass: AnyClass {
        CollectionViewLayer.self
    }

    // MARK: Public

    public func node(indexPath: IndexPath) -> CellNode? {
        dataController.visibleMap.element(indexPath: indexPath)?.node
    }

    public func indexPath(node: CellNode) -> IndexPath? {
        node.collectionElement.flatMap { dataController.visibleMap.indexPath(element: $0) }
    }

    public func supplementaryNode(kind: String, indexPath: IndexPath) -> CellNode? {
        dataController.visibleMap.supplementaryElement(kind: kind, indexPath: indexPath)?.node
    }

    public func sectionContext(section: Int) -> (any SectionContext)? {
        dataController.visibleMap.sectionContext(section: section)
    }

    public func forceCheckForBatchFetching() {
        beginBatchFetchingIfNeeded(contentOffset: contentOffset, velocity: .zero)
    }

    // MARK: Internal API used by the node

    package func setDataSourceTarget(_ dataSource: (any CollectionDataSource)?) {
        let oldForwarder = dataSourceForwarder
        asyncDataSource = dataSource
        let newForwarder = CollectionViewForwarder(target: uiKitDelegateTarget, interceptor: self)
        newForwarder.dataSourceTarget = dataSource
        dataSourceForwarder = newForwarder
        forwarder.dataSourceTarget = dataSource
        dataController.validationErrorSourceName = dataSource.map { String(describing: type(of: $0)) }
        super.dataSource = newForwarder
        super.prefetchDataSource = newForwarder
        withExtendedLifetime(oldForwarder) {}
        effectiveLayoutInspector.didChange(dataSource: dataSource)
        clearDataIfDisconnected()
    }

    package func setUIKitDelegateTarget(_ delegate: (any UICollectionViewDelegate)?) {
        let oldForwarder = forwarder
        uiKitDelegateTarget = delegate
        let newForwarder = CollectionViewForwarder(target: delegate, interceptor: self)
        newForwarder.dataSourceTarget = asyncDataSource
        forwarder = newForwarder
        dataSourceForwarder.target = delegate
        super.delegate = newForwarder
        withExtendedLifetime(oldForwarder) {}
        clearDataIfDisconnected()
    }

    package func beginUpdates() {
        beginBatchUpdates()
    }

    package func endUpdates(animated: Bool, completion: (@MainActor (Bool) -> Void)?) throws(InvalidBatchUpdateError) {
        try endBatchUpdates(animated: animated, completion: completion)
    }

    package func insertSectionsInChangeSet(_ sections: IndexSet) {
        mutateChangeSet { $0.insertSections(sections) }
    }

    package func deleteSectionsInChangeSet(_ sections: IndexSet) {
        mutateChangeSet { $0.deleteSections(sections) }
    }

    package func reloadSectionsInChangeSet(_ sections: IndexSet) {
        mutateChangeSet { $0.reloadSections(sections) }
    }

    package func moveSectionInChangeSet(_ section: Int, to newSection: Int) {
        mutateChangeSet { $0.moveSection(section, toSection: newSection) }
    }

    package func insertItemsInChangeSet(_ indexPaths: [IndexPath]) {
        mutateChangeSet { $0.insertItems(at: indexPaths) }
    }

    package func deleteItemsInChangeSet(_ indexPaths: [IndexPath]) {
        mutateChangeSet { $0.deleteItems(at: indexPaths) }
    }

    package func reloadItemsInChangeSet(_ indexPaths: [IndexPath]) {
        mutateChangeSet { $0.reloadItems(at: indexPaths) }
    }

    package func moveItemInChangeSet(_ indexPath: IndexPath, to newIndexPath: IndexPath) {
        mutateChangeSet { $0.moveItem(at: indexPath, to: newIndexPath) }
    }

    package func superMoveItem(at indexPath: IndexPath, to newIndexPath: IndexPath) {
        super.moveItem(at: indexPath, to: newIndexPath)
    }

    package func reloadDataThroughDataController(completion: (@MainActor () -> Void)?) {
        reloadDataInChangeSet(completion: completion)
    }

    package func reloadDataInitiallyIfNeeded() {
        if !dataController.initialReloadDataHasBeenCalled {
            reloadDataThroughDataController(completion: nil)
        }
    }

    package func relayoutItems() {
        dataController.relayoutAllNodes { [weak self] in
            self?.collectionViewLayout.invalidateLayout()
        }
    }

    package func sizeForElement(_ element: CellElement?) -> CGSize {
        guard let element else { return .zero }
        let node = element.node
        if node.shouldUseUIKitCell {
            if let wrapper = node as? WrapperCellNode, let sizeForItemBlock = wrapper.sizeForItemBlock {
                return sizeForItemBlock(wrapper, element.payload.constrainedSize.max)
            }
            return sizeForUIKitCell(
                ofKind: element.supplementaryElementKind,
                at: dataController.visibleMap.indexPath(element: element)
            )
        }
        return node.measure(sizeRange: element.payload.constrainedSize).size
    }

    private func sizeForUIKitCell(ofKind kind: String?, at indexPath: IndexPath?) -> CGSize {
        let layout = collectionViewLayout
        let flowLayout = layout as? UICollectionViewFlowLayout
        let flowDelegate = uiKitDelegateTarget as? any UICollectionViewDelegateFlowLayout
        switch kind {
        case nil:
            if let indexPath, let size = flowDelegate?.collectionView?(self, layout: layout, sizeForItemAt: indexPath) {
                return size
            }
            return flowLayout?.itemSize ?? .zero
        case UICollectionView.elementKindSectionHeader:
            if let indexPath,
               let size = flowDelegate?.collectionView?(
                   self,
                   layout: layout,
                   referenceSizeForHeaderInSection: indexPath.section
               ) {
                return size
            }
            return flowLayout?.headerReferenceSize ?? .zero
        case UICollectionView.elementKindSectionFooter:
            if let indexPath,
               let size = flowDelegate?.collectionView?(
                   self,
                   layout: layout,
                   referenceSizeForFooterInSection: indexPath.section
               ) {
                return size
            }
            return flowLayout?.footerReferenceSize ?? .zero
        default:
            return .zero
        }
    }

    package func calculatedSizeForNode(at indexPath: IndexPath) -> CGSize {
        sizeForElement(dataController.visibleMap.element(indexPath: indexPath))
    }

    package var visibleNodes: [CellNode] {
        indexPathsForVisibleItems.compactMap { node(indexPath: $0) }
    }

    package func constrainedSizeForItem(at indexPath: IndexPath) -> SizeRange {
        effectiveLayoutInspector.itemSizeRange(collectionView: self, indexPath: indexPath)
    }

    package func registerSupplementaryNodeOfKind(_ elementKind: String) {
        if !registeredSupplementaryKinds.contains(elementKind) {
            registeredSupplementaryKinds.append(elementKind)
        }
        register(
            CollectionReusableView.self,
            forSupplementaryViewOfKind: elementKind,
            withReuseIdentifier: CollectionReusableView.reuseIdentifierPrefix + elementKind
        )
    }

    package var effectiveLayoutInspector: any CollectionViewLayoutInspecting {
        if let layoutInspector {
            return layoutInspector
        }
        let inspector = collectionViewLayout.makeDefaultLayoutInspector()
        defaultLayoutInspector = inspector
        layoutInspector = inspector
        return inspector
    }

    package func convertIndexPathFromCollectionNode(_ indexPath: IndexPath, waitingIfNeeded wait: Bool) -> IndexPath? {
        convertIndexPathFromListNode(indexPath, waitingIfNeeded: wait)
    }

    package func convertIndexPathToCollectionNode(_ indexPath: IndexPath) -> IndexPath? {
        convertIndexPathToListNode(indexPath)
    }

    package func validateListIndexPath(_ indexPath: IndexPath) -> IndexPath? {
        let section = indexPath.section
        guard section < numberOfSections else {
            assertionFailure(
                "Collection view index path has invalid section \(section), section count = \(numberOfSections)"
            )
            return nil
        }
        let item = indexPath.item
        if item != NSNotFound, item >= numberOfItems(inSection: section) {
            assertionFailure(
                "Collection view index path has invalid item \(item) in section \(section), item count = \(numberOfItems(inSection: section))"
            )
            return nil
        }
        return indexPath
    }

    // MARK: UIKit overrides

    /// UIKit adjusts the content offset itself when the content size changes under it (a cell got shorter
    /// at the end of the content), with a scroll animation that goes on for several frames. While the list
    /// follows the end that animation would move it away from the end between layout passes, and the list
    /// would stop following; so adjustments UIKit makes during its own layout work are not animated then.
    open override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
        let animated = animated && !(superLayoutDepth > 0 && contentPosition.followsEnd)
        if superLayoutDepth > 0, contentOffset != self.contentOffset {
            superUpdateCallLog?.append("setContentOffset(animated: \(animated))")
        }
        super.setContentOffset(contentOffset, animated: animated)
    }

    open override func layoutSubviews() {
        if !listState.cellsForLayoutUpdates.isEmpty {
            let nodes = Array(listState.cellsForLayoutUpdates.values)
            listState.cellsForLayoutUpdates.removeAll()
            nodesDidRelayout(dataController.relayoutNodes(nodes))
        }

        let invalidationStyle = nextLayoutInvalidationStyle
        nextLayoutInvalidationStyle = .none
        switch invalidationStyle {
        case .withAnimation where superBatchUpdateCount == 0:
            if cellLayoutMode.contains(.alwaysReloadData) {
                superReloadData(updates: nil, completion: nil)
            } else {
                superPerformBatchUpdates(nil, completion: nil)
            }
        case .withoutAnimation:
            collectionViewLayout.invalidateLayout()
        case .none, .withAnimation:
            break
        }

        superLayoutDepth += 1
        super.layoutSubviews()
        superLayoutDepth -= 1
        keepContentPosition()
        if window != nil {
            if rangeController.needsRangeUpdate {
                listState.lastRangeUpdateContentOffset = contentOffset
            }
            rangeController.updateIfNeeded()
        }
    }

    open override func didMoveToWindow() {
        super.didMoveToWindow()
        baseDidMoveToWindow()
    }

    open override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        baseWillMoveToWindow(newWindow)
    }

    open override func willMove(toSuperview newSuperview: UIView?) {
        super.willMove(toSuperview: newSuperview)
        if superview == nil, newSuperview != nil {
            keepaliveNode = collectionNode
        }
    }

    open override func didMoveToSuperview() {
        super.didMoveToSuperview()
        if superview == nil {
            keepaliveNode = nil
        }
    }

    open override var collectionViewLayout: UICollectionViewLayout {
        get { super.collectionViewLayout }
        set {
            super.collectionViewLayout = newValue
            guard didFinishInit else { return }
            configureCollectionViewLayout(newValue)
            if layoutInspector != nil {
                layoutInspector = nil
                _ = effectiveLayoutInspector
            }
        }
    }

    open override func scrollToItem(
        at indexPath: IndexPath,
        at scrollPosition: UICollectionView.ScrollPosition,
        animated: Bool
    ) {
        guard validateListIndexPath(indexPath) != nil else { return }
        super.scrollToItem(at: indexPath, at: scrollPosition, animated: animated)
    }

    open override func beginInteractiveMovementForItem(at indexPath: IndexPath) -> Bool {
        let success = super.beginInteractiveMovementForItem(at: indexPath)
        isReorderingInteractively = success
        return success
    }

    open override func endInteractiveMovement() {
        isReorderingInteractively = false
        super.endInteractiveMovement()
    }

    open override func cancelInteractiveMovement() {
        isReorderingInteractively = false
        super.cancelInteractiveMovement()
    }

    open override func reloadData() {
        superReloadData(updates: nil, completion: nil)
        if asyncDataSource != nil, !dataController.initialReloadDataHasBeenCalled {
            reloadDataThroughDataController(completion: nil)
        }
    }

    open override func performBatchUpdates(_ updates: (() -> Void)?, completion: ((Bool) -> Void)? = nil) {
        superUpdateCallLog?.append("performBatchUpdates")
        super.performBatchUpdates(updates, completion: completion)
    }

    open override var accessibilityElements: [Any]? {
        get {
            waitUntilAllUpdatesAreCommitted()
            return super.accessibilityElements
        }
        set { super.accessibilityElements = newValue }
    }

    private func configureCollectionViewLayout(_ layout: UICollectionViewLayout) {
        if let layoutDelegate = layout as? any DataControllerLayoutDelegate {
            hasDataControllerLayoutDelegate = true
            dataController.layoutDelegate = layoutDelegate
        } else {
            hasDataControllerLayoutDelegate = false
        }
    }

    /// Re-measures nodes when the bounds change in the non-scrolling direction, before UIKit prepares layout.
    package func layerDidChangeBounds(_ newBounds: CGRect) {
        let newSize = newBounds.size
        let lastUsedSize = lastBoundsSizeUsedForMeasuringNodes
        guard newSize != lastUsedSize, didFinishInit, !hasDataControllerLayoutDelegate else { return }
        lastBoundsSizeUsedForMeasuringNodes = newSize

        let directions = scrollableDirections
        let changedInNonScrollingDirection = (!directions.containsHorizontalDirection && newSize.width != lastUsedSize
            .width)
            || (!directions.containsVerticalDirection && newSize.height != lastUsedSize.height)
        if changedInNonScrollingDirection {
            relayoutItems()
        }
    }

    // MARK: Super calls & relayout

    private func superReloadData(updates: (() -> Void)?, completion: ((Bool) -> Void)?) {
        updates?()
        superUpdateCallLog?.append("reloadData")
        superLayoutDepth += 1
        super.reloadData()
        superLayoutDepth -= 1
        completion?(true)
    }

    private func superPerformBatchUpdates(_ updates: (() -> Void)?, completion: ((Bool) -> Void)?) {
        superBatchUpdateCount += 1
        superLayoutDepth += 1
        superUpdateCallLog?.append("performBatchUpdates")
        super.performBatchUpdates(updates, completion: completion)
        superLayoutDepth -= 1
        superBatchUpdateCount -= 1
    }

    /// Applies `contentPosition` after a layout pass and records the result for the next one.
    private func keepContentPosition() {
        guard !scrollableDirections.containsHorizontalDirection else { return }
        // A copy: moving the offset runs scroll callbacks, which may read or set the options.
        let position = contentPosition
        if let offsetY = position.correctedOffsetY(in: self) {
            isKeepingContentPosition = true
            contentOffset.y = offsetY
            isKeepingContentPosition = false
        }
        let observation = CollectionContentPosition.Observation(
            view: self,
            includesAnchor: contentPosition.maintainsVisibleContentPosition
        )
        contentPosition.record(observation)
    }

    private func applySuperBatchChanges(
        itemReloads: [ItemChange],
        sectionReloads: [SectionChange],
        itemDeletes: [ItemChange],
        sectionDeletes: [SectionChange],
        sectionInserts: [SectionChange],
        itemInserts: [ItemChange]
    ) {
        for change in itemReloads {
            super.reloadItems(at: change.indexPaths)
        }
        for change in sectionReloads {
            super.reloadSections(change.indexSet)
        }
        for change in itemDeletes {
            super.deleteItems(at: change.indexPaths)
        }
        for change in sectionDeletes {
            super.deleteSections(change.indexSet)
        }
        for change in sectionInserts {
            super.insertSections(change.indexSet)
        }
        for change in itemInserts {
            super.insertItems(at: change.indexPaths)
        }
    }

    private func nodesDidRelayout(_ nodes: [CellNode]) {
        guard !nodes.isEmpty else { return }
        layoutFacilitator?.willEditCells(indexPaths: nodes.compactMap { indexPath(node: $0) }, batched: false)

        var invalidationStyle = nextLayoutInvalidationStyle
        for node in nodes {
            if invalidationStyle == .none {
                setNeedsLayout()
                invalidationStyle = .withAnimation
            }
            if invalidationStyle == .withAnimation,
               DisplayNodeExtras.findFirstNode(in: node, where: { candidate in
                   !candidate.animatesSizeChanges
               }) != nil {
                invalidationStyle = .withoutAnimation
                break
            }
        }
        nextLayoutInvalidationStyle = invalidationStyle
    }
}

/// Layer that reports bounds changes to `CollectionNodeView` while the frame is being set.
final class CollectionViewLayer: NodeLayer {
    override init() {
        super.init()
        reportsBoundsChangesToDelegate = true
    }

    override init(layer: Any) {
        super.init(layer: layer)
        reportsBoundsChangesToDelegate = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) {
        fatalError("CollectionViewLayer does not support NSCoding")
    }
}

extension CollectionNodeView: DisplayLayerBoundsObserving {}

// MARK: - ManagedListView

extension CollectionNodeView: ManagedListView {
    package var owningListNode: Node? {
        collectionNode
    }

    package var listDataSourceObject: AnyObject? {
        asyncDataSource
    }

    package var listUIKitDelegateObject: AnyObject? {
        uiKitDelegateTarget
    }

    package var allowsRangeUpdates: Bool {
        !cellLayoutMode.contains(.disableRangeController)
    }

    package func notifyScroll(_ scrollView: UIScrollView) {
        if contentPosition.maintainsVisibleContentPosition {
            contentPosition.offsetDidChange(
                toOffsetY: scrollView.contentOffset.y,
                viewSize: bounds.size,
                isScroll: superLayoutDepth == 0 && !isKeepingContentPosition
            )
        }
        collectionNode?.onScroll?(scrollView)
        uiKitDelegateTarget?.scrollViewDidScroll?(scrollView)
    }

    package func notifyWillBeginDragging(_ scrollView: UIScrollView) {
        collectionNode?.onWillBeginDragging?(scrollView)
        uiKitDelegateTarget?.scrollViewWillBeginDragging?(scrollView)
    }

    package func notifyWillEndDragging(
        _ scrollView: UIScrollView,
        velocity: CGPoint,
        targetContentOffset: inout CGPoint
    ) {
        collectionNode?.onWillEndDragging?(scrollView, velocity, &targetContentOffset)
        uiKitDelegateTarget?.scrollViewWillEndDragging?(
            scrollView,
            withVelocity: velocity,
            targetContentOffset: &targetContentOffset
        )
    }

    package func notifyDidEndDragging(_ scrollView: UIScrollView, willDecelerate: Bool) {
        collectionNode?.onDidEndDragging?(scrollView, willDecelerate)
        uiKitDelegateTarget?.scrollViewDidEndDragging?(scrollView, willDecelerate: willDecelerate)
    }

    package func notifyDidEndDecelerating(_ scrollView: UIScrollView) {
        collectionNode?.onDidEndDecelerating?(scrollView)
        uiKitDelegateTarget?.scrollViewDidEndDecelerating?(scrollView)
    }

    package func beginBatchFetchingIfNeeded(contentOffset: CGPoint, velocity: CGPoint) {
        guard let node = collectionNode, let fetch = node.onFetchBatch else { return }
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

    package var scrollDirection: KimeData.ScrollDirection {
        let velocity: CGPoint
        if isTracking {
            let panVelocity = panGestureRecognizer.velocity(in: superview)
            velocity = CGPoint(x: -panVelocity.x, y: -panVelocity.y)
        } else {
            velocity = scrollTracker.deceleratingVelocity
        }
        return ScrollDirectionTracker.scrollDirection(
            forVelocity: velocity,
            scrollableDirections: scrollableDirections
        ).applying(transform: transform)
    }

    package var scrollableDirections: KimeData.ScrollDirection {
        effectiveLayoutInspector.scrollableDirections
    }

    package var shouldRenderRTLLayout: Bool {
        UIView.userInterfaceLayoutDirection(for: semanticContentAttribute) == .rightToLeft
    }

    package var flipsHorizontallyInOppositeLayoutDirection: Bool {
        collectionViewLayout.flipsHorizontallyInOppositeLayoutDirection
    }

    package var dataControllerShouldSerializeNodeCreation: Bool {
        cellLayoutMode.contains(.serializeNodeCreation)
    }

    package func dataController(
        _ dataController: DataController,
        shouldSynchronouslyProcess changeSet: HierarchyChangeSet
    ) -> Bool {
        if cellLayoutMode.contains(.alwaysSync) {
            return true
        }
        if cellLayoutMode.contains(.alwaysAsync) {
            return false
        }
        return shouldSynchronouslyProcessByDefault(changeSet)
    }
}

// MARK: - CollectionViewInterceptor

extension CollectionNodeView: CollectionViewInterceptor {
    private func flowLayoutDelegateSection(_ section: Int) -> (any UICollectionViewDelegateFlowLayout, Int)? {
        guard let flowDelegate = uiKitDelegateTarget as? any UICollectionViewDelegateFlowLayout,
              let pendingSection = dataController.pendingMap
              .convert(section: section, source: dataController.visibleMap) else {
            return nil
        }
        return (flowDelegate, pendingSection)
    }

    private func withNodeItem<R>(
        at indexPath: IndexPath,
        defaultValue: R,
        _ call: (CollectionNode, IndexPath) -> R?
    ) -> R {
        guard let node = collectionNode,
              let nodeIndexPath = convertIndexPathToCollectionNode(indexPath) else { return defaultValue }
        return call(node, nodeIndexPath) ?? defaultValue
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let element = dataController.visibleMap.element(indexPath: indexPath)
        let node = element?.node
        let wrapperNode = node?.shouldUseUIKitCell == true ? node as? WrapperCellNode : nil
        let interop = interopDataSource
        let alwaysDequeue = interop.map { type(of: $0).dequeuesCellsForNodeBackedItems } ?? false

        let cell: UICollectionViewCell = if let wrapperNode, let block = wrapperNode.cellForItemBlock {
            block(wrapperNode)
        } else if alwaysDequeue || wrapperNode != nil, let interop {
            interop.cell(collectionView: collectionView, indexPath: indexPath)
        } else {
            dequeueReusableCell(withReuseIdentifier: CollectionViewCell.reuseIdentifier, for: indexPath)
        }
        assert(element != nil, "Element should exist. indexPath = \(indexPath), collection = \(self)")

        if let cell = cell as? CollectionViewCell {
            cell.element = element
            if let node {
                rangeController.configureContentView(cell.contentView, for: node)
            }
        }
        return cell
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        if let element = dataController.visibleMap.element(indexPath: indexPath) {
            return sizeForElement(element)
        }
        return (collectionViewLayout as? UICollectionViewFlowLayout)?.itemSize ?? .zero
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        insetForSectionAt section: Int
    ) -> UIEdgeInsets {
        if let (flowDelegate, pendingSection) = flowLayoutDelegateSection(section),
           let inset = flowDelegate.collectionView?(
               collectionView,
               layout: collectionViewLayout,
               insetForSectionAt: pendingSection
           ) {
            return inset
        }
        return (collectionViewLayout as? UICollectionViewFlowLayout)?.sectionInset ?? .zero
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        minimumLineSpacingForSectionAt section: Int
    ) -> CGFloat {
        if let (flowDelegate, pendingSection) = flowLayoutDelegateSection(section),
           let spacing = flowDelegate.collectionView?(
               collectionView,
               layout: collectionViewLayout,
               minimumLineSpacingForSectionAt: pendingSection
           ) {
            return spacing
        }
        return (collectionViewLayout as? UICollectionViewFlowLayout)?.minimumLineSpacing ?? 10
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        minimumInteritemSpacingForSectionAt section: Int
    ) -> CGFloat {
        if let (flowDelegate, pendingSection) = flowLayoutDelegateSection(section),
           let spacing = flowDelegate.collectionView?(
               collectionView,
               layout: collectionViewLayout,
               minimumInteritemSpacingForSectionAt: pendingSection
           ) {
            return spacing
        }
        return (collectionViewLayout as? UICollectionViewFlowLayout)?.minimumInteritemSpacing ?? 10
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        referenceSizeForHeaderInSection section: Int
    ) -> CGSize {
        if let element = dataController.visibleMap.supplementaryElement(
            kind: UICollectionView.elementKindSectionHeader,
            indexPath: IndexPath(item: 0, section: section)
        ) {
            return sizeForElement(element)
        }
        return (collectionViewLayout as? UICollectionViewFlowLayout)?.headerReferenceSize ?? .zero
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        referenceSizeForFooterInSection section: Int
    ) -> CGSize {
        if let element = dataController.visibleMap.supplementaryElement(
            kind: UICollectionView.elementKindSectionFooter,
            indexPath: IndexPath(item: 0, section: section)
        ) {
            return sizeForElement(element)
        }
        return (collectionViewLayout as? UICollectionViewFlowLayout)?.footerReferenceSize ?? .zero
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        viewForSupplementaryElementOfKind kind: String,
        at indexPath: IndexPath
    ) -> UICollectionReusableView {
        if !registeredSupplementaryKinds.contains(kind) {
            registerSupplementaryNodeOfKind(kind)
        }

        let element = dataController.visibleMap.supplementaryElement(kind: kind, indexPath: indexPath)
        let node = element?.node
        let wrapperNode = node?.shouldUseUIKitCell == true ? node as? WrapperCellNode : nil
        let interop = interopDataSource
        let alwaysDequeue = interop.map { type(of: $0).dequeuesCellsForNodeBackedItems } ?? false

        var view: UICollectionReusableView?
        if let wrapperNode, let block = wrapperNode.viewForSupplementaryBlock {
            view = block(wrapperNode)
        } else if alwaysDequeue || wrapperNode != nil {
            view = interop?.supplementaryView(collectionView: collectionView, kind: kind, indexPath: indexPath)
        }
        if view == nil {
            assert(
                node != nil,
                "Supplementary node should exist. Kind = \(kind), indexPath = \(indexPath), collection = \(self)"
            )
            view = dequeueReusableSupplementaryView(
                ofKind: kind,
                withReuseIdentifier: CollectionReusableView.reuseIdentifierPrefix + kind,
                for: indexPath
            )
        }
        let result = view ?? UICollectionReusableView()
        if let reusableView = result as? CollectionReusableView {
            reusableView.element = element
        }
        if let node {
            rangeController.configureContentView(result, for: node)
        }
        return result
    }

    package func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        withNodeItem(at: indexPath, defaultValue: true) { node, path in
            node.shouldSelectItem?(path)
        }
    }

    package func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        withNodeItem(at: indexPath, defaultValue: ()) { node, path in
            node.onSelectItem?(path)
        }
    }

    package func collectionView(_ collectionView: UICollectionView, shouldDeselectItemAt indexPath: IndexPath) -> Bool {
        withNodeItem(at: indexPath, defaultValue: true) { node, path in
            node.shouldDeselectItem?(path)
        }
    }

    package func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        withNodeItem(at: indexPath, defaultValue: ()) { node, path in
            node.onDeselectItem?(path)
        }
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        shouldHighlightItemAt indexPath: IndexPath
    ) -> Bool {
        withNodeItem(at: indexPath, defaultValue: true) { node, path in
            node.shouldHighlightItem?(path)
        }
    }

    package func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        withNodeItem(at: indexPath, defaultValue: ()) { node, path in
            node.onHighlightItem?(path)
        }
    }

    package func collectionView(_ collectionView: UICollectionView, didUnhighlightItemAt indexPath: IndexPath) {
        withNodeItem(at: indexPath, defaultValue: ()) { node, path in
            node.onUnhighlightItem?(path)
        }
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        shouldShowMenuForItemAt indexPath: IndexPath
    ) -> Bool {
        withNodeItem(at: indexPath, defaultValue: false) { node, path in
            node.shouldShowMenu?(path)
        }
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        canPerformAction action: Selector,
        forItemAt indexPath: IndexPath,
        withSender sender: Any?
    ) -> Bool {
        withNodeItem(at: indexPath, defaultValue: false) { node, path in
            node.canPerformAction?(action, path, sender)
        }
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        performAction action: Selector,
        forItemAt indexPath: IndexPath,
        withSender sender: Any?
    ) {
        withNodeItem(at: indexPath, defaultValue: ()) { node, path in
            node.onPerformAction?(action, path, sender)
        }
    }

    package func numberOfSections(in collectionView: UICollectionView) -> Int {
        if superIsPendingDataLoad {
            rangeController.setNeedsUpdate()
            scheduleCheckForBatchFetching(numberOfChanges: 1)
            superIsPendingDataLoad = false
        }
        return dataController.visibleMap.sectionCount
    }

    package func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        dataController.visibleMap.itemCount(section: section)
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        if let interopDelegate = resolvedInteropDelegate, node(indexPath: indexPath)?.shouldUseUIKitCell == true {
            interopDelegate.willDisplay(collectionView: collectionView, cell: cell, indexPath: indexPath)
        }
        guard let cell = cell as? CollectionViewCell else {
            rangeController.setNeedsUpdate()
            return
        }
        guard let element = cell.element else {
            assertionFailure("Unexpected nil element for willDisplayCell: \(cell), \(self), \(indexPath)")
            return
        }
        assert(dataController.visibleMap.element(indexPath: indexPath) == element)
        addVisibleElement(element)

        let cellNode = element.node
        cellNode.scrollView = collectionView
        let selectedBg = cellNode.selectedBackgroundView
        if cell.selectedBackgroundView !== selectedBg {
            cell.selectedBackgroundView = selectedBg
        }
        let bg = cellNode.backgroundView
        if cell.backgroundView !== bg {
            cell.backgroundView = bg
        }
        if cell.layoutAttributes == nil {
            cell.updateLayoutAttributes(collectionView.layoutAttributesForItem(at: indexPath))
        }
        collectionNode?.onWillDisplayItem?(cellNode)
        listState.lastRangeUpdateContentOffset = contentOffset
        rangeController.setNeedsUpdate()
        if cellNode.requestsVisibilityEvents {
            registerVisibilityCell(cell)
        }
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplaying cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        if let interopDelegate = resolvedInteropDelegate, node(indexPath: indexPath)?.shouldUseUIKitCell == true {
            interopDelegate.didEndDisplaying(collectionView: collectionView, cell: cell, indexPath: indexPath)
        }
        guard let cell = cell as? CollectionViewCell else {
            rangeController.setNeedsUpdate()
            return
        }
        guard let element = cell.element else {
            assertionFailure("Unexpected nil element for didEndDisplayingCell: \(cell), \(self), \(indexPath)")
            return
        }
        removeVisibleElement(element)

        let cellNode = element.node
        collectionNode?.onDidEndDisplayingItem?(cellNode)
        listState.lastRangeUpdateContentOffset = contentOffset
        rangeController.setNeedsUpdate()
        unregisterVisibilityCell(cell)
        cellNode.scrollView = nil
        cell.updateLayoutAttributes(nil)
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        willDisplaySupplementaryView view: UICollectionReusableView,
        forElementKind elementKind: String,
        at indexPath: IndexPath
    ) {
        if let interopDelegate = resolvedInteropDelegate,
           supplementaryNode(kind: elementKind, indexPath: indexPath)?.shouldUseUIKitCell == true {
            interopDelegate.willDisplay(
                collectionView: collectionView,
                supplementaryView: view,
                kind: elementKind,
                indexPath: indexPath
            )
        }
        guard let view = view as? CollectionReusableView else { return }
        guard let element = view.element else {
            assertionFailure("Unexpected nil element for willDisplaySupplementaryView: \(view), \(self), \(indexPath)")
            return
        }
        assert(dataController.visibleMap.supplementaryElement(kind: elementKind, indexPath: indexPath) == element)
        addVisibleElement(element)

        if view.layoutAttributes == nil {
            view.updateLayoutAttributes(collectionView.layoutAttributesForSupplementaryElement(
                ofKind: elementKind,
                at: indexPath
            ))
        }
        let cellNode = element.node
        assert(
            cellNode.supplementaryElementKind == elementKind,
            "Expected node for supplementary element to have kind '\(elementKind)', got '\(cellNode.supplementaryElementKind ?? "nil")'."
        )
        collectionNode?.onWillDisplaySupplementary?(cellNode)
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        didEndDisplayingSupplementaryView view: UICollectionReusableView,
        forElementOfKind elementKind: String,
        at indexPath: IndexPath
    ) {
        if let interopDelegate = resolvedInteropDelegate,
           supplementaryNode(kind: elementKind, indexPath: indexPath)?.shouldUseUIKitCell == true {
            interopDelegate.didEndDisplaying(
                collectionView: collectionView,
                supplementaryView: view,
                kind: elementKind,
                indexPath: indexPath
            )
        }
        guard let view = view as? CollectionReusableView else { return }
        guard let element = view.element else {
            assertionFailure(
                "Unexpected nil element for didEndDisplayingSupplementaryView: \(view), \(self), \(indexPath)"
            )
            return
        }
        removeVisibleElement(element)

        let cellNode = element.node
        assert(
            cellNode.supplementaryElementKind == elementKind,
            "Expected node for supplementary element to have kind '\(elementKind)', got '\(cellNode.supplementaryElementKind ?? "nil")'."
        )
        collectionNode?.onDidEndDisplayingSupplementary?(cellNode)
        view.updateLayoutAttributes(nil)
    }

    package func collectionView(_ collectionView: UICollectionView, canMoveItemAt indexPath: IndexPath) -> Bool {
        guard let dataSource = asyncDataSource, !(collectionViewLayout is CollectionLayout),
              let cellNode = node(indexPath: indexPath), let node = collectionNode else { return false }
        return dataSource.canMoveItem(collection: node, node: cellNode)
    }

    package func collectionView(
        _ collectionView: UICollectionView,
        moveItemAt sourceIndexPath: IndexPath,
        to destinationIndexPath: IndexPath
    ) {
        if let node = collectionNode {
            asyncDataSource?.moveItem(collection: node, source: sourceIndexPath, destination: destinationIndexPath)
        }
        waitUntilAllUpdatesAreCommitted()
        assert(!listState.updatingInResponseToInteractiveMove)
        listState.updatingInResponseToInteractiveMove = true
        do {
            try performBatch(animated: UIView.areAnimationsEnabled, updates: { [self] in
                moveItemInChangeSet(sourceIndexPath, to: destinationIndexPath)
            }, completion: nil)
        } catch {
            collectionNode?.handleInvalidBatchUpdate(error)
        }
        waitUntilAllUpdatesAreCommitted()
        listState.updatingInResponseToInteractiveMove = false
    }

    package func modelIdentifierForElement(at indexPath: IndexPath, in view: UIView) -> String? {
        guard let dataSource = asyncDataSource, let node = collectionNode,
              let convertedPath = convertIndexPathToCollectionNode(indexPath) else { return nil }
        return dataSource.modelIdentifier(collection: node, indexPath: convertedPath)
    }

    package func indexPathForElement(withModelIdentifier identifier: String, in view: UIView) -> IndexPath? {
        guard let dataSource = asyncDataSource, let node = collectionNode else { return nil }
        return dataSource.indexPath(collection: node, modelIdentifier: identifier)
    }
}

// MARK: - DataControllerSource, RangeControllerDelegate, CellNodeInteractionDelegate

package extension CollectionNodeView {
    func withBatchSourceContext<R>(_ body: () -> R) -> R {
        let previous = (latchedDataSource, latchedCollectionNode, latchedLayoutInspector)
        latchedDataSource = asyncDataSource
        latchedCollectionNode = keepaliveNode ?? collectionNode
        latchedLayoutInspector = effectiveLayoutInspector
        defer {
            (latchedDataSource, latchedCollectionNode, latchedLayoutInspector) = previous
        }
        return body()
    }

    func dataController(
        _ dataController: DataController,
        nodeBlockAt indexPath: IndexPath
    ) -> (block: CellFactory, shouldAsyncLayout: Bool) {
        guard let node = latchedCollectionNode ?? collectionNode else { return ({ CellNode() }, true) }
        var block: CellFactory?
        var cell: CellNode?
        if let dataSource = latchedDataSource ?? asyncDataSource {
            block = dataSource.cellFactory(collection: node, indexPath: indexPath)
            if block == nil {
                cell = dataSource.node(collection: node, indexPath: indexPath)
            }
        }
        if block == nil, cell == nil {
            if asyncDataSourceIsInterop {
                cell = WrapperCellNode(sizeForItemBlock: nil, cellForItemBlock: nil, viewForSupplementaryBlock: nil)
            } else {
                NonFatalAssertion.check(
                    false,
                    "CollectionNode could not get a cell factory for item at index path \(indexPath). If you are trying to display a UICollectionViewCell, make sure your data source conforms to CollectionDataSourceInterop."
                )
                cell = CellNode()
            }
        }
        let shouldAsyncLayout = block != nil || cell?.shouldUseUIKitCell != true
        let wrapped = makeWrappedCellNodeBlock(
            block: block,
            cell: cell,
            rangeManaged: !cellLayoutMode.contains(.disableRangeController),
            inverted: inverted,
            owner: sharedWeakSelf
        )
        return (wrapped, shouldAsyncLayout)
    }

    func dataController(_ dataController: DataController, rowsInSection section: Int) -> Int {
        guard let dataSource = latchedDataSource ?? asyncDataSource,
              let node = latchedCollectionNode ?? collectionNode else { return 0 }
        return dataSource.itemCount(collection: node, section: section)
    }

    func numberOfSections(in dataController: DataController) -> Int {
        guard let dataSource = latchedDataSource ?? asyncDataSource else { return 1 }
        guard let node = latchedCollectionNode ?? collectionNode else { return 0 }
        return dataSource.sectionCount(collection: node)
    }

    func dataController(
        _ dataController: DataController,
        presentedSizeFor element: CellElement,
        matches size: CGSize
    ) -> Bool {
        guard let indexPath = indexPath(node: element.node) else {
            assertionFailure("Data controller should not ask for presented size for element that is not presented.")
            return true
        }
        let attributes: UICollectionViewLayoutAttributes? = if let kind = element.supplementaryElementKind {
            layoutAttributesForSupplementaryElement(ofKind: kind, at: indexPath)
        } else {
            layoutAttributesForItem(at: indexPath)
        }
        let presented = attributes?.size ?? .zero
        let epsilon = CGFloat(Float.ulpOfOne)
        return abs(presented.width - size.width) <= epsilon && abs(presented.height - size.height) <= epsilon
    }

    func dataController(
        _ dataController: DataController,
        nodeModelForItemAt indexPath: IndexPath
    ) -> (any Sendable)? {
        guard let dataSource = latchedDataSource ?? asyncDataSource,
              let node = latchedCollectionNode ?? collectionNode else { return nil }
        return dataSource.model(collection: node, indexPath: indexPath)
    }

    func dataController(
        _ dataController: DataController,
        constrainedSizeForNodeAt indexPath: IndexPath
    ) -> SizeRange {
        (latchedLayoutInspector ?? effectiveLayoutInspector).itemSizeRange(collectionView: self, indexPath: indexPath)
    }

    func dataController(
        _ dataController: DataController,
        supplementaryNodeKindsIn sections: IndexSet
    ) -> [String] {
        if let dataSource = asyncDataSource, let node = collectionNode {
            var kinds: [String] = []
            var implemented = false
            for section in sections {
                guard let kindsForSection = dataSource.supplementaryKinds(collection: node, section: section) else { continue }
                implemented = true
                for kind in kindsForSection where !kinds.contains(kind) {
                    kinds.append(kind)
                }
            }
            if implemented {
                return kinds
            }
        }
        return registeredSupplementaryKinds
    }

    func dataController(
        _ dataController: DataController,
        supplementaryNodesOfKind kind: String,
        inSection section: Int
    ) -> Int {
        guard asyncDataSource != nil else { return 0 }
        return effectiveLayoutInspector.supplementaryCount(collectionView: self, kind: kind, section: section)
    }

    func dataController(
        _ dataController: DataController,
        supplementaryNodeBlockOfKind kind: String,
        at indexPath: IndexPath
    ) -> (block: CellFactory, shouldAsyncLayout: Bool)? {
        guard let node = collectionNode else { return ({ CellNode() }, true) }
        var block: CellFactory?
        var cell: CellNode?
        if let dataSource = asyncDataSource {
            block = dataSource.supplementaryCellFactory(collection: node, kind: kind, indexPath: indexPath)
            if block == nil {
                cell = dataSource.supplementaryNode(collection: node, kind: kind, indexPath: indexPath)
            }
        }
        if block == nil, cell == nil {
            cell = asyncDataSourceIsInterop
                ? WrapperCellNode(sizeForItemBlock: nil, cellForItemBlock: nil, viewForSupplementaryBlock: nil)
                : CellNode()
        }
        let shouldAsyncLayout = block != nil || cell?.shouldUseUIKitCell != true
        let wrapped = makeWrappedCellNodeBlock(
            block: block,
            cell: cell,
            rangeManaged: false,
            inverted: inverted,
            owner: sharedWeakSelf
        )
        return (wrapped, shouldAsyncLayout)
    }

    func dataController(
        _ dataController: DataController,
        constrainedSizeForSupplementaryNodeOfKind kind: String,
        at indexPath: IndexPath
    ) -> SizeRange {
        effectiveLayoutInspector.supplementarySizeRange(collectionView: self, kind: kind, indexPath: indexPath)
    }

    func dataController(
        _ dataController: DataController,
        contextForSection section: Int
    ) -> (any SectionContext)? {
        guard let dataSource = asyncDataSource, let node = collectionNode else { return nil }
        return dataSource.sectionContext(collection: node, section: section)
    }

    func rangeController(
        _ rangeController: RangeController,
        update changeSet: HierarchyChangeSet,
        updates: @escaping @MainActor () -> Void
    ) {
        guard asyncDataSource != nil, !superIsPendingDataLoad, !listState.updatingInResponseToInteractiveMove else {
            updates()
            var changeSet = changeSet
            changeSet.executeCompletionHandler(finished: false)
            return
        }

        if let layoutFacilitator {
            for change in changeSet.itemChanges(ofType: .delete) {
                layoutFacilitator.willEditCells(indexPaths: change.indexPaths, batched: true)
            }
            for change in changeSet.sectionChanges(ofType: .delete) {
                layoutFacilitator.willEditSections(sections: change.indexSet, batched: true)
            }
            for change in changeSet.sectionChanges(ofType: .insert) {
                layoutFacilitator.willEditSections(sections: change.indexSet, batched: true)
            }
            for change in changeSet.itemChanges(ofType: .insert) {
                layoutFacilitator.willEditCells(indexPaths: change.indexPaths, batched: true)
            }
        }

        UIView.performWithoutAnimationIf(!changeSet.animated) {
            if changeSet.includesReloadData {
                superIsPendingDataLoad = true
                updates()
                superReloadData(updates: nil, completion: nil)
                var changeSet = changeSet
                changeSet.executeCompletionHandler(finished: true)
                return
            }

            layoutFacilitator?.willPerformBatchUpdates()

            let itemReloads = changeSet.itemChanges(ofType: .reload)
            let sectionReloads = changeSet.sectionChanges(ofType: .reload)
            let itemDeletes = changeSet.itemChanges(ofType: .originalDelete)
            let sectionDeletes = changeSet.sectionChanges(ofType: .originalDelete)
            let sectionInserts = changeSet.sectionChanges(ofType: .originalInsert)
            let itemInserts = changeSet.itemChanges(ofType: .originalInsert)
            let numberOfUpdates = itemReloads.count + sectionReloads.count + itemDeletes.count
                + sectionDeletes.count + sectionInserts.count + itemInserts.count

            let completionBox = MainActorBox(changeSet)
            let completion: (Bool) -> Void = { [weak self] finished in
                MainActor.assumeIsolated {
                    self?.rangeController.updateIfNeeded()
                    self?.scheduleCheckForBatchFetching(numberOfChanges: numberOfUpdates)
                    var changeSet = completionBox.value
                    changeSet.executeCompletionHandler(finished: finished)
                }
            }

            var shouldReloadData = cellLayoutMode.contains(.alwaysReloadData)
            if cellLayoutMode.contains(.alwaysBatchUpdateSectionReload), !sectionReloads.isEmpty {
                shouldReloadData = false
            }

            if shouldReloadData {
                superReloadData(updates: updates, completion: completion)
            } else {
                superPerformBatchUpdates({ [self] in
                    updates()
                    applySuperBatchChanges(
                        itemReloads: itemReloads,
                        sectionReloads: sectionReloads,
                        itemDeletes: itemDeletes,
                        sectionDeletes: sectionDeletes,
                        sectionInserts: sectionInserts,
                        itemInserts: itemInserts
                    )
                }, completion: completion)
            }
            if contentPosition.isActive {
                // Let the next layout pass keep the content position (the batch moved items without one).
                setNeedsLayout()
            }

            rangeController.updateIfNeeded()
        }
    }

    func nodeSelectedStateDidChange(_ node: CellNode) {
        guard let indexPath = indexPath(node: node) else { return }
        if node.isSelected {
            super.selectItem(at: indexPath, animated: false, scrollPosition: [])
        } else {
            super.deselectItem(at: indexPath, animated: false)
        }
    }

    func nodeHighlightedStateDidChange(_ node: CellNode) {
        guard let indexPath = indexPath(node: node) else { return }
        cellForItem(at: indexPath)?.isHighlighted = node.isHighlighted
    }
}
