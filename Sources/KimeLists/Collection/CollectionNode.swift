import Foundation
import KimeCore
import KimeData
import KimeDisplay
import KimeLayout
import Synchronization
import UIKit

/// A node that displays cell nodes in a `UICollectionView`.
open class CollectionNode: Node, RangeManagingNode, RangeModeUpdating {
    /// Holds the data controller once the view exists, for off-main `indexPath(node:)` lookups.
    nonisolated package let dataControllerBox = Mutex<WeakReference<DataController>>(WeakReference(nil))

    /// The `CollectionNodeView` subclass to create. Must be set before the view loads.
    public var collectionViewClass: CollectionNodeView.Type = CollectionNodeView.self {
        willSet {
            assert(!isLoaded, "CollectionNode's collectionViewClass cannot be changed after the view is loaded")
        }
    }

    /// The data source. Weak. Setting it on a loaded node reloads data on the next layout.
    public weak var dataSource: (any CollectionDataSource)? {
        didSet { collectionViewIfLoaded?.setDataSourceTarget(dataSource) }
    }

    /// Optional UIKit delegate for non-intercepted `UICollectionViewDelegate` / `UICollectionViewDelegateFlowLayout` /
    /// `UIScrollViewDelegate` callbacks (context menus, flow section insets/spacings, zoom). Weak.
    public weak var uiKitDelegate: (any UICollectionViewDelegate)? {
        didSet { collectionViewIfLoaded?.setUIKitDelegateTarget(uiKitDelegate) }
    }

    /// Optional delegate receiving UIKit display callbacks for interop cells. Weak.
    public weak var interopDelegate: (any CollectionDelegateInterop)?

    /// Called instead of trapping when a completion-handler batch update is invalid.
    public var invalidUpdateHandler: InvalidBatchUpdateHandler?

    // MARK: - Event & sizing handlers

    public var itemSizeRange: (@MainActor (IndexPath) -> SizeRange?)?
    public var headerSizeRange: (@MainActor (Int) -> SizeRange?)?
    public var footerSizeRange: (@MainActor (Int) -> SizeRange?)?

    public var onWillDisplayItem: (@MainActor (CellNode) -> Void)?
    public var onDidEndDisplayingItem: (@MainActor (CellNode) -> Void)?
    public var onWillDisplaySupplementary: (@MainActor (CellNode) -> Void)?
    public var onDidEndDisplayingSupplementary: (@MainActor (CellNode) -> Void)?

    public var shouldHighlightItem: (@MainActor (IndexPath) -> Bool)?
    public var onHighlightItem: (@MainActor (IndexPath) -> Void)?
    public var onUnhighlightItem: (@MainActor (IndexPath) -> Void)?

    public var shouldSelectItem: (@MainActor (IndexPath) -> Bool)?
    public var shouldDeselectItem: (@MainActor (IndexPath) -> Bool)?
    public var onSelectItem: (@MainActor (IndexPath) -> Void)?
    public var onDeselectItem: (@MainActor (IndexPath) -> Void)?

    public var shouldShowMenu: (@MainActor (IndexPath) -> Bool)?
    public var canPerformAction: (@MainActor (Selector, IndexPath, Any?) -> Bool)?
    public var onPerformAction: (@MainActor (Selector, IndexPath, Any?) -> Void)?

    public var shouldFetchBatch: (@MainActor () -> Bool)?
    public var onFetchBatch: (@MainActor (BatchContext) async throws -> Bool)? {
        didSet { collectionViewIfLoaded?.batchFetching.cancel() }
    }

    public var batchFetchCondition: (@MainActor (TimeInterval, Bool) -> Bool)?

    public var onScroll: (@MainActor (UIScrollView) -> Void)?
    public var onWillBeginDragging: (@MainActor (UIScrollView) -> Void)?
    public var onWillEndDragging: (@MainActor (UIScrollView, CGPoint, inout CGPoint) -> Void)?
    public var onDidEndDragging: (@MainActor (UIScrollView, Bool) -> Void)?
    public var onDidEndDecelerating: (@MainActor (UIScrollView) -> Void)?

    // MARK: - Pending state

    package let pendingLayoutFactory: (@MainActor @Sendable () -> UICollectionViewLayout)?
    package let pendingLayoutFacilitator: (any CollectionViewLayoutFacilitator)?
    package let pendingLayoutDelegate: (any CollectionLayoutDelegate)?

    package var pendingLayout: UICollectionViewLayout?
    package var pendingTuningParameters: RangeTuningTable = .default
    package var pendingRangeMode: LayoutRangeMode?
    package var pendingContentInset: UIEdgeInsets = .zero
    package var pendingContentOffset: CGPoint = .zero
    package var pendingAllowsSelection = true
    package var pendingAllowsMultipleSelection = false
    package var pendingAlwaysBounceVertical = false
    package var pendingAlwaysBounceHorizontal = false
    package var pendingShowsVerticalScrollIndicator = true
    package var pendingShowsHorizontalScrollIndicator = true
    package var pendingPagingEnabled = false
    package var pendingInverted = false
    package var pendingLeadingScreensForBatching: CGFloat = 2
    package var registeredSupplementaryKinds: [String] = []
    package var pendingListAnimatesContentOffset = false
    var pendingContentPosition = CollectionContentPosition()

    private var pendingCellLayoutMode: CellLayoutMode = .none
    private var pendingLayoutInspector: (any CollectionViewLayoutInspecting)?

    package var pendingListRangeMode: LayoutRangeMode {
        get { pendingRangeMode ?? .unspecified }
        set { pendingRangeMode = newValue }
    }

    // MARK: Initialisation

    /// Creates a collection node with a `UICollectionViewFlowLayout`. Callable from any task.
    nonisolated public convenience override init() {
        self.init(
            frame: .zero,
            layoutFactory: { UICollectionViewFlowLayout() },
            layoutFacilitator: nil,
            layoutDelegate: nil
        )
    }

    public convenience init(layout: UICollectionViewLayout) {
        self.init(frame: .zero, layout: layout, layoutFacilitator: nil)
    }

    public convenience init(frame: CGRect, layout: UICollectionViewLayout) {
        self.init(frame: frame, layout: layout, layoutFacilitator: nil)
    }

    public init(
        frame: CGRect,
        layout: UICollectionViewLayout,
        layoutFacilitator: (any CollectionViewLayoutFacilitator)?
    ) {
        pendingLayout = layout
        pendingLayoutFactory = nil
        pendingLayoutFacilitator = layoutFacilitator
        pendingLayoutDelegate = nil
        super.init()
        configureCollectionViewLayout(layout)
        baseCollectionInit(frame: frame)
    }

    nonisolated public convenience init(
        layoutDelegate: any CollectionLayoutDelegate,
        layoutFacilitator: (any CollectionViewLayoutFacilitator)? = nil
    ) {
        self.init(
            frame: .zero,
            layoutFactory: { CollectionLayout(layoutDelegate: layoutDelegate) },
            layoutFacilitator: layoutFacilitator,
            layoutDelegate: layoutDelegate
        )
    }

    nonisolated public init(
        frame: CGRect,
        layoutFactory: @escaping @MainActor @Sendable () -> UICollectionViewLayout,
        layoutFacilitator: (any CollectionViewLayoutFacilitator)?,
        layoutDelegate: (any CollectionLayoutDelegate)?
    ) {
        pendingLayoutFactory = layoutFactory
        pendingLayoutFacilitator = layoutFacilitator
        pendingLayoutDelegate = layoutDelegate
        super.init()
        baseCollectionInit(frame: frame)
    }

    nonisolated private func baseCollectionInit(frame: CGRect) {
        set(viewProvider: { [weak self] in
            guard let self else {
                assertionFailure("CollectionNode deallocated while loading its view")
                return UIView()
            }
            return collectionViewClass.init(
                frame: frame,
                layout: resolvedPendingLayout(),
                layoutFacilitator: pendingLayoutFacilitator,
                owningNode: self
            )
        })
    }

    private func resolvedPendingLayout() -> UICollectionViewLayout {
        if let pendingLayout {
            return pendingLayout
        }
        let layout = pendingLayoutFactory?() ?? UICollectionViewFlowLayout()
        pendingLayout = layout
        configureCollectionViewLayout(layout)
        return layout
    }

    private func configureCollectionViewLayout(_ layout: UICollectionViewLayout) {
        if let collectionLayout = layout as? CollectionLayout {
            collectionLayout.collectionNode = self
        }
    }

    // MARK: View

    public var collectionView: CollectionNodeView {
        guard let collectionView = view as? CollectionNodeView else {
            fatalError("CollectionNode's view must be a CollectionNodeView")
        }
        return collectionView
    }

    package var collectionViewIfLoaded: CollectionNodeView? {
        isLoaded ? view as? CollectionNodeView : nil
    }

    package var listView: CollectionNodeView {
        collectionView
    }

    package var listViewIfLoaded: CollectionNodeView? {
        collectionViewIfLoaded
    }

    private var dataController: DataController {
        collectionView.dataController
    }

    // MARK: Configuration

    public var leadingScreensForBatching: CGFloat {
        get { collectionViewIfLoaded?.leadingScreensForBatching ?? pendingLeadingScreensForBatching }
        set {
            pendingLeadingScreensForBatching = newValue
            collectionViewIfLoaded?.leadingScreensForBatching = newValue
        }
    }

    public var inverted: Bool {
        get { collectionViewIfLoaded?.inverted ?? pendingInverted }
        set {
            transform = newValue ? listInvertedTransform : CATransform3DIdentity
            pendingInverted = newValue
            collectionViewIfLoaded?.inverted = newValue
        }
    }

    public var allowsSelection: Bool {
        get { collectionViewIfLoaded?.allowsSelection ?? pendingAllowsSelection }
        set {
            pendingAllowsSelection = newValue
            collectionViewIfLoaded?.allowsSelection = newValue
        }
    }

    public var allowsMultipleSelection: Bool {
        get { collectionViewIfLoaded?.allowsMultipleSelection ?? pendingAllowsMultipleSelection }
        set {
            pendingAllowsMultipleSelection = newValue
            collectionViewIfLoaded?.allowsMultipleSelection = newValue
        }
    }

    public var alwaysBounceVertical: Bool {
        get { collectionViewIfLoaded?.alwaysBounceVertical ?? pendingAlwaysBounceVertical }
        set {
            pendingAlwaysBounceVertical = newValue
            collectionViewIfLoaded?.alwaysBounceVertical = newValue
        }
    }

    public var alwaysBounceHorizontal: Bool {
        get { collectionViewIfLoaded?.alwaysBounceHorizontal ?? pendingAlwaysBounceHorizontal }
        set {
            pendingAlwaysBounceHorizontal = newValue
            collectionViewIfLoaded?.alwaysBounceHorizontal = newValue
        }
    }

    public var showsVerticalScrollIndicator: Bool {
        get { collectionViewIfLoaded?.showsVerticalScrollIndicator ?? pendingShowsVerticalScrollIndicator }
        set {
            pendingShowsVerticalScrollIndicator = newValue
            collectionViewIfLoaded?.showsVerticalScrollIndicator = newValue
        }
    }

    public var showsHorizontalScrollIndicator: Bool {
        get { collectionViewIfLoaded?.showsHorizontalScrollIndicator ?? pendingShowsHorizontalScrollIndicator }
        set {
            pendingShowsHorizontalScrollIndicator = newValue
            collectionViewIfLoaded?.showsHorizontalScrollIndicator = newValue
        }
    }

    #if !os(tvOS)
        public var isPagingEnabled: Bool {
            get { collectionViewIfLoaded?.isPagingEnabled ?? pendingPagingEnabled }
            set {
                pendingPagingEnabled = newValue
                collectionViewIfLoaded?.isPagingEnabled = newValue
            }
        }
    #endif

    public var collectionViewLayout: UICollectionViewLayout {
        get { collectionViewIfLoaded?.collectionViewLayout ?? resolvedPendingLayout() }
        set {
            configureCollectionViewLayout(newValue)
            if let view = collectionViewIfLoaded {
                view.collectionViewLayout = newValue
            } else {
                pendingLayout = newValue
            }
        }
    }

    public var layoutInspector: (any CollectionViewLayoutInspecting)? {
        get { collectionViewIfLoaded?.effectiveLayoutInspector ?? pendingLayoutInspector }
        set {
            if let view = collectionViewIfLoaded {
                view.layoutInspector = newValue
            } else {
                pendingLayoutInspector = newValue
            }
        }
    }

    public var layoutDelegate: (any CollectionLayoutDelegate)? {
        pendingLayoutDelegate
    }

    public var contentInset: UIEdgeInsets {
        get { collectionViewIfLoaded?.contentInset ?? pendingContentInset }
        set {
            pendingContentInset = newValue
            collectionViewIfLoaded?.contentInset = newValue
        }
    }

    /// Keeps the list at the end of its content while it is there: when items at the end are inserted,
    /// grow or shrink (a reply streaming into the last cell), the content offset follows the end. Scrolling
    /// away from the end stops this until the list is scrolled back to it. A list starts at the end, so
    /// content that arrives before the reader scrolls is followed. Vertical lists only. Default `false`.
    public var pinsToEnd: Bool {
        get { collectionViewIfLoaded?.contentPosition.pinsToEnd ?? pendingContentPosition.pinsToEnd }
        set {
            pendingContentPosition.pinsToEnd = newValue
            collectionViewIfLoaded?.contentPosition.pinsToEnd = newValue
        }
    }

    /// Keeps the first visible item at the same place on screen when items above it change size, are
    /// inserted or removed, or the list's width changes (rotation). Without it the offset stays and the
    /// visible items move. `pinsToEnd` takes precedence while the list is at the end. Vertical lists only.
    /// Default `false`.
    public var maintainsVisibleContentPosition: Bool {
        get {
            collectionViewIfLoaded?.contentPosition.maintainsVisibleContentPosition
                ?? pendingContentPosition.maintainsVisibleContentPosition
        }
        set {
            pendingContentPosition.maintainsVisibleContentPosition = newValue
            collectionViewIfLoaded?.contentPosition.maintainsVisibleContentPosition = newValue
        }
    }

    public var contentOffset: CGPoint {
        get { collectionViewIfLoaded?.contentOffset ?? pendingContentOffset }
        set { set(contentOffset: newValue, animated: false) }
    }

    public func set(contentOffset: CGPoint, animated: Bool) {
        setListContentOffset(contentOffset, animated: animated)
    }

    public var cellLayoutMode: CellLayoutMode {
        get { collectionViewIfLoaded?.cellLayoutMode ?? pendingCellLayoutMode }
        set {
            pendingCellLayoutMode = newValue
            collectionViewIfLoaded?.cellLayoutMode = newValue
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

    public var scrollDirection: ScrollDirection {
        collectionViewIfLoaded?.scrollDirection ?? []
    }

    public var scrollableDirections: ScrollDirection {
        collectionViewIfLoaded?.scrollableDirections ?? []
    }

    public func scrollTo(
        item: IndexPath,
        position: UICollectionView.ScrollPosition,
        animated: Bool
    ) {
        let collectionView = collectionView
        guard let viewIndexPath = collectionView.convertIndexPathFromCollectionNode(item, waitingIfNeeded: true) else {
            NSLog("Failed to scroll to item at index path %@ because the item never reached the view.", "\(item)")
            return
        }
        collectionView.scrollToItem(at: viewIndexPath, at: position, animated: animated)
    }

    // MARK: Editing

    public func register(supplementaryKind: String) {
        if !registeredSupplementaryKinds.contains(supplementaryKind) {
            registeredSupplementaryKinds.append(supplementaryKind)
        }
        collectionView.registerSupplementaryNodeOfKind(supplementaryKind)
    }

    @discardableResult
    public func performBatchUpdates(animated: Bool = true, updates: () -> Void) async throws -> Bool {
        try await performListBatchUpdates(animated: animated, unloadedResult: true, reloadAsyncOnError: true, updates)
    }

    public func performBatchUpdates(
        animated: Bool = true,
        updates: (() -> Void)?,
        completion: (@MainActor (Bool) -> Void)?
    ) {
        performListBatch(animated: animated, callCompletionIfUnloaded: true, updates: updates, completion: completion)
    }

    public func beginUpdates() {
        collectionViewIfLoaded?.beginUpdates()
    }

    public func endUpdates(animated: Bool = true, completion: (@MainActor (Bool) -> Void)? = nil) {
        guard let view = collectionViewIfLoaded else { return }
        do {
            try view.endUpdates(animated: animated, completion: completion)
        } catch {
            handleInvalidBatchUpdate(error)
        }
    }

    public func insert(sections: IndexSet) {
        guard !sections.isEmpty else { return }
        performSingleEdit { $0.insertSectionsInChangeSet(sections) }
    }

    public func delete(sections: IndexSet) {
        guard !sections.isEmpty else { return }
        performSingleEdit { $0.deleteSectionsInChangeSet(sections) }
    }

    public func reload(sections: IndexSet) {
        guard !sections.isEmpty else { return }
        performSingleEdit { $0.reloadSectionsInChangeSet(sections) }
    }

    public func move(section: Int, destination: Int) {
        performSingleEdit { $0.moveSectionInChangeSet(section, to: destination) }
    }

    public func insert(items: [IndexPath]) {
        guard !items.isEmpty else { return }
        performSingleEdit { $0.insertItemsInChangeSet(items) }
    }

    public func delete(items: [IndexPath]) {
        guard !items.isEmpty else { return }
        performSingleEdit { $0.deleteItemsInChangeSet(items) }
    }

    public func reload(items: [IndexPath]) {
        guard !items.isEmpty else { return }
        performSingleEdit { $0.reloadItemsInChangeSet(items) }
    }

    public func move(item: IndexPath, destination: IndexPath) {
        if let view = collectionViewIfLoaded, view.isReorderingInteractively {
            view.superMoveItem(at: item, to: destination)
            return
        }
        performSingleEdit { $0.moveItemInChangeSet(item, to: destination) }
    }

    private func performSingleEdit(_ edit: (CollectionNodeView) -> Void) {
        guard let view = collectionViewIfLoaded else { return }
        view.beginUpdates()
        edit(view)
        do {
            try view.endUpdates(animated: UIView.areAnimationsEnabled, completion: nil)
        } catch {
            handleInvalidBatchUpdate(error)
        }
    }

    public func reloadData() async {
        await reloadListDataAsync(onlyIfLoaded: true)
    }

    public func reloadData(completion: (@MainActor () -> Void)?) {
        collectionViewIfLoaded?.reloadDataThroughDataController(completion: completion)
    }

    public func reloadData() {
        reloadData(completion: nil)
    }

    public func relayoutItems() {
        collectionViewIfLoaded?.relayoutItems()
    }

    public var isProcessingUpdates: Bool {
        collectionViewIfLoaded?.dataController.isProcessingUpdates ?? false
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
        collectionViewIfLoaded?.waitUntilAllUpdatesAreCommitted()
    }

    public var isSynchronized: Bool {
        collectionViewIfLoaded?.dataController.isSynchronized ?? true
    }

    public func whenSynchronized(completion: @escaping @MainActor () -> Void) {
        guard let view = collectionViewIfLoaded else {
            completion()
            return
        }
        view.dataController.onDidFinishSynchronizing(completion)
    }

    // MARK: Querying

    public var indexPathsForSelectedItems: [IndexPath] {
        let collectionView = collectionView
        return (collectionView.indexPathsForSelectedItems ?? []).compactMap {
            collectionView.convertIndexPathToCollectionNode($0)
        }
    }

    public func select(item: IndexPath?, animated: Bool, position: UICollectionView.ScrollPosition) {
        let collectionView = collectionView
        guard let item else {
            collectionView.selectItem(at: nil, animated: animated, scrollPosition: position)
            return
        }
        guard let viewIndexPath = collectionView.convertIndexPathFromCollectionNode(item, waitingIfNeeded: true) else {
            NSLog("Failed to select item at index path %@ because the item never reached the view.", "\(item)")
            return
        }
        collectionView.selectItem(at: viewIndexPath, animated: animated, scrollPosition: position)
    }

    public func deselect(item: IndexPath, animated: Bool) {
        let collectionView = collectionView
        guard let viewIndexPath = collectionView.convertIndexPathFromCollectionNode(item, waitingIfNeeded: true) else {
            NSLog("Failed to deselect item at index path %@ because the item never reached the view.", "\(item)")
            return
        }
        collectionView.deselectItem(at: viewIndexPath, animated: animated)
    }

    public func itemCount(section: Int) -> Int {
        listItemCount(section: section)
    }

    public var sectionCount: Int {
        listSectionCount
    }

    public var visibleNodes: [CellNode] {
        collectionViewIfLoaded?.visibleNodes ?? []
    }

    public func node(indexPath: IndexPath) -> CellNode? {
        listNode(indexPath: indexPath)
    }

    public func supplementaryNode(kind: String, indexPath: IndexPath) -> CellNode? {
        collectionView.reloadDataInitiallyIfNeeded()
        return dataController.pendingMap.supplementaryElement(kind: kind, indexPath: indexPath)?.node
    }

    public func model(indexPath: IndexPath) -> (any Sendable)? {
        collectionView.reloadDataInitiallyIfNeeded()
        return dataController.pendingMap.element(indexPath: indexPath)?.payload.nodeModel
    }

    nonisolated public func indexPath(node: CellNode) -> IndexPath? {
        listIndexPath(for: node)
    }

    public var indexPathsForVisibleItems: [IndexPath] {
        visibleNodes.compactMap { indexPath(node: $0) }
    }

    public func indexPath(point: CGPoint) -> IndexPath? {
        let collectionView = collectionView
        return collectionView.indexPathForItem(at: point)
            .flatMap { collectionView.convertIndexPathToCollectionNode($0) }
    }

    public func cell(indexPath: IndexPath) -> UICollectionViewCell? {
        let collectionView = collectionView
        guard let viewIndexPath = collectionView.convertIndexPathFromCollectionNode(indexPath, waitingIfNeeded: true) else {
            return nil
        }
        return collectionView.cellForItem(at: viewIndexPath)
    }

    public func sectionContext(section: Int) -> (any SectionContext)? {
        dataController.pendingMap.sectionContext(section: section)
    }

    public var visibleElements: CellElementMap {
        dataController.visibleMap
    }

    // MARK: Batch fetching

    public func forceCheckForBatchFetching() {
        collectionView.forceCheckForBatchFetching()
    }

    public func cancelBatchFetching() {
        collectionViewIfLoaded?.batchFetching.cancel()
    }

    public var batchContext: BatchContext {
        collectionView.batchFetching.context
    }

    // MARK: Overrides

    open override func didLoad() {
        super.didLoad()
        let view = collectionView
        applyCommonPendingState(to: view) {
            view.setUIKitDelegateTarget(uiKitDelegate)
            view.setDataSourceTarget(dataSource)
            view.allowsSelection = pendingAllowsSelection
            view.allowsMultipleSelection = pendingAllowsMultipleSelection
            view.cellLayoutMode = pendingCellLayoutMode
            view.contentPosition = pendingContentPosition
            if let pendingLayoutInspector {
                view.layoutInspector = pendingLayoutInspector
                view.defaultLayoutInspector = pendingLayoutInspector
            }
            view.showsVerticalScrollIndicator = pendingShowsVerticalScrollIndicator
            view.showsHorizontalScrollIndicator = pendingShowsHorizontalScrollIndicator
            if pendingAlwaysBounceVertical {
                view.alwaysBounceVertical = true
            }
            if pendingAlwaysBounceHorizontal {
                view.alwaysBounceHorizontal = true
            }
            for kind in registeredSupplementaryKinds {
                view.registerSupplementaryNodeOfKind(kind)
            }
        }
    }

    open override func didEnterPreload() {
        super.didEnterPreload()
        if hierarchyState.contains(.rangeManaged), bounds != .zero {
            view.layoutIfNeeded()
        }
    }

    open override func didExitPreload() {
        super.didExitPreload()
        collectionViewIfLoaded?.rangeController.clearPreloadedData()
    }

    open override func interfaceStateDidChange(newState: InterfaceState, oldState: InterfaceState) {
        super.interfaceStateDidChange(newState: newState, oldState: oldState)
        RangeController.layoutDebugOverlayIfNeeded()
    }

    open override func layout() {
        super.layout()
        RangeController.layoutDebugOverlayIfNeeded()
    }

    open override func clearContents() {
        super.clearContents()
        collectionViewIfLoaded?.rangeController.clearContents()
    }

    nonisolated open override func asyncTraitCollectionDidChange(previous: TraitCollection) {
        super.asyncTraitCollectionDidChange(previous: previous)
        listTraitCollectionDidChange()
    }
}

extension CollectionNode: ManagedListNode {}
