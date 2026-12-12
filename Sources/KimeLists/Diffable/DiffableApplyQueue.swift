import Foundation
import KimeCore
import KimeData

/// The list a diffable data source drives (the collection or table node, seen through its view).
@MainActor protocol DiffableListTarget: AnyObject {
    var hasLoadedData: Bool { get }
    func allocatedNode(at indexPath: IndexPath) -> CellNode?
    func perform(
        _ update: ListUpdate,
        animated: Bool,
        updates: () -> Void,
        completion: @escaping @MainActor (Bool) -> Void
    ) throws(InvalidBatchUpdateError)
    func reloadAll(completion: @escaping @MainActor () -> Void)
    func report(_ error: InvalidBatchUpdateError)
}

/// Shared `DiffableListTarget` adapter for any `ManagedListNode` (`CollectionNode` or `TableNode`).
@MainActor final class DiffableNodeTarget<Node: ManagedListNode>: DiffableListTarget {
    weak var node: Node?
    private let applyUpdate: @MainActor (Node.ListView, ListUpdate, Bool) -> Void

    init(node: Node, applyUpdate: @escaping @MainActor (Node.ListView, ListUpdate, Bool) -> Void) {
        self.node = node
        self.applyUpdate = applyUpdate
    }

    var hasLoadedData: Bool {
        node?.listViewIfLoaded?.dataController.initialReloadDataHasBeenCalled == true
    }

    func allocatedNode(at indexPath: IndexPath) -> CellNode? {
        node?.listViewIfLoaded?.dataController.pendingMap.element(indexPath: indexPath)?.nodeIfAllocated
    }

    func perform(
        _ update: ListUpdate,
        animated: Bool,
        updates: () -> Void,
        completion: @escaping @MainActor (Bool) -> Void
    ) throws(InvalidBatchUpdateError) {
        guard let view = node?.listViewIfLoaded else { return }
        try withoutActuallyEscaping(updates) { updates throws(InvalidBatchUpdateError) in
            try view.performBatch(animated: animated, updates: {
                updates()
                self.applyUpdate(view, update, animated)
            }, completion: completion)
        }
    }

    func reloadAll(completion: @escaping @MainActor () -> Void) {
        guard let view = node?.listViewIfLoaded else { return completion() }
        view.reloadDataThroughDataController(completion: completion)
    }

    func report(_ error: InvalidBatchUpdateError) {
        if let handler = node?.invalidUpdateHandler {
            handler(error)
        } else {
            NonFatalAssertion.check(false, "Diffable data source update rejected: \(error.message)")
        }
    }
}

@MainActor final class SubmitOutcome {
    var rejected = false
}

struct ReusableNode {
    let node: CellNode
    let reconfigured: Bool
}

@MainActor final class DiffableApplyQueue<SectionID: Hashable & Sendable, ItemID: Hashable & Sendable> {
    typealias Snapshot = ListSnapshot<SectionID, ItemID>

    /// Snapshots with more items than this (old plus new) are diffed off the main actor.
    static var offMainDiffingThreshold: Int {
        10000
    }

    private enum Mode {
        case diff(animated: Bool)
        case reload
    }

    private struct Request {
        let snapshot: Snapshot
        let mode: Mode
        let generation: Int
    }

    private struct Waiter {
        let id: Int
        let generation: Int
        let continuation: CheckedContinuation<Void, Never>
    }

    private struct CompletionWaiter {
        let generation: Int
        let completion: @MainActor () -> Void
    }

    weak var target: (any DiffableListTarget)?

    private(set) var current = Snapshot() {
        didSet { currentItems = current.itemIdentifiersBySection }
    }

    /// Cached per-section items to avoid copying the generic `Snapshot` on every data-source callback.
    private var currentItems: [[ItemID]] = []
    private var reusableNodes: [ItemID: ReusableNode] = [:]
    /// Fast-path flag to skip hashing into `reusableNodes` when empty.
    private var hasReusableNodes = false
    private var pending: Request?
    private(set) var latestGeneration = 0
    private var displayedGeneration = 0
    private var waiters: [Waiter] = []
    private var completionWaiters: [CompletionWaiter] = []
    private var nextWaiterID = 0
    private var isRunning = false
    private(set) var batchCount = 0

    init() {}

    var latest: Snapshot {
        pending?.snapshot.withoutMarks ?? current
    }

    var isBusy: Bool {
        isRunning || pending != nil || displayedGeneration < latestGeneration
    }

    // MARK: Shared data-source facade

    func apply(_ snapshot: Snapshot, animatingDifferences: Bool) async {
        await wait(for: enqueue(snapshot, animated: animatingDifferences, reload: false))
    }

    func apply(_ snapshot: Snapshot, animatingDifferences: Bool, completion: (@MainActor () -> Void)?) {
        let generation = enqueue(snapshot, animated: animatingDifferences, reload: false)
        if let completion {
            onDisplayed(generation, completion)
        }
    }

    func applySnapshotUsingReloadData(_ snapshot: Snapshot) async {
        await wait(for: enqueue(snapshot, animated: false, reload: true))
    }

    func sectionIdentifier(for index: Int) -> SectionID? {
        let sections = current.sectionIdentifiers
        return sections.indices.contains(index) ? sections[index] : nil
    }

    func numberOfItems(inSection section: Int) -> Int {
        currentItems[section].count
    }

    func itemIdentifier(at indexPath: IndexPath) -> ItemID? {
        guard indexPath.count == 2 else { return nil }
        let section = indexPath[0]
        let item = indexPath[1]
        guard section >= 0, section < currentItems.count, item >= 0,
              item < currentItems[section].count else { return nil }
        return currentItems[section][item]
    }

    func nodeModel(at indexPath: IndexPath, provider: (@MainActor (ItemID) -> (any Sendable)?)?) -> (any Sendable)? {
        guard let provider, let item = itemIdentifier(at: indexPath) else { return nil }
        return provider(item)
    }

    func nodeBlock(
        at indexPath: IndexPath,
        modelProvider: (@MainActor (ItemID) -> (any Sendable)?)?,
        cellProvider: (ItemID) -> CellFactory
    ) -> CellFactory? {
        guard let item = itemIdentifier(at: indexPath) else { return nil }
        if let node = takeReusableNode(for: item, model: { modelProvider?(item) }) {
            return { node }
        }
        return cellProvider(item)
    }

    // MARK: Requests & waiters

    @discardableResult func enqueue(_ snapshot: Snapshot, animated: Bool, reload: Bool) -> Int {
        latestGeneration += 1
        pending = Request(
            snapshot: snapshot,
            mode: reload ? .reload : .diff(animated: animated),
            generation: latestGeneration
        )
        if !isRunning {
            isRunning = true
            Task { await self.run() }
        }
        return latestGeneration
    }

    func wait(for generation: Int) async {
        guard displayedGeneration < generation else { return }
        let id = nextWaiterID
        nextWaiterID += 1
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                if Task.isCancelled || displayedGeneration >= generation {
                    continuation.resume()
                } else {
                    waiters.append(Waiter(id: id, generation: generation, continuation: continuation))
                }
            }
        } onCancel: {
            Task { @MainActor in self.cancelWaiter(id) }
        }
    }

    func onDisplayed(_ generation: Int, _ completion: @escaping @MainActor () -> Void) {
        if displayedGeneration >= generation {
            DispatchQueue.main.asyncWithoutFlags { MainActor.assumeIsolated(completion) }
        } else {
            completionWaiters.append(CompletionWaiter(generation: generation, completion: completion))
        }
    }

    private func cancelWaiter(_ id: Int) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        waiters.remove(at: index).continuation.resume()
    }

    private func markDisplayed(_ generation: Int) {
        guard generation > displayedGeneration else { return }
        displayedGeneration = generation
        if !waiters.isEmpty {
            let currentWaiters = waiters
            waiters = []
            for waiter in currentWaiters {
                if waiter.generation <= generation {
                    waiter.continuation.resume()
                } else {
                    waiters.append(waiter)
                }
            }
        }
        if !completionWaiters.isEmpty {
            let currentCompletions = completionWaiters
            completionWaiters = []
            var ready: [@MainActor () -> Void] = []
            for waiter in currentCompletions {
                if waiter.generation <= generation {
                    ready.append(waiter.completion)
                } else {
                    completionWaiters.append(waiter)
                }
            }
            for completion in ready {
                completion()
            }
        }
    }

    // MARK: Node reuse & queue execution

    func takeReusableNode(for item: ItemID, model: () -> (any Sendable)?) -> CellNode? {
        guard hasReusableNodes, let reusable = reusableNodes.removeValue(forKey: item) else { return nil }
        if reusable.reconfigured {
            guard let model = model(), reusable.node.canUpdate(nodeModel: model) else { return nil }
            reusable.node.applyReconfiguration(model)
        }
        return reusable.node
    }

    private func run() async {
        var droppedInARow = 0
        while let request = pending {
            pending = nil
            guard let target, target.hasLoadedData else {
                current = request.snapshot.withoutMarks
                markDisplayed(request.generation)
                continue
            }
            let animated: Bool
            switch request.mode {
            case .reload:
                current = request.snapshot.withoutMarks
                let generation = request.generation
                target.reloadAll { [weak self] in self?.markDisplayed(generation) }
                continue
            case .diff(let isAnimated):
                animated = isAnimated
            }

            let old = current
            let new = request.snapshot
            let update: ListUpdate
            if old.itemCount + new.itemCount > Self.offMainDiffingThreshold {
                update = await Self.difference(from: old, to: new)
                if pending != nil, droppedInARow == 0 {
                    droppedInARow += 1
                    continue
                }
            } else {
                update = old.difference(target: new)
            }
            droppedInARow = 0
            submit(update, from: old, to: new, animated: animated, generation: request.generation)
        }
        isRunning = false
    }

    @concurrent nonisolated private static func difference(from old: Snapshot, to new: Snapshot) async -> ListUpdate {
        old.difference(target: new)
    }

    private func submit(_ update: ListUpdate, from old: Snapshot, to new: Snapshot, animated: Bool, generation: Int) {
        guard let target else { return }
        let shown = new.withoutMarks
        guard !update.isEmpty else {
            current = shown
            markDisplayed(generation)
            return
        }
        for move in update.itemMoves {
            guard let item = old.itemIdentifier(indexPath: move.from),
                  let node = target.allocatedNode(at: move.from) else { continue }
            reusableNodes[item] = ReusableNode(node: node, reconfigured: move.reconfigured)
            hasReusableNodes = true
        }
        defer {
            reusableNodes.removeAll()
            hasReusableNodes = false
        }
        batchCount += 1
        let outcome = SubmitOutcome()
        do {
            try target.perform(
                update,
                animated: animated,
                updates: { current = shown },
                completion: { [weak self] finished in
                    if finished {
                        self?.markDisplayed(generation)
                    } else {
                        Task { @MainActor in
                            if !outcome.rejected {
                                self?.markDisplayed(generation)
                            }
                        }
                    }
                }
            )
        } catch {
            outcome.rejected = true
            target.report(error)
            current = shown
            target.reloadAll { [weak self] in self?.markDisplayed(generation) }
        }
    }
}
