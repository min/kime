@testable import KimeDisplay
import KimeUITestSupport
import Testing
import UIKit

// New tests for ASNodeController+Beta (upstream has no test file for it).
//
// Group: A (accessibility and extras).

/// Counts `loadNode()` calls.
private final class CountingNodeController: NodeController<Node> {
    nonisolated let loadCount = Counter()

    override func loadNode() -> Node {
        _ = loadCount.increment()
        return Node()
    }
}

/// Records the interface-state callbacks it receives from its node.
private final class RecordingNodeController: NodeController<Node> {
    let calls = CallRecorder<String>()

    override func nodeDidLoad() {
        super.nodeDidLoad()
        calls.append("nodeDidLoad")
    }

    override func didEnterHierarchy() {
        super.didEnterHierarchy()
        calls.append("didEnterHierarchy")
    }

    override func didExitHierarchy() {
        super.didExitHierarchy()
        calls.append("didExitHierarchy")
    }

    override func didEnterPreload() {
        super.didEnterPreload()
        calls.append("didEnterPreload")
    }

    override func didEnterDisplay() {
        super.didEnterDisplay()
        calls.append("didEnterDisplay")
    }

    override func didEnterVisible() {
        super.didEnterVisible()
        calls.append("didEnterVisible")
    }

    override func didExitVisible() {
        super.didExitVisible()
        calls.append("didExitVisible")
    }

    override func interfaceStateDidChange(newState: InterfaceState, oldState: InterfaceState) {
        super.interfaceStateDidChange(newState: newState, oldState: oldState)
        calls.append("interfaceStateDidChange")
    }
}

@Suite @MainActor struct NodeControllerTests {
    // new: the node is created by loadNode() on first access, exactly once
    @Test func nodeIsLoadedLazilyOnce() {
        let controller = CountingNodeController()
        #expect(!controller.isLoaded)
        #expect(controller.loadCount.count == 0)

        let node = controller.node
        #expect(controller.isLoaded)
        #expect(controller.loadCount.count == 1)

        #expect(controller.node === node)
        #expect(controller.loadCount.count == 1)
    }

    // new: concurrent first accesses from several tasks create one node
    @Test func nodeIsLoadedOnceUnderConcurrentAccess() async {
        let controller = CountingNodeController()
        let identifiers = await withTaskGroup(of: ObjectIdentifier.self) { group in
            for _ in 0..<8 {
                group.addTask { ObjectIdentifier(controller.node) }
            }
            var result = Set<ObjectIdentifier>()
            for await identifier in group {
                result.insert(identifier)
            }
            return result
        }
        #expect(identifiers.count == 1)
        #expect(controller.loadCount.count == 1)
    }

    // new: the default loadNode() creates a plain node
    @Test func defaultLoadNodeCreatesNode() {
        let controller = NodeController<Node>()
        let node = controller.node
        #expect(type(of: node) == Node.self)
        #expect(controller.node === node)
    }

    // new: by default the controller retains its node and the node holds the controller weakly
    @Test func controllerRetainsNodeByDefault() throws {
        var controller: CountingNodeController? = CountingNodeController()
        #expect(controller?.invertsStrongReference == false)

        weak let weakNode = controller?.node
        let node = try #require(weakNode, "the controller should retain its node")
        #expect(node.nodeController === controller)

        weak let weakController = controller
        controller = nil
        #expect(weakController == nil, "the node should not retain its controller")
        #expect(node.nodeController == nil)
    }

    // new: invertsStrongReference makes the node retain the controller and the controller
    // hold the node weakly, also when flipped after the node was loaded
    @Test func invertedStrongReferenceFlipsOwnership() {
        var controller: CountingNodeController? = CountingNodeController()
        var node: Node? = controller?.node
        controller?.invertsStrongReference = true
        #expect(controller?.invertsStrongReference == true)

        weak let weakController = controller
        controller = nil
        #expect(weakController != nil, "the node should retain its controller")
        #expect(node?.nodeController === weakController)
        #expect(weakController?.node === node)

        weak let weakNode = node
        node = nil
        #expect(weakNode == nil, "the controller should not retain its node")
        #expect(weakController == nil)
    }

    // new: the node's interface-state callbacks are forwarded to its controller
    @Test func interfaceStateCallbacksAreForwarded() {
        let controller = RecordingNodeController()
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 568))
        defer { window.isHidden = true }

        controller.node.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        window.add(subnode: controller.node)
        window.makeKeyAndVisible()

        #expect(runRunLoop(until: { controller.calls.values.contains("didEnterVisible") }))
        let entered = controller.calls.values
        #expect(entered.contains("nodeDidLoad"))
        #expect(entered.contains("didEnterHierarchy"))
        #expect(entered.contains("didEnterPreload"))
        #expect(entered.contains("didEnterDisplay"))
        #expect(entered.contains("interfaceStateDidChange"))

        controller.node.removeFromSupernode()
        #expect(runRunLoop(until: { controller.calls.values.contains("didExitVisible") }))
        #expect(controller.calls.values.contains("didExitHierarchy"))
    }
}
