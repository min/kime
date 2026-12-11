import Kime
import UIKit

// Typical client use of the modern API layer: cell nodes laid out with the layout builder (built
// and measured off the main actor), a main-actor view controller feeding a collection node through
// a diffable data source with snapshots from an actor, a table node fed the same way, and the
// convenience initialisers. Compiles under Swift 6 with no unsafe annotations and no
// pre-concurrency imports.

/// An immutable feed item; the data source works with its identifier.
struct FeedPost: Sendable, Hashable, Identifiable {
    let id: Int
    let author: String
    let text: String
    let likes: Int
}

/// The feed's sections.
enum FeedSection: Hashable, Sendable {
    case pinned
    case recent
}

/// Owns the posts; an actor, as a network or database layer would be.
actor FeedStore {
    private var posts: [Int: FeedPost] = [:]
    private var order: [Int] = []

    func refresh() -> [FeedPost] {
        let fresh = (0..<20).map { FeedPost(id: $0, author: "Author \($0)", text: "Post \($0)", likes: $0 * 3) }
        for post in fresh {
            posts[post.id] = post
        }
        order = fresh.map(\.id)
        return fresh
    }

    func like(_ id: Int) -> FeedPost? {
        guard let post = posts[id] else { return nil }
        let liked = FeedPost(id: id, author: post.author, text: post.text, likes: post.likes + 1)
        posts[id] = liked
        return liked
    }

    /// The snapshot for the current posts: built off the main actor.
    func snapshot() -> ListSnapshot<FeedSection, Int> {
        var snapshot = ListSnapshot<FeedSection, Int>()
        snapshot.append(sections: [.pinned, .recent])
        snapshot.append(items: Array(order.prefix(1)), section: .pinned)
        snapshot.append(items: Array(order.dropFirst()), section: .recent)
        return snapshot
    }
}

/// A feed cell laid out with the builder through `HasLayoutBody`. Created and measured off the
/// main actor; the subnodes are `let`s, so the nonisolated `body` can read them.
final class ModernFeedCellNode: CellNode, HasLayoutBody {
    let avatar = ImageNode(image: nil)
    let author: TextNode
    let text: TextNode
    let likes: TextNode
    let like = ButtonNode(title: "Like")
    nonisolated let showsLikes: Bool

    nonisolated init(post: FeedPost) {
        author = TextNode(text: post.author, font: .preferredFont(forTextStyle: .headline), lineLimit: 1)
        text = TextNode(text: post.text, font: .preferredFont(forTextStyle: .body))
        likes = TextNode(
            text: "\(post.likes) likes",
            font: .preferredFont(forTextStyle: .caption1),
            color: .secondaryLabel
        )
        showsLikes = post.likes > 0
        super.init()
        nodeModel = post
        managesSubnodes = true
        avatar.style.preferredSize = CGSize(width: 44, height: 44)
    }

    nonisolated var body: LayoutBody {
        Row(alignment: .top, spacing: 12) {
            avatar
            Column(alignment: .leading, spacing: 4) {
                author.flex(shrink: 1)
                text
                Row(spacing: 8) {
                    if showsLikes {
                        likes
                    }
                    Space()
                    like
                }
                .alignSelf(alignment: .stretch)
            }
            .flex(grow: 1)
            .flex(shrink: 1)
        }
        .padding(edges: .horizontal, length: 16)
        .padding(edges: .vertical, length: 10)
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        bodyContainer
    }

    /// A reconfigured post with the same author keeps this node (see `nodeModelProvider`).
    nonisolated override func canUpdate(nodeModel: any Sendable) -> Bool {
        guard let post = nodeModel as? FeedPost else { return false }
        likes.set(text: "\(post.likes) likes", font: .preferredFont(forTextStyle: .caption1), color: .secondaryLabel)
        return true
    }
}

/// A header laid out by annotating the override itself, reading the constrained size.
final class ModernHeaderCellNode: CellNode {
    let title = TextNode(text: "Feed", font: .preferredFont(forTextStyle: .title1))
    let subtitle = TextNode(text: "Today", color: .secondaryLabel)

    nonisolated override init() {
        super.init()
        managesSubnodes = true
    }

    @LayoutBuilder nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        if sizeRange.max.width > 600 {
            Row(alignment: .lastBaseline, spacing: 12) { title; subtitle }.padding(length: 16)
        } else {
            Column(alignment: .leading, spacing: 2) { title; subtitle }.padding(length: 16)
        }
    }
}

/// A main-actor screen: a collection node fed by a diffable data source.
final class ModernFeedViewController: NodeViewController<CollectionNode> {
    private let store = FeedStore()
    private var posts: [Int: FeedPost] = [:]
    private var dataSource: CollectionDiffableDataSource<FeedSection, Int>!

    init() {
        super.init(node: CollectionNode(layout: UICollectionViewFlowLayout()))
        dataSource = CollectionDiffableDataSource(collectionNode: node) { [unowned self] _, _, id in
            // Main actor: look the post up; the returned factory builds the node off the main actor.
            let post = posts[id] ?? FeedPost(id: id, author: "", text: "", likes: 0)
            return { ModernFeedCellNode(post: post) }
        }
        dataSource.nodeModelProvider = { [unowned self] id in posts[id] }
        node.invalidUpdateHandler = { error in assertionFailure(error.message) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        Task { await reload() }
    }

    func reload() async {
        let fresh = await store.refresh()
        for post in fresh {
            posts[post.id] = post
        }
        await dataSource.apply(snapshot: store.snapshot(), animatingDifferences: false)
    }

    func like(_ id: Int) async {
        guard let liked = await store.like(id) else { return }
        posts[id] = liked
        var snapshot = dataSource.snapshot()
        snapshot.reconfigure(items: [id])
        await dataSource.apply(snapshot: snapshot)
    }

    func remove(_ id: Int) {
        var snapshot = dataSource.snapshot()
        snapshot.delete(items: [id])
        dataSource.apply(snapshot: snapshot, completion: nil)
    }

    func selectedPost(at indexPath: IndexPath) -> FeedPost? {
        dataSource.itemIdentifier(indexPath: indexPath).flatMap { posts[$0] }
    }
}

/// A table node fed by a diffable data source, from plain values.
@MainActor final class ModernSettingsList {
    let tableNode = TableNode(style: .grouped)
    private let dataSource: TableDiffableDataSource<String, String>

    init() {
        dataSource = TableDiffableDataSource(tableNode: tableNode) { _, _, title in
            { ModernSettingsRowNode(title: title) }
        }
    }

    func show(_ groups: [(String, [String])]) async throws {
        // Validating initialiser: data from outside the app may repeat identifiers.
        let snapshot = try ListSnapshot<String, String>(sections: groups.map { (section: $0.0, items: $0.1) })
        await dataSource.apply(snapshot: snapshot)
    }
}

/// A row laid out with `set(layoutProvider:)`, without overriding anything.
final class ModernSettingsRowNode: CellNode {
    nonisolated init(title: String) {
        super.init()
        let label = TextNode(text: title)
        let chevron = TextNode(text: "›", color: .tertiaryLabel)
        managesSubnodes = true
        set { _, _ in
            Row {
                label.flex(shrink: 1)
                Space(minLength: 8)
                chevron
            }
            .padding(edges: .all, length: 12)
        }
    }
}

/// A screen built from a layout closure and the convenience initialisers.
@MainActor
func makeWelcomeController(onContinue: @escaping @MainActor @Sendable () -> Void) -> NodeViewController<Node> {
    let title =
        TextNode(attributedText: AttributedText(string: "Welcome", font: .preferredFont(forTextStyle: .title1)) +
            " to Kime")
    let detail = TextNode(text: "Layouts are measured off the main thread.", alignment: .center)
    let button = ButtonNode(title: "Continue") { _ in onContinue() }
    return NodeViewController { _, sizeRange in
        Column(alignment: .center, spacing: 16) {
            title
            detail
            if sizeRange.max.height > 400 {
                Space(length: 24)
            }
            button
        }
        .padding(length: 24)
        .centered()
    }
}

/// A profile cell: a badged avatar (`Layers(alignment:)`) beside a grid of statistics with a fixed
/// label column, and a photo strip as a flat three-column grid.
final class ModernProfileCellNode: CellNode, HasLayoutBody {
    let avatar = ImageNode(image: nil)
    let badge = ImageNode(image: nil)
    let statLabels: [TextNode]
    let statValues: [TextNode]
    let photos: [ImageNode]

    nonisolated init(stats: [(String, String)], photoCount: Int) {
        statLabels = stats.map { TextNode(text: $0.0, color: .secondaryLabel) }
        statValues = stats.map { TextNode(text: $0.1, font: .preferredFont(forTextStyle: .headline)) }
        photos = (0..<photoCount).map { _ in ImageNode(image: nil) }
        super.init()
        managesSubnodes = true
        avatar.style.preferredSize = CGSize(width: 64, height: 64)
        badge.style.preferredSize = CGSize(width: 16, height: 16)
    }

    nonisolated var body: LayoutBody {
        Column(alignment: .stretch, spacing: 12) {
            Row(alignment: .top, spacing: 16) {
                Layers(alignment: .bottomTrailing) { avatar; badge }
                GridLayout(
                    columns: [.fixed(points: 72), .flexible()],
                    rowSpacing: 4,
                    columnSpacing: 8,
                    alignment: .leading
                ) {
                    for (label, value) in zip(statLabels, statValues) {
                        CellRow { label; value }
                    }
                }
                .flex(grow: 1)
                .flex(shrink: 1)
            }
            GridLayout(columnCount: 3, spacing: 2, alignment: .stretch) {
                for photo in photos {
                    photo.ratio(heightOverWidth: 1)
                }
            }
        }
        .padding(length: 16)
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        bodyContainer
    }
}

/// Builds a layout in a detached task: the builder and the specs are usable off the main actor.
func measureOffMain(_ nodes: [TextNode]) async -> CGSize {
    await Task.detached {
        let spec: any LayoutContainer = Column(spacing: 4) {
            for node in nodes {
                node
            }
        }
        return spec.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: 320, height: CGFloat.infinity))).size
    }.value
}
