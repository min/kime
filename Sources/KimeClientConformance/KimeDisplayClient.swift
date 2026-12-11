import Kime
import Synchronization
import UIKit

// Typical client use of KimeDisplay from app code: a node subclass with a layout and custom
// drawing, a tree built off the main actor and shown by a view controller, an actor that owns and
// measures nodes, and the async API. Compiles under Swift 6 with no unsafe annotations and no
// pre-concurrency imports.

/// A badge: a coloured, rounded pill drawn by a display function, with a title node inside.
final class BadgeNode: Node {
    /// What drawing needs, captured from the node before each display pass.
    struct DrawParameters: Sendable {
        var fillColor: UIColor
        var cornerRadius: CGFloat
    }

    let titleNode = Node()

    /// State read by the nonisolated hooks lives behind a Mutex.
    private let fill = Mutex(UIColor.systemBlue)

    nonisolated var fillColor: UIColor {
        get { fill.withLock { $0 } }
        set {
            fill.withLock { $0 = newValue }
            setNeedsDisplay()
        }
    }

    /// Main-actor state: only touched from didLoad and the other main-actor hooks.
    private var tapRecognizer: UITapGestureRecognizer?

    nonisolated init(fillColor: UIColor) {
        super.init()
        fill.withLock { $0 = fillColor }
        managesSubnodes = true
        titleNode.style.preferredSize = CGSize(width: 60, height: 20)
        isOpaque = false
    }

    override class var displayFunction: DisplayFunction? {
        .draw { context in
            guard let parameters = context.parameters as? DrawParameters else { return }
            let path = UIBezierPath(roundedRect: context.bounds, cornerRadius: parameters.cornerRadius)
            context.cgContext.addPath(path.cgPath)
            context.cgContext.setFillColor(parameters.fillColor.cgColor)
            context.cgContext.fillPath()
        }
    }

    override func drawParameters() -> (any Sendable)? {
        DrawParameters(fillColor: fillColor, cornerRadius: 10)
    }

    override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        InsetLayout(insets: LayoutInsets(top: 4, left: 8, bottom: 4, right: 8), child: titleNode)
    }

    override func didLoad() {
        super.didLoad()
        let recognizer = UITapGestureRecognizer()
        view.addGestureRecognizer(recognizer)
        tapRecognizer = recognizer
    }
}

/// A row that composes two badges with a layout provider instead of a subclass override.
func makeRow(titles: [String]) -> Node {
    let row = Node()
    let badges = titles.map { _ in BadgeNode(fillColor: .systemGreen) }
    row.managesSubnodes = true
    row.layoutProvider = { _, _ in
        StackLayout(direction: .horizontal, spacing: 8, children: badges)
    }
    return row
}

/// A view controller that receives a node tree built in a detached task.
@MainActor final class BadgeListViewController: UIViewController {
    private var rootNode: Node?

    func show(titles: [String]) async {
        // Build and measure the tree off the main actor; nodes are Sendable.
        let width = view.bounds.width
        let root = await Task.detached(priority: .userInitiated) {
            let node = makeRow(titles: titles)
            _ = node.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: width, height: .infinity)))
            return node
        }.value

        rootNode?.view.removeFromSuperview()
        rootNode = root
        view.addSubview(root.view)
        root.frame = CGRect(origin: .zero, size: root.measuredSize)

        // Wait for the asynchronous display of the whole tree; cancelling this task cancels it.
        try? await root.ensureDisplay()
    }

    func toggleLayout(badge: BadgeNode) async {
        badge.fillColor = .systemRed
        let completed = await badge.transitionLayout(animated: true)
        if !completed {
            badge.fillColor = .systemBlue
        }
    }
}

/// An actor that owns nodes and measures them for a feed, never touching the main actor.
actor BadgeMeasurer {
    private var nodes: [String: BadgeNode] = [:]

    func height(for title: String, width: CGFloat) -> CGFloat {
        let node = nodes[title] ?? BadgeNode(fillColor: .systemOrange)
        nodes[title] = node
        node.debugName = title
        let layout = node.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: width, height: .infinity)))
        return layout.size.height
    }

    func asyncHeight(for title: String, width: CGFloat) async -> CGFloat {
        let node = nodes[title] ?? BadgeNode(fillColor: .systemPink)
        nodes[title] = node
        let layout = await node.measureAsync(
            sizeRange: SizeRange(min: .zero, max: CGSize(width: width, height: .infinity))
        )
        return layout.size.height
    }

    func hand(_ title: String) -> BadgeNode? {
        nodes.removeValue(forKey: title)
    }
}

/// The async loading API: wait for a node's view to exist, or register a main-actor callback.
func configureWhenLoaded(_ node: Node) async throws {
    node.whenLoaded { loaded in
        loaded.view.accessibilityIdentifier = "badge"
    }
    try await node.waitUntilLoaded()
    await MainActor.run {
        node.view.backgroundColor = .clear
    }
}

/// A node controller that owns its node and reacts to visibility.
final class BadgeController: NodeController<BadgeNode> {
    override func loadNode() -> BadgeNode {
        BadgeNode(fillColor: .systemTeal)
    }

    override func didEnterVisible() {
        super.didEnterVisible()
        node.fillColor = .systemYellow
    }
}
