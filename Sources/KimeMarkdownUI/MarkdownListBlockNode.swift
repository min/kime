import CoreGraphics
import CoreText
import KimeCore
import KimeDisplay
import KimeLayout
import KimeMarkdown
import KimeNodes
import KimeText
import Synchronization
import UIKit

/// Ordered, bullet, or task list block.
///
/// Static, non-interactive lists whose items contain only paragraphs and nested lists are painted
/// onto a single `MarkdownListCanvasNode` layer (mounting a `MarkdownTextNode` subnode only for
/// items that contain links). Interactive task lists, complex nested blocks, and actively streaming
/// lists use per-item `MarkdownListItemNode`s so streaming appends only touch the trailing item.
final class MarkdownListBlockNode: MarkdownBlockNode {
    private struct MarkerWidthKey: Hashable, Sendable {
        var marker: String
        var font: UIFont
    }

    private struct SymbolWidthKey: Hashable, Sendable {
        var name: String
        var pointSize: CGFloat
    }

    private struct State: Sendable {
        var items: [MarkdownListItemNode] = []
        var canvasNode: MarkdownListCanvasNode?
    }

    nonisolated private static let maxCanvasRows = 24
    nonisolated private static let markerWidthCache = BoundedCache<MarkerWidthKey, CGFloat>(limit: 128)
    nonisolated private static let symbolWidthCache = BoundedCache<SymbolWidthKey, CGFloat>(limit: 64)

    nonisolated private let state = Mutex(State())

    nonisolated var items: [MarkdownListItemNode] {
        state.withLock { $0.items }
    }

    nonisolated var canvasNode: MarkdownListCanvasNode? {
        state.withLock { $0.canvasNode }
    }

    nonisolated override func apply(block: MarkdownBlock, previous: MarkdownBlock?, context: MarkdownBlockContext) {
        guard case .list(let list) = block.content else { return }
        let resolved = environment.resolvedStyle
        let style = resolved.style
        let isStreaming = MarkdownStreamingUpdate.isActive

        if !isStreaming, let canvasRows = buildCanvasRowsIfEligible(
            list: list, context: context, resolved: resolved, style: style
        ) {
            let canvas = state.withLock { state -> MarkdownListCanvasNode in
                let node = state.canvasNode ?? MarkdownListCanvasNode(environment: environment)
                state.canvasNode = node
                state.items = []
                return node
            }
            canvas.update(rows: canvasRows, isRightToLeft: environment.isRightToLeft)
            for row in canvasRows {
                requestResources(row.content)
            }
            return
        }

        let bullet = list.isOrdered ? nil : style.list.bullet(depth: context.listDepth)
        let markers = list.isOrdered
            ? list.items.indices.map { Self.marker(list: list, index: $0, depth: context.listDepth, style: style) }
            : []
        let font = resolved.body
        let markerWidth = Self.markerColumnWidth(
            list: list, bullet: bullet, markers: markers, font: font, style: style
        )
        let currentItems = state.withLock { $0.items }
        var available = Dictionary(uniqueKeysWithValues: currentItems.map { ($0.id, $0) })
        let restyle = previous == nil
        let itemSpacing = list.isTight ? style.list.tightItemSpacing : style.list.looseItemSpacing
        let nodes: [MarkdownListItemNode] = list.items.enumerated().map { index, item in
            let node = available.removeValue(forKey: item.id) ?? MarkdownListItemNode(
                id: item.id,
                environment: environment
            )
            node.set(parent: self)
            let config = MarkdownListItemNode.Configuration(
                marker: bullet ?? markers[index], isOrdered: list.isOrdered, isTight: list.isTight,
                markerWidth: markerWidth, depth: context.listDepth, quoteDepth: context.quoteDepth
            )
            node.update(item: item, configuration: config, restyle: restyle)
            let spacing = index == 0 ? 0 : itemSpacing
            if node.style.spacingBefore != spacing {
                node.style.spacingBefore = spacing
            }
            return node
        }
        state.withLock {
            $0.items = nodes
            $0.canvasNode = nil
        }
    }

    nonisolated private func buildCanvasRowsIfEligible(
        list: MarkdownList,
        context: MarkdownBlockContext,
        resolved: ResolvedMarkdownStyle,
        style: MarkdownStyle
    ) -> [MarkdownListCanvasNode.Row]? {
        var rows: [MarkdownListCanvasNode.Row] = []
        let hasTaskToggle = environment.onTaskToggle != nil
        let rightToLeft = environment.isRightToLeft

        func collect(
            _ currentList: MarkdownList,
            depth: Int,
            indent: CGFloat,
            leadingSpacing: CGFloat
        ) -> Bool {
            let bullet = currentList.isOrdered ? nil : style.list.bullet(depth: depth)
            let markers = currentList.isOrdered
                ? currentList.items.indices
                .map { Self.marker(list: currentList, index: $0, depth: depth, style: style) }
                : []
            let font = resolved.body
            let markerWidth = Self.markerColumnWidth(
                list: currentList, bullet: bullet, markers: markers, font: font, style: style
            )
            let itemSpacing = currentList.isTight ? style.list.tightItemSpacing : style.list.looseItemSpacing
            let markerSpacing = style.list.markerSpacing
            let contentIndent = indent + markerWidth + markerSpacing

            for (index, item) in currentList.items.enumerated() {
                if hasTaskToggle, item.task != nil {
                    return false
                }
                let rowTopSpacing = index == 0 ? leadingSpacing : itemSpacing
                let markerString = bullet ?? markers[index]
                let markerAttributed = Self.buildMarkerText(
                    item: item,
                    marker: markerString,
                    isOrdered: currentList.isOrdered,
                    rightToLeft: rightToLeft,
                    resolved: resolved,
                    environment: environment
                )
                let spokenPrefix = Self.spokenMarker(
                    task: item.task, isOrdered: currentList.isOrdered, marker: markerString
                )

                var emittedMarker = false
                for (blockIndex, childBlock) in item.blocks.enumerated() {
                    let blockSpacingBefore = blockIndex == 0 ? rowTopSpacing : itemSpacing
                    switch childBlock.content {
                    case .paragraph(let inlines):
                        guard MarkdownBlockKind.blockImage(in: inlines) == nil else { return false }
                        if rows.count >= Self.maxCanvasRows {
                            return false
                        }
                        var builder = MarkdownTextBuilder(environment: environment, resolved: resolved)
                        var itemContext = context
                        itemContext.listDepth = depth + 1
                        itemContext.isInTightList = currentList.isTight
                        itemContext.isCheckedTaskItem = item.task == .checked
                        var format = MarkdownTextBlockNode.bodyFormat(resolved: resolved, context: itemContext)
                        if itemContext.isCheckedTaskItem, style.list.strikesThroughCheckedItems {
                            format.isStrikethrough = true
                            format.color = .secondaryLabel
                        }
                        builder.append(inlines, format: format)
                        let content = builder.finish(paragraph: ParagraphOptions(
                            lineSpacing: style.body.lineSpacing,
                            isRightToLeft: rightToLeft
                        ))
                        let markerForRow = emittedMarker ? nil : markerAttributed
                        let prefixForRow = emittedMarker ? nil : spokenPrefix
                        emittedMarker = true
                        var linkNode: MarkdownTextNode?
                        if !content.links.isEmpty {
                            let node = MarkdownTextNode(environment: environment)
                            node.set(text: content)
                            node.updateAccessibility { $0.prefix = prefixForRow }
                            linkNode = node
                        }
                        let plainText = MarkdownTextNode.cleanPlainText(
                            content.attributedText, range: nil, lineSeparator: " "
                        )
                        let accessibilityLabel: String = if let prefixForRow, !prefixForRow.isEmpty {
                            plainText.isEmpty ? prefixForRow : "\(prefixForRow), \(plainText)"
                        } else {
                            plainText
                        }
                        rows.append(MarkdownListCanvasNode.Row(
                            markerText: markerForRow,
                            markerIndent: indent,
                            markerWidth: markerWidth,
                            contentIndent: contentIndent,
                            spacingBefore: blockSpacingBefore,
                            content: content,
                            linkNode: linkNode,
                            accessibilityLabel: accessibilityLabel
                        ))
                    case .list(let nested):
                        if !emittedMarker {
                            // A list item whose first block is a nested list: keep marker alignment via node path.
                            return false
                        }
                        guard collect(
                            nested,
                            depth: depth + 1,
                            indent: contentIndent,
                            leadingSpacing: blockSpacingBefore
                        ) else {
                            return false
                        }
                    default:
                        return false
                    }
                }
                if !emittedMarker {
                    // Empty list item (rare): fall back to node path.
                    return false
                }
            }
            return true
        }

        guard collect(list, depth: context.listDepth, indent: 0, leadingSpacing: 0) else { return nil }
        return rows
    }

    nonisolated static func markerColumnWidth(
        list: MarkdownList,
        bullet: String?,
        markers: [String],
        font: UIFont,
        style: MarkdownStyle
    ) -> CGFloat {
        var widest: CGFloat = list.items.isEmpty ? 0
            : (bullet.map { Self.width(of: $0, font: font) } ?? markers.reduce(0) { max(
                $0,
                Self.width(of: $1, font: font)
            ) })
        if list.items.contains(where: { $0.task != nil }) {
            let pointSize = font.pointSize * 0.95
            for name in [style.list.checkedSymbol, style.list.uncheckedSymbol] {
                widest = max(widest, Self.symbolWidth(name: name, pointSize: pointSize))
            }
        }
        return max(style.list.minimumMarkerWidth, widest).rounded(.up)
    }

    nonisolated static func buildMarkerText(
        item: MarkdownListItem,
        marker: String,
        isOrdered: Bool,
        rightToLeft: Bool,
        resolved: ResolvedMarkdownStyle,
        environment: MarkdownEnvironment
    ) -> AttributedText {
        let style = resolved.style.list
        let font = resolved.body
        let alignment: NSTextAlignment = isOrdered && item.task == nil
            ? (rightToLeft ? .left : .right) : .center
        if let task = item.task, let attachment = MarkdownTextBuilder.symbolAttachment(
            task == .checked ? style.checkedSymbol : style.uncheckedSymbol,
            pointSize: font.pointSize * 0.95,
            color: task == .checked ? style.checkedColor : style.uncheckedColor,
            font: font, env: environment, alignment: alignment, backing: task == .checked ? "[x]" : "[ ]"
        ) {
            return AttributedText(attributedString: attachment)
        }
        let fallback = item.task.map { $0 == .checked ? "☑︎" : "☐" } ?? marker
        var builder = MarkdownTextBuilder(environment: environment, resolved: resolved)
        builder.append(text: fallback, format: InlineFormat(baseFont: font, color: style.markerColor))
        return builder.finish(paragraph: ParagraphOptions(alignment: alignment)).attributedText
    }

    nonisolated static func spokenMarker(task: MarkdownListItem.Task?, isOrdered: Bool, marker: String) -> String {
        switch task {
        case .checked: "Checked"
        case .unchecked: "Unchecked"
        case nil: isOrdered ? marker : "Bullet"
        }
    }

    nonisolated static func marker(list: MarkdownList, index: Int, depth: Int, style: MarkdownStyle) -> String {
        list.isOrdered ? "\(list.start + index)." : style.list.bullet(depth: depth)
    }

    nonisolated static func width(of marker: String, font: UIFont) -> CGFloat {
        markerWidthCache.value(for: MarkerWidthKey(marker: marker, font: font)) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: marker, attributes: [.font: font]))
            return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        }
    }

    nonisolated private static func symbolWidth(name: String, pointSize: CGFloat) -> CGFloat {
        symbolWidthCache.value(for: SymbolWidthKey(name: name, pointSize: pointSize)) {
            let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
            return UIImage(systemName: name, withConfiguration: config)?.size.width ?? 0
        }
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        if !hasValidBacking, withLock({ isLoaded && isLayerBacked }) {
            return nil
        }
        let (canvas, items) = state.withLock { ($0.canvasNode, $0.items) }
        if let canvas {
            return InsetLayout(insets: .zero, child: canvas)
        }
        return MarkdownColumnLayout(children: items)
    }

    nonisolated override var backedChildren: [Node] {
        let (canvas, items) = state.withLock { ($0.canvasNode, $0.items) }
        if let canvas {
            return [canvas]
        }
        return items
    }

    nonisolated override var textSegments: [MarkdownTextSegment] {
        let (canvas, items) = state.withLock { ($0.canvasNode, $0.items) }
        if let canvas {
            return canvas.textSegments()
        }
        var segments: [MarkdownTextSegment] = []
        for item in items {
            let itemSegments = item.textSegments
            guard !itemSegments.isEmpty else { continue }
            if !segments.isEmpty {
                segments[segments.count - 1].separator = .newline
            }
            segments.append(contentsOf: itemSegments)
        }
        return segments
    }
}

/// Single-layer canvas renderer for static, non-interactive lists (1 layer instead of 5 layers per item).
final class MarkdownListCanvasNode: Node, MarkdownBackedNode, CustomAccessibilityElementsProvider {
    struct Row: Sendable {
        var markerText: AttributedText?
        var markerIndent: CGFloat
        var markerWidth: CGFloat
        var contentIndent: CGFloat
        var spacingBefore: CGFloat
        var content: MarkdownText
        var linkNode: MarkdownTextNode?
        var accessibilityLabel: String
    }

    struct DrawnRow: Sendable {
        var markerText: AttributedText?
        var markerFrame: CGRect
        var markerLayout: TextLayout?
        var contentText: AttributedText
        var contentFrame: CGRect
        var contentLayout: TextLayout?
        var linkNode: MarkdownTextNode?
        var accessibilityLabel: String
    }

    private struct DrawParameters: Sendable {
        var rows: [DrawnRow]
    }

    private struct State: Sendable {
        var rows: [Row] = []
        var isRightToLeft = false
        var drawnRows: [DrawnRow] = []
        var linkNodes: [MarkdownTextNode] = []
    }

    nonisolated let environment: MarkdownEnvironment
    nonisolated private let state = Mutex(State())

    nonisolated init(environment: MarkdownEnvironment) {
        self.environment = environment
        super.init()
        managesSubnodes = true
        isOpaque = false
        placeholderEnabled = false
        contentMode = environment.isRightToLeft ? .topRight : .topLeft
    }

    nonisolated override class var displayFunction: DisplayFunction? {
        .draw { MarkdownListCanvasNode.draw($0) }
    }

    nonisolated override func drawParameters() -> (any Sendable)? {
        DrawParameters(rows: state.withLock { $0.drawnRows })
    }

    nonisolated static func draw(_ context: DrawingContext) {
        guard let parameters = context.parameters as? DrawParameters else { return }
        let cgContext = context.cgContext
        for row in parameters.rows {
            if context.isCancelled() {
                return
            }
            if let markerLayout = row.markerLayout, row.markerFrame.width > 0, row.markerFrame.height > 0 {
                markerLayout.draw(
                    context: cgContext,
                    size: row.markerFrame.size,
                    point: row.markerFrame.origin,
                    debug: TextDebugOption.shared,
                    isCancelled: context.isCancelled
                )
            }
            if row.linkNode == nil, let contentLayout = row.contentLayout,
               row.contentFrame.width > 0, row.contentFrame.height > 0 {
                let clips = contentLayout.drawingNeeds.contains(.backgroundBorder)
                    || contentLayout.drawingNeeds.contains(.border)
                if clips {
                    cgContext.saveGState()
                    cgContext.clip(to: row.contentFrame)
                }
                contentLayout.draw(
                    context: cgContext,
                    size: row.contentFrame.size,
                    point: row.contentFrame.origin,
                    debug: TextDebugOption.shared,
                    isCancelled: context.isCancelled
                )
                if clips {
                    cgContext.restoreGState()
                }
            }
        }
    }

    nonisolated var needsOwnView: Bool {
        state.withLock { !$0.linkNodes.isEmpty }
    }

    nonisolated var backedChildren: [Node] {
        state.withLock { $0.linkNodes }
    }

    nonisolated var rows: [Row] {
        state.withLock { $0.rows }
    }

    nonisolated var drawnRows: [DrawnRow] {
        state.withLock { $0.drawnRows }
    }

    nonisolated func update(rows: [Row], isRightToLeft: Bool) {
        let links = rows.compactMap(\.linkNode)
        let directionChanged = state.withLock { state -> Bool in
            let changed = state.isRightToLeft != isRightToLeft
            state.rows = rows
            state.isRightToLeft = isRightToLeft
            state.linkNodes = links
            return changed
        }
        if directionChanged {
            contentMode = isRightToLeft ? .topRight : .topLeft
        }
        invalidateLayout()
        setNeedsLayout()
        setNeedsDisplay()
    }

    nonisolated override func computeLayout(
        sizeRange: SizeRange,
        size: ElementSize,
        parentSize: CGSize
    ) -> ComputedLayout {
        let (rows, isRightToLeft) = state.withLock { ($0.rows, $0.isRightToLeft) }
        guard !rows.isEmpty else {
            return ComputedLayout(element: self, size: sizeRange.clamp(size: .zero))
        }
        let finiteWidth = sizeRange.max.width.isFinite
        let totalWidth = finiteWidth ? sizeRange.max.width : CGFloat.greatestFiniteMagnitude
        var drawnRows: [DrawnRow] = []
        drawnRows.reserveCapacity(rows.count)
        var sublayouts: [ComputedLayout] = []
        var y: CGFloat = 0
        var maxRowWidth: CGFloat = 0

        for (index, row) in rows.enumerated() {
            if index > 0 {
                y += row.spacingBefore
            }
            let contentWidth = finiteWidth ? max(totalWidth - row.contentIndent, 0) : CGFloat.greatestFiniteMagnitude
            let contentSize: CGSize
            var contentLayout: TextLayout?
            var linkSublayout: ComputedLayout?
            if let linkNode = row.linkNode {
                let range = SizeRange(
                    uncheckedMin: CGSize(width: finiteWidth ? contentWidth : 0, height: 0),
                    max: CGSize(width: contentWidth, height: .greatestFiniteMagnitude)
                )
                let sub = linkNode.measure(sizeRange: range, parentSize: range.max)
                contentSize = sub.size
                linkSublayout = sub
            } else if row.content.attributedText.length > 0 {
                let container = TextContainer(size: CGSize(width: contentWidth, height: .greatestFiniteMagnitude))
                let built = TextLayoutCache.shared.layout(container: container, text: row.content.attributedText)
                contentLayout = built
                let measured = built?.textBoundingSize ?? .zero
                contentSize = CGSize(
                    width: finiteWidth ? contentWidth : measured.width,
                    height: measured.height
                )
                if let built {
                    let exactContainer = TextContainer(size: contentSize)
                    contentLayout = built.reused(in: exactContainer)
                        ?? TextLayoutCache.shared.layout(container: exactContainer, text: row.content.attributedText)
                }
            } else {
                contentSize = CGSize(width: finiteWidth ? contentWidth : 0, height: 0)
            }

            var markerLayout: TextLayout?
            var markerHeight: CGFloat = 0
            if let markerText = row.markerText {
                let markerContainer = TextContainer(size: CGSize(
                    width: row.markerWidth,
                    height: .greatestFiniteMagnitude
                ))
                let measuredMarker = TextLayoutCache.shared.layout(container: markerContainer, text: markerText)
                markerHeight = measuredMarker?.textBoundingSize.height ?? 0
                if let measuredMarker {
                    let exactMarker = TextContainer(size: CGSize(width: row.markerWidth, height: markerHeight))
                    markerLayout = measuredMarker.reused(in: exactMarker)
                        ?? TextLayoutCache.shared.layout(container: exactMarker, text: markerText)
                }
            }

            let rowWidth = finiteWidth ? totalWidth : row.contentIndent + contentSize.width
            maxRowWidth = max(maxRowWidth, rowWidth)
            let markerX = isRightToLeft ? (rowWidth - row.markerIndent - row.markerWidth) : row.markerIndent
            let contentX = isRightToLeft ? (rowWidth - row.contentIndent - contentSize.width) : row.contentIndent

            let markerFrame = CGRect(x: markerX, y: y, width: row.markerWidth, height: markerHeight)
            let contentFrame = CGRect(x: contentX, y: y, width: contentSize.width, height: contentSize.height)
            if var sub = linkSublayout {
                sub.position = contentFrame.origin
                sublayouts.append(sub)
            }
            drawnRows.append(DrawnRow(
                markerText: row.markerText,
                markerFrame: markerFrame,
                markerLayout: markerLayout,
                contentText: row.content.attributedText,
                contentFrame: contentFrame,
                contentLayout: contentLayout,
                linkNode: row.linkNode,
                accessibilityLabel: row.accessibilityLabel
            ))
            y += max(contentSize.height, markerHeight)
        }

        state.withLock { $0.drawnRows = drawnRows }
        let finalSize = sizeRange.clamp(size: CGSize(width: finiteWidth ? totalWidth : maxRowWidth, height: y))
        return ComputedLayout(element: self, size: finalSize, sublayouts: sublayouts)
    }

    @MainActor func customAccessibilityElements(in container: UIView) -> [Any]? {
        let rows = state.withLock { $0.drawnRows }
        guard !rows.isEmpty else { return nil }
        var elements: [Any] = []
        elements.reserveCapacity(rows.count)
        for row in rows {
            if let linkNode = row.linkNode, !linkNode.isLayerBacked, linkNode.isLoaded {
                elements.append(linkNode.view)
            } else {
                let element = UIAccessibilityElement(accessibilityContainer: container)
                element.accessibilityLabel = row.accessibilityLabel
                element.accessibilityTraits = .staticText
                element.accessibilityFrame = convert(rect: row.contentFrame, target: nil)
                elements.append(element)
            }
        }
        return elements
    }

    nonisolated func textSegments() -> [MarkdownTextSegment] {
        let (rows, drawnRows) = state.withLock { ($0.rows, $0.drawnRows) }
        guard !rows.isEmpty else { return [] }
        var segments: [MarkdownTextSegment] = []
        segments.reserveCapacity(rows.count * 2)
        if drawnRows.count == rows.count {
            for (index, row) in drawnRows.enumerated() {
                if let markerText = row.markerText {
                    segments.append(MarkdownTextSegment(
                        canvas: MarkdownCanvasTextSegment(
                            owner: self,
                            slot: index * 2,
                            text: markerText,
                            frame: row.markerFrame,
                            layout: row.markerLayout
                        ),
                        role: .listMarker,
                        separator: .tab
                    ))
                }
                let sep: MarkdownTextSeparator = index == drawnRows.count - 1 ? .none : .newline
                if let linkNode = row.linkNode {
                    segments.append(MarkdownTextSegment(node: linkNode, role: .content, separator: sep))
                } else {
                    segments.append(MarkdownTextSegment(
                        canvas: MarkdownCanvasTextSegment(
                            owner: self,
                            slot: index * 2 + 1,
                            text: row.contentText,
                            frame: row.contentFrame,
                            layout: row.contentLayout
                        ),
                        role: .content,
                        separator: sep
                    ))
                }
            }
        } else {
            for (index, row) in rows.enumerated() {
                if let markerText = row.markerText {
                    segments.append(MarkdownTextSegment(
                        canvas: MarkdownCanvasTextSegment(
                            owner: self,
                            slot: index * 2,
                            text: markerText,
                            frame: .zero,
                            layout: nil
                        ),
                        role: .listMarker,
                        separator: .tab
                    ))
                }
                let sep: MarkdownTextSeparator = index == rows.count - 1 ? .none : .newline
                if let linkNode = row.linkNode {
                    segments.append(MarkdownTextSegment(node: linkNode, role: .content, separator: sep))
                } else {
                    segments.append(MarkdownTextSegment(
                        canvas: MarkdownCanvasTextSegment(
                            owner: self,
                            slot: index * 2 + 1,
                            text: row.content.attributedText,
                            frame: .zero,
                            layout: nil
                        ),
                        role: .content,
                        separator: sep
                    ))
                }
            }
        }
        return segments
    }
}

final class MarkdownListItemNode: Node, MarkdownBlockParent, MarkdownBackedNode {
    struct Configuration: Sendable, Equatable {
        var marker: String
        var isOrdered: Bool
        var isTight: Bool
        var markerWidth: CGFloat
        var depth: Int
        var quoteDepth: Int
    }

    private struct State: Sendable {
        var item: MarkdownListItem?
        var configuration: Configuration?
        var interactive = false
        var children: [MarkdownBlockNode] = []
        var parent: WeakReference<Node>?
    }

    nonisolated let id: MarkdownBlockID
    nonisolated let environment: MarkdownEnvironment
    nonisolated let markerNode: MarkdownTextNode
    nonisolated let checkbox: MarkdownTapNode
    nonisolated let requiresView = MarkdownStreamingUpdate.isActive
    nonisolated private let state = Mutex(State())

    nonisolated init(id: MarkdownBlockID, environment: MarkdownEnvironment) {
        self.id = id
        self.environment = environment
        markerNode = MarkdownTextNode(environment: environment)
        checkbox = MarkdownTapNode(content: markerNode)
        super.init()
        managesSubnodes = true
    }

    nonisolated var backedChildren: [Node] {
        [checkbox] + children
    }

    nonisolated var children: [MarkdownBlockNode] {
        state.withLock { $0.children }
    }

    nonisolated var configuration: Configuration? {
        state.withLock { $0.configuration }
    }

    nonisolated func set(parent: Node) {
        state.withLock { $0.parent = WeakReference(parent) }
    }

    nonisolated func blockLayoutDidChange() {
        invalidateLayout()
        (state.withLock { $0.parent?.object } as? any MarkdownBlockParent)?.blockLayoutDidChange()
    }

    nonisolated func update(item: MarkdownListItem, configuration: Configuration, restyle: Bool) {
        let interactive = item.task != nil && environment.onTaskToggle != nil
        guard restyle || state
            .withLock({ $0.item != item || $0.configuration != configuration || $0.interactive != interactive }) else {
            return
        }
        updateLayoutDirection(rightToLeft: environment.isRightToLeft)
        let resolved = environment.resolvedStyle
        let style = resolved.style
        updateMarker(item: item, configuration: configuration, interactive: interactive, resolved: resolved)
        let context = MarkdownBlockContext(
            listDepth: configuration.depth + 1, quoteDepth: configuration.quoteDepth,
            isInTightList: configuration.isTight, isCheckedTaskItem: item.task == .checked
        )
        let nodes = MarkdownBlockChildren.reconcile(
            children, blocks: item.blocks, environment: environment, context: context, parent: self, restyle: restyle
        )
        let spacing = configuration.isTight ? style.list.tightItemSpacing : style.list.looseItemSpacing
        MarkdownBlockChildren.applySpacing(nodes, style: style, blockSpacing: spacing)
        let prefix = interactive ? nil : Self.spokenMarker(item: item, configuration: configuration)
        for (index, node) in nodes.enumerated() {
            (node as? MarkdownTextBlockNode)?.textNode.updateAccessibility { $0.prefix = index == 0 ? prefix : nil }
        }
        state.withLock {
            $0.item = item
            $0.configuration = configuration
            $0.interactive = interactive
            $0.children = nodes
        }
        invalidateLayout()
        setNeedsLayout()
    }

    nonisolated private func updateMarker(
        item: MarkdownListItem,
        configuration: Configuration,
        interactive: Bool,
        resolved: ResolvedMarkdownStyle
    ) {
        let markerText = MarkdownListBlockNode.buildMarkerText(
            item: item,
            marker: configuration.marker,
            isOrdered: configuration.isOrdered,
            rightToLeft: environment.isRightToLeft,
            resolved: resolved,
            environment: environment
        )
        markerNode.set(text: MarkdownText(attributedText: markerText))
        if interactive {
            checkbox.set(action: { [weak self] in self?.toggleTask() })
        } else {
            checkbox.set(action: nil)
        }
        let spoken = interactive ? Self.spokenMarker(item: item, configuration: configuration) : nil
        let checkedValue = item.task == .checked ? "1" : "0"
        checkbox.performOnMainIfLoaded { [weak checkbox] in
            guard let checkbox else { return }
            checkbox.isAccessibilityElement = interactive
            guard let spoken else { return }
            checkbox.accessibilityLabel = spoken
            checkbox.accessibilityTraits = [.button, .toggleButton]
            checkbox.accessibilityValue = checkedValue
        }
        markerNode.updateAccessibility { $0.isHidden = true }
    }

    nonisolated static func spokenMarker(item: MarkdownListItem, configuration: Configuration) -> String {
        MarkdownListBlockNode.spokenMarker(
            task: item.task, isOrdered: configuration.isOrdered, marker: configuration.marker
        )
    }

    @MainActor private func toggleTask() {
        guard let item = state.withLock({ $0.item }), let task = item.task else { return }
        environment.onTaskToggle?(item.id, task == .unchecked)
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let (children, width) = state.withLock { ($0.children, $0.configuration?.markerWidth ?? 0) }
        return MarkdownLeadingLayout(
            leading: checkbox, content: MarkdownColumnLayout(children: children),
            leadingWidth: width, spacing: environment.style.list.markerSpacing, stretchesLeading: false
        )
    }

    nonisolated var textSegments: [MarkdownTextSegment] {
        let content = MarkdownBlockChildren.textSegments(children, separator: .newline)
        let sep: MarkdownTextSeparator = content.isEmpty ? .none : .tab
        return [MarkdownTextSegment(node: markerNode, role: .listMarker, separator: sep)] + content
    }
}
