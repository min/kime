import Kime
import Synchronization
import UIKit

// Typical client use of KimeControllers from app code: a node-backed view controller with a custom
// root node that lays out a header and a collection node, pushed in a `NodeNavigationController`
// inside a `NodeTabBarController`, so the collection's ranges shrink while the screen is covered
// or its tab is not selected. Also: a detail controller prepared off screen with the async API,
// a custom container adopting the visibility protocols, and the debug switches. Compiles under
// Swift 6 with no unsafe annotations and no pre-concurrency imports.

/// One message; cell factories capture these, so they are Sendable.
struct InboxMessage: Sendable, Hashable {
    let id: Int
    let subject: String
}

/// The message source; an actor, as a real store would be.
actor InboxStore {
    func messages() async -> [InboxMessage] {
        (0..<50).map { InboxMessage(id: $0, subject: "Message \($0)") }
    }
}

/// A cell for one message, built off the main actor inside a cell factory.
final class InboxMessageCellNode: CellNode {
    nonisolated let message: InboxMessage

    nonisolated init(message: InboxMessage) {
        self.message = message
        super.init()
        nodeModel = message
    }

    nonisolated override func size(fitting: CGSize) -> CGSize {
        CGSize(width: fitting.width, height: 56)
    }
}

/// The inbox screen's root node: a header above a collection node. Built on any task.
final class InboxNode: Node {
    let headerNode = Node()
    let collectionNode = CollectionNode()

    /// The header height is read by the nonisolated layout hook, so it lives behind a Mutex.
    private let header = Mutex<CGFloat>(44)

    nonisolated var headerHeight: CGFloat {
        get { header.withLock { $0 } }
        set {
            header.withLock { $0 = newValue }
            setNeedsLayout()
        }
    }

    nonisolated override init() {
        super.init()
        managesSubnodes = true
        relayoutsOnSafeAreaChange = true
        backgroundColor = .white
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        headerNode.style.height = Dimension(points: headerHeight)
        collectionNode.style.flexGrow = 1
        let stack = StackLayout.vertical()
        stack.children = [headerNode, collectionNode]
        let insets = safeAreaInsets
        return InsetLayout(
            insets: LayoutInsets(top: insets.top, left: insets.left, bottom: insets.bottom, right: insets.right),
            child: stack
        )
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        headerNode.backgroundColor = safeAreaInsets.top > 0 ? .lightGray : .white
    }
}

/// The inbox: a node view controller typed by its node, feeding the collection node.
final class InboxViewController: NodeViewController<InboxNode>, CollectionDataSource {
    private let store = InboxStore()
    private var messages: [InboxMessage] = []
    private var loadTask: Task<Void, Never>?

    init() {
        super.init(node: InboxNode())
        title = "Inbox"
        node.collectionNode.dataSource = self
        node.collectionNode.onSelectItem = { [weak self] indexPath in
            self?.showDetail(indexPath: indexPath)
        }
    }

    /// The list is a subnode, not the root node, so name it as the range-mode updater.
    override var rangeModeUpdaters: [any RangeModeUpdating] {
        [node.collectionNode]
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        loadTask = Task { [weak self] in
            guard let self else { return }
            let loaded = await store.messages()
            messages = loaded
            await node.collectionNode.reloadData()
        }
    }

    override func visibilityDepthDidChange() {
        super.visibilityDepthDidChange()
        // Range modes are handled by the superclass; cancel work the user cannot see.
        if visibilityDepth > 1 {
            loadTask?.cancel()
        }
    }

    // MARK: CollectionDataSource

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        messages.count
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        let message = messages[indexPath.item]
        return { InboxMessageCellNode(message: message) }
    }

    private func showDetail(indexPath: IndexPath) {
        let detail = MessageDetailViewController(message: messages[indexPath.item])
        let size = view.bounds.size
        Task {
            // Measure and display off screen first, then push without placeholders.
            try? await detail.prepareForPresentation(size: size)
            navigationController?.pushViewController(detail, animated: true)
        }
    }
}

/// A detail screen with a plain node and a scroll node.
final class MessageDetailViewController: NodeViewController<ScrollNode> {
    init(message: InboxMessage) {
        let scrollNode = ScrollNode()
        scrollNode.managesContentSize = true
        scrollNode.managesSubnodes = true
        let body = Node()
        body.style.preferredSize = CGSize(width: 320, height: 1200)
        scrollNode.layoutProvider = { _, _ in
            InsetLayout(insets: LayoutInsets(top: 16, left: 16, bottom: 16, right: 16), child: body)
        }
        super.init(node: scrollNode)
        title = message.subject
        overrideDisplayTraits = { traits in
            var display = TraitCollection(uiTraitCollection: traits)
            display.preferredContentSizeCategory = TraitCollection
                .ContentSizeCategory(rawValue: UIContentSizeCategory.large.rawValue)
            return display
        }
    }
}

/// A screen without nodes that still takes part in visibility depth.
final class SettingsTabViewController: VisibilityViewController {
    override func visibilityDepthDidChange() {
        super.visibilityDepthDidChange()
        view.backgroundColor = visibilityDepth == 0 ? .white : .lightGray
    }
}

/// A custom container (a split of two children) that manages its children's depth with the
/// protocol defaults: both children get the container's depth.
final class TwoPaneViewController: UIViewController, ManagesChildVisibilityDepth {
    var visibilityDepthState = VisibilityDepthState()

    init(primary: UIViewController, secondary: UIViewController) {
        super.init(nibName: nil, bundle: nil)
        for child in [primary, secondary] {
            addChild(child)
            view.addSubview(child.view)
            child.didMove(toParent: self)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) {
        fatalError("not used")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        visibilityViewWillAppear()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        visibilityViewDidDisappear()
    }

    override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        visibilityDidMoveToParent()
    }
}

/// Builds the app's root: tab bar → navigation → inbox, plus a settings tab.
@MainActor func makeInboxRootViewController(debug: Bool) -> UIViewController {
    DebugOverlays.showsRangeOverlay = debug
    DebugOverlays.showsHitTestOverlay = debug
    DebugOverlays.showsTips = debug
    DebugTipsController.shared.set(tipsEnabled: false, nodeType: InboxMessageCellNode.self)

    let inbox = NodeNavigationController(rootViewController: InboxViewController())
    inbox.tabBarItem = UITabBarItem(title: "Inbox", image: UIImage(systemName: "tray"), tag: 0)
    let settings = SettingsTabViewController()
    settings.tabBarItem = UITabBarItem(title: "Settings", image: UIImage(systemName: "gear"), tag: 1)

    let tabs = NodeTabBarController()
    tabs.setViewControllers([inbox, settings], animated: false)
    return tabs
}

/// Builds the inbox's root node in a background task and wraps it on main, as a prefetching
/// coordinator might.
func makeInboxNodeOffMain() async -> InboxNode {
    await Task.detached { InboxNode() }.value
}
