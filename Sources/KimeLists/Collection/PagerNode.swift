import Foundation
import KimeCore
import KimeData
import KimeDisplay
import KimeLayout
import UIKit

/// Supplies the pages of a `PagerNode`. Main actor.
@MainActor public protocol PagerDataSource: AnyObject {
    func pageCount(pager: PagerNode) -> Int
    func cellFactory(pager: PagerNode, index: Int) -> CellFactory?
    func node(pager: PagerNode, index: Int) -> CellNode?
}

public extension PagerDataSource {
    func cellFactory(pager: PagerNode, index: Int) -> CellFactory? {
        nil
    }

    func node(pager: PagerNode, index: Int) -> CellNode? {
        nil
    }
}

/// A horizontally paging collection node whose pages fill its bounds.
open class PagerNode: CollectionNode {
    public weak var pagerDataSource: (any PagerDataSource)? {
        didSet {
            installDataSourceAdapterIfNeeded()
            if isLoaded {
                reloadData()
            }
        }
    }

    public var allowsAutomaticInsetsAdjustment = false

    private var dataSourceAdapter: PagerDataSourceAdapter?

    nonisolated public convenience init() {
        self.init(frame: .zero, layoutFactory: { PagerFlowLayout() }, layoutFacilitator: nil, layoutDelegate: nil)
    }

    public convenience init(layout: PagerFlowLayout) {
        self.init(frame: .zero, layout: layout, layoutFacilitator: nil)
    }

    nonisolated public convenience init(asyncCollectionLayout: Bool) {
        if asyncCollectionLayout {
            let layoutDelegate = CollectionGalleryLayoutDelegate(scrollableDirections: .horizontal)
            self.init(layoutDelegate: layoutDelegate, layoutFacilitator: nil)
            let weakSelf = WeakReference(self)
            layoutDelegate.itemSizeProvider = { _ in
                weakSelf.object?.pageSize ?? .zero
            }
        } else {
            self.init()
        }
    }

    public var currentPageIndex: Int {
        let width = pageSize.width
        guard width > 0 else { return 0 }
        return Int(collectionView.contentOffset.x / width)
    }

    var pageSize: CGSize {
        let inset = contentInset
        return CGSize(width: max(0, bounds.width), height: max(0, bounds.height - inset.top - inset.bottom))
    }

    public func scrollTo(page: Int, animated: Bool) {
        scrollTo(item: IndexPath(item: page, section: 0), position: .left, animated: animated)
    }

    public func node(page: Int) -> CellNode? {
        node(indexPath: IndexPath(item: page, section: 0))
    }

    public func pageIndex(node: CellNode) -> Int? {
        indexPath(node: node)?.item
    }

    open override func didLoad() {
        super.didLoad()
        installDataSourceAdapterIfNeeded()
        if itemSizeRange == nil {
            itemSizeRange = { [weak self] _ in
                SizeRange(size: self?.pageSize ?? .zero)
            }
        }
        let view = collectionView
        #if !os(tvOS)
            view.isPagingEnabled = true
            view.scrollsToTop = false
        #endif
        view.allowsSelection = false
        view.showsVerticalScrollIndicator = false
        view.showsHorizontalScrollIndicator = false
        if !allowsAutomaticInsetsAdjustment {
            view.contentInsetAdjustmentBehavior = .never
        }
        let tunings: [(LayoutRangeMode, LayoutRangeType, CGFloat)] = [
            (.minimum, .display, 0),
            (.minimum, .preload, 1),
            (.full, .display, 1),
            (.full, .preload, 2),
        ]
        for (mode, type, screens) in tunings {
            set(
                tuning: RangeTuningParameters(leadingBufferScreenfuls: screens, trailingBufferScreenfuls: screens),
                mode: mode,
                type: type
            )
        }
    }

    private func installDataSourceAdapterIfNeeded() {
        if dataSourceAdapter == nil {
            let adapter = PagerDataSourceAdapter(pager: self)
            dataSourceAdapter = adapter
            dataSource = adapter
        }
    }
}

@MainActor private final class PagerDataSourceAdapter: CollectionDataSource {
    weak var pager: PagerNode?

    init(pager: PagerNode) {
        self.pager = pager
    }

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        guard let pager else { return 0 }
        assert(pager.pagerDataSource != nil, "PagerNode must have a data source to load nodes to display")
        return pager.pagerDataSource?.pageCount(pager: pager) ?? 0
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        guard let pager else { return nil }
        if let factory = pager.pagerDataSource?.cellFactory(pager: pager, index: indexPath.item) {
            return factory
        }
        if let node = pager.pagerDataSource?.node(pager: pager, index: indexPath.item) {
            return { node }
        }
        assertionFailure(
            "Pager data source must return a cell factory or a node. Data source: \(String(describing: pager.pagerDataSource))"
        )
        return { CellNode() }
    }
}

/// A horizontal flow layout with no spacing that keeps the current page in place across bounds changes.
open class PagerFlowLayout: UICollectionViewFlowLayout {
    package var currentIndexPath: IndexPath?
    private weak var currentCellNode: CellNode?

    private var asCollectionView: CollectionNodeView? {
        collectionView as? CollectionNodeView
    }

    public override init() {
        super.init()
        scrollDirection = .horizontal
        minimumInteritemSpacing = 0
        minimumLineSpacing = 0
    }

    @available(*, unavailable) public required init?(coder: NSCoder) {
        fatalError("PagerFlowLayout is created in code")
    }

    open override func prepare() {
        super.prepare()
        if currentCellNode == nil {
            updateCurrentNode()
        }
    }

    open override func targetContentOffset(forProposedContentOffset proposedContentOffset: CGPoint) -> CGPoint {
        if let collectionView, !collectionView.isDecelerating, !collectionView.isTracking,
           let node = currentCellNode, let indexPath = asCollectionView?.indexPath(node: node) {
            currentIndexPath = indexPath
            return targetContentOffset(forItemAt: indexPath, proposedContentOffset: proposedContentOffset)
        }
        return super.targetContentOffset(forProposedContentOffset: proposedContentOffset)
    }

    open override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        updateCurrentNode()
        return super.shouldInvalidateLayout(forBoundsChange: newBounds)
    }

    open override func invalidationContext(forBoundsChange newBounds: CGRect)
        -> UICollectionViewLayoutInvalidationContext {
        let context = super.invalidationContext(forBoundsChange: newBounds)
        if let flowContext = context as? UICollectionViewFlowLayoutInvalidationContext {
            flowContext.invalidateFlowLayoutDelegateMetrics = true
            flowContext.invalidateFlowLayoutAttributes = true
        }
        return context
    }

    open override func prepareForTransition(from oldLayout: UICollectionViewLayout) {
        super.prepareForTransition(from: oldLayout)
        updateCurrentNode()
    }

    private func targetContentOffset(forItemAt indexPath: IndexPath, proposedContentOffset: CGPoint) -> CGPoint {
        guard let collectionView, collectionView.numberOfSections > 0, collectionView.numberOfItems(inSection: 0) > 0,
              let attributes = layoutAttributesForItem(at: indexPath) else {
            return proposedContentOffset
        }
        let xOffset = (collectionView.bounds.width - attributes.frame.width) / 2
        return CGPoint(x: attributes.frame.origin.x - xOffset, y: proposedContentOffset.y)
    }

    private func updateCurrentNode() {
        guard let collectionView else { return }
        if let keys = collectionView.layer.animationKeys(), keys.contains(where: { $0.hasPrefix("bounds") }) {
            return
        }
        let rect = CGRect(x: collectionView.bounds.midX, y: collectionView.bounds.midY, width: 1, height: 1)
        guard let indexPath = layoutAttributesForElements(in: rect)?.first?.indexPath,
              let node = asCollectionView?.node(indexPath: indexPath) else { return }
        currentCellNode = node
        currentIndexPath = indexPath
    }
}
