import KimeCore
import KimeDisplay
import KimeLayout
import KimeMarkdown
import KimeNodes
import KimeText
import Synchronization
import UIKit

enum MarkdownBlockKind: Sendable, Hashable {
    case text, image, list, quote, code, table, rule, math, details, html, custom

    init(content: MarkdownBlock.Content) {
        switch content {
        case .paragraph(let inlines): self = Self.blockImage(in: inlines) == nil ? .text : .image
        case .heading: self = .text
        case .blockQuote: self = .quote
        case .list: self = .list
        case .codeBlock: self = .code
        case .table: self = .table
        case .thematicBreak: self = .rule
        case .mathBlock: self = .math
        case .details: self = .details
        case .html: self = .html
        }
    }

    static func blockImage(in inlines: [MarkdownInline]) -> (image: MarkdownImage, link: MarkdownLink?)? {
        var found: (image: MarkdownImage, link: MarkdownLink?)?
        for inline in inlines {
            switch inline {
            case .text(let text) where text.allSatisfy(\.isWhitespace): continue
            case .softBreak, .lineBreak: continue
            case .image(let image) where found == nil: found = (image, nil)
            case .link(let link) where found == nil:
                guard let inner = blockImage(in: link.content), inner.link == nil else { return nil }
                found = (inner.image, link)
            default: return nil
            }
        }
        return found
    }
}

struct MarkdownBlockContext: Sendable, Hashable {
    var listDepth = 0
    var quoteDepth = 0
    var isInTightList = false
    var isCheckedTaskItem = false

    static let topLevel = MarkdownBlockContext()
}

protocol MarkdownBlockParent: AnyObject, Sendable {
    nonisolated func blockLayoutDidChange()
}

enum MarkdownTextRole: Sendable, Hashable { case content, listMarker, codeHeader }
enum MarkdownTextSeparator: Sendable, Hashable { case none, newline, paragraph, tab }

struct MarkdownCanvasTextSegment: Sendable {
    let owner: Node
    let slot: Int
    let text: AttributedText
    let frame: CGRect
    let layout: TextLayout?
}

struct MarkdownTextSegment: Sendable {
    enum Target: Sendable {
        case node(TextNode)
        case canvas(MarkdownCanvasTextSegment)

        var text: AttributedText {
            switch self {
            case .node(let node): node.attributedText ?? .empty
            case .canvas(let segment): segment.text
            }
        }
    }

    let target: Target
    let role: MarkdownTextRole
    var separator: MarkdownTextSeparator

    nonisolated init(node: TextNode, role: MarkdownTextRole, separator: MarkdownTextSeparator) {
        target = .node(node)
        self.role = role
        self.separator = separator
    }

    nonisolated init(canvas: MarkdownCanvasTextSegment, role: MarkdownTextRole, separator: MarkdownTextSeparator) {
        target = .canvas(canvas)
        self.role = role
        self.separator = separator
    }
}

/// Renders one block of a Markdown document and updates in place when its content changes.
public class MarkdownBlockNode: Node, MarkdownBlockParent, MarkdownBackedNode {
    struct BlockState: Sendable {
        var block: MarkdownBlock
        var context: MarkdownBlockContext
        var parent: WeakReference<Node>?
    }

    public nonisolated let environment: MarkdownEnvironment
    nonisolated let kind: MarkdownBlockKind
    nonisolated let blockState: Mutex<BlockState>
    nonisolated let applyLock = Mutex(())
    nonisolated let layoutComputations = Atomic<Int>(0)
    nonisolated private let keepsView: Atomic<Bool>
    nonisolated private let allChildrenViewBacked = Atomic<Bool>(false)
    nonisolated private let validBacking = Atomic<Bool>(true)

    nonisolated init(
        block: MarkdownBlock,
        kind: MarkdownBlockKind? = nil,
        environment: MarkdownEnvironment,
        context: MarkdownBlockContext,
        keepsSubtreeViewsDuringStreaming: Bool = true
    ) {
        self.environment = environment
        self.kind = kind ?? MarkdownBlockKind(content: block.content)
        blockState = Mutex(BlockState(block: block, context: context))
        keepsView = Atomic(MarkdownStreamingUpdate.isActive && keepsSubtreeViewsDuringStreaming)
        super.init()
        managesSubnodes = true
    }

    public nonisolated var block: MarkdownBlock {
        blockState.withLock { $0.block }
    }

    public nonisolated static func node(
        block: MarkdownBlock,
        reusing node: MarkdownBlockNode?,
        environment: MarkdownEnvironment
    ) -> MarkdownBlockNode {
        let result = Self.node(block: block, reusing: node, environment: environment, context: .topLevel)
        if !result.requiresView {
            result.requireView()
        }
        return result
    }

    public nonisolated func canUpdate(block newBlock: MarkdownBlock) -> Bool {
        newBlock.id == block.id && (kind == .custom || MarkdownBlockKind(content: newBlock.content) == kind)
    }

    @discardableResult public nonisolated func update(block newBlock: MarkdownBlock) -> Bool {
        precondition(canUpdate(block: newBlock), "MarkdownBlockNode cannot show block \(newBlock.id) of another kind")
        let previous = blockState.withLock { state -> MarkdownBlock? in
            let previous = state.block
            let contentChanged = previous.content != newBlock.content
            if contentChanged || previous.sourceRange != newBlock.sourceRange {
                state.block = newBlock
            }
            return contentChanged ? previous : nil
        }
        guard let previous else { return false }
        rebuild(previous: previous)
        return true
    }

    public nonisolated func restyle() {
        rebuild(previous: nil)
    }

    // MARK: Subclass hooks & backing

    nonisolated func apply(block: MarkdownBlock, previous: MarkdownBlock?, context: MarkdownBlockContext) {}
    nonisolated var textSegments: [MarkdownTextSegment] {
        []
    }

    nonisolated var containerNodes: [Node] {
        []
    }

    nonisolated var isCollapsed: Bool {
        false
    }

    nonisolated var needsOwnView: Bool {
        false
    }

    nonisolated var backedChildren: [Node] {
        []
    }

    nonisolated var requiresView: Bool {
        keepsView.load(ordering: .relaxed)
    }

    nonisolated var hasValidBacking: Bool {
        validBacking.load(ordering: .relaxed)
    }

    nonisolated func requireView() {
        keepsView.store(true, ordering: .relaxed)
        updateBacking(force: true)
    }

    nonisolated func updateBacking(force: Bool = false) {
        let keeps = keepsView.load(ordering: .relaxed)
        if !force, keeps, allChildrenViewBacked.load(ordering: .relaxed) {
            validBacking.store(true, ordering: .relaxed)
            return
        }
        let valid = MarkdownNodeBacking.update(root: self)
        validBacking.store(valid, ordering: .relaxed)
        guard valid, keeps else { return }
        allChildrenViewBacked.store(true, ordering: .relaxed)
    }

    // MARK: Internal

    nonisolated var context: MarkdownBlockContext {
        blockState.withLock { $0.context }
    }

    nonisolated var parent: (any MarkdownBlockParent)? {
        blockState.withLock { $0.parent?.object } as? any MarkdownBlockParent
    }

    nonisolated func set(parent: Node?) {
        blockState.withLock { $0.parent = parent.map { WeakReference($0) } }
    }

    nonisolated func rebuild(previous: MarkdownBlock?) {
        updateLayoutDirection(rightToLeft: environment.isRightToLeft)
        let isOutermost = !MarkdownNodeBacking.isBuildingParent
        applyLock.withLock { _ in
            let (block, context) = blockState.withLock { ($0.block, $0.context) }
            MarkdownNodeBacking.$isBuildingParent.withValue(true) {
                apply(block: block, previous: previous, context: context)
            }
        }
        if isOutermost {
            updateBacking()
            guard hasValidBacking else { return }
        }
        invalidateContainers()
        invalidateLayout()
        setNeedsLayout()
    }

    nonisolated func invalidateContainers() {
        for node in containerNodes {
            node.invalidateLayout()
            node.setNeedsLayout()
        }
    }

    nonisolated func resourceDidLoad() {
        performOnMainIfLoaded { [weak self] in
            guard let self else { return }
            rebuild(previous: nil)
            blockLayoutDidChange()
        }
    }

    nonisolated func requestResources(_ text: MarkdownText) {
        environment.loadResources(text, owner: ObjectIdentifier(self)) { [weak self] in self?.resourceDidLoad() }
    }

    nonisolated func blockLayoutDidChange() {
        invalidateContainers()
        invalidateLayout()
        if let parent {
            parent.blockLayoutDidChange()
        } else {
            invalidateLayoutFromAbove()
        }
    }

    nonisolated public override func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        layoutComputations.add(1, ordering: .relaxed)
        var range = sizeRange
        if range.max.width.isFinite {
            range.min.width = range.max.width
        }
        return super.computeLayout(sizeRange: range)
    }

    nonisolated static func node(
        block: MarkdownBlock,
        reusing node: MarkdownBlockNode?,
        environment: MarkdownEnvironment,
        context: MarkdownBlockContext,
        restyle: Bool = false
    ) -> MarkdownBlockNode {
        if let node, !restyle, node.hasValidBacking, node.kind != .custom || environment.blockNodeProvider != nil {
            let matchesUnchanged = node.blockState.withLock { state -> Bool in
                guard state.block.id == block.id, state.block.content == block.content else { return false }
                if state.block.sourceRange != block.sourceRange {
                    state.block = block
                }
                return true
            }
            guard !matchesUnchanged else { return node }
        }
        if let provided = environment.blockNodeProvider?(block) {
            if let host = node as? MarkdownCustomBlockNode, host.block.id == block.id {
                host.update(block: block, provided: provided, restyle: restyle)
                return host
            }
            return MarkdownCustomBlockNode(block: block, provided: provided, environment: environment, context: context)
        }
        if let node, node.kind != .custom, node.canUpdate(block: block) {
            node.update(block: block)
            guard !node.hasValidBacking else { return node }
        }
        return make(block: block, environment: environment, context: context)
    }

    nonisolated static func make(
        block: MarkdownBlock,
        environment: MarkdownEnvironment,
        context: MarkdownBlockContext
    ) -> MarkdownBlockNode {
        let node: MarkdownBlockNode = switch MarkdownBlockKind(content: block.content) {
        case .text: MarkdownTextBlockNode(block: block, environment: environment, context: context)
        case .image: MarkdownImageBlockNode(block: block, environment: environment, context: context)
        case .list: MarkdownListBlockNode(block: block, environment: environment, context: context)
        case .quote: MarkdownQuoteBlockNode(block: block, environment: environment, context: context)
        case .code: MarkdownCodeBlockNode(block: block, environment: environment, context: context)
        case .table: MarkdownTableBlockNode(block: block, environment: environment, context: context)
        case .rule: MarkdownRuleBlockNode(block: block, environment: environment, context: context)
        case .math: MarkdownMathBlockNode(block: block, environment: environment, context: context)
        case .details: MarkdownDetailsBlockNode(block: block, environment: environment, context: context)
        case .html: MarkdownHTMLBlockNode(block: block, environment: environment, context: context)
        case .custom: preconditionFailure("custom blocks come from the provider")
        }
        node.rebuild(previous: nil)
        return node
    }
}

/// Reconciles child block nodes by ID, applies block spacing, and aggregates text segments.
enum MarkdownBlockChildren {
    nonisolated static func reconcile(
        _ old: [MarkdownBlockNode],
        blocks: [MarkdownBlock],
        environment: MarkdownEnvironment,
        context: MarkdownBlockContext,
        parent: Node,
        restyle: Bool,
        unchangedPrefix: Int = 0
    ) -> [MarkdownBlockNode] {
        let prefix = restyle ? 0 : min(max(unchangedPrefix, 0), old.count, blocks.count)
        let oldSuffix = old[prefix...]
        var nodes: [MarkdownBlockNode] = []
        nodes.reserveCapacity(blocks.count)
        if prefix > 0 {
            nodes.append(contentsOf: old[..<prefix])
        }

        let usesDictionary = oldSuffix.count > 1
        var available: [MarkdownBlockID: MarkdownBlockNode] = [:]
        if usesDictionary {
            available.reserveCapacity(oldSuffix.count)
            for node in oldSuffix {
                available[node.block.id] = node
            }
        }
        var singleOld: MarkdownBlockNode? = oldSuffix.count == 1 ? oldSuffix.first : nil

        for block in blocks[prefix...] {
            let existing: MarkdownBlockNode?
            if usesDictionary {
                existing = available.removeValue(forKey: block.id)
            } else if let candidate = singleOld, candidate.block.id == block.id {
                existing = candidate
                singleOld = nil
            } else {
                existing = nil
            }
            let contextChanged = existing.map { node -> Bool in
                guard node.context != context else { return false }
                node.blockState.withLock { $0.context = context }
                return true
            } ?? false
            var node = MarkdownBlockNode.node(
                block: block,
                reusing: existing,
                environment: environment,
                context: context
            )
            if node === existing, restyle || contextChanged {
                node.restyle()
                if !node.hasValidBacking {
                    node = MarkdownBlockNode.node(
                        block: block,
                        reusing: nil,
                        environment: environment,
                        context: context
                    )
                }
            }
            node.set(parent: parent)
            nodes.append(node)
        }
        return nodes
    }

    nonisolated static func applySpacing(
        _ nodes: [MarkdownBlockNode],
        style: MarkdownStyle,
        blockSpacing: CGFloat? = nil,
        from startIndex: Int = 0
    ) {
        let start = max(0, min(startIndex, nodes.count))
        guard start < nodes.count else { return }
        let spacings = MarkdownBlockSpacing.spacingsBefore(
            count: nodes.count, style: style, blockSpacing: blockSpacing ?? style.blockSpacing,
            from: start, blockAt: { nodes[$0].block }, isCollapsed: { nodes[$0].isCollapsed }
        )
        for (offset, spacing) in spacings.enumerated() where nodes[start + offset].style.spacingBefore != spacing {
            nodes[start + offset].style.spacingBefore = spacing
        }
    }

    nonisolated static func textSegments(
        _ nodes: [MarkdownBlockNode],
        separator: MarkdownTextSeparator
    ) -> [MarkdownTextSegment] {
        var segments: [MarkdownTextSegment] = []
        for node in nodes {
            let blockSegments = node.textSegments
            guard !blockSegments.isEmpty else { continue }
            if !segments.isEmpty {
                segments[segments.count - 1].separator = separator
            }
            segments.append(contentsOf: blockSegments)
        }
        return segments
    }
}

extension Node {
    nonisolated func performOnMainIfLoaded(_ body: @escaping @Sendable () -> Void) {
        if MainThread.isCurrent || !isLoaded {
            body()
        } else {
            MainThread.perform(body)
        }
    }

    nonisolated func updateLayoutDirection(rightToLeft: Bool) {
        let attribute: UISemanticContentAttribute = rightToLeft ? .forceRightToLeft : .forceLeftToRight
        let current = MainThread.isCurrent || !isLoaded
            ? semanticContentAttribute
            : MainThreadAssertions.withDisabled { semanticContentAttribute }
        guard current != attribute else { return }
        semanticContentAttribute = attribute
    }

    nonisolated func invalidateLayoutFromAbove() {
        invalidateLayout()
        guard !isLoaded else {
            MainThread.perform { [weak self] in self?.setNeedsLayoutFromAbove() }
            return
        }
        var ancestor = supernode
        while let node = ancestor {
            node.invalidateLayout()
            ancestor = node.supernode
        }
    }
}
