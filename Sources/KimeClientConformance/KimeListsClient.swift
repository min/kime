import Kime
import Synchronization
import UIKit

// Typical client use of KimeLists from app code: a main-actor view controller hosting a collection
// node fed by cell factories (built off the main actor), loading more content with the async
// batch-fetch closure and inserting it with `await performBatchUpdates`; a table node showing a cell
// node subclass; and a pager. Compiles under Swift 6 with no unsafe annotations and no
// pre-concurrency imports.

/// An immutable model value; cell factories capture these, so they must be Sendable.
struct Photo: Sendable, Hashable {
    let id: Int
    let title: String
    let aspectRatio: CGFloat
}

/// Loads pages of photos; an actor, as a real network/database layer would be.
actor PhotoStore {
    private var nextID = 0

    func loadPage(size: Int) async throws -> [Photo] {
        try Task.checkCancellation()
        defer { nextID += size }
        return (nextID..<nextID + size).map { Photo(id: $0, title: "Photo \($0)", aspectRatio: 1.5) }
    }
}

/// A cell showing one photo's title; created off the main actor inside a cell factory.
final class PhotoCellNode: CellNode, CellNodeVisibilityObserving {
    let titleNode = Node()
    nonisolated let photo: Photo

    /// Counts visibility events; read on main only, but kept in a Mutex to show the pattern for
    /// state that a nonisolated hook would also touch.
    private let visibleCount = Mutex(0)

    nonisolated init(photo: Photo) {
        self.photo = photo
        super.init()
        nodeModel = photo
        managesSubnodes = true
        selectionStyle = .none
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let ratio = photo.aspectRatio
        return RatioLayout(ratio: 1 / ratio, child: titleNode)
    }

    nonisolated override func canUpdate(nodeModel: any Sendable) -> Bool {
        (nodeModel as? Photo)?.id == photo.id
    }

    func visibilityDidChange(event: CellNodeVisibilityEvent, scrollView: UIScrollView?, cellFrame: CGRect) {
        if event == .visible {
            visibleCount.withLock { $0 += 1 }
        }
    }
}

/// A view controller showing an endless photo grid.
final class PhotoGridViewController: UIViewController, CollectionDataSource {
    private let collectionNode: CollectionNode
    private let store = PhotoStore()
    private var photos: [Photo] = []

    init() {
        let layout = UICollectionViewFlowLayout()
        layout.minimumInteritemSpacing = 4
        collectionNode = CollectionNode(layout: layout)
        super.init(nibName: nil, bundle: nil)
        collectionNode.dataSource = self
        collectionNode.leadingScreensForBatching = 1.5
        collectionNode.itemSizeRange = { [weak self] _ in
            guard let self else { return nil }
            let width = (collectionNode.bounds.width - 4) / 2
            return SizeRange(min: CGSize(width: width, height: 0), max: CGSize(width: width, height: .infinity))
        }
        collectionNode.onSelectItem = { [weak self] indexPath in
            self?.collectionNode.deselect(item: indexPath, animated: true)
        }
        collectionNode.onFetchBatch = { [weak self] _ in
            guard let self else { return false }
            let page = try await store.loadPage(size: 20)
            let start = photos.count
            try await collectionNode.performBatchUpdates {
                photos.append(contentsOf: page)
                collectionNode.insert(items: (start..<start + page.count).map { IndexPath(item: $0, section: 0) })
            }
            return true
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(collectionNode.view)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        collectionNode.frame = view.bounds
    }

    // MARK: CollectionDataSource

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        photos.count
    }

    func model(collection: CollectionNode, indexPath: IndexPath) -> (any Sendable)? {
        photos[indexPath.item]
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        // Read the model on main; the factory itself runs concurrently off main.
        let photo = photos[indexPath.item]
        return { PhotoCellNode(photo: photo) }
    }

    /// Pull to refresh: replace everything and wait until it is on screen.
    func refresh() async throws {
        collectionNode.cancelBatchFetching()
        photos = try await store.loadPage(size: 20)
        await collectionNode.reloadData()
    }
}

/// A settings-style table with a custom cell node.
final class SettingsViewController: UIViewController, TableDataSource {
    private let tableNode = TableNode(style: .grouped)
    private let rows = ["Account", "Notifications", "Privacy"]

    init() {
        super.init(nibName: nil, bundle: nil)
        tableNode.dataSource = self
        tableNode.onSelectRow = { [weak self] indexPath in
            self?.tableNode.deselect(row: indexPath, animated: true)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(tableNode.view)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        tableNode.frame = view.bounds
    }

    func rowCount(table: TableNode, section: Int) -> Int {
        rows.count
    }

    func cellFactory(table: TableNode, indexPath: IndexPath) -> CellFactory? {
        let title = rows[indexPath.row]
        return { SettingsRowNode(title: title) }
    }

    /// Removes the first row, waiting for the animation; surfaces an invalid update as an error.
    func removeFirstRow(update: () -> Void) async {
        do {
            try await tableNode.performBatchUpdates {
                update()
                tableNode.delete(rows: [IndexPath(row: 0, section: 0)], animation: .automatic)
            }
        } catch let error as InvalidBatchUpdateError {
            print("invalid update: \(error.message)")
        } catch {
            // Cancelled while waiting; the update still applies.
        }
    }
}

/// A table row: a cell node subclass with a disclosure indicator.
final class SettingsRowNode: CellNode {
    nonisolated let title: String

    nonisolated init(title: String) {
        self.title = title
        super.init()
        accessoryType = .disclosureIndicator
    }

    nonisolated override func size(fitting: CGSize) -> CGSize {
        CGSize(width: fitting.width, height: 44)
    }
}

/// An onboarding pager.
final class OnboardingViewController: UIViewController, PagerDataSource {
    private let pagerNode = PagerNode()
    private let pages: [Photo] = (0..<3).map { Photo(id: $0, title: "Page \($0)", aspectRatio: 1) }

    init() {
        super.init(nibName: nil, bundle: nil)
        pagerNode.pagerDataSource = self
        pagerNode.onDidEndDecelerating = { [weak self] _ in
            guard let self else { return }
            print("page \(pagerNode.currentPageIndex)")
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(pagerNode.view)
    }

    func pageCount(pager: PagerNode) -> Int {
        pages.count
    }

    func cellFactory(pager: PagerNode, index: Int) -> CellFactory? {
        let page = pages[index]
        return { PhotoCellNode(photo: page) }
    }

    func showNext() {
        pagerNode.scrollTo(page: min(pagerNode.currentPageIndex + 1, pages.count - 1), animated: true)
    }
}

/// Builds a cell node in a background task and hands it to main, as a prefetching layer might.
func prebuildCell(for photo: Photo) async -> CellNode {
    await Task.detached { PhotoCellNode(photo: photo) }.value
}
