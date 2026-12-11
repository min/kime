import CoreGraphics
import CoreText
import KimeCore
import Synchronization
import UIKit

/// An immutable text layout: the result of laying out an attributed string in a `TextContainer`.
public final class TextLayout: Sendable {
    struct RowEdge: Sendable, Hashable {
        var head: CGFloat
        var foot: CGFloat
    }

    /// Which decorations the layout contains, so drawing can skip passes.
    public struct DrawingNeeds: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        public static let text = DrawingNeeds(rawValue: 1 << 0)
        public static let blockBorder = DrawingNeeds(rawValue: 1 << 1)
        public static let backgroundBorder = DrawingNeeds(rawValue: 1 << 2)
        public static let shadow = DrawingNeeds(rawValue: 1 << 3)
        public static let underline = DrawingNeeds(rawValue: 1 << 4)
        public static let attachment = DrawingNeeds(rawValue: 1 << 5)
        public static let innerShadow = DrawingNeeds(rawValue: 1 << 6)
        public static let strikethrough = DrawingNeeds(rawValue: 1 << 7)
        public static let border = DrawingNeeds(rawValue: 1 << 8)
    }

    struct Reuse: Sendable {
        var visibleMaxY: CGFloat
        var firstHiddenMaxY: CGFloat?
        var maxLineMaxX: CGFloat
    }

    public let container: TextContainer
    public let text: AttributedText
    public let range: NSRange

    private let frameSource: FrameSource
    let isTypeset: Bool
    public let lines: [TextLine]
    public let truncatedLine: TextLine?
    public let attachments: [TextAttachment]
    public let attachmentRanges: [NSRange]
    public let attachmentRects: [CGRect]
    public let attachmentContents: Set<TextAttachment.Content>
    public let rowCount: Int
    public let visibleRange: NSRange
    public let textBoundingRect: CGRect
    public let textBoundingSize: CGSize
    public let drawingNeeds: DrawingNeeds
    public let containsHighlight: Bool

    let lineRowsIndex: [Int]
    let lineRowsEdge: [RowEdge]
    let reuse: Reuse?
    /// The typesetter's lines of a complete plain layout in an unbounded container, for layouts of grown text.
    let plainLines: PlainTypesetter.Lines?
    /// How many lines were kept from the `previous` layout instead of being typeset again.
    package let resumedLineCount: Int

    public var frame: CTFrame {
        frameSource.frame
    }

    public var needsTruncation: Bool {
        NSMaxRange(visibleRange) < NSMaxRange(range)
    }

    public convenience init?(containerSize: CGSize, text: AttributedText) {
        self.init(container: TextContainer(size: containerSize), text: text)
    }

    public convenience init?(container: TextContainer, text: AttributedText, range: NSRange? = nil) {
        self.init(container: container, text: text, range: range, allowsTypesetter: true)
    }

    /// Lays out `text`, which may have grown from `previous.text` (streamed text): lines of `previous` before
    /// the end of the text the two share are kept and only the rest is typeset, with the same result as a
    /// fresh layout. Without a usable `previous` (another container, not plain text, a row limit or a bounded
    /// height), the same as `init(container:text:)`.
    public convenience init?(container: TextContainer, text: AttributedText, previous: TextLayout?) {
        self.init(container: container, text: text, range: nil, allowsTypesetter: true, previous: previous)
    }

    init?(
        container: TextContainer, text: AttributedText, range: NSRange?, allowsTypesetter: Bool,
        previous: TextLayout? = nil
    ) {
        let range = range ?? text.fullRange
        guard range.location >= 0, range.length >= 0, range.location <= text.length - range.length,
              let built = LayoutBuilder(
                  container: container,
                  text: text,
                  range: range,
                  allowsTypesetter: allowsTypesetter,
                  previous: previous
              ) else { return nil }
        self.container = container
        self.text = text
        self.range = range
        frameSource = built.frameSource
        isTypeset = built.isTypeset
        lines = built.lines
        truncatedLine = built.truncatedLine
        attachments = built.attachments
        attachmentRanges = built.attachmentRanges
        attachmentRects = built.attachmentRects
        attachmentContents = built.attachmentContents
        rowCount = built.rowCount
        visibleRange = built.visibleRange
        textBoundingRect = built.textBoundingRect
        textBoundingSize = built.textBoundingSize
        drawingNeeds = built.drawingNeeds
        containsHighlight = built.containsHighlight
        lineRowsIndex = built.lineRowsIndex
        lineRowsEdge = built.lineRowsEdge
        reuse = built.reuse
        plainLines = built.plainLines
        resumedLineCount = built.resumedLineCount
    }

    private init(reusing layout: TextLayout, container: TextContainer) {
        self.container = container
        text = layout.text
        range = layout.range
        frameSource = layout.frameSource
        isTypeset = layout.isTypeset
        lines = layout.lines
        truncatedLine = layout.truncatedLine
        attachments = layout.attachments
        attachmentRanges = layout.attachmentRanges
        attachmentRects = layout.attachmentRects
        attachmentContents = layout.attachmentContents
        rowCount = layout.rowCount
        visibleRange = layout.visibleRange
        textBoundingRect = layout.textBoundingRect
        textBoundingSize = layout.textBoundingSize
        drawingNeeds = layout.drawingNeeds
        containsHighlight = layout.containsHighlight
        lineRowsIndex = layout.lineRowsIndex
        lineRowsEdge = layout.lineRowsEdge
        reuse = layout.reuse
        // Lines kept for resuming belong to the original container's width; a reused layout has another size.
        plainLines = nil
        resumedLineCount = 0
    }

    package func reused(in container: TextContainer) -> TextLayout? {
        guard let reuse else { return nil }
        let old = self.container
        guard container.path == nil, container.exclusionPaths.isEmpty, !container.isVerticalForm,
              container.linePositionModifier == nil,
              container.pathLineWidth == old.pathLineWidth, container.isPathFillEvenOdd == old.isPathFillEvenOdd,
              container.hasSameLayoutParameters(as: old) else { return nil }
        let size = container.size
        guard size.width > 0, size.height > 0 else { return nil }
        let constraintRect = CGRect(origin: .zero, size: size).inset(by: container.insets).standardized
        if reuse.visibleMaxY > constraintRect.maxY {
            return nil
        }
        if let hidden = reuse.firstHiddenMaxY, !(hidden > constraintRect.maxY) {
            return nil
        }
        if size.width != old.size.width {
            guard size.width < old.size.width, truncatedLine == nil,
                  reuse.maxLineMaxX <= constraintRect.maxX - 0.01,
                  lineBreaksIgnoreNarrowerWidth() else { return nil }
        }
        return TextLayout(reusing: self, container: container)
    }

    private func lineBreaksIgnoreNarrowerWidth() -> Bool {
        var independent = true
        text.attributedString.enumerateAttribute(.paragraphStyle, in: range, options: []) { value, _, stop in
            guard let value else { return }
            guard let style = value as? NSParagraphStyle,
                  style.alignment == .left || style.alignment == .natural,
                  style.baseWritingDirection != .rightToLeft,
                  style.tailIndent >= 0,
                  style.lineBreakMode == .byWordWrapping,
                  style.hyphenationFactor == 0, !style.usesDefaultHyphenation else {
                independent = false
                stop.pointee = true
                return
            }
        }
        guard independent else { return false }
        return !lines.contains { line in
            (CTLineGetGlyphRuns(line.ctLine) as! [CTRun]).contains { CTRunGetStatus($0).contains(.rightToLeft) }
        }
    }

    public static func layouts(
        containers: [TextContainer],
        text: AttributedText,
        range: NSRange? = nil
    ) -> [TextLayout]? {
        var range = range ?? text.fullRange
        guard range.location >= 0, range.length >= 0, range.location <= text.length - range.length else { return nil }
        var layouts: [TextLayout] = []
        for container in containers {
            guard let layout = TextLayout(container: container, text: text, range: range) else { return nil }
            layouts.append(layout)
            let remaining = range.length - layout.visibleRange.length
            range = remaining <= 0
                ? NSRange(location: text.length, length: 0)
                : NSRange(location: range.location + layout.visibleRange.length, length: remaining)
        }
        return layouts
    }
}

// MARK: - Layout generation

private struct LayoutBuilder {
    var frameSource: FrameSource
    var isTypeset = false
    var lines: [TextLine] = []
    var truncatedLine: TextLine?
    var attachments: [TextAttachment] = []
    var attachmentRanges: [NSRange] = []
    var attachmentRects: [CGRect] = []
    var attachmentContents: Set<TextAttachment.Content> = []
    var rowCount = 0
    var visibleRange: NSRange
    var textBoundingRect: CGRect = .zero
    var textBoundingSize: CGSize = .zero
    var drawingNeeds: TextLayout.DrawingNeeds = []
    var containsHighlight = false
    var lineRowsIndex: [Int] = []
    var lineRowsEdge: [TextLayout.RowEdge] = []
    var reuse: TextLayout.Reuse?
    var plainLines: PlainTypesetter.Lines?
    var resumedLineCount = 0

    init?(
        container: TextContainer, text: AttributedText, range: NSRange, allowsTypesetter: Bool, previous: TextLayout?
    ) {
        let isVertical = container.isVerticalForm
        let flip = CGAffineTransform(scaleX: 1, y: -1)

        let shape: FrameSource.Shape
        var cgPathBox: CGRect = .zero
        var rowMaySeparated = false
        var constraintRect: CGRect?
        if container.path == nil, container.exclusionPaths.isEmpty {
            guard container.size.width > 0, container.size.height > 0 else { return nil }
            var rect = CGRect(origin: .zero, size: container.size)
            constraintRect = rect.inset(by: container.insets).standardized
            if isVertical {
                rect.origin.x = rect.maxX - TextContainer.maxSize.width
                rect.size.width = TextContainer.maxSize.width
            } else {
                rect.size.height = TextContainer.maxSize.height
            }
            rect = rect.inset(by: container.insets).standardized
            cgPathBox = rect
            shape = .rect(rect.applying(flip))
        } else if let path = container.path?.cgPath, container.exclusionPaths.isEmpty, path.isRect(&cgPathBox) {
            shape = .rect(cgPathBox.applying(flip))
        } else {
            rowMaySeparated = true
            let path = CGMutablePath()
            if let containerPath = container.path {
                path.addPath(containerPath.cgPath)
            } else {
                path.addRect(CGRect(origin: .zero, size: container.size).inset(by: container.insets))
            }
            for exclusion in container.exclusionPaths {
                path.addPath(exclusion.cgPath)
            }
            cgPathBox = path.boundingBoxOfPath
            var transform = flip
            guard let flipped = path.copy(using: &transform) else { return nil }
            shape = .path(CoreTextBox(flipped))
        }

        let typesettingString = Self.typesettingString(text.attributedString)
        let frameSource = FrameSource(
            string: typesettingString, range: range, shape: shape, isPathFillEvenOdd: container.isPathFillEvenOdd,
            pathLineWidth: container.pathLineWidth, isVertical: isVertical
        )
        self.frameSource = frameSource
        var ctLines: [CTLine] = []
        var origins: [CGPoint] = []
        var plainTypesetter: CTTypesetter?
        var hasAllLines = true
        let truncationType = container.truncationType
        let lineLimit = container.maximumNumberOfRows > 0 && (truncationType == .none || truncationType == .end)
            ? container.maximumNumberOfRows : nil
        // Only an unbounded container keeps (and resumes from) its lines: no row limit or height can truncate.
        let keepsPlainLines = range == text.fullRange && lineLimit == nil && container.maximumNumberOfRows == 0
            && container.size.height >= TextContainer.maxSize.height
        let resumable = keepsPlainLines ? previous.flatMap { previous -> (PlainTypesetter.Lines, Int)? in
            guard let lines = previous.plainLines, previous.container.size == container.size,
                  previous.container.hasSameLayoutParameters(as: container) else { return nil }
            return (lines, Self.unchangedLength(previous.text.attributedString, text.attributedString))
        } : nil
        if allowsTypesetter, constraintRect != nil, !isVertical, container.pathLineWidth == 0,
           let plain = resumable.flatMap({ lines, unchangedLength in
               PlainTypesetter.lines(
                   string: typesettingString, width: cgPathBox.width, height: cgPathBox.height,
                   resuming: lines, unchangedLength: unchangedLength
               )
           }) ?? PlainTypesetter.lines(
               string: typesettingString, range: range, width: cgPathBox.width, height: cgPathBox.height,
               lineLimit: lineLimit, gathersForEndTruncation: truncationType == .end
           ) {
            ctLines = plain.lines
            origins = plain.origins
            hasAllLines = plain.isComplete
            plainTypesetter = plain.typesetter
            resumedLineCount = plain.resumedLineCount
            if keepsPlainLines, plain.isComplete,
               !plain.lines.contains(where: PlainTypesetter.hasUndocumentedRunStatus) {
                plainLines = PlainTypesetter.Lines(
                    lines: plain.lines.map { CoreTextBox($0) }, origins: plain.origins, states: plain.states,
                    lineSpacing: plain.lineSpacing, width: cgPathBox.width, height: cgPathBox.height
                )
            }
            visibleRange = range
            isTypeset = true
            #if DEBUG
                let frame = frameSource.frame
                let frameLines = CTFrameGetLines(frame) as! [CTLine]
                var frameOrigins = [CGPoint](repeating: .zero, count: frameLines.count)
                CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &frameOrigins)
                let count = ctLines.count
                assert(
                    NSRange(CTFrameGetVisibleStringRange(frame)) == visibleRange
                        && (hasAllLines ? frameLines.count == count : frameLines.count > count)
                        && frameLines.prefix(count).map { NSRange(CTLineGetStringRange($0)) } == ctLines
                        .map { NSRange(CTLineGetStringRange($0)) }
                        && Array(frameOrigins.prefix(count)) == origins,
                    "PlainTypesetter differs from CTFramesetterCreateFrame for \(text.attributedString)"
                )
            #endif
        } else {
            let frame = frameSource.frame
            visibleRange = NSRange(CTFrameGetVisibleStringRange(frame))
            ctLines = CTFrameGetLines(frame) as! [CTLine]
            origins = [CGPoint](repeating: .zero, count: ctLines.count)
            CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 0), &origins)
        }

        let mayHaveAttachments = Self.containsAttachment(text.attributedString, range: range)
        var lines: [TextLine] = []
        lines.reserveCapacity(ctLines.count)
        for (index, ctLine) in ctLines.enumerated() {
            guard CFArrayGetCount(CTLineGetGlyphRuns(ctLine)) > 0 else { continue }
            let origin = origins[index]
            let position = CGPoint(x: cgPathBox.minX + origin.x, y: cgPathBox.height + cgPathBox.minY - origin.y)
            lines.append(TextLine(
                ctLine: ctLine,
                position: position,
                isVertical: isVertical,
                mayHaveAttachments: mayHaveAttachments
            ))
        }

        var firstBeyond = lines.count
        var measuringBeyond = false
        var rowIndex = -1
        let big = CGFloat(Float.greatestFiniteMagnitude)
        var lastRect = isVertical ? CGRect(x: big, y: 0, width: 0, height: 0) : CGRect(
            x: 0,
            y: -big,
            width: 0,
            height: 0
        )
        var lastPosition = isVertical ? CGPoint(x: big, y: 0) : CGPoint(x: 0, y: -big)
        for i in lines.indices {
            let position = lines[i].position
            let rect = lines[i].bounds
            if let constraintRect, isVertical ? rect.minX < constraintRect.minX : rect.maxY > constraintRect.maxY {
                measuringBeyond = true
            }
            var newRow = !measuringBeyond
            if newRow, rowMaySeparated, position.x != lastPosition.x {
                if isVertical {
                    let overlap = rect.width > lastRect.width
                        ? (rect.minX > lastPosition.x && lastPosition.x > rect.minX - rect.width)
                        : (lastRect.minX > position.x && position.x > lastRect.minX - lastRect.width)
                    if overlap {
                        newRow = false
                    }
                } else {
                    let overlap = rect.height > lastRect.height
                        ? (rect.minY < lastPosition.y && lastPosition.y < rect.maxY)
                        : (lastRect.minY < position.y && position.y < lastRect.maxY)
                    if overlap {
                        newRow = false
                    }
                }
            }
            if newRow {
                rowIndex += 1
            }
            lastRect = rect
            lastPosition = position
            lines[i].index = i
            lines[i].row = max(rowIndex, 0)
            if measuringBeyond, firstBeyond == lines.count {
                firstBeyond = i
            }
        }
        var rowCount = rowIndex + 1

        let reusable = constraintRect != nil && !isVertical && container.linePositionModifier == nil
        let laidOutCount = lines.count
        var maxLineMaxX = -CGFloat.infinity
        if reusable {
            for line in lines {
                maxLineMaxX = max(maxLineMaxX, line.bounds.maxX - line.trailingWhitespaceWidth)
            }
        }

        container.linePositionModifier?.modify(lines: &lines, text: text, container: container)

        let maximumNumberOfRows = container.maximumNumberOfRows
        if rowCount > 0 {
            var boundingRect = lines[0].bounds
            for i in lines.indices.dropFirst() where i < firstBeyond {
                if maximumNumberOfRows == 0 || lines[i].row < maximumNumberOfRows {
                    boundingRect = boundingRect.union(lines[i].bounds)
                }
            }
            textBoundingRect = boundingRect
        }

        var needsTruncation = false
        var removedLines: [TextLine] = []
        if rowCount > 0 {
            if maximumNumberOfRows > 0, rowCount > maximumNumberOfRows {
                needsTruncation = true
                rowCount = maximumNumberOfRows
                while let line = lines.last, line.row >= rowCount {
                    removedLines.append(lines.removeLast())
                }
            }
            let visibleCount = min(firstBeyond, lines.count)
            if !needsTruncation, NSMaxRange(lines[visibleCount - 1].range) < NSMaxRange(range) {
                needsTruncation = true
                while lines.count > visibleCount {
                    removedLines.append(lines.removeLast())
                }
            }

            var edges = [TextLayout.RowEdge](repeating: TextLayout.RowEdge(head: 0, foot: 0), count: rowCount)
            var firstLines = [Int](repeating: 0, count: rowCount)
            var lastRow = -1
            var head: CGFloat = 0, foot: CGFloat = 0
            for (i, line) in lines.enumerated() {
                let rect = line.bounds
                if line.row != lastRow {
                    if lastRow >= 0 {
                        edges[lastRow] = TextLayout.RowEdge(head: head, foot: foot)
                    }
                    lastRow = line.row
                    firstLines[lastRow] = i
                    head = isVertical ? rect.maxX : rect.minY
                    foot = isVertical ? head - rect.width : head + rect.height
                } else if isVertical {
                    head = max(head, rect.maxX)
                    foot = min(foot, rect.minX)
                } else {
                    head = min(head, rect.minY)
                    foot = max(foot, rect.maxY)
                }
            }
            if lastRow >= 0 {
                edges[lastRow] = TextLayout.RowEdge(head: head, foot: foot)
            }
            for i in edges.indices.dropFirst() {
                let middle = (edges[i - 1].foot + edges[i].head) * 0.5
                edges[i - 1].foot = middle
                edges[i].head = middle
            }
            lineRowsEdge = edges
            lineRowsIndex = firstLines
        } else if !lines.isEmpty {
            needsTruncation = true
            removedLines = Array(lines.reversed())
            lines = []
        }
        self.rowCount = rowCount
        self.lines = lines
        if reusable {
            let kept = lines.count
            let visibleMaxY = lines.reduce(-CGFloat.infinity) { max($0, $1.bounds.maxY) }
            reuse = TextLayout.Reuse(
                visibleMaxY: visibleMaxY,
                firstHiddenMaxY: kept < laidOutCount && kept >= firstBeyond ? removedLines.last?.bounds.maxY : nil,
                maxLineMaxX: hasAllLines ? maxLineMaxX : .infinity
            )
        }

        // Bounding size.
        do {
            var rect = textBoundingRect
            if container.path != nil {
                if container.pathLineWidth > 0 {
                    let inset = container.pathLineWidth / 2
                    rect = rect.insetBy(dx: -inset, dy: -inset)
                }
            } else {
                rect = rect.inset(by: TextUtilities.inverted(container.insets))
            }
            rect = rect.standardized
            let width = rect.width + (isVertical ? container.size.width - rect.maxX : rect.minX)
            let height = rect.height + rect.minY
            textBoundingSize = CGSize(width: max(width, 0).rounded(.up), height: max(height, 0).rounded(.up))
        }

        var truncationToken: NSAttributedString?
        if needsTruncation {
            if let lastLine = lines.last {
                visibleRange.length = NSMaxRange(lastLine.range) - visibleRange.location
                if container.truncationType != .none {
                    let token = Self.truncationToken(container: container, lastLine: lastLine)
                    truncationToken = token
                    truncatedLine = Self.truncatedLine(
                        lastLine: lastLine, removedLines: removedLines, token: token,
                        cachedToken: container.truncationToken, text: text.attributedString,
                        typesettingString: typesettingString, typesetter: plainTypesetter,
                        mayHaveAttachments: mayHaveAttachments,
                        type: container.truncationType, pathRect: shape.rect, isVertical: isVertical
                    )
                }
            } else {
                visibleRange = NSRange(location: range.location, length: 0)
            }
        }

        if isVertical {
            let nsString = text.string as NSString
            for i in lines.indices {
                Self.assignVerticalRotateRanges(&lines[i], string: nsString)
            }
            if var truncated = truncatedLine {
                Self.assignVerticalRotateRanges(&truncated, string: nsString)
                truncatedLine = truncated
            }
            self.lines = lines
        }

        if visibleRange.length > 0 {
            var drawingNeeds: TextLayout.DrawingNeeds = [.text]
            var containsHighlight = false
            Self.scanDrawingNeeds(
                text.attributedString,
                range: visibleRange,
                needs: &drawingNeeds,
                containsHighlight: &containsHighlight
            )
            if truncatedLine != nil, let truncationToken {
                Self.scanDrawingNeeds(
                    truncationToken, range: NSRange(location: 0, length: truncationToken.length),
                    needs: &drawingNeeds, containsHighlight: &containsHighlight
                )
            }
            self.drawingNeeds = drawingNeeds
            self.containsHighlight = containsHighlight
        }

        for index in lines.indices where lines[index].hasAttachments || truncatedLine?.index == lines[index].index {
            let line = (truncatedLine?.index == lines[index].index ? truncatedLine : nil) ?? lines[index]
            attachments += line.attachments
            attachmentRanges += line.attachmentRanges
            attachmentRects += line.attachmentRects
            for attachment in line.attachments {
                if let content = attachment.content {
                    attachmentContents.insert(content)
                }
            }
        }
    }

    /// The length of the longest prefix with the same characters and the same attributes in both strings.
    static func unchangedLength(_ old: NSAttributedString, _ new: NSAttributedString) -> Int {
        let oldString = old as CFAttributedString, newString = new as CFAttributedString
        let oldCharacters = CFAttributedStringGetString(oldString),
            newCharacters = CFAttributedStringGetString(newString)
        let limit = min(CFStringGetLength(oldCharacters), CFStringGetLength(newCharacters))
        var length = 0
        let chunk = 512
        withUnsafeTemporaryAllocation(of: UniChar.self, capacity: 2 * chunk) { buffer in
            guard let base = buffer.baseAddress else { return }
            while length < limit {
                let count = min(chunk, limit - length)
                let range = CFRange(location: length, length: count)
                CFStringGetCharacters(oldCharacters, range, base)
                CFStringGetCharacters(newCharacters, range, base + chunk)
                if memcmp(base, base + chunk, count * MemoryLayout<UniChar>.stride) == 0 {
                    length += count
                    continue
                }
                var index = 0
                while index < count, base[index] == base[chunk + index] {
                    index += 1
                }
                length += index
                return
            }
        }
        var index = 0
        while index < length {
            var oldRun = CFRange(), newRun = CFRange()
            let oldAttributes = CFAttributedStringGetAttributes(oldString, index, &oldRun)
            let newAttributes = CFAttributedStringGetAttributes(newString, index, &newRun)
            guard let oldAttributes, let newAttributes, CFEqual(oldAttributes, newAttributes) else { return index }
            index = max(index + 1, min(oldRun.location + oldRun.length, newRun.location + newRun.length))
        }
        return length
    }

    private static func typesettingString(_ string: NSAttributedString) -> CFAttributedString {
        let cfString = string as CFAttributedString
        if CFStringGetCharactersPtr(CFAttributedStringGetString(cfString)) != nil {
            return cfString
        }
        return CFAttributedStringCreateMutableCopy(nil, 0, cfString)
    }

    private static let drawingNeedKeys: [(key: CoreTextBox<CFString>, need: TextLayout.DrawingNeeds)] = [
        (.attributeKey(.textBlockBorder), .blockBorder),
        (.attributeKey(.textBackgroundBorder), .backgroundBorder),
        (.attributeKey(.textShadow), .shadow),
        (.attributeKey(.shadow), .shadow),
        (.attributeKey(.textUnderline), .underline),
        (.attributeKey(.textAttachment), .attachment),
        (.attributeKey(.textInnerShadow), .innerShadow),
        (.attributeKey(.textStrikethrough), .strikethrough),
        (.attributeKey(.textBorder), .border),
    ]
    private static let highlightKey = CoreTextBox<CFString>.attributeKey(.textHighlight)
    private static let attachmentKey = CoreTextBox<CFString>.attributeKey(.textAttachment)

    private static func containsAttachment(_ string: NSAttributedString, range: NSRange) -> Bool {
        TextLayout.contains(attachmentKey.value, in: string, range: range)
    }

    private static func scanDrawingNeeds(
        _ string: NSAttributedString, range: NSRange, needs: inout TextLayout.DrawingNeeds,
        containsHighlight: inout Bool
    ) {
        let cfString = string as CFAttributedString
        var index = range.location
        let end = NSMaxRange(range)
        while index < end {
            var runRange = CFRange()
            if let attributes = CFAttributedStringGetAttributes(cfString, index, &runRange) as NSDictionary?,
               attributes.count > 0 {
                if attributes.object(forKey: highlightKey.value) != nil {
                    containsHighlight = true
                }
                for (key, need) in drawingNeedKeys where attributes.object(forKey: key.value) != nil {
                    needs.insert(need)
                }
            }
            index = max(runRange.location + runRange.length, index + 1)
        }
    }

    private static func truncationToken(container: TextContainer, lastLine: TextLine) -> NSAttributedString {
        if let token = container.truncationToken {
            return token.attributedString
        }
        var attributes: [NSAttributedString.Key: Any] = [:]
        if let lastRun = (CTLineGetGlyphRuns(lastLine.ctLine) as! [CTRun]).last {
            attributes = CTRunGetAttributes(lastRun) as! [NSAttributedString.Key: Any]
            for key in NSMutableAttributedString.discontinuousAttributeKeys {
                attributes[key] = nil
            }
            let fontSize = attributes[.font].map { CTFontGetSize($0 as! CTFont) } ?? 12
            attributes[.font] = UIFont.systemFont(ofSize: fontSize * 0.9)
            let colorKey = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
            if let color = attributes[colorKey], CFGetTypeID(color as CFTypeRef) == CGColor.typeID,
               (color as! CGColor).alpha == 0 {
                attributes[colorKey] = nil
            }
        }
        return NSAttributedString(string: TextToken.truncation, attributes: attributes)
    }

    private static let tokenLineCache = Mutex<[AttributedText: CoreTextBox<CTLine>]>([:])

    private static func tokenLine(for token: NSAttributedString, cachedToken: AttributedText?) -> CTLine {
        let key = cachedToken ?? AttributedText(attributedString: token)
        if let hit = tokenLineCache.withLock({ $0[key] }) {
            return hit.value
        }
        let created = CTLineCreateWithAttributedString(key.attributedString)
        tokenLineCache.withLock { cache in
            if cache.count >= 64 {
                cache.removeAll(keepingCapacity: true)
            }
            cache[key] = CoreTextBox(created)
        }
        return created
    }

    private static func truncatedLine(
        lastLine: TextLine,
        removedLines: [TextLine],
        token: NSAttributedString,
        cachedToken: AttributedText?,
        text: NSAttributedString,
        typesettingString: CFAttributedString,
        typesetter: CTTypesetter?,
        mayHaveAttachments: Bool,
        type: TextTruncationType,
        pathRect: CGRect?,
        isVertical: Bool
    ) -> TextLine? {
        let tokenLine = Self.tokenLine(for: token, cachedToken: cachedToken)
        let ctType: CTLineTruncationType = switch type {
        case .start: .start
        case .middle: .middle
        default: .end
        }
        let truncatedWidth = pathRect.map { isVertical ? $0.height : $0.width } ?? lastLine.width
        var atLeastOneLine = lastLine.width
        let newline: unichar = 0x0A
        let lineMayHaveAttachments = mayHaveAttachments
            || Self.containsAttachment(token, range: NSRange(location: 0, length: token.length))

        // Fast path for end truncation on plain layouts using PlainTypesetter's already-shaped CTTypesetter.
        if ctType == .end, let typesetter, CTLineGetTrailingWhitespaceWidth(tokenLine) == 0 {
            let cfChars = CFAttributedStringGetString(typesettingString)
            let startLoc = lastLine.range.location
            var gatheredEnd = NSMaxRange(lastLine.range)
            var gatheredWidth = atLeastOneLine
            var contiguousAndNoNewline = true
            var i = removedLines.count - 1
            while gatheredWidth < truncatedWidth, i >= 0 {
                if gatheredEnd > startLoc, CFStringGetCharacterAtIndex(cfChars, gatheredEnd - 1) == newline {
                    contiguousAndNoNewline = false
                    break
                }
                let nextRange = removedLines[i].range
                if nextRange.location != gatheredEnd {
                    contiguousAndNoNewline = false
                    break
                }
                gatheredEnd = NSMaxRange(nextRange)
                gatheredWidth += removedLines[i].width
                i -= 1
            }
            if contiguousAndNoNewline {
                for pos in startLoc..<gatheredEnd {
                    let ch = CFStringGetCharacterAtIndex(cfChars, pos)
                    if ch == newline || ch == 0x0D {
                        contiguousAndNoNewline = false
                        break
                    }
                }
            }
            if contiguousAndNoNewline {
                var extEnd = gatheredEnd
                while extEnd > startLoc, CFStringGetCharacterAtIndex(cfChars, extEnd - 1) == 0x20 {
                    extEnd -= 1
                }
                if extEnd > startLoc {
                    let extended = CTTypesetterCreateLine(
                        typesetter,
                        CFRange(location: startLoc, length: extEnd - startLoc)
                    )
                    if CTLineGetTrailingWhitespaceWidth(extended) == 0,
                       CTLineGetTypographicBounds(extended, nil, nil, nil) > Double(truncatedWidth),
                       let ctTruncated = CTLineCreateTruncatedLine(extended, Double(truncatedWidth), .end, tokenLine) {
                        let truncatedLength = CTLineGetStringRange(ctTruncated).length + (gatheredEnd - extEnd) + token
                            .length
                        var line = TextLine(
                            ctLine: ctTruncated, position: lastLine.position, isVertical: isVertical,
                            mayHaveAttachments: lineMayHaveAttachments,
                            rangeOverride: NSRange(location: 0, length: truncatedLength)
                        )
                        line.index = lastLine.index
                        line.row = lastLine.row
                        return line
                    }
                }
            }
        }

        var lastLineText = text.attributedSubstring(from: lastLine.range).mutableCopy() as! NSMutableAttributedString
        if ctType != .start {
            var i = removedLines.count - 1
            while atLeastOneLine < truncatedWidth, i >= 0 {
                let string = lastLineText.string as NSString
                if string.length > 0, string.character(at: string.length - 1) == newline {
                    lastLineText.deleteCharacters(in: NSRange(location: string.length - 1, length: 1))
                    break
                }
                lastLineText.append(text.attributedSubstring(from: removedLines[i].range))
                atLeastOneLine += removedLines[i].width
                i -= 1
            }
            lastLineText.append(token)
        }
        if ctType != .end, !removedLines.isEmpty {
            var i = 0
            atLeastOneLine = removedLines[0].width
            while atLeastOneLine < truncatedWidth, i < removedLines.count {
                atLeastOneLine += removedLines[i].width
                i += 1
            }
            i -= 1
            while i >= 0 {
                let nextLine = text.attributedSubstring(from: removedLines[i].range)
                let string = nextLine.string as NSString
                if string.length > 0, string.character(at: string.length - 1) == newline {
                    lastLineText = NSMutableAttributedString()
                } else {
                    lastLineText.append(nextLine)
                }
                i -= 1
            }
            if ctType == .start {
                lastLineText.insert(token, at: 0)
            }
        }

        let extended = CTLineCreateWithAttributedString(lastLineText)
        guard let ctTruncated = CTLineCreateTruncatedLine(extended, Double(truncatedWidth), ctType, tokenLine) else { return nil }
        var line = TextLine(
            ctLine: ctTruncated, position: lastLine.position, isVertical: isVertical,
            mayHaveAttachments: lineMayHaveAttachments
        )
        line.index = lastLine.index
        line.row = lastLine.row
        return line
    }

    private static func assignVerticalRotateRanges(_ line: inout TextLine, string: NSString) {
        let runs = CTLineGetGlyphRuns(line.ctLine) as! [CTRun]
        guard !runs.isEmpty else { return }
        let rotateSet = TextUtilities.verticalFormRotateCharacters
        let rotateMoveSet = TextUtilities.verticalFormRotateAndMoveCharacters
        var lineRanges: [[TextRunGlyphRange]] = []
        for run in runs {
            var runRanges: [TextRunGlyphRange] = []
            defer { lineRanges.append(runRanges) }
            let glyphCount = CTRunGetGlyphCount(run)
            guard glyphCount > 0 else { continue }
            var indices = [CFIndex](repeating: 0, count: glyphCount + 1)
            CTRunGetStringIndices(run, CFRange(location: 0, length: 0), &indices)
            indices[glyphCount] = NSMaxRange(NSRange(CTRunGetStringRange(run)))
            let attributes = CTRunGetAttributes(run) as NSDictionary
            let isColorGlyph = attributes[kCTFontAttributeName as String].map {
                TextUtilities.fontContainsColorBitmapGlyphs($0 as! CTFont)
            } ?? false

            var previousIndex = 0
            var previousMode = TextRunGlyphDrawMode.horizontal
            for g in 0..<glyphCount {
                var rotate = false, rotateMove = false
                let length = indices[g + 1] - indices[g]
                if isColorGlyph {
                    rotate = true
                } else if length == 1 {
                    let scalar = Unicode.Scalar(string.character(at: indices[g]))
                    rotate = scalar.map { rotateSet.contains($0) } ?? false
                    if rotate {
                        rotateMove = scalar.map { rotateMoveSet.contains($0) } ?? false
                    }
                } else if length > 1 {
                    let glyphString = string.substring(with: NSRange(location: indices[g], length: length))
                    rotate = glyphString.rangeOfCharacter(from: rotateSet) != nil
                    if rotate {
                        rotateMove = glyphString.rangeOfCharacter(from: rotateMoveSet) != nil
                    }
                }
                let mode: TextRunGlyphDrawMode = rotateMove ? .verticalRotateMove :
                    (rotate ? .verticalRotate : .horizontal)
                if g == 0 {
                    previousMode = mode
                } else if mode != previousMode {
                    runRanges.append(TextRunGlyphRange(
                        glyphRangeInRun: NSRange(location: previousIndex, length: g - previousIndex),
                        drawMode: previousMode
                    ))
                    previousIndex = g
                    previousMode = mode
                }
            }
            if previousIndex < glyphCount {
                runRanges.append(TextRunGlyphRange(
                    glyphRangeInRun: NSRange(location: previousIndex, length: glyphCount - previousIndex),
                    drawMode: previousMode
                ))
            }
        }
        line.verticalRotateRange = lineRanges
    }
}

extension TextLayout {
    static func contains(_ key: CFString, in string: NSAttributedString, range: NSRange) -> Bool {
        let cfString = string as CFAttributedString
        let end = NSMaxRange(range)
        var index = range.location
        while index < end {
            var effective = CFRange()
            let inRange = CFRange(location: index, length: end - index)
            if CFAttributedStringGetAttributeAndLongestEffectiveRange(cfString, index, key, inRange, &effective) !=
                nil {
                return true
            }
            index = max(effective.location + effective.length, index + 1)
        }
        return false
    }
}
