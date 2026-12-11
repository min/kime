@testable import KimeControllers
import KimeDisplay
import KimeUITestSupport
import Testing
import UIKit

// New suite: the tips system (upstream ASTip*, ASLayerBackingTipProvider, AsyncDisplayKit+Tips had no
// tests). Expectations follow upstream's implementation. Each test uses its own `DebugTipsController`
// (the initializer is package) so the shared one is not touched. Test windows have no scene, so
// the tips window itself is not created here.

@Suite("TipsTests")
@MainActor struct TipsTests {
    // MARK: LayerBackingDebugTipProvider

    // new: a view-backed node whose subtree supports layer backing gets the layer-backing tip
    @Test func layerBackingTipForViewBackedNode() throws {
        let node = Node()
        node.add(subnode: Node())
        let tip = try #require(LayerBackingDebugTipProvider().tip(node: node))
        #expect(tip.kind == .enableLayerBacking)
        #expect(tip.node === node)
        #expect(tip.text == LayerBackingDebugTipProvider.message)
        #expect(LayerBackingDebugTipProvider.message == "Enable layer backing to improve performance")
    }

    // new: no tip for a node that is already layer backed
    @Test func noLayerBackingTipWhenLayerBacked() {
        let node = Node()
        node.isLayerBacked = true
        #expect(LayerBackingDebugTipProvider().tip(node: node) == nil)
    }

    // new: no tip when the node or a descendant does not support layer backing
    @Test func noLayerBackingTipWhenSubtreeCannotBeLayerBacked() {
        let parent = Node()
        parent.add(subnode: ViewOnlyNode())
        #expect(LayerBackingDebugTipProvider().tip(node: parent) == nil)
        #expect(LayerBackingDebugTipProvider().tip(node: ViewOnlyNode()) == nil)
    }

    // MARK: Per-type switch and display

    // new: tips are enabled per exact node type, default true
    @Test func perTypeSwitch() {
        let controller = DebugTipsController()
        #expect(controller.tipsEnabled(nodeType: Node.self))
        controller.set(tipsEnabled: false, nodeType: ViewOnlyNode.self)
        #expect(!controller.tipsEnabled(nodeType: ViewOnlyNode.self))
        #expect(controller.tipsEnabled(nodeType: Node.self))
        controller.set(tipsEnabled: true, nodeType: ViewOnlyNode.self)
        #expect(controller.tipsEnabled(nodeType: ViewOnlyNode.self))
    }

    // new: show(tip:node:) goes to the display handler (upstream tipDisplayBlock); without one it only logs
    @Test func showTipUsesDisplayHandler() {
        let controller = DebugTipsController()
        let node = Node()
        controller.show(tip: "no handler", node: node)

        var shown: [(Node, String)] = []
        controller.displayHandler = { shown.append(($0, $1)) }
        controller.show(tip: "hello", node: node)
        #expect(shown.count == 1)
        #expect(shown.first?.0 === node)
        #expect(shown.first?.1 == "hello")
    }

    // MARK: Controller

    // new: only new, normal-level, non-empty windows are watched; watching a new one clears tip states
    @Test func watchedWindowSelection() async {
        let controller = DebugTipsController()
        let alertWindow = makeTestWindow()
        alertWindow.windowLevel = .alert
        controller.windowDidBecomeVisible(alertWindow)
        #expect(controller.appVisibleWindow == nil)

        let emptyWindow = makeTestWindow(frame: .zero)
        controller.windowDidBecomeVisible(emptyWindow)
        #expect(controller.appVisibleWindow == nil)

        let (window, node) = await hostedVisibleNode()
        defer { window.isHidden = true }
        controller.windowDidBecomeVisible(window)
        #expect(controller.appVisibleWindow === window)
        controller.nodeDidAppear(node)
        controller.runLoopDidTick()
        #expect(!controller.tipStates.isEmpty)

        let otherWindow = makeTestWindow()
        controller.windowDidBecomeVisible(otherWindow)
        #expect(controller.appVisibleWindow === otherWindow)
        #expect(controller.tipStates.isEmpty)
    }

    // new: appeared nodes are ignored outside the watched window or when their type is disabled
    @Test func nodeDidAppearFilters() async {
        let controller = DebugTipsController()
        let (window, node) = await hostedVisibleNode()
        defer { window.isHidden = true }
        controller.windowDidBecomeVisible(window)

        controller.nodeDidAppear(Node())
        #expect(controller.nodesThatAppearedDuringRunLoop.isEmpty)

        controller.set(tipsEnabled: false, nodeType: Node.self)
        controller.nodeDidAppear(node)
        #expect(controller.nodesThatAppearedDuringRunLoop.isEmpty)

        controller.set(tipsEnabled: true, nodeType: Node.self)
        controller.nodeDidAppear(node)
        #expect(controller.nodesThatAppearedDuringRunLoop.count == 1)
    }

    // new: a tick turns appeared nodes into tip states and drops states of nodes that are no longer visible
    @Test func runLoopTickCreatesAndDropsTipStates() async throws {
        let controller = DebugTipsController()
        let (window, node) = await hostedVisibleNode()
        controller.windowDidBecomeVisible(window)
        controller.nodeDidAppear(node)

        controller.runLoopDidTick()
        #expect(controller.nodesThatAppearedDuringRunLoop.isEmpty)
        let state = try #require(controller.tipStates[ObjectIdentifier(node)])
        #expect(state.node === node)
        #expect(state.tipNode?.tip.kind == .enableLayerBacking)

        tearDown(window)
        await waitForCATransactionQueue()
        controller.runLoopDidTick()
        #expect(controller.tipStates[ObjectIdentifier(node)] == nil)
    }

    // new: with several providers the last tip wins (upstream overwrote tipNode per provider)
    @Test func lastProviderWins() async {
        let controller = DebugTipsController()
        controller.providers = [LayerBackingDebugTipProvider(), FixedTipProvider(text: "second")]
        let (window, node) = await hostedVisibleNode()
        defer { tearDown(window) }
        controller.windowDidBecomeVisible(window)
        controller.nodeDidAppear(node)
        controller.runLoopDidTick()
        #expect(controller.tipStates[ObjectIdentifier(node)]?.tipNode?.tip.text == "second")
    }

    // new: a node that already has a tip is skipped, and later nodes are still processed
    @Test func nodeWithTipIsSkippedAndOthersContinue() async {
        let controller = DebugTipsController()
        let (window, first) = await hostedVisibleNode()
        defer { tearDown(window) }
        let second = Node()
        first.add(subnode: second)
        second.frame = CGRect(x: 0, y: 0, width: 10, height: 10)
        await waitForCATransactionQueue()
        controller.windowDidBecomeVisible(window)
        controller.nodeDidAppear(first)
        controller.runLoopDidTick()
        let firstTipNode = controller.tipStates[ObjectIdentifier(first)]?.tipNode

        controller.nodeDidAppear(first)
        controller.nodeDidAppear(second)
        controller.runLoopDidTick()
        #expect(controller.tipStates[ObjectIdentifier(first)]?.tipNode === firstTipNode)
        #expect(controller.tipStates[ObjectIdentifier(second)]?.tipNode != nil)
    }

    // new: collectVisibleNodes finds the visible nodes of the watched window's view tree
    @Test func collectVisibleNodesScansWatchedWindow() async {
        let controller = DebugTipsController()
        let (window, node) = await hostedVisibleNode()
        defer { tearDown(window) }
        controller.windowDidBecomeVisible(window)
        controller.collectVisibleNodes()
        #expect(controller.nodesThatAppearedDuringRunLoop.contains { $0 === node })
    }

    // new: the tip node is translucent green and carries its tip
    @Test func tipNodeAppearance() {
        let tip = DebugTip(kind: .enableLayerBacking, node: Node(), text: "t")
        let tipNode = TipNode(tip: tip)
        #expect(tipNode.tip.text == "t")
        #expect(tipNode.backgroundColor == UIColor(red: 0, green: 0.7, blue: 0.2, alpha: 0.3))
    }

    /// A visible view-backed node hosted by a node view controller in a key test window.
    private func hostedVisibleNode() async -> (UIWindow, Node) {
        let node = Node()
        let window = host(NodeViewController(node: node))
        await waitForCATransactionQueue()
        return (window, node)
    }
}

/// A node that cannot be layer backed.
private final class ViewOnlyNode: Node {
    nonisolated override var supportsLayerBacking: Bool {
        false
    }
}

/// A provider that always returns the same tip.
private struct FixedTipProvider: DebugTipProvider {
    let text: String

    func tip(node: Node) -> DebugTip? {
        DebugTip(kind: .enableLayerBacking, node: node, text: text)
    }
}
