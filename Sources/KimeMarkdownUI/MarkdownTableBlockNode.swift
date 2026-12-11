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

/// Table block: styled header row, per-column alignment, borders, stripes, and horizontal scrolling.
final class MarkdownTableBlockNode: MarkdownBlockNode {
    nonisolated let gridNode: MarkdownTableGridNode
    nonisolated let scrollNode: MarkdownHorizontalScrollNode

    nonisolated init(block: MarkdownBlock, environment: MarkdownEnvironment, context: MarkdownBlockContext) {
        gridNode = MarkdownTableGridNode(environment: environment)
        scrollNode = MarkdownHorizontalScrollNode(content: gridNode)
        super.init(
            block: block, kind: .table, environment: environment, context: context,
            keepsSubtreeViewsDuringStreaming: false
        )
    }

    nonisolated override func apply(block: MarkdownBlock, previous: MarkdownBlock?, context: MarkdownBlockContext) {
        guard case .table(let table) = block.content else { return }
        scrollNode.setLayoutDirection(rightToLeft: environment.isRightToLeft)
        gridNode.update(table: table, context: context, restyle: previous == nil) { [weak self] in
            self?.resourceDidLoad()
        }
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        if gridNode.resolveColumnWidths(availableWidth: sizeRange.max.width) {
            scrollNode.invalidateLayout()
        }
        return InsetLayout(insets: .zero, child: scrollNode)
    }

    nonisolated override var containerNodes: [Node] {
        [scrollNode, gridNode]
    }

    nonisolated override var needsOwnView: Bool {
        true
    }

    nonisolated override var backedChildren: [Node] {
        [scrollNode]
    }

    nonisolated override var textSegments: [MarkdownTextSegment] {
        gridNode.textSegments
    }
}

/// Grid of table cells chunked into 8-row canvas groups so streaming appends only touch the tail chunk.
final class MarkdownTableGridNode: Node, MarkdownBackedNode {
    nonisolated private static let rowsPerGroup = 8

    private struct LayoutKey: Sendable, Equatable {
        var alignments: [MarkdownTable.Alignment?] = []
        var quoteDepth = -1
        var columnCount = 0
        var stripeEnabled = false
        var isRightToLeft = false
    }

    private struct State: Sendable {
        var cells: [[MarkdownTableCellNode]] = []
        var groups: [MarkdownTableRowGroupNode] = []
        var lastRows: [[MarkdownTable.Cell]] = []
        var lastHeaderTexts: [String] = []
        var lastKey = LayoutKey()
        var rowWidths: [[(natural: CGFloat, minimum: CGFloat)]] = []
        var naturalWidths: [CGFloat] = []
        var minimumWidths: [CGFloat] = []
        var columnWidths: [CGFloat] = []
        var borderWidth: CGFloat = 0
        var availableWidth: CGFloat = -1
        var isStreaming = false
        var columnWidthsAvailableWidth: CGFloat = -1
    }

    nonisolated let environment: MarkdownEnvironment
    nonisolated let keepsContainerViews = MarkdownStreamingUpdate.isActive
    nonisolated private let state = Mutex(State())

    nonisolated init(environment: MarkdownEnvironment) {
        self.environment = environment
        super.init()
        managesSubnodes = true
        clipsToBounds = true
    }

    nonisolated func update(
        table: MarkdownTable,
        context: MarkdownBlockContext,
        restyle: Bool,
        onResourceLoad: @escaping @Sendable () -> Void
    ) {
        let style = environment.resolvedStyle.style.table
        let rightToLeft = environment.isRightToLeft
        let cols = max(table.header.count, table.alignments.count, table.rows.map(\.count).max() ?? 0)
        var rows = [table.header]
        rows.reserveCapacity(1 + table.rows.count)
        rows.append(contentsOf: table.rows)
        let stripeEnabled = style.stripeColor != nil
        let key = LayoutKey(
            alignments: table.alignments,
            quoteDepth: context.quoteDepth,
            columnCount: cols,
            stripeEnabled: stripeEnabled,
            isRightToLeft: rightToLeft
        )
        var snapshot = state.withLock { $0 }

        let headerUnchanged = !restyle && !snapshot.lastRows.isEmpty && snapshot.lastRows[0] == table.header
        let headerTexts = headerUnchanged ? snapshot.lastHeaderTexts : table.header.map { $0.content.plainText }
        let canSkipRows = headerUnchanged && snapshot.lastKey == key

        var changed = false
        var dirtyGroups: Set<Int> = []
        if snapshot.cells.count > rows.count {
            dirtyGroups.formUnion((rows.count..<snapshot.cells.count).map { $0 / Self.rowsPerGroup })
            snapshot.cells.removeLast(snapshot.cells.count - rows.count)
            snapshot.rowWidths.removeLast(snapshot.rowWidths.count - rows.count)
            changed = true
        }
        for (rowIndex, row) in rows.enumerated() {
            guard !(canSkipRows && rowIndex < snapshot.lastRows.count && rowIndex < snapshot.cells.count
                && snapshot.lastRows[rowIndex] == row) else { continue }
            if rowIndex == snapshot.cells.count {
                snapshot.cells.append([])
                snapshot.rowWidths.append([])
                changed = true
            }
            var rowChanged = false
            if snapshot.cells[rowIndex].count > cols {
                snapshot.cells[rowIndex].removeLast(snapshot.cells[rowIndex].count - cols)
                rowChanged = true
            }
            var measuredRow: [(CGFloat, CGFloat)] = []
            measuredRow.reserveCapacity(cols)
            for col in 0..<cols {
                if col == snapshot.cells[rowIndex].count {
                    snapshot.cells[rowIndex].append(MarkdownTableCellNode(environment: environment))
                    rowChanged = true
                }
                let config = MarkdownTableCellNode.Configuration(
                    content: col < row.count ? row[col].content : [],
                    alignment: col < table.alignments.count ? table.alignments[col] : nil,
                    isHeader: rowIndex == 0,
                    isStriped: rowIndex > 0 && rowIndex.isMultiple(of: 2) && stripeEnabled,
                    columnHeader: rowIndex == 0 || col >= headerTexts.count ? nil : headerTexts[col],
                    quoteDepth: context.quoteDepth
                )
                let cell = snapshot.cells[rowIndex][col]
                rowChanged = cell
                    .update(configuration: config, restyle: restyle, onResourceLoad: onResourceLoad) || rowChanged
                measuredRow.append((cell.naturalWidth, cell.minimumWidth))
            }
            snapshot.rowWidths[rowIndex] = measuredRow
            if rowChanged {
                changed = true
                dirtyGroups.insert(rowIndex / Self.rowsPerGroup)
            }
        }
        var rawNatural = [CGFloat](repeating: 0, count: cols)
        var rawMinimum = [CGFloat](repeating: 0, count: cols)
        for row in snapshot.rowWidths {
            for col in 0..<min(cols, row.count) {
                rawNatural[col] = max(rawNatural[col], row[col].natural)
                rawMinimum[col] = max(rawMinimum[col], row[col].minimum)
            }
        }
        let naturalWidths = rawNatural.map { min($0, style.maximumColumnWidth).rounded(.up) }
        let minimumWidths = (0..<cols)
            .map { min(max(rawMinimum[$0], style.minimumColumnWidth), naturalWidths[$0]).rounded(.up) }
        let borderWidth = (style.borderColor != nil && style.borderWidth > 0) ? style.borderWidth : 0
        let groupCount = snapshot.cells.isEmpty ? 0 : (snapshot.cells.count + Self.rowsPerGroup - 1) / Self.rowsPerGroup
        if snapshot.groups.count > groupCount {
            snapshot.groups.removeLast(snapshot.groups.count - groupCount)
            changed = true
        }
        while snapshot.groups.count < groupCount {
            let group = MarkdownTableRowGroupNode(
                environment: environment,
                keepsContainerView: keepsContainerViews
            )
            snapshot.groups.append(group)
            dirtyGroups.insert(snapshot.groups.count - 1)
            changed = true
        }
        let effectiveWidths = snapshot.columnWidths.count == naturalWidths.count ? snapshot.columnWidths : naturalWidths
        let updateAllGroups = restyle || snapshot.borderWidth != borderWidth
            || snapshot.columnWidths.count != naturalWidths.count || snapshot.lastKey.isRightToLeft != rightToLeft
        for groupIndex in snapshot.groups.indices where updateAllGroups || dirtyGroups.contains(groupIndex) {
            let start = groupIndex * Self.rowsPerGroup
            let slice = Array(snapshot.cells[start..<min(start + Self.rowsPerGroup, snapshot.cells.count)])
            snapshot.groups[groupIndex].update(
                rows: slice,
                columnWidths: effectiveWidths,
                borderWidth: borderWidth,
                isRightToLeft: rightToLeft
            )
        }
        backgroundColor = borderWidth > 0 ? style.borderColor : style.backgroundColor
        cornerRadius = style.cornerRadius
        let isStreaming = MarkdownStreamingUpdate.isActive && !restyle
        changed = changed || snapshot.naturalWidths != naturalWidths
            || snapshot.borderWidth != borderWidth || snapshot.minimumWidths != minimumWidths
        snapshot.isStreaming = isStreaming && snapshot.columnWidths.count == cols
        snapshot.lastRows = rows
        snapshot.lastHeaderTexts = headerTexts
        snapshot.lastKey = key
        snapshot.naturalWidths = naturalWidths
        snapshot.minimumWidths = minimumWidths
        snapshot.borderWidth = borderWidth
        snapshot.availableWidth = -1
        state.withLock { $0 = snapshot }
        guard changed else { return }
        invalidateLayout()
        setNeedsLayout()
    }

    @discardableResult nonisolated func resolveColumnWidths(availableWidth: CGFloat) -> Bool {
        let updated: ([MarkdownTableRowGroupNode], [CGFloat], CGFloat)? = state.withLock { state in
            guard state.availableWidth != availableWidth else { return nil }
            state.availableWidth = availableWidth
            let isBounded = availableWidth.isFinite && availableWidth < .greatestFiniteMagnitude
            let available = isBounded ? availableWidth - state
                .borderWidth * CGFloat(state.naturalWidths.count + 1) : .infinity
            let widths = state.isStreaming && isBounded && state.columnWidthsAvailableWidth == availableWidth
                ? Self.streamedColumnWidths(
                    previous: state.columnWidths,
                    natural: state.naturalWidths,
                    minimums: state.minimumWidths,
                    availableWidth: available
                )
                : Self.columnWidths(
                    natural: state.naturalWidths,
                    minimums: state.minimumWidths,
                    availableWidth: available
                )
            if isBounded {
                state.columnWidthsAvailableWidth = availableWidth
            }
            guard widths != state.columnWidths else { return nil }
            state.columnWidths = widths
            return (state.groups, widths, state.borderWidth)
        }
        guard let (groups, widths, border) = updated else { return false }
        for group in groups {
            group.updateColumnWidths(widths, borderWidth: border)
        }
        invalidateLayout()
        return true
    }

    nonisolated static func columnWidths(
        natural: [CGFloat],
        minimums: [CGFloat],
        availableWidth: CGFloat
    ) -> [CGFloat] {
        let total = natural.reduce(0, +)
        guard availableWidth.isFinite, total > availableWidth else { return natural }
        let mins = zip(natural, minimums).map(min)
        let minTotal = mins.reduce(0, +)
        guard minTotal < availableWidth, total > minTotal else { return mins }
        let ratio = (availableWidth - minTotal) / (total - minTotal)
        return zip(natural, mins).map { ($1 + ($0 - $1) * ratio).rounded(.down) }
    }

    nonisolated static func streamedColumnWidths(
        previous: [CGFloat],
        natural: [CGFloat],
        minimums: [CGFloat],
        availableWidth: CGFloat
    ) -> [CGFloat] {
        guard previous.count == natural.count, availableWidth.isFinite else {
            return columnWidths(natural: natural, minimums: minimums, availableWidth: availableWidth)
        }
        let floors = zip(minimums, natural).map(min)
        var widths = zip(previous, floors).map(max)
        let free = availableWidth - widths.reduce(0, +)
        guard free != 0 else { return widths }
        let room = free > 0 ? zip(natural, widths).map { max($0 - $1, 0) } : zip(widths, floors).map { max($0 - $1, 0) }
        let total = room.reduce(0, +)
        guard total > 0 else { return widths }
        let ratio = min(abs(free) / total, 1)
        let sign: CGFloat = free > 0 ? 1 : -1
        let rule: FloatingPointRoundingRule = free > 0 ? .down : .up
        for index in widths.indices {
            widths[index] += sign * (room[index] * ratio).rounded(rule)
        }
        return widths
    }

    nonisolated var cells: [[MarkdownTableCellNode]] {
        state.withLock { $0.cells }
    }

    nonisolated var needsOwnView: Bool {
        keepsContainerViews
    }

    nonisolated var backedChildren: [Node] {
        state.withLock { $0.groups }
    }

    nonisolated var columnWidths: [CGFloat] {
        state.withLock { $0.columnWidths }
    }

    nonisolated var naturalWidthsForTesting: [CGFloat] {
        state.withLock { $0.naturalWidths }
    }

    nonisolated var minimumWidthsForTesting: [CGFloat] {
        state.withLock { $0.minimumWidths }
    }

    nonisolated var borderWidthForTesting: CGFloat {
        state.withLock { $0.borderWidth }
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let (groups, widths, border) = state.withLock {
            (
                $0.groups,
                $0.columnWidths.count == $0.naturalWidths.count ? $0.columnWidths : $0.naturalWidths,
                $0.borderWidth
            )
        }
        guard !widths.isEmpty, !groups.isEmpty else { return nil }
        let stack = StackLayout(direction: .vertical, spacing: border, alignItems: .stretch, children: groups)
        return InsetLayout(insets: LayoutInsets(all: border), child: stack)
    }

    nonisolated override func size(fitting: CGSize) -> CGSize {
        .zero
    }

    nonisolated var textSegments: [MarkdownTextSegment] {
        let groups = state.withLock { $0.groups }
        var segments: [MarkdownTextSegment] = []
        for group in groups {
            segments.append(contentsOf: group.textSegments())
        }
        if !segments.isEmpty {
            segments[segments.count - 1].separator = .none
        }
        return segments
    }
}

/// Canvas-drawn chunk of up to 8 rows inside `MarkdownTableGridNode`.
///
/// All non-link cells are painted in a single off-main CGContext pass (1 layer per 8 rows instead
/// of 2–3 layers per cell). Any cell with links mounts a single `MarkdownTextNode` subnode at its
/// exact text frame so link touches, highlights, and VoiceOver link actions work unchanged.
final class MarkdownTableRowGroupNode: Node, MarkdownBackedNode, CustomAccessibilityElementsProvider {
    struct DrawnCell: Sendable {
        var rowIndex: Int
        var colIndex: Int
        var cellRect: CGRect
        var textRect: CGRect
        var backgroundColor: UIColor
        var stripeColor: UIColor?
        var textLayout: TextLayout?
        var text: AttributedText
        var linkNode: MarkdownTextNode?
        var isHeader: Bool
        var accessibilityLabel: String
        var accessibilityValue: String?
    }

    private struct DrawParameters: Sendable {
        var cells: [DrawnCell]
    }

    private struct State: Sendable {
        var rows: [[MarkdownTableCellNode]] = []
        var columnWidths: [CGFloat] = []
        var borderWidth: CGFloat = 0
        var isRightToLeft = false
        var drawnCells: [DrawnCell] = []
        var linkNodes: [MarkdownTextNode] = []
        var layoutVersion = 0
    }

    nonisolated let environment: MarkdownEnvironment
    nonisolated let keepsContainerView: Bool
    nonisolated private let state = Mutex(State())
    nonisolated private let hasRenderedOnce = Atomic<Bool>(false)

    nonisolated init(environment: MarkdownEnvironment, keepsContainerView: Bool = false) {
        self.environment = environment
        self.keepsContainerView = keepsContainerView
        super.init()
        managesSubnodes = true
        isOpaque = false
        placeholderEnabled = false
        contentMode = environment.isRightToLeft ? .topRight : .topLeft
    }

    nonisolated override class var displayFunction: DisplayFunction? {
        .draw { MarkdownTableRowGroupNode.draw($0) }
    }

    nonisolated override func drawParameters() -> (any Sendable)? {
        DrawParameters(cells: state.withLock { $0.drawnCells })
    }

    nonisolated static func draw(_ context: DrawingContext) {
        guard let parameters = context.parameters as? DrawParameters else { return }
        let cgContext = context.cgContext
        let traits = UITraitCollection.current
        for cell in parameters.cells {
            if context.isCancelled() {
                return
            }
            cgContext.setFillColor(cell.backgroundColor.resolvedColor(with: traits).cgColor)
            cgContext.fill(cell.cellRect)
            if let stripe = cell.stripeColor {
                cgContext.setFillColor(stripe.resolvedColor(with: traits).cgColor)
                cgContext.fill(cell.cellRect)
            }
            if cell.linkNode == nil, let layout = cell.textLayout, cell.textRect.width > 0, cell.textRect.height > 0 {
                let clips = layout.drawingNeeds.contains(.backgroundBorder) || layout.drawingNeeds.contains(.border)
                if clips {
                    cgContext.saveGState()
                    cgContext.clip(to: cell.textRect)
                }
                layout.draw(
                    context: cgContext,
                    size: cell.textRect.size,
                    point: cell.textRect.origin,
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
        keepsContainerView || state.withLock { !$0.linkNodes.isEmpty }
    }

    nonisolated var backedChildren: [Node] {
        state.withLock { $0.linkNodes }
    }

    nonisolated func update(
        rows: [[MarkdownTableCellNode]],
        columnWidths: [CGFloat],
        borderWidth: CGFloat,
        isRightToLeft: Bool
    ) {
        var links: [MarkdownTextNode] = []
        for row in rows {
            for cell in row {
                if let linkNode = cell.linkNode {
                    links.append(linkNode)
                }
            }
        }
        let directionChanged = state.withLock { state -> Bool in
            let changed = state.isRightToLeft != isRightToLeft
            state.rows = rows
            state.columnWidths = columnWidths
            state.borderWidth = borderWidth
            state.isRightToLeft = isRightToLeft
            state.linkNodes = links
            state.layoutVersion += 1
            return changed
        }
        if directionChanged {
            contentMode = isRightToLeft ? .topRight : .topLeft
        }
        if MarkdownStreamingUpdate.isActive, !hasRenderedOnce.load(ordering: .relaxed) {
            displaysAsynchronously = false
        }
        invalidateLayout()
        setNeedsLayout()
        setNeedsDisplay()
    }

    nonisolated func updateColumnWidths(_ widths: [CGFloat], borderWidth: CGFloat) {
        let changed = state.withLock { state -> Bool in
            guard state.columnWidths != widths || state.borderWidth != borderWidth else { return false }
            state.columnWidths = widths
            state.borderWidth = borderWidth
            state.layoutVersion += 1
            return true
        }
        guard changed else { return }
        invalidateLayout()
        setNeedsLayout()
        setNeedsDisplay()
    }

    nonisolated override func computeLayout(
        sizeRange: SizeRange,
        size: ElementSize,
        parentSize: CGSize
    ) -> ComputedLayout {
        let (rows, widths, border, isRightToLeft) = state.withLock {
            ($0.rows, $0.columnWidths, $0.borderWidth, $0.isRightToLeft)
        }
        guard !widths.isEmpty, !rows.isEmpty else {
            return ComputedLayout(element: self, size: sizeRange.clamp(size: .zero))
        }
        let tableStyle = environment.style.table
        let padding = tableStyle.cellPadding
        let horizontalPadding = padding.left + padding.right
        let verticalPadding = padding.top + padding.bottom
        let totalWidth = widths.reduce(0, +) + border * CGFloat(max(widths.count - 1, 0))

        // Column physical x-origins (RTL places column 0 on the right).
        var columnOrigins = [CGFloat](repeating: 0, count: widths.count)
        if isRightToLeft {
            var x = totalWidth
            for col in 0..<widths.count {
                x -= widths[col]
                columnOrigins[col] = x
                x -= border
            }
        } else {
            var x: CGFloat = 0
            for col in 0..<widths.count {
                columnOrigins[col] = x
                x += widths[col] + border
            }
        }

        var drawnCells: [DrawnCell] = []
        drawnCells.reserveCapacity(rows.count * widths.count)
        var sublayouts: [ComputedLayout] = []
        var y: CGFloat = 0

        for (rowIndex, row) in rows.enumerated() {
            if rowIndex > 0 {
                y += border
            }
            var rowHeight: CGFloat = 0
            let rowStartIndex = drawnCells.count

            for col in 0..<widths.count {
                let colWidth = widths[col]
                let available = max(colWidth - horizontalPadding, 0)
                guard col < row.count else {
                    drawnCells.append(DrawnCell(
                        rowIndex: rowIndex, colIndex: col,
                        cellRect: CGRect(x: columnOrigins[col], y: y, width: colWidth, height: verticalPadding),
                        textRect: .zero, backgroundColor: tableStyle.backgroundColor, stripeColor: nil,
                        textLayout: nil, text: .empty, linkNode: nil, isHeader: false,
                        accessibilityLabel: "", accessibilityValue: nil
                    ))
                    rowHeight = max(rowHeight, verticalPadding)
                    continue
                }
                let cell = row[col]
                let info = cell.layoutInfo(availableWidth: available)
                let textSize: CGSize
                var linkSublayout: ComputedLayout?
                if let linkNode = info.linkNode {
                    let textRange = info.fitsSingleLine
                        ? SizeRange(
                            min: .zero,
                            max: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
                        )
                        : SizeRange(
                            uncheckedMin: CGSize(width: available, height: 0),
                            max: CGSize(width: available, height: .greatestFiniteMagnitude)
                        )
                    let sub = linkNode.measure(sizeRange: textRange, parentSize: textRange.max)
                    textSize = sub.size
                    linkSublayout = sub
                } else {
                    textSize = info.textSize
                }
                let free = max(available - textSize.width, 0)
                let textOffsetX: CGFloat = if info.linkNode != nil || info.fitsSingleLine {
                    switch info.physicalAlignment {
                    case .left: padding.left
                    case .center: padding.left + (free / 2).rounded(.down)
                    case .right: padding.left + free
                    }
                } else {
                    padding.left
                }
                let textOrigin = CGPoint(x: columnOrigins[col] + textOffsetX, y: y + padding.top)
                let textRect = CGRect(origin: textOrigin, size: textSize)
                if var sub = linkSublayout {
                    sub.position = textOrigin
                    sublayouts.append(sub)
                }
                let cellHeight = textSize.height + verticalPadding
                rowHeight = max(rowHeight, cellHeight)
                drawnCells.append(DrawnCell(
                    rowIndex: rowIndex,
                    colIndex: col,
                    cellRect: CGRect(x: columnOrigins[col], y: y, width: colWidth, height: cellHeight),
                    textRect: textRect,
                    backgroundColor: info.backgroundColor,
                    stripeColor: info.stripeColor,
                    textLayout: info.textLayout,
                    text: info.attributedText,
                    linkNode: info.linkNode,
                    isHeader: info.isHeader,
                    accessibilityLabel: info.accessibilityLabel,
                    accessibilityValue: info.accessibilityValue
                ))
            }

            // Stretch every cell in this row to the row's uniform height.
            for index in rowStartIndex..<drawnCells.count {
                drawnCells[index].cellRect.size.height = rowHeight
            }
            y += rowHeight
        }

        state.withLock { $0.drawnCells = drawnCells }
        let totalSize = sizeRange.clamp(size: CGSize(width: totalWidth, height: y))
        return ComputedLayout(element: self, size: totalSize, sublayouts: sublayouts)
    }

    @MainActor override func displayDidFinish() {
        super.displayDidFinish()
        hasRenderedOnce.store(true, ordering: .relaxed)
        if !displaysAsynchronously {
            displaysAsynchronously = true
        }
    }

    @MainActor func customAccessibilityElements(in container: UIView) -> [Any]? {
        let cells = state.withLock { $0.drawnCells }
        guard !cells.isEmpty else { return nil }
        var elements: [Any] = []
        elements.reserveCapacity(cells.count)
        for cell in cells {
            if let linkNode = cell.linkNode, !linkNode.isLayerBacked, linkNode.isLoaded {
                elements.append(linkNode.view)
            } else {
                let element = UIAccessibilityElement(accessibilityContainer: container)
                element.accessibilityLabel = cell.accessibilityLabel
                element.accessibilityValue = cell.accessibilityValue
                element.accessibilityTraits = cell.isHeader ? [.staticText, .header] : .staticText
                element.accessibilityFrame = convert(rect: cell.cellRect, target: nil)
                elements.append(element)
            }
        }
        return elements
    }

    nonisolated func textSegments() -> [MarkdownTextSegment] {
        let (rows, drawnCells) = state.withLock { ($0.rows, $0.drawnCells) }
        guard !rows.isEmpty else { return [] }
        let cols = rows.first?.count ?? 0
        guard cols > 0 else { return [] }
        var segments: [MarkdownTextSegment] = []
        segments.reserveCapacity(rows.count * cols)
        if drawnCells.count == rows.count * cols {
            for (index, cell) in drawnCells.enumerated() {
                let separator: MarkdownTextSeparator = cell.colIndex == cols - 1 ? .newline : .tab
                if let linkNode = cell.linkNode {
                    segments.append(MarkdownTextSegment(node: linkNode, role: .content, separator: separator))
                } else {
                    segments.append(MarkdownTextSegment(
                        canvas: MarkdownCanvasTextSegment(
                            owner: self,
                            slot: index,
                            text: cell.text,
                            frame: cell.textRect,
                            layout: cell.textLayout
                        ),
                        role: .content,
                        separator: separator
                    ))
                }
            }
        } else {
            for (r, row) in rows.enumerated() {
                for (c, cell) in row.enumerated() {
                    let separator: MarkdownTextSeparator = c == row.count - 1 ? .newline : .tab
                    if let linkNode = cell.linkNode {
                        segments.append(MarkdownTextSegment(node: linkNode, role: .content, separator: separator))
                    } else {
                        let text = cell.attributedText
                        segments.append(MarkdownTextSegment(
                            canvas: MarkdownCanvasTextSegment(
                                owner: self,
                                slot: r * cols + c,
                                text: text,
                                frame: .zero,
                                layout: cell.singleLineLayout
                            ),
                            role: .content,
                            separator: separator
                        ))
                    }
                }
            }
        }
        return segments
    }

    nonisolated func cellFrame(row: Int, col: Int) -> CGRect? {
        state.withLock { state in
            state.drawnCells.first { $0.rowIndex == row && $0.colIndex == col }?.cellRect
        }
    }

    nonisolated func cellTextFrame(row: Int, col: Int) -> CGRect? {
        state.withLock { state in
            state.drawnCells.first { $0.rowIndex == row && $0.colIndex == col }?.textRect
        }
    }
}

/// Lightweight per-cell model & cached TextLayout (zero `Node`/`CALayer` unless the cell contains links).
final class MarkdownTableCellNode: Sendable {
    enum PhysicalAlignment: Sendable { case left, center, right }

    struct Configuration: Sendable, Equatable {
        var content: [MarkdownInline]
        var alignment: MarkdownTable.Alignment?
        var isHeader: Bool
        var isStriped: Bool
        var columnHeader: String?
        var quoteDepth: Int
    }

    struct LayoutInfo: Sendable {
        var textLayout: TextLayout?
        var textSize: CGSize
        var fitsSingleLine: Bool
        var physicalAlignment: PhysicalAlignment
        var backgroundColor: UIColor
        var stripeColor: UIColor?
        var attributedText: AttributedText
        var linkNode: MarkdownTextNode?
        var isHeader: Bool
        var accessibilityLabel: String
        var accessibilityValue: String?
    }

    private struct State: Sendable {
        var configuration: Configuration?
        var markdownText = MarkdownText(attributedText: .empty)
        var accessibilityLabel = ""
        var accessibilityValue: String?
        var singleLineLayout: TextLayout?
        var singleLineSize: CGSize = .zero
        var singleLineWidth: CGFloat = 0
        var wrappedWidth: CGFloat = -1
        var wrappedLayout: TextLayout?
        var wrappedSize: CGSize = .zero
        var physicalAlignment = PhysicalAlignment.left
        var backgroundColor: UIColor = .clear
        var stripeColor: UIColor?
        var naturalWidth: CGFloat = 0
        var minimumWidth: CGFloat = 0
        var linkNode: MarkdownTextNode?
    }

    nonisolated let environment: MarkdownEnvironment
    nonisolated private let state = Mutex(State())

    nonisolated init(environment: MarkdownEnvironment) {
        self.environment = environment
    }

    nonisolated var naturalWidth: CGFloat {
        state.withLock { $0.naturalWidth }
    }

    nonisolated var minimumWidth: CGFloat {
        state.withLock { $0.minimumWidth }
    }

    nonisolated var linkNode: MarkdownTextNode? {
        state.withLock { $0.linkNode }
    }

    nonisolated var attributedText: AttributedText {
        state.withLock { $0.markdownText.attributedText }
    }

    nonisolated var singleLineLayout: TextLayout? {
        state.withLock { $0.singleLineLayout }
    }

    nonisolated var backgroundColor: UIColor {
        state.withLock { $0.backgroundColor }
    }

    nonisolated var stripeColor: UIColor? {
        state.withLock { $0.stripeColor }
    }

    nonisolated var isHeader: Bool {
        state.withLock { $0.configuration?.isHeader ?? false }
    }

    nonisolated var accessibilityValue: String? {
        state.withLock { $0.accessibilityValue }
    }

    nonisolated func update(
        configuration: Configuration,
        restyle: Bool,
        onResourceLoad: @escaping @Sendable () -> Void
    ) -> Bool {
        guard restyle || state.withLock({ $0.configuration != configuration }) else { return false }
        let resolved = environment.resolvedStyle
        let style = resolved.style
        var builder = MarkdownTextBuilder(environment: environment, resolved: resolved)
        var format = configuration.isHeader
            ? InlineFormat(baseFont: resolved.tableHeader, color: style.table.headerColor)
            : InlineFormat(baseFont: resolved.body, color: style.body.color)
        if configuration.quoteDepth > 0, !configuration.isHeader, let color = style.blockQuote.textColor {
            format.color = color
        }
        builder.append(configuration.content, format: format)
        let rightToLeft = environment.isRightToLeft
        let (alignment, physicalAlignment): (NSTextAlignment, PhysicalAlignment) = switch configuration.alignment {
        case .left: (.left, .left)
        case .right: (.right, .right)
        case .center: (.center, .center)
        case nil: (.natural, rightToLeft ? .right : .left)
        }
        let text = builder.finish(paragraph: ParagraphOptions(
            alignment: alignment, lineSpacing: style.body.lineSpacing, isRightToLeft: rightToLeft
        ))
        let accessibilityValue = configuration.columnHeader.flatMap { $0.isEmpty ? nil : $0 }
        let accessibilityLabel = MarkdownTextNode.cleanPlainText(
            text.attributedText, range: nil, lineSeparator: " "
        )

        var linkNode = state.withLock { $0.linkNode }
        if !text.links.isEmpty {
            let node = linkNode ?? {
                let created = MarkdownTextNode(environment: environment)
                created.preservesAlignmentForBoundedWidth = true
                return created
            }()
            node.set(text: text)
            node.updateAccessibility { $0.isHeader = configuration.isHeader }
            node.performOnMainIfLoaded { [weak node] in
                node?.accessibilityValue = accessibilityValue
            }
            linkNode = node
        } else {
            linkNode = nil
        }

        environment.loadResources(text, owner: ObjectIdentifier(self), onLoad: onResourceLoad)
        let padding = style.table.cellPadding
        let horizontalPadding = padding.left + padding.right
        // Unbounded single-line typesetting must use left alignment (like `TextNode.prepared` with
        // `isForIntrinsicSize: true`), otherwise centered/right-aligned runs land at x ≈ 500,000+.
        let intrinsicText = alignment == .left
            ? text.attributedText
            : Self.leftAligned(text.attributedText)
        let (singleLineLayout, singleLineSize, singleLineWidth, minimumWidth) = measureWidths(
            intrinsicText,
            rightToLeft: rightToLeft,
            minimumColumnWidth: style.table.minimumColumnWidth,
            horizontalPadding: horizontalPadding
        )
        let bgColor = configuration.isHeader ? style.table.headerBackgroundColor : style.table.backgroundColor
        let stripeColor = configuration.isStriped ? style.table.stripeColor : nil

        state.withLock {
            $0.configuration = configuration
            $0.markdownText = text
            $0.accessibilityLabel = accessibilityLabel
            $0.accessibilityValue = accessibilityValue
            $0.singleLineLayout = singleLineLayout
            $0.singleLineSize = singleLineSize
            $0.singleLineWidth = singleLineWidth
            $0.wrappedWidth = -1
            $0.wrappedLayout = nil
            $0.wrappedSize = .zero
            $0.physicalAlignment = physicalAlignment
            $0.backgroundColor = bgColor
            $0.stripeColor = stripeColor
            $0.naturalWidth = singleLineWidth + horizontalPadding
            $0.minimumWidth = minimumWidth
            $0.linkNode = linkNode
        }
        return true
    }

    nonisolated func layoutInfo(availableWidth: CGFloat) -> LayoutInfo {
        state.withLock { state in
            let fitsSingle = state.singleLineWidth <= availableWidth && state.singleLineSize.width <= availableWidth
            let layout: TextLayout?
            let size: CGSize
            if fitsSingle {
                let singleSize = state.singleLineSize
                if state.physicalAlignment == .left, let single = state.singleLineLayout, single.lines.count == 1 {
                    let exact = TextContainer(size: singleSize)
                    layout = single.reused(in: exact)
                        ?? TextLayoutCache.shared.layout(container: exact, text: single.text)
                } else if state.markdownText.attributedText.length > 0 {
                    let exact = TextContainer(size: singleSize)
                    layout = TextLayoutCache.shared.layout(container: exact, text: state.markdownText.attributedText)
                } else {
                    layout = nil
                }
                size = singleSize
            } else if state.wrappedWidth == availableWidth, let cached = state.wrappedLayout {
                layout = cached
                size = state.wrappedSize
            } else if state.markdownText.attributedText.length > 0, availableWidth > 0 {
                let container = TextContainer(size: CGSize(width: availableWidth, height: .greatestFiniteMagnitude))
                let built = TextLayoutCache.shared.layout(container: container, text: state.markdownText.attributedText)
                let bounded = built.map {
                    CGSize(width: availableWidth, height: $0.textBoundingSize.height)
                } ?? .zero
                let exact = TextContainer(size: bounded)
                let finalLayout = built.flatMap {
                    $0.reused(in: exact)
                        ?? TextLayoutCache.shared.layout(container: exact, text: state.markdownText.attributedText)
                }
                state.wrappedWidth = availableWidth
                state.wrappedLayout = finalLayout
                state.wrappedSize = bounded
                layout = finalLayout
                size = bounded
            } else {
                layout = nil
                size = .zero
            }
            return LayoutInfo(
                textLayout: layout,
                textSize: size,
                fitsSingleLine: fitsSingle,
                physicalAlignment: state.physicalAlignment,
                backgroundColor: state.backgroundColor,
                stripeColor: state.stripeColor,
                attributedText: state.markdownText.attributedText,
                linkNode: state.linkNode,
                isHeader: state.configuration?.isHeader ?? false,
                accessibilityLabel: state.accessibilityLabel,
                accessibilityValue: state.accessibilityValue
            )
        }
    }

    nonisolated private static func leftAligned(_ text: AttributedText) -> AttributedText {
        guard text.length > 0 else { return text }
        var mutable: NSMutableAttributedString?
        text.attributedString.enumerateAttribute(.paragraphStyle, in: text.fullRange, options: []) { value, range, _ in
            guard let style = value as? NSParagraphStyle, style.alignment != .left else { return }
            let copy = (style.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            copy.alignment = .left
            let target = mutable ?? text.mutableCopy()
            mutable = target
            target.addAttribute(.paragraphStyle, value: copy, range: range)
        }
        return mutable.map { AttributedText(attributedString: $0) } ?? text
    }

    nonisolated private func measureWidths(
        _ attributedText: AttributedText,
        rightToLeft: Bool,
        minimumColumnWidth: CGFloat,
        horizontalPadding: CGFloat
    ) -> (layout: TextLayout?, size: CGSize, singleLineWidth: CGFloat, minimumWidth: CGFloat) {
        let string = attributedText.attributedString
        let length = string.length
        guard length > 0 else { return (nil, .zero, 0, horizontalPadding) }
        let unbounded = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        let container = TextContainer(size: unbounded)
        let layout = TextLayoutCache.shared.layout(container: container, text: attributedText)
        let measured = layout?.textBoundingSize ?? .zero
        let single: CGFloat = if let layout, !layout.lines.isEmpty {
            layout.lines.reduce(CGFloat(0)) { max($0, $1.width - $1.trailingWhitespaceWidth) }.rounded(.up)
        } else {
            measured.width
        }
        let natural = single + horizontalPadding
        guard natural > minimumColumnWidth else { return (layout, measured, single, natural) }
        let text = string.string as NSString
        var hasWhitespace = false
        var hasNewline = false
        for index in 0..<length {
            let unit = text.character(at: index)
            if unit == 0x0A || unit == 0x0D || unit == 0x2028 || unit == 0x2029 {
                hasNewline = true; hasWhitespace = true; break
            }
            hasWhitespace = hasWhitespace || Self.isWhitespaceUnit(unit)
        }
        guard hasWhitespace else { return (layout, measured, single, natural) }
        if !hasNewline, !rightToLeft, let layout, layout.lines.count == 1,
           let ctLine = layout.lines.first?.ctLine, Self.isPureLTRLine(ctLine) {
            return (
                layout,
                measured,
                single,
                Self.widestWordInPureLTRLine(ctLine, text: text, length: length) + horizontalPadding
            )
        }
        return (layout, measured, single, Self.widestWord(string, singleLineWidth: single) + horizontalPadding)
    }

    nonisolated private static func widestWordInPureLTRLine(_ line: CTLine, text: NSString, length: Int) -> CGFloat {
        let runs = CTLineGetGlyphRuns(line)
        var widest: CGFloat = 0
        var current: CGFloat = 0
        func scan(count: Int, advances: UnsafePointer<CGSize>, indices: UnsafePointer<CFIndex>) {
            for glyph in 0..<count {
                let charIndex = indices[glyph]
                if charIndex >= 0, charIndex < length, isWhitespaceUnit(text.character(at: charIndex)) {
                    widest = max(widest, current)
                    current = 0
                } else {
                    current += advances[glyph].width
                }
            }
        }
        for runIndex in 0..<CFArrayGetCount(runs) {
            guard let raw = CFArrayGetValueAtIndex(runs, runIndex) else { continue }
            let run = Unmanaged<CTRun>.fromOpaque(raw).takeUnretainedValue()
            let count = CTRunGetGlyphCount(run)
            guard count > 0 else { continue }
            if let adv = CTRunGetAdvancesPtr(run), let idx = CTRunGetStringIndicesPtr(run) {
                scan(count: count, advances: adv, indices: idx)
            } else {
                var advances = [CGSize](repeating: .zero, count: count)
                var indices = [CFIndex](repeating: 0, count: count)
                let range = CFRange(location: 0, length: count)
                CTRunGetAdvances(run, range, &advances)
                CTRunGetStringIndices(run, range, &indices)
                scan(count: count, advances: &advances, indices: &indices)
            }
        }
        return max(widest, current).rounded(.up)
    }

    nonisolated private static func isPureLTRLine(_ line: CTLine) -> Bool {
        let runs = CTLineGetGlyphRuns(line)
        for index in 0..<CFArrayGetCount(runs) {
            guard let raw = CFArrayGetValueAtIndex(runs, index) else { continue }
            let status = CTRunGetStatus(Unmanaged<CTRun>.fromOpaque(raw).takeUnretainedValue())
            guard !status.contains(.rightToLeft), !status.contains(.nonMonotonic) else { return false }
        }
        return true
    }

    nonisolated private static func isWhitespaceUnit(_ unit: unichar) -> Bool {
        UnicodeScalar(unit).map { CharacterSet.whitespacesAndNewlines.contains($0) } ?? false
    }

    nonisolated static func widestWord(_ string: NSAttributedString, singleLineWidth: CGFloat? = nil) -> CGFloat {
        let length = string.length
        guard length > 0 else { return 0 }
        let text = string.string as NSString
        guard (0..<length).contains(where: { isWhitespaceUnit(text.character(at: $0)) }) else {
            return singleLineWidth ?? Self.singleLineWidth(string)
        }
        let typesetter = CTTypesetterCreateWithAttributedString(string)
        var widest: CGFloat = 0
        var start = 0
        for index in 0...length where index == length || isWhitespaceUnit(text.character(at: index)) {
            if index > start {
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: index - start))
                widest = max(widest, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)).rounded(.up))
            }
            start = index + 1
        }
        return widest
    }

    nonisolated static func singleLineWidth(_ string: NSAttributedString) -> CGFloat {
        guard string.length > 0 else { return 0 }
        let framesetter = CTFramesetterCreateWithAttributedString(string)
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: 0), nil,
            CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude), nil
        )
        return size.width.rounded(.up)
    }
}
