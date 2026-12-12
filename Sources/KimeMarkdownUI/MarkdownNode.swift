import KimeCore
import KimeDisplay
import KimeLayout
import KimeMarkdown
import KimeNodes
import Synchronization
import UIKit

/// Shows a Markdown document as a vertical column of `MarkdownBlockNode`s.
open class MarkdownNode: Node, MarkdownBlockParent, MarkdownRendering, MarkdownRenderingHost {
    struct State: Sendable {
        var document = MarkdownDocument()
        var shownDocument = MarkdownDocument()
        var isStreaming = false
        var streamMatchesDocument = true
        var blockNodes: [MarkdownBlockNode] = []
        var stream: MarkdownStream
        var options: MarkdownOptions
        var appliedTraits: MarkdownEnvironment.Traits?
    }

    public nonisolated let environment: MarkdownEnvironment
    nonisolated let state: Mutex<State>
    nonisolated let updateLock = Mutex(0)
    nonisolated let selectionStorage = MarkdownSelectionStorage()

    public nonisolated init(document: MarkdownDocument = MarkdownDocument(), style: MarkdownStyle = .default) {
        environment = MarkdownEnvironment(style: style)
        state = Mutex(State(stream: MarkdownStream(options: .default), options: .default))
        super.init()
        managesSubnodes = true
        self.document = document
    }

    public nonisolated init(document: MarkdownDocument, environment: MarkdownEnvironment) {
        self.environment = environment
        state = Mutex(State(stream: MarkdownStream(options: .default), options: .default))
        super.init()
        managesSubnodes = true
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
        get { state.withLock { $0.document } }
        set {
            updateLock.withLock { generation in
                generation += 1
                state.withLock {
                    $0.isStreaming = false
                    $0.streamMatchesDocument = false
                }
                applyLocked(document: newValue, restyle: false)
            }
        }
    }

    public nonisolated var options: MarkdownOptions {
        get { state.withLock { $0.options } }
        set { state.withLock { $0.options = newValue } }
    }

    public nonisolated func set(markdown: String) {
        _ = replaceInput(markdown)
    }

    nonisolated func replaceInput(_ markdown: String) -> Int {
        updateLock.withLock { generation in
            generation += 1
            var stream = MarkdownStream(options: options)
            stream.append(markdown)
            state.withLock {
                $0.stream = stream
                $0.isStreaming = false
                $0.streamMatchesDocument = true
            }
            applyLocked(document: stream.document, restyle: false)
            return generation
        }
    }

    public nonisolated func append(markdown: String) {
        _ = appendInput(markdown, generation: nil)
    }

    nonisolated func appendInput(_ markdown: String, generation: Int?) -> Bool {
        updateLock.withLock { current in
            guard generation == nil || current == generation else { return false }
            if generation == nil { current += 1 }
            var (stream, wasInSync) = state.withLock { ($0.stream, $0.streamMatchesDocument) }
            stream.append(markdown)
            let firstChanged: Int? = wasInSync && stream.removedBlockIDs.isEmpty
                ? (stream.changedBlockIndexes.first ?? stream.document.blocks.count)
                : nil
            state.withLock {
                $0.stream = stream
                $0.isStreaming = true
                $0.streamMatchesDocument = true
            }
            MarkdownStreamingUpdate.perform {
                applyLocked(document: stream.document, restyle: false, firstChangedIndex: firstChanged)
            }
            return true
        }
    }

    public nonisolated func finishStreaming() {
        finishInput(generation: nil)
    }

    nonisolated func finishInput(generation: Int?) {
        updateLock.withLock { current in
            guard generation == nil || current == generation else { return }
            current += 1
            let document = state.withLock { state -> MarkdownDocument? in
                guard state.isStreaming else { return nil }
                state.isStreaming = false
                return state.document
            }
            if let document {
                applyLocked(document: document, restyle: false)
            }
        }
    }

    public nonisolated var blockNodes: [MarkdownBlockNode] {
        state.withLock { $0.blockNodes }
    }

    // MARK: Updating

    nonisolated func apply(document: MarkdownDocument, restyle: Bool) {
        updateLock.withLock { _ in applyLocked(document: document, restyle: restyle) }
    }

    nonisolated func applyLocked(document: MarkdownDocument, restyle: Bool, firstChangedIndex: Int? = nil) {
        let (old, oldDocument, oldShown, isStreaming) = state.withLock {
            ($0.blockNodes, $0.document, $0.shownDocument, $0.isStreaming)
        }
        let shown = isStreaming ? MarkdownStreamingTail.shownResult(document).document : document
        state.withLock { $0.document = document }

        let unchangedPrefix: Int
        if !restyle, let firstChangedIndex {
            let oldUntrimmed = max(oldDocument.blocks.count - 1, 0)
            let newUntrimmed = max(document.blocks.count - 1, 0)
            unchangedPrefix = min(firstChangedIndex, oldUntrimmed, newUntrimmed, old.count, shown.blocks.count)
            guard oldShown.blocks.count != shown.blocks.count
                || oldShown.blocks[unchangedPrefix...] != shown.blocks[unchangedPrefix...] else { return }
        } else {
            unchangedPrefix = 0
            guard restyle || oldShown != shown else { return }
        }

        let nodes = MarkdownBlockChildren.reconcile(
            old,
            blocks: shown.blocks,
            environment: environment,
            context: .topLevel,
            parent: self,
            restyle: restyle,
            unchangedPrefix: unchangedPrefix
        )
        MarkdownBlockChildren.applySpacing(nodes, style: environment.style, from: unchangedPrefix)
        state.withLock {
            $0.shownDocument = shown
            $0.blockNodes = nodes
        }
        invalidateLayout()
        setNeedsLayout()
        selectionContentDidChange()
    }

    nonisolated func restyle() {
        apply(document: document, restyle: true)
    }

    nonisolated func rebuildAll() {
        updateLock.withLock { _ in
            let document = state.withLock { state -> MarkdownDocument in
                state.blockNodes = []
                state.shownDocument = MarkdownDocument()
                return state.document
            }
            applyLocked(document: document, restyle: false)
        }
    }

    nonisolated func blockLayoutDidChange() {
        invalidateLayoutFromAbove()
        setNeedsLayout()
    }

    // MARK: Layout & traits

    nonisolated open override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        MarkdownColumnLayout(children: blockNodes)
    }

    @MainActor open override func didLoad() {
        super.didLoad()
        selectionDidLoad()
        MarkdownScrollerNode.scheduleWarmIfNeeded()
    }

    @MainActor open override func layout() {
        super.layout()
        selectionDidLayout()
    }

    nonisolated open override func asyncTraitCollectionDidChange(previous: TraitCollection) {
        super.asyncTraitCollectionDidChange(previous: previous)
        updateTraits()
    }

    nonisolated func updateTraits() {
        let traits = MarkdownEnvironment.Traits(traitCollection: traitCollection)
        let changed = state.withLock { state -> Bool in
            guard state.appliedTraits != traits else { return false }
            state.appliedTraits = traits
            return true
        }
        if changed, environment.update(traits: traits) {
            restyle()
        }
    }

    nonisolated var textSegments: [MarkdownTextSegment] {
        MarkdownBlockChildren.textSegments(blockNodes, separator: .paragraph)
    }
}
