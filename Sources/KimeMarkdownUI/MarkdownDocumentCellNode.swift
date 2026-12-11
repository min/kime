import CoreGraphics
import KimeCore
import KimeDisplay
import KimeLayout
import KimeLists
import KimeMarkdown
import Synchronization
import UIKit

/// Stores per-block entries (with monotonic block version) and weak cell references for `MarkdownDocumentNode`.
final class MarkdownDocumentStore: Sendable {
    struct Entry: Sendable, Equatable {
        var block: MarkdownBlock
        var spacingBefore: CGFloat
        var version: Int = 0
    }

    private struct State {
        var entries: [MarkdownBlockID: Entry] = [:]
        var cells: [MarkdownBlockID: WeakReference<MarkdownDocumentCellNode>] = [:]
        var nextVersion = 1
    }

    private let state = Mutex(State())

    var entryCount: Int {
        state.withLock { $0.entries.count }
    }

    func entry(id: MarkdownBlockID) -> Entry? {
        state.withLock { $0.entries[id] }
    }

    func update(
        blocks: some Collection<MarkdownBlock>,
        spacings: some Collection<CGFloat>,
        candidates: Set<MarkdownBlockID>?,
        pruneExcept keptIDs: Set<MarkdownBlockID>? = nil
    ) -> [MarkdownBlockID] {
        state.withLock { state in
            var changed: [MarkdownBlockID] = []
            if let keptIDs {
                if keptIDs.isEmpty {
                    state.entries.removeAll()
                } else {
                    for id in Array(state.entries.keys) where !keptIDs.contains(id) {
                        state.entries.removeValue(forKey: id)
                    }
                }
            }
            for (block, spacing) in zip(blocks, spacings) {
                guard let old = state.entries[block.id] else {
                    let version = state.nextVersion
                    state.nextVersion += 1
                    state.entries[block.id] = Entry(block: block, spacingBefore: spacing, version: version)
                    continue
                }
                let blockChanged = (candidates?.contains(block.id) ?? true) && old.block != block
                guard blockChanged || old.spacingBefore != spacing else { continue }
                let version = blockChanged ? { defer { state.nextVersion += 1 }; return state.nextVersion }() : old
                    .version
                state.entries[block.id] = Entry(
                    block: blockChanged ? block : old.block,
                    spacingBefore: spacing,
                    version: version
                )
                changed.append(block.id)
            }
            return changed
        }
    }

    func register(cell: MarkdownDocumentCellNode) {
        state.withLock { $0.cells[cell.blockID] = WeakReference(cell) }
    }

    func cell(id: MarkdownBlockID) -> MarkdownDocumentCellNode? {
        state.withLock { $0.cells[id]?.object }
    }

    func liveCells() -> [MarkdownDocumentCellNode] {
        state.withLock { state in
            var cells: [MarkdownDocumentCellNode] = []
            cells.reserveCapacity(state.cells.count)
            for (id, reference) in state.cells {
                if let cell = reference.object, state.entries[id] != nil {
                    cells.append(cell)
                } else {
                    state.cells.removeValue(forKey: id)
                }
            }
            return cells
        }
    }
}

/// Cell hosting one top-level `MarkdownBlockNode` below its `spacingBefore` inset.
final class MarkdownDocumentCellNode: CellNode, MarkdownBlockParent {
    enum RefreshOutcome: Equatable, Sendable {
        case unchanged, updated, deferredToMain
    }

    private struct Content {
        var blockNode: MarkdownBlockNode
        var spacingBefore: CGFloat
        var blockVersion: Int
    }

    nonisolated let blockID: MarkdownBlockID
    nonisolated let store: MarkdownDocumentStore
    nonisolated let environment: MarkdownEnvironment
    nonisolated let layoutComputations = Atomic<Int>(0)
    nonisolated private let content: Mutex<Content>
    nonisolated private let refreshLock = Mutex(())

    nonisolated init(
        blockID: MarkdownBlockID,
        store: MarkdownDocumentStore,
        environment: MarkdownEnvironment,
        animatesSizeChanges: Bool
    ) {
        self.blockID = blockID
        self.store = store
        self.environment = environment
        let entry = store.entry(id: blockID)
            ?? MarkdownDocumentStore.Entry(block: MarkdownBlock(id: blockID, content: .paragraph([])), spacingBefore: 0)
        let blockNode = MarkdownBlockNode.node(
            block: entry.block,
            reusing: nil,
            environment: environment,
            context: .topLevel
        )
        content = Mutex(Content(blockNode: blockNode, spacingBefore: entry.spacingBefore, blockVersion: entry.version))
        super.init()
        managesSubnodes = true
        clipsToBounds = false
        self.animatesSizeChanges = animatesSizeChanges
        blockNode.set(parent: self)
        store.register(cell: self)
        refresh()
    }

    nonisolated var blockNode: MarkdownBlockNode {
        content.withLock { $0.blockNode }
    }

    nonisolated var spacingBefore: CGFloat {
        content.withLock { $0.spacingBefore }
    }

    @discardableResult nonisolated func refresh(restyle: Bool = false, rebuild: Bool = false) -> RefreshOutcome {
        refreshLock.withLock { _ in
            if !MainThread.isCurrent, isLoaded || content.withLock({ $0.blockNode.isLoaded }) {
                return .deferredToMain
            }
            guard let entry = store.entry(id: blockID) else { return .unchanged }
            let (current, spacing, appliedVersion) = content.withLock {
                ($0.blockNode, $0.spacingBefore, $0.blockVersion)
            }
            var changed = false
            if rebuild || appliedVersion != entry.version {
                let node = replaceBlock(entry.block, reusing: rebuild ? nil : current)
                content.withLock { $0.blockNode = node; $0.blockVersion = entry.version }
                changed = true
            } else if restyle {
                current.restyle()
                if !current.hasValidBacking {
                    let node = replaceBlock(entry.block, reusing: nil)
                    content.withLock { $0.blockNode = node }
                }
                changed = true
            }
            if spacing != entry.spacingBefore {
                content.withLock { $0.spacingBefore = entry.spacingBefore }
                changed = true
            }
            if changed {
                invalidateLayout()
            }
            return changed ? .updated : .unchanged
        }
    }

    nonisolated private func replaceBlock(
        _ block: MarkdownBlock,
        reusing current: MarkdownBlockNode?
    ) -> MarkdownBlockNode {
        let node = MarkdownBlockNode.node(block: block, reusing: current, environment: environment, context: .topLevel)
        if node !== current {
            node.set(parent: self)
        }
        return node
    }

    @MainActor override func didLoad() {
        super.didLoad()
        if refresh() == .updated {
            setNeedsLayoutFromAbove()
        }
    }

    nonisolated override func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        layoutComputations.add(1, ordering: .relaxed)
        return super.computeLayout(sizeRange: sizeRange)
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let (blockNode, spacing) = content.withLock { ($0.blockNode, $0.spacingBefore) }
        return InsetLayout(insets: LayoutInsets(top: spacing, left: 0, bottom: 0, right: 0), child: blockNode)
    }

    nonisolated func blockLayoutDidChange() {
        invalidateLayout()
        MainThread.perform { [weak self] in self?.setNeedsLayoutFromAbove() }
    }
}
