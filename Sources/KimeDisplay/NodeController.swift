import KimeCore
import UIKit

/// Type-erased face of `NodeController` stored by `Node`.
package protocol AnyNodeController: AnyObject, Sendable {}

/// Owns a node and receives its interface-state callbacks.
@MainActor open class NodeController<ManagedNode: Node>: Locking, AnyNodeController, InterfaceStateObserver {
    nonisolated private let storage = NodeControllerStorage<ManagedNode>()

    nonisolated public init() {}

    /// The node, created by `loadNode()` on first access. Any task.
    nonisolated public var node: ManagedNode {
        get {
            withLock {
                if let node = storage.currentNode {
                    return node
                }
                let node = loadNode()
                setNodeLocked(node)
                return node
            }
        }
        set { withLock { setNodeLocked(newValue) } }
    }

    /// Whether the node has been created and is still alive.
    nonisolated public var isLoaded: Bool {
        withLock { storage.currentNode != nil }
    }

    /// Creates the controller's node; override when managing a `Node` subclass.
    nonisolated open func loadNode() -> ManagedNode {
        guard let node = Node() as? ManagedNode else {
            preconditionFailure("NodeController<\(ManagedNode.self)> must override loadNode()")
        }
        return node
    }

    /// If true, the node retains the controller and the controller holds the node weakly.
    nonisolated public var invertsStrongReference: Bool {
        get { withLock { storage.invertsStrongReference } }
        set {
            withLock {
                guard storage.invertsStrongReference != newValue else { return }
                let node = storage.currentNode
                storage.invertsStrongReference = newValue
                setupReferences(with: node)
            }
        }
    }

    nonisolated private func setNodeLocked(_ node: ManagedNode) {
        guard node !== storage.currentNode else { return }
        setupReferences(with: node)
        node.addInterfaceStateObserverFromAnyThread(self)
    }

    nonisolated private func setupReferences(with node: ManagedNode?) {
        if storage.invertsStrongReference {
            storage.weakNode = node
            storage.strongNode = nil
        } else {
            storage.strongNode = node
            storage.weakNode = nil
        }
        node?.setNodeController(self, strongly: storage.invertsStrongReference)
    }

    // MARK: InterfaceStateObserver

    open func interfaceStateDidChange(newState: InterfaceState, oldState: InterfaceState) {}
    open func didEnterVisible() {}
    open func didExitVisible() {}
    open func didEnterDisplay() {}
    open func didExitDisplay() {}
    open func didEnterPreload() {}
    open func didExitPreload() {}
    open func nodeDidLayout() {}
    open func nodeDidLoad() {}
    open func hierarchyDisplayDidFinish() {}
    open func didEnterHierarchy() {}
    open func didExitHierarchy() {}

    // MARK: Locking

    @available(*, noasync, message: "use withLock from async code") nonisolated package func lock() {
        storage.lock.lock()
    }

    @available(*, noasync, message: "use withLock from async code") nonisolated package func unlock() {
        storage.lock.unlock()
    }

    @available(*, noasync, message: "use withLock from async code") nonisolated package func tryLock() -> Bool {
        storage.lock.tryLock()
    }

    nonisolated package func withLock<R, E: Error>(_ body: () throws(E) -> R) throws(E) -> R {
        try storage.lock.withLock(body)
    }
}

/// Lock-guarded mutable state of a `NodeController` (owned by one controller, never handed out).
final class NodeControllerStorage<ManagedNode: Node>: @unchecked Sendable {
    let lock = RecursiveUnfairLock()
    var strongNode: ManagedNode?
    weak var weakNode: ManagedNode?
    var invertsStrongReference = false

    var currentNode: ManagedNode? {
        invertsStrongReference ? weakNode : strongNode
    }
}

package extension Node {
    /// Attaches a controller (strongly if `strongly`, else weakly).
    nonisolated func setNodeController(_ controller: (any AnyNodeController)?, strongly: Bool) {
        withLock {
            if strongly {
                storage._strongNodeController = controller
                storage._weakNodeController = nil
            } else {
                storage._weakNodeController = controller
                storage._strongNodeController = nil
            }
        }
    }

    /// The attached controller.
    nonisolated var nodeController: (any AnyNodeController)? {
        withLock { storage._weakNodeController ?? storage._strongNodeController }
    }

    internal nonisolated func addInterfaceStateObserverFromAnyThread(
        _ observer: any InterfaceStateObserver & Sendable
    ) {
        withLock {
            hasHadInterfaceStateObserversFlag.store(true, ordering: .relaxed)
            storage._flags.hasHadInterfaceStateObservers = true
            storage._interfaceStateObservers.removeAll { $0.observer == nil }
            if !storage._interfaceStateObservers.contains(where: { $0.observer === observer }) {
                storage._interfaceStateObservers.append(WeakInterfaceStateObserver(observer))
            }
        }
    }
}
