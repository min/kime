import Darwin
import Foundation
@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// Group: Kernel. New tests: concurrent use of one node tree from many tasks while the main actor
// loads and reads it, nodes built off main, and main-thread release of a node's view.

/// Serialises off-main hierarchy mutation against the main actor loading the root: hierarchy
/// mutation is allowed on any thread before load, and on main only after load.
///
/// A worker announces itself in `inFlight`, then checks `loadRequested`; the main actor sets
/// `loadRequested`, then waits for `inFlight` to drain before loading. With sequentially
/// consistent ordering either the worker sees the request (and hops to main) or the main actor
/// sees the worker (and waits).
private final class StressLoadGate: Sendable {
    let loadRequested = Atomic<Bool>(false)
    let inFlight = Atomic<Int>(0)

    func mutate(_ body: @escaping @Sendable () -> Void) async {
        inFlight.add(1, ordering: .sequentiallyConsistent)
        if loadRequested.load(ordering: .sequentiallyConsistent) {
            inFlight.subtract(1, ordering: .sequentiallyConsistent)
            await MainActor.run { body() }
        } else {
            body()
            inFlight.subtract(1, ordering: .sequentiallyConsistent)
        }
    }

    @MainActor func requestLoad() async {
        loadRequested.store(true, ordering: .sequentiallyConsistent)
        while inFlight.load(ordering: .sequentiallyConsistent) > 0 {
            await Task.yield()
        }
    }
}

/// A view that records whether it was deinitialised on the main thread.
private final class StressThreadRecordingView: NodeView {
    let deinitOnMain: CallRecorder<Bool>

    init(deinitOnMain: CallRecorder<Bool>) {
        self.deinitOnMain = deinitOnMain
        super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) {
        fatalError("not supported")
    }

    deinit {
        deinitOnMain.append(pthread_main_np() != 0)
    }
}

/// Holds a node so its last reference can be dropped on a chosen thread.
private final class StressNodeBox: Sendable {
    private let storage = Mutex<Node?>(nil)
    func set(_ node: Node?) {
        storage.withLock { $0 = node }
    }

    func clear() {
        storage.withLock { $0 = nil }
    }
}

@Suite struct ConcurrencyStressTests {
    private static let workerCount = 24
    private static let iterations = 300
    private static let alphas: [CGFloat] = [0.25, 0.5, 0.75, 1]

    // new: many tasks move the same few children between unloaded parents at once (addSubnode,
    // insert(subnode: at: 0), removeFromSupernode; the always-valid calls, so that no non-fatal
    // assertion fires from a stale precondition). Each move is
    // one structural step under all the involved locks, so afterwards every child is in exactly
    // one subnode list, the one of its supernode, once. Half the parents propagate `.rangeManaged`;
    // moves of one node apply their side effects in order (`moveLock`), so every child ends with
    // the propagated state of the supernode it ended in, not of a former one.
    @Test func concurrentMovesKeepEveryChildInOneParent() async {
        let parents = (0..<4).map { _ in Node() }
        let children = (0..<6).map { _ in Node() }
        let managedParents = parents.prefix(2)
        for parent in managedParents {
            parent.enterHierarchyState(.rangeManaged)
        }
        await withTaskGroup(of: Void.self) { group in
            for worker in 0..<Self.workerCount {
                group.addTask {
                    var generator = SystemRandomNumberGenerator()
                    for iteration in 0..<Self.iterations {
                        let parent = parents[(worker + iteration) % parents.count]
                        let child = children.randomElement(using: &generator)!
                        switch Int.random(in: 0..<4, using: &generator) {
                        case 0, 1:
                            parent.add(subnode: child)
                        case 2:
                            parent.insert(subnode: child, index: 0)
                        default:
                            child.removeFromSupernode()
                        }
                    }
                }
            }
        }
        for child in children {
            let containing = parents.filter { parent in parent.subnodes.contains { $0 === child } }
            #expect(containing.count <= 1)
            #expect(containing.first === child.supernode)
            let inManagedParent = managedParents.contains { $0 === child.supernode }
            #expect(child.hierarchyState.contains(.rangeManaged) == inManagedParent)
        }
        for parent in parents {
            let subnodes = parent.subnodes
            #expect(Set(subnodes.map(ObjectIdentifier.init)).count == subnodes.count)
            #expect(subnodes.allSatisfy { $0.supernode === parent })
        }
    }

    // new: many tasks concurrently mutate one tree (add/insert/remove subnodes, bridged
    // properties, setNeedsLayout) and measure it (layoutThatFits / measuredLayout) while the main
    // actor loads it and reads subnodes; afterwards the node tree and view tree agree, every
    // subnode's supernode is its parent, and no node is lost or duplicated.
    @Test func concurrentMutationMeasurementAndLoading() async {
        let root = Node()
        root.debugName = "root"
        let containers = (0..<8).map { index -> Node in
            let container = Node()
            container.debugName = "container\(index)"
            root.add(subnode: container)
            return container
        }
        let leaves = (0..<48).map { index -> Node in
            let leaf = Node()
            leaf.debugName = "leaf\(index)"
            return leaf
        }
        let gate = StressLoadGate()
        let progress = Counter()
        let totalOperations = Self.workerCount * Self.iterations
        let range = SizeRange(min: .zero, max: CGSize(width: 100, height: 100))

        await withTaskGroup(of: Void.self) { group in
            for worker in 0..<Self.workerCount {
                group.addTask {
                    for i in 0..<Self.iterations {
                        let leaf = leaves[(worker * 31 + i * 7) % leaves.count]
                        let container = containers[(worker + i) % containers.count]
                        switch i % 7 {
                        case 0:
                            await gate.mutate { container.add(subnode: leaf) }
                        case 1:
                            await gate.mutate { container.insert(subnode: leaf, index: 0) }
                        case 2:
                            await gate.mutate { leaf.removeFromSupernode() }
                        case 3:
                            leaf.alpha = Self.alphas[i % Self.alphas.count]
                            leaf.frame = CGRect(x: CGFloat(worker), y: CGFloat(i), width: 10, height: 10)
                        case 4:
                            container.setNeedsLayout()
                            _ = root.measure(sizeRange: range)
                        case 5:
                            _ = await leaf.measureAsync(sizeRange: range)
                        default:
                            container.backgroundColor = worker.isMultiple(of: 2) ? .red : .blue
                            _ = container.subnodes
                            _ = leaf.supernode
                        }
                        progress.increment()
                    }
                }
            }
            group.addTask {
                await Self.loadAndRead(
                    root: root,
                    containers: containers,
                    gate: gate,
                    progress: progress,
                    total: totalOperations
                )
            }
        }

        await MainActor.run {
            PendingStateController.shared.flush()

            #expect(root.isLoaded)
            #expect(root.subnodes.map(ObjectIdentifier.init) == containers.map(ObjectIdentifier.init))
            #expect(root.view.subviews.map { NodeLookup.node(for: $0).map(ObjectIdentifier.init) } == containers
                .map(ObjectIdentifier.init))

            var attached = Set<ObjectIdentifier>()
            for container in containers {
                #expect(container.supernode === root)
                let subnodes = container.subnodes
                for subnode in subnodes {
                    #expect(subnode.supernode === container, "\(subnode.debugName ?? "?") has the wrong supernode")
                    #expect(
                        attached.insert(ObjectIdentifier(subnode)).inserted,
                        "\(subnode.debugName ?? "?") appears twice"
                    )
                    #expect(subnode.isLoaded)
                }
                let subviewNodes = container.view.subviews.map { NodeLookup.node(for: $0).map(ObjectIdentifier.init) }
                #expect(
                    subviewNodes == subnodes.map(ObjectIdentifier.init),
                    "view order of \(container.debugName ?? "?") differs from subnode order"
                )
            }

            for leaf in leaves {
                if let supernode = leaf.supernode {
                    #expect(containers.contains { $0 === supernode })
                    #expect(
                        attached.contains(ObjectIdentifier(leaf)),
                        "\(leaf.debugName ?? "?") is lost from its supernode's subnodes"
                    )
                    #expect(Self.alphas.contains(leaf.view.alpha))
                } else {
                    #expect(!attached.contains(ObjectIdentifier(leaf)))
                    if leaf.isLoaded {
                        #expect(leaf.view.superview == nil)
                    }
                }
            }
        }
    }

    /// The main actor's part of the stress test: lets the workers run for a while, loads the
    /// root, then keeps reading the tree until the workers are done.
    @MainActor private static func loadAndRead(
        root: Node,
        containers: [Node],
        gate: StressLoadGate,
        progress: Counter,
        total: Int
    ) async {
        await waitUntil { progress.count >= total / 4 }
        await gate.requestLoad()
        _ = root.view
        #expect(root.isLoaded)
        while progress.count < total {
            #expect(root.subnodes.count == containers.count)
            for container in containers {
                let subnodes = container.subnodes
                for subnode in subnodes {
                    _ = subnode.supernode
                }
                _ = container.view.subviews.count
            }
            await Task.yield()
        }
    }

    // new: a node and subtree built entirely in a detached task (bridged properties and subnodes
    // set off main) get their pending state applied when loaded on main.
    @Test func nodeBuiltInDetachedTaskAppliesPendingStateOnLoad() async {
        let (node, child) = await Task.detached { () -> (Node, Node) in
            let node = Node()
            node.frame = CGRect(x: 10, y: 20, width: 30, height: 40)
            node.alpha = 0.5
            node.isOpaque = false
            node.clipsToBounds = true
            node.backgroundColor = .red
            let child = Node()
            child.frame = CGRect(x: 1, y: 2, width: 3, height: 4)
            node.add(subnode: child)
            return (node, child)
        }.value

        await MainActor.run {
            #expect(!node.isLoaded)
            let view = node.view
            #expect(view.frame == CGRect(x: 10, y: 20, width: 30, height: 40))
            #expect(view.alpha == 0.5)
            #expect(!view.isOpaque)
            #expect(view.clipsToBounds)
            #expect(view.backgroundColor == .red)
            #expect(view.subviews.count == 1)
            #expect(view.subviews.first === child.view)
            #expect(child.view.frame == CGRect(x: 1, y: 2, width: 3, height: 4))
        }
    }

    // new: when a loaded node's last reference is dropped off main, its view is released on the
    // main thread (upstream ASMainThreadDeallocation).
    @Test func deinitOffMainReleasesViewOnMain() async {
        let deinitOnMain = CallRecorder<Bool>()
        let box = StressNodeBox()

        await MainActor.run {
            autoreleasepool {
                let node = Node(viewProvider: { StressThreadRecordingView(deinitOnMain: deinitOnMain) })
                _ = node.view
                box.set(node)
            }
        }

        await Task.detached {
            box.clear()
        }.value

        let released = await MainActor.run { runRunLoop(until: { deinitOnMain.count == 1 }) }
        #expect(released)
        #expect(deinitOnMain.values == [true])
    }
}
