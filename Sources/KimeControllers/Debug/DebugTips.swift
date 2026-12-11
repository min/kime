import KimeCore
import KimeDisplay
import KimeLayout
import KimeNodes
import UIKit

/// The kinds of tip.
public enum DebugTipKind: Sendable, Hashable {
    /// The node and its subtree could be layer backed.
    case enableLayerBacking
}

/// A suggestion for one node.
public struct DebugTip: Sendable {
    public var kind: DebugTipKind
    public var node: Node
    public var text: String

    public init(kind: DebugTipKind, node: Node, text: String) {
        self.kind = kind
        self.node = node
        self.text = text
    }
}

/// Looks at a node's current situation and returns a tip for it, if any.
@MainActor public protocol DebugTipProvider {
    func tip(node: Node) -> DebugTip?
}

/// Suggests layer backing for a view-backed node whose whole subtree supports it.
public struct LayerBackingDebugTipProvider: DebugTipProvider {
    public static let message = "Enable layer backing to improve performance"

    public init() {}

    public func tip(node: Node) -> DebugTip? {
        guard !node.isLayerBacked,
              DisplayNodeExtras.findFirstNode(in: node, where: { !$0.supportsLayerBacking }) == nil else { return nil }
        return DebugTip(kind: .enableLayerBacking, node: node, text: Self.message)
    }
}

@MainActor package final class TipState {
    package weak var node: Node?
    package var tipNode: TipNode?

    package init(node: Node) {
        self.node = node
    }
}

/// Collects tips for visible nodes and shows them in a `TipsWindow`.
@MainActor public final class DebugTipsController {
    public static let shared = DebugTipsController()
    public var providers: [any DebugTipProvider] = [LayerBackingDebugTipProvider()]
    public var displayHandler: (@MainActor (Node, String) -> Void)?
    public private(set) var isRunning = false

    package private(set) weak var appVisibleWindow: UIWindow?
    package private(set) var tipWindow: TipsWindow?
    package private(set) var tipStates: [ObjectIdentifier: TipState] = [:]
    package private(set) var nodesThatAppearedDuringRunLoop: [Node] = []

    var disabledNodeTypes: Set<ObjectIdentifier> = []
    var previouslyVisibleNodes: Set<ObjectIdentifier> = []

    private var windowObserver: (any NSObjectProtocol)?
    private var runLoopObserver: CFRunLoopObserver?

    package init() {}

    /// Whether tips are shown for nodes of exactly `nodeType`. Default true.
    public func tipsEnabled(nodeType: Node.Type) -> Bool {
        !disabledNodeTypes.contains(ObjectIdentifier(nodeType))
    }

    /// Switches tips for nodes of exactly `nodeType` on or off.
    public func set(tipsEnabled: Bool, nodeType: Node.Type) {
        let key = ObjectIdentifier(nodeType)
        if tipsEnabled {
            disabledNodeTypes.remove(key)
        } else {
            disabledNodeTypes.insert(key)
        }
    }

    /// Observes windows becoming visible and installs the run-loop observer for tip updates.
    public func start() {
        guard !isRunning else { return }
        isRunning = true

        windowObserver = NotificationCenter.default.addObserver(
            forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let window = notification.object as? UIWindow
            MainActor.assumeIsolated {
                guard let self, let window else { return }
                self.windowDidBecomeVisible(window)
            }
        }

        let observer = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, 0
        ) { [weak self] _, _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.collectVisibleNodes()
                self.runLoopDidTick()
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        runLoopObserver = observer

        if let keyWindow = RangeDebugOverlayView.keyWindow {
            windowDidBecomeVisible(keyWindow)
        }
    }

    /// Stops observing, hides and drops the tips window and clears all state.
    public func stop() {
        guard isRunning else { return }
        isRunning = false
        if let windowObserver {
            NotificationCenter.default.removeObserver(windowObserver)
        }
        windowObserver = nil
        if let runLoopObserver {
            CFRunLoopObserverInvalidate(runLoopObserver)
        }
        runLoopObserver = nil
        tipWindow?.isHidden = true
        tipWindow = nil
        appVisibleWindow = nil
        tipStates.removeAll()
        nodesThatAppearedDuringRunLoop.removeAll()
        previouslyVisibleNodes.removeAll()
    }

    /// Shows `tip` for `node` through `displayHandler`, or logs it with the node's `ancestryDescription`.
    public func show(tip: String, node: Node) {
        if let displayHandler {
            displayHandler(node, tip)
        } else {
            print("\(tip). Node ancestry: \(node.ancestryDescription)")
        }
    }

    package func nodeDidAppear(_ node: Node) {
        guard tipsEnabled(nodeType: type(of: node)),
              let appVisibleWindow, node.isLoaded, Self.window(of: node.layer) === appVisibleWindow else { return }
        nodesThatAppearedDuringRunLoop.append(node)
    }

    private static func window(of layer: CALayer) -> UIWindow? {
        var current: CALayer? = layer
        while let candidate = current {
            if let view = candidate.delegate as? UIView {
                return (view as? UIWindow) ?? view.window
            }
            current = candidate.superlayer
        }
        return nil
    }

    package func windowDidBecomeVisible(_ window: UIWindow) {
        guard window !== appVisibleWindow, window.windowLevel == .normal, !window.bounds.isEmpty else { return }
        appVisibleWindow = window

        if tipWindow == nil, let scene = window.windowScene {
            let tipWindow = TipsWindow(windowScene: scene)
            tipWindow.frame = window.bounds
            tipWindow.isHidden = false
            self.tipWindow = tipWindow
        }

        tipWindow?.mainWindow = window
        tipStates.removeAll()
        previouslyVisibleNodes.removeAll()
    }

    package func collectVisibleNodes() {
        guard let appVisibleWindow else { return }
        var visibleNow: Set<ObjectIdentifier> = []
        for node in DisplayNodeExtras.collectDisplayNodes(in: appVisibleWindow) where node.isVisible {
            let id = ObjectIdentifier(node)
            visibleNow.insert(id)
            if !previouslyVisibleNodes.contains(id) {
                nodeDidAppear(node)
            }
        }
        previouslyVisibleNodes = visibleNow
    }

    package func runLoopDidTick() {
        let nodes = nodesThatAppearedDuringRunLoop
        nodesThatAppearedDuringRunLoop.removeAll()
        tipStates = tipStates.filter { _, state in state.node?.isVisible ?? false }

        for node in nodes {
            let key = ObjectIdentifier(node)
            var tipState = tipStates[key]
            if tipState?.tipNode != nil {
                continue
            }

            for provider in providers {
                guard let tip = provider.tip(node: node) else { continue }
                let state = tipState ?? {
                    let created = TipState(node: node)
                    tipStates[key] = created
                    return created
                }()
                tipState = state
                state.tipNode = TipNode(tip: tip)
            }
        }
        tipWindow?.tipStates = tipStates
        tipWindow?.setNeedsLayout()
    }
}

package final class TipNode: ControlNode {
    nonisolated package let tip: DebugTip

    nonisolated package init(tip: DebugTip) {
        self.tip = tip
        super.init()
        backgroundColor = UIColor(red: 0, green: 0.7, blue: 0.2, alpha: 0.3)
        add(events: .touchUpInside) { sender, _ in
            guard let tipNode = sender as? TipNode else { return }
            DebugTipsController.shared.show(tip: tipNode.tip.text, node: tipNode.tip.node)
        }
    }
}

@MainActor package final class TipsWindow: UIWindow {
    package let rootNode = Node()

    package weak var mainWindow: UIWindow? {
        didSet {
            for subnode in rootNode.subnodes {
                subnode.removeFromSupernode()
            }
        }
    }

    package var tipStates: [ObjectIdentifier: TipState] = [:]

    package override init(windowScene: UIWindowScene) {
        super.init(windowScene: windowScene)
        let placeholder = UIViewController()
        rootViewController = placeholder
        placeholder.view.isHidden = true
        add(subnode: rootNode)
        windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        isOpaque = false
    }

    @available(*, unavailable) package required init?(coder: NSCoder) {
        fatalError("not used")
    }

    package override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let result = super.hitTest(point, with: event)
        return (result === rootNode.view || result === self || result === rootViewController?.view) ? nil : result
    }

    package override func layoutSubviews() {
        super.layoutSubviews()
        rootNode.frame = bounds
        mainWindow?.layoutIfNeeded()

        var staleNodes = Dictionary(uniqueKeysWithValues: rootNode.subnodes.map { (ObjectIdentifier($0), $0) })
        if let mainWindow {
            for state in tipStates.values {
                guard let node = state.node, let tipNode = state.tipNode, node.isLoaded else { continue }
                staleNodes[ObjectIdentifier(tipNode)] = nil
                let inMainWindow = node.layer.convert(node.bounds, to: mainWindow.layer)
                tipNode.frame = convert(inMainWindow, from: mainWindow)
                if tipNode.supernode !== rootNode {
                    rootNode.add(subnode: tipNode)
                }
            }
        }
        for tipNode in staleNodes.values {
            tipNode.removeFromSupernode()
        }
    }
}
