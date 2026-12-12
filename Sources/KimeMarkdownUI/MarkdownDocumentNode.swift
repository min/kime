import Foundation
import KimeCore
import KimeData
import KimeDisplay
import KimeLayout
import KimeLists
import KimeMarkdown
import KimeNodes
import QuartzCore
import Synchronization
import UIKit

/// Shows a long Markdown document in a scrolling list with one cell per top-level block.
open class MarkdownDocumentNode: Node, MarkdownRendering, MarkdownRenderingHost {
    public enum Section: Hashable, Sendable { case blocks }

    private struct Source: Sendable {
        var document = MarkdownDocument()
        var options: MarkdownOptions = .default
        var changedIDs: Set<MarkdownBlockID> = []
        var firstChangedIndex = Int.max
        var comparesAllBlocks = false
        var isStreaming = false
        var restyle = false
        var rebuild = false
        var generation = 0
        var appliedTraits: MarkdownEnvironment.Traits?
        var animatesUpdates = false
        var followsTail = false
    }

    private struct Prepared: Sendable {
        var changedCells: [MarkdownDocumentCellNode]
        var mainThreadCells: [MarkdownDocumentCellNode]
        var restyle: Bool
        var rebuild: Bool
        var isStreaming: Bool
        var snapshot: ListSnapshot<Section, MarkdownBlockID>?
        var isPartial: Bool
    }

    private struct Applied: Sendable {
        var ids: [MarkdownBlockID] = []
        var wasPartial = false
        var streamedIDs: Set<MarkdownBlockID> = []
        var generation = -1
    }

    public nonisolated static let initialBlockCount = 64

    public nonisolated let environment: MarkdownEnvironment
    public nonisolated let collectionNode: CollectionNode
    nonisolated let store = MarkdownDocumentStore()
    nonisolated let updatePassCount = Atomic<Int>(0)
    nonisolated private let source = Mutex(Source())
    nonisolated private let applied = Mutex(Applied())
    nonisolated private let streamLock = Mutex((generation: 0, stream: MarkdownStream(options: .default)))

    private var dataSource: CollectionDiffableDataSource<Section, MarkdownBlockID>?
    private var scheduler: MarkdownFrameScheduler?
    private var isUpdating = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private(set) var lastUpdateMainThreadTime: Duration = .zero

    public nonisolated convenience init(
        document: MarkdownDocument = MarkdownDocument(),
        style: MarkdownStyle = .default
    ) {
        self.init(document: document, environment: MarkdownEnvironment(style: style))
    }

    public nonisolated init(document: MarkdownDocument = MarkdownDocument(), environment: MarkdownEnvironment) {
        self.environment = environment
        collectionNode = CollectionNode(
            frame: .zero,
            layoutFactory: {
                let layout = UICollectionViewFlowLayout()
                layout.minimumLineSpacing = 0
                layout.minimumInteritemSpacing = 0
                return layout
            },
            layoutFacilitator: nil,
            layoutDelegate: nil
        )
        super.init()
        add(subnode: collectionNode)
        self.document = document
    }

    public nonisolated convenience init(
        markdown: String,
        options: MarkdownOptions = .default,
        style: MarkdownStyle = .default
    ) {
        self.init(style: style)
        self.options = options
        set(markdown: markdown)
    }

    // MARK: Content

    public nonisolated var document: MarkdownDocument {
        get { source.withLock { $0.document } }
        set {
            mutateSource(locked: true) { source in
                guard source.document != newValue || source.isStreaming else { return false }
                source.document = newValue
                source.isStreaming = false
                source.comparesAllBlocks = true
                return true
            }
        }
    }

    public nonisolated var options: MarkdownOptions {
        get { source.withLock { $0.options } }
        set { source.withLock { $0.options = newValue } }
    }

    public nonisolated func set(markdown: String) {
        _ = replaceInput(markdown)
    }

    nonisolated func replaceInput(_ markdown: String) -> Int {
        let generation = beginInput()
        _ = install(stream: Self.parseStream(markdown, options: options), generation: generation)
        return generation
    }

    private nonisolated func beginInput() -> Int {
        streamLock.withLock { input in
            input.generation += 1
            return input.generation
        }
    }

    /// Compatibility overload. Use `load(_:)` to observe cancellation or supersession.
    public nonisolated func load(markdown: String) async {
        try? await load(markdown)
    }

    /// Parse off the main actor. A newer document, edit or load wins over an earlier parse.
    public nonisolated func load(_ markdown: String) async throws {
        try Task.checkCancellation()
        let generation = beginInput()
        let parsed = await Self.parseConcurrently(markdown, options: options)
        try Task.checkCancellation()
        guard install(stream: parsed, generation: generation) else { throw CancellationError() }
        await waitForUpdates()
        try Task.checkCancellation()
        guard streamLock.withLock({ $0.generation == generation }) else { throw CancellationError() }
    }

    @concurrent private static func parseConcurrently(
        _ markdown: String,
        options: MarkdownOptions
    ) async -> MarkdownStream {
        parseStream(markdown, options: options)
    }

    public nonisolated func append(markdown: String) {
        _ = appendInput(markdown, generation: nil)
    }

    nonisolated func appendInput(_ markdown: String, generation: Int?) -> Bool {
        let accepted = streamLock.withLock { input -> Bool in
            guard generation == nil || input.generation == generation else { return false }
            if generation == nil { input.generation += 1 }
            input.stream.append(markdown)
            let stream = input.stream
            let document = stream.document
            let blocks = document.blocks
            let changedIndexes = stream.changedBlockIndexes
            let hasRemovals = !stream.removedBlockIDs.isEmpty
            source.withLock { source in
                source.isStreaming = true
                source.document = document
                if hasRemovals {
                    source.comparesAllBlocks = true
                } else if !source.comparesAllBlocks {
                    if let first = changedIndexes.first {
                        source.firstChangedIndex = min(source.firstChangedIndex, first)
                    }
                    for index in changedIndexes where blocks.indices.contains(index) {
                        source.changedIDs.insert(blocks[index].id)
                    }
                }
                source.generation += 1
            }
            return true
        }
        if accepted { requestUpdate() }
        return accepted
    }

    public nonisolated func finishStreaming() {
        finishInput(generation: nil)
    }

    nonisolated func finishInput(generation: Int?) {
        let changed = streamLock.withLock { input -> Bool in
            guard generation == nil || input.generation == generation else { return false }
            input.generation += 1
            return source.withLock { source in
                guard source.isStreaming else { return false }
                source.isStreaming = false
                source.comparesAllBlocks = true
                source.generation += 1
                return true
            }
        }
        if changed { requestUpdate() }
    }

    private nonisolated static func parseStream(_ markdown: String, options: MarkdownOptions) -> MarkdownStream {
        var stream = MarkdownStream(options: options)
        stream.append(markdown)
        return stream
    }

    private nonisolated func install(stream: MarkdownStream, generation: Int) -> Bool {
        let installed = streamLock.withLock { input -> Bool in
            guard input.generation == generation else { return false }
            input.stream = stream
            source.withLock { source in
                source.isStreaming = false
                source.document = stream.document
                source.comparesAllBlocks = true
                source.generation += 1
            }
            return true
        }
        if installed { requestUpdate() }
        return installed
    }

    private nonisolated func mutateSource(locked: Bool = false, _ body: (inout Source) -> Bool) {
        let changed = locked
            ? streamLock
            .withLock { input in
                input.generation += 1
                return source.withLock { s -> Bool in
                    guard body(&s) else { return false }; s.generation += 1; return true
                }
            }
            : source.withLock { s -> Bool in guard body(&s) else { return false }; s.generation += 1; return true }
        if changed {
            requestUpdate()
        }
    }

    // MARK: Behaviour

    public nonisolated var animatesUpdates: Bool {
        get { source.withLock { $0.animatesUpdates } }
        set {
            source.withLock { $0.animatesUpdates = newValue }
            for cell in store.liveCells() {
                cell.animatesSizeChanges = newValue
            }
        }
    }

    public nonisolated var followsTail: Bool {
        get { source.withLock { $0.followsTail } }
        set {
            source.withLock { $0.followsTail = newValue }
            MainThread.perform { [weak self] in
                guard let self, dataSource != nil else { return }
                collectionNode.pinsToEnd = newValue
            }
        }
    }

    public var isFollowingTail: Bool {
        guard followsTail, collectionNode.isLoaded else { return followsTail }
        let view = collectionNode.collectionView
        return view.contentOffset.y >= Self.maximumOffsetY(for: view) - 0.5
    }

    public var contentInsets: UIEdgeInsets {
        get { collectionNode.contentInset }
        set {
            guard collectionNode.contentInset != newValue else { return }
            collectionNode.contentInset = newValue
            collectionNode.relayoutItems()
        }
    }

    // MARK: Blocks and scrolling

    public nonisolated func blockNode(id: MarkdownBlockID) -> MarkdownBlockNode? {
        store.cell(id: id)?.blockNode
    }

    public var visibleBlockIDs: [MarkdownBlockID] {
        guard collectionNode.isLoaded, let dataSource else { return [] }
        let view = collectionNode.collectionView
        let visible = view.bounds.inset(by: view.adjustedContentInset)
        return view.indexPathsForVisibleItems.sorted().compactMap { indexPath in
            guard let frame = view.layoutAttributesForItem(at: indexPath)?.frame,
                  frame.height > 0, frame.intersects(visible) else { return nil }
            return dataSource.itemIdentifier(indexPath: indexPath)
        }
    }

    @discardableResult public func scrollTo(block id: MarkdownBlockID, animated: Bool = false) -> Bool {
        ensureConfigured()
        guard collectionNode.isLoaded, let indexPath = dataSource?.indexPath(item: id) else { return false }
        let view = collectionNode.collectionView
        view.layoutIfNeeded()
        guard let frame = view.layoutAttributesForItem(at: indexPath)?.frame else { return false }
        let spacing = store.entry(id: id)?.spacingBefore ?? 0
        let top = -view.adjustedContentInset.top
        let target = min(max(frame.minY + spacing + top, top), Self.maximumOffsetY(for: view))
        view.setContentOffset(CGPoint(x: view.contentOffset.x, y: target), animated: animated)
        return true
    }

    @discardableResult public func scrollTo(headingAt index: Int, animated: Bool = false) -> Bool {
        let headings = headingBlocks
        guard headings.indices.contains(index) else { return false }
        return scrollTo(block: headings[index].id, animated: animated)
    }

    @discardableResult public func scrollTo(heading: String, animated: Bool = false) -> Bool {
        let wanted = heading.hasPrefix("#") ? String(heading.dropFirst()) : heading
        let anchor = Self.anchor(wanted)
        for block in headingBlocks {
            guard case .heading(_, let content) = block.content else { continue }
            let text = content.plainText
            if text.caseInsensitiveCompare(wanted) == .orderedSame || Self.anchor(text) == anchor {
                return scrollTo(block: block.id, animated: animated)
            }
        }
        return false
    }

    private static func maximumOffsetY(for view: UIScrollView) -> CGFloat {
        let inset = view.adjustedContentInset
        return max(-inset.top, view.contentSize.height + inset.bottom - view.bounds.height)
    }

    private var headingBlocks: [MarkdownBlock] {
        document.blocks.filter {
            if case .heading = $0.content {
                true
            } else {
                false
            }
        }
    }

    nonisolated static func anchor(_ text: String) -> String {
        String(text.lowercased().compactMap { char -> Character? in
            if char == " " {
                return "-"
            }
            return char.isLetter || char.isNumber || char == "-" || char == "_" ? char : nil
        })
    }

    public func waitForUpdates() async {
        ensureConfigured()
        if !isIdle {
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
                requestUpdate()
            }
        }
        if collectionNode.isLoaded {
            collectionNode.collectionView.layoutIfNeeded()
        }
    }

    var listBatchCount: Int {
        dataSource?.batchUpdateCount ?? 0
    }

    var frameCallCount: Int {
        scheduler?.callCount ?? 0
    }

    // MARK: Node & MarkdownRenderingHost

    nonisolated open override func size(fitting: CGSize) -> CGSize {
        CGSize(width: fitting.width.isFinite ? fitting.width : 0, height: fitting.height.isFinite ? fitting.height : 0)
    }

    open override func didLoad() {
        super.didLoad()
        ensureConfigured()
    }

    open override func layout() {
        super.layout()
        if collectionNode.frame != bounds {
            collectionNode.frame = bounds
        }
    }

    nonisolated open override func asyncTraitCollectionDidChange(previous: TraitCollection) {
        super.asyncTraitCollectionDidChange(previous: previous)
        let traits = MarkdownEnvironment.Traits(traitCollection: traitCollection)
        let changed = source.withLock { source -> Bool in
            guard source.appliedTraits != traits else { return false }
            source.appliedTraits = traits
            return true
        }
        if changed, environment.update(traits: traits) {
            restyle()
        }
    }

    nonisolated func restyle() {
        mutateSource { $0.restyle = true; return true }
    }

    nonisolated func rebuildAll() {
        mutateSource { $0.rebuild = true; return true }
    }

    // MARK: Update passes

    private nonisolated func requestUpdate() {
        MainThread.perform { [weak self] in self?.scheduleUpdate() }
    }

    private func scheduleUpdate() {
        ensureConfigured()
        scheduler = scheduler ?? MarkdownFrameScheduler { [weak self] in self?.startUpdate() }
        scheduler?.request()
    }

    private var isIdle: Bool {
        !isUpdating && applied.withLock { $0.generation } == source.withLock { $0.generation }
    }

    private func startUpdate() {
        guard !isUpdating else { return }
        let work = source.withLock { source -> Source? in
            guard applied.withLock({ $0.generation }) != source.generation else { return nil }
            let snapshot = source
            source.changedIDs = []
            source.firstChangedIndex = .max
            source.comparesAllBlocks = false
            source.restyle = false
            source.rebuild = false
            return snapshot
        }
        guard let work else {
            resumeWaitersIfIdle()
            return
        }
        isUpdating = true
        Task.detached(priority: .userInitiated) { [self] in
            await finish(prepare(work), generation: work.generation)
        }
    }

    private nonisolated func prepare(_ work: Source) -> Prepared {
        updatePassCount.add(1, ordering: .relaxed)
        let style = environment.style
        let blocks = (work.isStreaming ? MarkdownStreamingTail.shownResult(work.document).document : work.document)
            .blocks
        let (oldIDs, wasPartial) = applied.withLock { ($0.ids, $0.wasPartial) }
        let isPrefix = oldIDs.count <= blocks.count && oldIDs.indices.allSatisfy { blocks[$0].id == oldIDs[$0] }
        let candidates: Set<MarkdownBlockID>? = work.comparesAllBlocks ? nil : work.changedIDs

        let useTailFastPath = !work.restyle && !work.rebuild && candidates != nil
            && isPrefix && !wasPartial && store.entryCount == oldIDs.count
        let startIndex = useTailFastPath ? min(work.firstChangedIndex, max(oldIDs.count - 1, 0), blocks.count) : 0
        let spacings = MarkdownBlockSpacing.spacingsBefore(
            count: blocks.count, style: style, blockSpacing: style.blockSpacing, from: startIndex,
            blockAt: { blocks[$0] }, isCollapsed: { MarkdownBlockSpacing.isCollapsed(blocks[$0], style: style) }
        )
        var effectiveCandidates = candidates
        if useTailFastPath, !oldIDs.isEmpty, oldIDs.count - 1 < blocks.count {
            effectiveCandidates?.insert(blocks[oldIDs.count - 1].id)
        }
        let keptIDs: Set<MarkdownBlockID>? = !useTailFastPath && (!isPrefix || store.entryCount > oldIDs.count)
            ? Set(blocks.map(\.id)) : nil
        let changed = store.update(
            blocks: blocks[startIndex...], spacings: spacings, candidates: effectiveCandidates, pruneExcept: keptIDs
        )

        let cells = work.restyle || work.rebuild ? store.liveCells() : changed.compactMap { store.cell(id: $0) }
        let isStreaming = work.isStreaming && candidates != nil && !work.restyle && !work.rebuild
        let deferred = Mutex<[MarkdownDocumentCellNode]>([])
        Self.forEachConcurrently(cells.filter { !$0.isLoaded }) { cell in
            let outcome = cell.isLoaded
                ? .deferredToMain
                : Self.refresh(cell, restyle: work.restyle, rebuild: work.rebuild, isStreaming: isStreaming)
            if outcome == .deferredToMain {
                deferred.withLock { $0.append(cell) }
            }
        }
        let mainThreadCells = cells.filter(\.isLoaded) + deferred.withLock { $0 }

        var isPartial = false
        let listIDs: [MarkdownBlockID]
        let listChanged: Bool
        if isPrefix, blocks.count == oldIDs.count {
            listIDs = oldIDs
            listChanged = false
        } else {
            let newIDs = blocks.map(\.id)
            isPartial = oldIDs.isEmpty && newIDs.count > Self.initialBlockCount
            listIDs = isPartial ? Array(newIDs.prefix(Self.initialBlockCount)) : newIDs
            listChanged = listIDs != oldIDs
        }
        var snapshot: ListSnapshot<Section, MarkdownBlockID>?
        if listChanged {
            var next = ListSnapshot<Section, MarkdownBlockID>()
            next.append(sections: [.blocks])
            next.append(items: listIDs, section: .blocks)
            snapshot = next
        }
        applied.withLock { state in
            if listChanged {
                state.ids = listIDs
            }
            state.wasPartial = isPartial
            if listChanged, isStreaming, !isPartial {
                if !wasPartial, isPrefix {
                    state.streamedIDs.formUnion(listIDs[oldIDs.count...])
                } else {
                    let oldSet = Set(oldIDs)
                    let filter = wasPartial ? candidates : nil
                    state.streamedIDs
                        .formUnion(listIDs.filter { !oldSet.contains($0) && (filter?.contains($0) ?? true) })
                }
            } else if !work.isStreaming || work.restyle || work.rebuild || isPartial {
                state.streamedIDs.removeAll()
            }
        }
        return Prepared(
            changedCells: cells, mainThreadCells: mainThreadCells, restyle: work.restyle,
            rebuild: work.rebuild, isStreaming: isStreaming, snapshot: snapshot, isPartial: isPartial
        )
    }

    private func finish(_ prepared: Prepared, generation: Int) async {
        let clock = ContinuousClock()
        let start = clock.now
        ensureConfigured()
        for cell in prepared.mainThreadCells {
            Self.refresh(cell, restyle: prepared.restyle, rebuild: prepared.rebuild, isStreaming: prepared.isStreaming)
        }
        if prepared.restyle || prepared.rebuild {
            collectionNode.relayoutItems()
        } else {
            for cell in prepared.changedCells {
                cell.setNeedsLayoutFromAbove()
            }
        }
        lastUpdateMainThreadTime = clock.now - start
        if let snapshot = prepared.snapshot, let dataSource {
            await dataSource.apply(snapshot: snapshot, animatingDifferences: animatesUpdates)
        }
        isUpdating = false
        if prepared.isPartial {
            source.withLock { $0.generation += 1 }
        } else {
            applied.withLock { $0.generation = max($0.generation, generation) }
        }
        if isIdle {
            resumeWaitersIfIdle()
        } else {
            scheduleUpdate()
        }
    }

    private func resumeWaitersIfIdle() {
        guard isIdle, !waiters.isEmpty else { return }
        let waiting = waiters
        waiters = []
        for waiter in waiting {
            waiter.resume()
        }
    }

    private func ensureConfigured() {
        guard dataSource == nil else { return }
        let store = store
        let environment = environment
        dataSource = CollectionDiffableDataSource(collectionNode: collectionNode) { [weak self] _, _, id in
            let animates = self?.animatesUpdates ?? false
            let isStreaming = self?.applied.withLock { $0.streamedIDs.remove(id) != nil } ?? false
            return {
                let make = {
                    MarkdownDocumentCellNode(
                        blockID: id,
                        store: store,
                        environment: environment,
                        animatesSizeChanges: animates
                    )
                }
                return isStreaming ? MarkdownStreamingUpdate.perform(make) : make()
            }
        }
        collectionNode.maintainsVisibleContentPosition = true
        collectionNode.pinsToEnd = followsTail
        collectionNode.alwaysBounceVertical = true
    }

    @discardableResult private nonisolated static func refresh(
        _ cell: MarkdownDocumentCellNode,
        restyle: Bool,
        rebuild: Bool,
        isStreaming: Bool
    ) -> MarkdownDocumentCellNode.RefreshOutcome {
        isStreaming
            ? MarkdownStreamingUpdate.perform { cell.refresh(restyle: restyle, rebuild: rebuild) }
            : cell.refresh(restyle: restyle, rebuild: rebuild)
    }

    private nonisolated static func forEachConcurrently<T: Sendable>(_ items: [T], _ body: @Sendable (T) -> Void) {
        if items.count < 4 {
            items.forEach(body)
        } else {
            DispatchQueue.concurrentPerform(iterations: items.count) { body(items[$0]) }
        }
    }
}

/// Coalesces update requests to at most one callback per display frame.
@MainActor final class MarkdownFrameScheduler {
    @MainActor private final class Target: NSObject {
        var scheduler = WeakReference<MarkdownFrameScheduler>(nil)

        @objc func displayLinkFired(_ displayLink: CADisplayLink) {
            guard let scheduler = scheduler.object else { displayLink.invalidate(); return }
            scheduler.fire()
        }
    }

    private(set) var callCount = 0
    private let handler: @MainActor () -> Void
    private var displayLink: CADisplayLink?
    private var isRequested = false

    init(handler: @escaping @MainActor () -> Void) {
        self.handler = handler
    }

    isolated deinit { displayLink?.invalidate() }

    func request() {
        guard !isRequested else { return }
        isRequested = true
        if let displayLink {
            displayLink.isPaused = false; return
        }
        let target = Target()
        target.scheduler = WeakReference(self)
        let displayLink = CADisplayLink(target: target, selector: #selector(Target.displayLinkFired(_:)))
        displayLink.add(to: .main, forMode: .common)
        self.displayLink = displayLink
    }

    private func fire() {
        displayLink?.isPaused = true
        guard isRequested else { return }
        isRequested = false
        callCount += 1
        handler()
    }
}
