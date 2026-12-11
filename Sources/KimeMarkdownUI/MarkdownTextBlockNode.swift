import KimeCore
import KimeDisplay
import KimeLayout
import KimeMarkdown
import KimeNodes
import KimeText
import Synchronization
import UIKit

/// Paragraph or heading block (with optional heading divider).
final class MarkdownTextBlockNode: MarkdownBlockNode {
    nonisolated let textNode: MarkdownTextNode
    nonisolated private let dividerState = Mutex<Node?>(nil)
    nonisolated private let showsDivider = Mutex(false)

    nonisolated init(block: MarkdownBlock, environment: MarkdownEnvironment, context: MarkdownBlockContext) {
        textNode = MarkdownTextNode(environment: environment)
        super.init(block: block, kind: .text, environment: environment, context: context)
    }

    nonisolated private func ensureDivider() -> Node {
        dividerState.withLock { existing in
            if let existing {
                return existing
            }
            let node = Node()
            existing = node
            return node
        }
    }

    nonisolated override func apply(block: MarkdownBlock, previous: MarkdownBlock?, context: MarkdownBlockContext) {
        let resolved = environment.resolvedStyle
        let style = resolved.style
        var builder = MarkdownTextBuilder(environment: environment, resolved: resolved)
        var paragraph = ParagraphOptions(isRightToLeft: environment.isRightToLeft)
        var isHeader = false
        var showsDivider = false
        switch block.content {
        case .heading(let level, let inlines):
            let heading = style.heading(level: level)
            paragraph.lineSpacing = heading.text.lineSpacing
            builder.append(
                inlines,
                format: InlineFormat(baseFont: resolved.heading(level: level), color: heading.text.color)
            )
            isHeader = true
            showsDivider = heading.showsDivider
        case .paragraph(let inlines):
            paragraph.lineSpacing = style.body.lineSpacing
            var format = Self.bodyFormat(resolved: resolved, context: context)
            if context.isCheckedTaskItem, style.list.strikesThroughCheckedItems {
                format.isStrikethrough = true
                format.color = .secondaryLabel
            }
            builder.append(inlines, format: format)
        default:
            break
        }
        let text = builder.finish(paragraph: paragraph)
        textNode.set(text: text)
        textNode.updateAccessibility { $0.isHeader = isHeader }
        if showsDivider {
            let divider = ensureDivider()
            divider.backgroundColor = style.thematicBreak.color
            divider.style.height = Dimension(points: max(style.thematicBreak.thickness, 0.5))
        }
        self.showsDivider.withLock { $0 = showsDivider }
        requestResources(text)
    }

    nonisolated static func bodyFormat(resolved: ResolvedMarkdownStyle, context: MarkdownBlockContext) -> InlineFormat {
        let style = resolved.style
        let color = context.quoteDepth > 0 ? (style.blockQuote.textColor ?? style.body.color) : style.body.color
        return InlineFormat(baseFont: resolved.body, color: color)
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        guard showsDivider.withLock({ $0 }), let divider = dividerState.withLock({ $0 }) else {
            return InsetLayout(insets: .zero, child: textNode)
        }
        return Column(alignment: .stretch, spacing: 6) {
            textNode
            divider
        }
    }

    nonisolated override var textSegments: [MarkdownTextSegment] {
        [MarkdownTextSegment(node: textNode, role: .content, separator: .none)]
    }

    nonisolated override var backedChildren: [Node] {
        if let divider = dividerState.withLock({ $0 }) {
            return [textNode, divider]
        }
        return [textNode]
    }
}

/// Block quote with a leading accent bar.
final class MarkdownQuoteBlockNode: MarkdownBlockNode {
    nonisolated let bar = Node()
    nonisolated let childState = Mutex<[MarkdownBlockNode]>([])

    nonisolated var children: [MarkdownBlockNode] {
        childState.withLock { $0 }
    }

    nonisolated override func apply(block: MarkdownBlock, previous: MarkdownBlock?, context: MarkdownBlockContext) {
        guard case .blockQuote(let blocks) = block.content else { return }
        let style = environment.style
        var inner = context
        inner.quoteDepth += 1
        inner.isInTightList = false
        inner.isCheckedTaskItem = false
        let nodes = MarkdownBlockChildren.reconcile(
            children, blocks: blocks, environment: environment, context: inner, parent: self, restyle: previous == nil
        )
        MarkdownBlockChildren.applySpacing(nodes, style: style)
        childState.withLock { $0 = nodes }
        bar.backgroundColor = style.blockQuote.barColor
        bar.style.width = Dimension(points: style.blockQuote.barWidth)
        bar.cornerRadius = style.blockQuote.barWidth / 2
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let quote = environment.style.blockQuote
        return MarkdownLeadingLayout(
            leading: bar, content: MarkdownColumnLayout(children: children),
            leadingWidth: quote.barWidth, spacing: quote.spacing, stretchesLeading: true
        )
    }

    nonisolated override var textSegments: [MarkdownTextSegment] {
        MarkdownBlockChildren.textSegments(children, separator: .paragraph)
    }

    nonisolated override var backedChildren: [Node] {
        [bar] + children
    }
}

/// Thematic break horizontal rule.
final class MarkdownRuleBlockNode: MarkdownBlockNode {
    nonisolated let line = Node()

    nonisolated override func apply(block: MarkdownBlock, previous: MarkdownBlock?, context: MarkdownBlockContext) {
        let style = environment.style.thematicBreak
        line.isAccessibilityElement = false
        line.backgroundColor = style.color
        line.style.height = Dimension(points: max(style.thickness, 0.5))
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let vertical = environment.style.thematicBreak.verticalPadding
        return InsetLayout(insets: LayoutInsets(top: vertical, bottom: vertical), child: line)
    }

    nonisolated override var backedChildren: [Node] {
        [line]
    }
}

/// Raw HTML block (rendered as source text or collapsed).
final class MarkdownHTMLBlockNode: MarkdownBlockNode {
    nonisolated let textNode: MarkdownTextNode
    nonisolated private let showsSource = Mutex(false)

    nonisolated init(block: MarkdownBlock, environment: MarkdownEnvironment, context: MarkdownBlockContext) {
        textNode = MarkdownTextNode(environment: environment)
        super.init(block: block, kind: .html, environment: environment, context: context)
    }

    nonisolated override func apply(block: MarkdownBlock, previous: MarkdownBlock?, context: MarkdownBlockContext) {
        guard case .html(let html) = block.content else { return }
        let resolved = environment.resolvedStyle
        let style = resolved.style.html
        let visible = MarkdownBlockSpacing.showsHTMLSource(html, style: style)
        showsSource.withLock { $0 = visible }
        var builder = MarkdownTextBuilder(environment: environment, resolved: resolved)
        if visible {
            builder.append(
                text: MarkdownBlockSpacing.trimmedHTMLSource(html),
                format: InlineFormat(baseFont: resolved.html, color: style.color)
            )
        }
        textNode.set(text: builder.finish(paragraph: ParagraphOptions(isRightToLeft: environment.isRightToLeft)))
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        showsSource.withLock { $0 } ? InsetLayout(insets: .zero, child: textNode) : nil
    }

    nonisolated override func size(fitting: CGSize) -> CGSize {
        .zero
    }

    nonisolated override var isCollapsed: Bool {
        !showsSource.withLock { $0 }
    }

    nonisolated override var backedChildren: [Node] {
        [textNode]
    }

    nonisolated override var textSegments: [MarkdownTextSegment] {
        showsSource.withLock { $0 } ? [MarkdownTextSegment(node: textNode, role: .content, separator: .none)] : []
    }
}

/// `<details>` disclosure block with summary row and collapsible body.
final class MarkdownDetailsBlockNode: MarkdownBlockNode {
    nonisolated let summaryNode: MarkdownTextNode
    nonisolated let summaryRow: MarkdownTapNode
    nonisolated private let state = Mutex<(children: [MarkdownBlockNode], isOpen: Bool)>(([], false))

    nonisolated init(block: MarkdownBlock, environment: MarkdownEnvironment, context: MarkdownBlockContext) {
        summaryNode = MarkdownTextNode(environment: environment)
        summaryRow = MarkdownTapNode(content: summaryNode)
        super.init(block: block, kind: .details, environment: environment, context: context)
        summaryRow.isAccessibilityElement = true
        summaryRow.accessibilityTraits = .button
        summaryRow.set(action: { [weak self] in self?.toggle() })
    }

    nonisolated var isOpen: Bool {
        state.withLock { $0.isOpen }
    }

    nonisolated var children: [MarkdownBlockNode] {
        state.withLock { $0.children }
    }

    nonisolated override var needsOwnView: Bool {
        true
    }

    nonisolated override var backedChildren: [Node] {
        [summaryRow] + children
    }

    nonisolated override func apply(block: MarkdownBlock, previous: MarkdownBlock?, context: MarkdownBlockContext) {
        guard case .details(let details) = block.content else { return }
        let style = environment.style
        let isOpen = environment.isDetailsOpen(id: block.id) ?? details.isOpen
        updateSummary(details: details, isOpen: isOpen)
        var inner = context
        inner.isInTightList = false
        inner.isCheckedTaskItem = false
        let nodes = MarkdownBlockChildren.reconcile(
            children, blocks: details.blocks, environment: environment, context: inner, parent: self,
            restyle: previous == nil
        )
        MarkdownBlockChildren.applySpacing(nodes, style: style)
        state.withLock { $0 = (nodes, isOpen) }
    }

    nonisolated private func updateSummary(details: MarkdownDetails, isOpen: Bool) {
        let resolved = environment.resolvedStyle
        let style = resolved.style.details
        let font = resolved.summary
        var builder = MarkdownTextBuilder(environment: environment, resolved: resolved)
        let symbol = isOpen ? "chevron.down" : (environment.isRightToLeft ? "chevron.left" : "chevron.right")
        if let attachment = MarkdownTextBuilder.symbolAttachment(
            symbol, pointSize: font.pointSize * 0.7, weight: .semibold, color: style.disclosureColor, font: font,
            env: environment, contentMode: .center, minWidth: font.pointSize * 0.8, trailingSpace: true, backing: ""
        ) {
            builder.append(attachment: attachment)
        }
        let summary = details.summary.isEmpty ? [MarkdownInline.text("Details")] : details.summary
        builder.append(summary, format: InlineFormat(baseFont: font, color: style.summary.color))
        let text = builder.finish(paragraph: ParagraphOptions(
            lineSpacing: style.summary.lineSpacing, isRightToLeft: environment.isRightToLeft
        ))
        summaryNode.set(text: text)
        summaryNode.updateAccessibility { $0.isHidden = true }
        let label = summary.plainText
        let value = isOpen ? "Expanded" : "Collapsed"
        summaryRow.performOnMainIfLoaded { [weak summaryRow] in
            summaryRow?.accessibilityLabel = label
            summaryRow?.accessibilityValue = value
        }
        requestResources(text)
    }

    @MainActor func toggle() {
        let block = block
        guard case .details(let details) = block.content else { return }
        let isOpen = !state.withLock { $0.isOpen }
        environment.set(detailsOpen: isOpen, id: block.id)
        applyLock.withLock { _ in
            updateSummary(details: details, isOpen: isOpen)
            state.withLock { $0.isOpen = isOpen }
        }
        blockLayoutDidChange()
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let (children, isOpen) = state.withLock { $0 }
        guard isOpen, !children.isEmpty else { return InsetLayout(insets: .zero, child: summaryRow) }
        let style = environment.style
        let body = InsetLayout(
            insets: LayoutInsets(top: style.blockSpacing, left: style.details.indent),
            child: MarkdownColumnLayout(children: children)
        )
        return MarkdownColumnLayout(children: [summaryRow, body])
    }

    nonisolated override var textSegments: [MarkdownTextSegment] {
        let (children, isOpen) = state.withLock { ($0.children, $0.isOpen) }
        let body = isOpen ? MarkdownBlockChildren.textSegments(children, separator: .paragraph) : []
        return [MarkdownTextSegment(node: summaryNode, role: .content, separator: body.isEmpty ? .none : .paragraph)] +
            body
    }
}

/// Hosts a custom node returned by `blockNodeProvider`.
final class MarkdownCustomBlockNode: MarkdownBlockNode {
    nonisolated private let provided: Mutex<Node>

    nonisolated init(
        block: MarkdownBlock,
        provided node: Node,
        environment: MarkdownEnvironment,
        context: MarkdownBlockContext
    ) {
        provided = Mutex(node)
        super.init(block: block, kind: .custom, environment: environment, context: context)
    }

    nonisolated var providedNode: Node {
        provided.withLock { $0 }
    }

    nonisolated func update(block newBlock: MarkdownBlock, provided node: Node, restyle: Bool = false) {
        let changed = blockState.withLock { state -> Bool in
            let diff = state.block.content != newBlock.content
            state.block = newBlock
            return diff
        }
        let replaced = provided.withLock { current -> Bool in
            guard current !== node else { return false }
            current = node
            return true
        }
        guard replaced || changed || restyle else { return }
        node.invalidateLayout()
        invalidateLayout()
        setNeedsLayout()
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        InsetLayout(insets: .zero, child: providedNode)
    }

    nonisolated override var needsOwnView: Bool {
        true
    }

    nonisolated override var textSegments: [MarkdownTextSegment] {
        (providedNode as? MarkdownBlockNode)?.textSegments ?? []
    }
}

/// Control wrapper invoking a closure on tap or VoiceOver activation.
final class MarkdownTapNode: ControlNode, MarkdownBackedNode {
    nonisolated let content: Node
    nonisolated private let action = Mutex<(@MainActor @Sendable () -> Void)?>(nil)

    nonisolated init(content: Node) {
        self.content = content
        super.init()
        managesSubnodes = true
        content.isUserInteractionEnabled = false
        onTap { [weak self] _ in self?.action.withLock { $0 }?() }
    }

    nonisolated var needsOwnView: Bool {
        action.withLock { $0 != nil }
    }

    nonisolated var backedChildren: [Node] {
        [content]
    }

    nonisolated func set(action newAction: (@MainActor @Sendable () -> Void)?) {
        let enabled = newAction != nil
        action.withLock { $0 = newAction }
        performOnMainIfLoaded { [weak self] in self?.isUserInteractionEnabled = enabled }
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        InsetLayout(insets: .zero, child: content)
    }

    @MainActor override func accessibilityActivate() -> Bool {
        guard let action = action.withLock({ $0 }) else { return false }
        action()
        return true
    }
}
