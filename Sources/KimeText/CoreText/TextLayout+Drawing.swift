import CoreGraphics
import CoreText
import KimeCore
import UIKit

public extension TextLayout {
    /// Draws text, images, decorations, borders, shadows and debug overlays into `context`.
    func draw(
        context: CGContext,
        size: CGSize,
        point: CGPoint = .zero,
        debug: TextDebugOption? = nil,
        isCancelled: (() -> Bool)? = nil
    ) {
        Renderer(layout: self, context: context, size: size, point: point, isCancelled: isCancelled)
            .drawAll(debug: debug)
    }

    /// Draws into `context` (if any) and places view attachments into `view`.
    @MainActor func draw(
        context: CGContext?,
        size: CGSize,
        point: CGPoint,
        view: UIView?,
        debug: TextDebugOption?,
        isCancelled: (() -> Bool)? = nil
    ) {
        if let context {
            Renderer(layout: self, context: context, size: size, point: point, isCancelled: isCancelled)
                .drawAll(debug: debug)
        }
        guard let view, drawingNeeds.contains(.attachment), isCancelled?() != true else { return }
        let verticalOffset = container.isVerticalForm ? size.width - container.size.width : 0
        for (attachment, rect) in zip(attachments, attachmentRects) {
            guard case .view(let attachmentView)? = attachment.content else { continue }
            if isCancelled?() == true {
                break
            }
            var frame = Renderer.fittedRect(
                rect, attachment: attachment, contentSize: attachmentView.frame.size,
                isVertical: container.isVerticalForm
            )
            frame.origin.x += point.x + verticalOffset
            frame.origin.y += point.y
            attachmentView.frame = frame
            view.addSubview(attachmentView)
        }
    }
}

private struct Renderer {
    let layout: TextLayout
    let context: CGContext
    let size: CGSize
    let point: CGPoint
    let isCancelled: (() -> Bool)?
    let isVertical: Bool
    let verticalOffset: CGFloat

    init(layout: TextLayout, context: CGContext, size: CGSize, point: CGPoint, isCancelled: (() -> Bool)?) {
        self.layout = layout
        self.context = context
        self.size = size
        self.point = point
        self.isCancelled = isCancelled
        isVertical = layout.container.isVerticalForm
        verticalOffset = isVertical ? size.width - layout.container.size.width : 0
    }

    var cancelled: Bool {
        isCancelled?() ?? false
    }

    var drawnLines: [TextLine] {
        layout.lines.map { line in
            if let truncated = layout.truncatedLine, truncated.index == line.index {
                return truncated
            }
            return line
        }
    }

    func drawAll(debug: TextDebugOption?) {
        let needs = layout.drawingNeeds
        let passes: [(TextLayout.DrawingNeeds, () -> Void)] = [
            (.blockBorder, drawBlockBorder),
            (.backgroundBorder, { drawBorder(key: .textBackgroundBorder) }),
            (.shadow, drawShadow),
            (.underline, { drawDecoration(underline: true) }),
            (.text, drawText),
            (.attachment, drawImageAttachments),
            (.innerShadow, drawInnerShadow),
            (.strikethrough, { drawDecoration(underline: false) }),
            (.border, { drawBorder(key: .textBorder) }),
        ]
        for (need, pass) in passes where needs.contains(need) {
            if cancelled {
                return
            }
            pass()
        }
        if let debug, debug.needsDrawDebug, !cancelled {
            drawDebug(debug)
        }
    }

    // MARK: Runs

    func drawRun(line: TextLine, run: CTRun, runRanges: [TextRunGlyphRange]?) {
        let attributes = CTRunGetAttributes(run) as NSDictionary
        let glyphTransform = attributes[NSAttributedString.Key.textGlyphTransform] as? CGAffineTransform

        if !isVertical, glyphTransform == nil {
            drawRunDirectly(run)
            return
        }

        guard let fontValue = attributes[kCTFontAttributeName as String] else { return }
        let runFont = fontValue as! CTFont
        let glyphCount = CTRunGetGlyphCount(run)
        guard glyphCount > 0 else { return }
        var glyphs = [CGGlyph](repeating: 0, count: glyphCount)
        var positions = [CGPoint](repeating: .zero, count: glyphCount)
        CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
        CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)

        let fillColor = Self.cgColor(attributes[kCTForegroundColorAttributeName as String])
            ?? Self.cgColor(attributes[NSAttributedString.Key.foregroundColor])
            ?? UIColor.black.cgColor
        let strokeWidth = (attributes[kCTStrokeWidthAttributeName as String] as? NSNumber)?.doubleValue ?? 0
        let isColorFont = TextUtilities.fontContainsColorBitmapGlyphs(runFont)

        func showGlyph(at index: Int) {
            let glyph = [glyphs[index]]
            if isColorFont {
                CTFontDrawGlyphs(runFont, glyph, [.zero], 1, context)
            } else {
                context.setFont(CTFontCopyGraphicsFont(runFont, nil))
                context.setFontSize(CTFontGetSize(runFont))
                context.showGlyphs(glyph, at: [.zero])
            }
        }

        context.saveGState()
        defer { context.restoreGState() }
        context.setFillColor(fillColor)
        if strokeWidth == 0 {
            context.setTextDrawingMode(.fill)
        } else {
            context.setStrokeColor(Self.cgColor(attributes[kCTStrokeColorAttributeName as String]) ?? fillColor)
            context.setLineWidth(CTFontGetSize(runFont) * abs(strokeWidth * 0.01))
            context.setTextDrawingMode(strokeWidth > 0 ? .stroke : .fillStroke)
        }

        if isVertical {
            var advances = [CGSize](repeating: .zero, count: glyphCount)
            CTRunGetAdvances(run, CFRange(location: 0, length: 0), &advances)
            let ofs = (CTFontGetAscent(runFont) - CTFontGetDescent(runFont)) * 0.5
            for glyphRange in runRanges ?? [] {
                let lower = glyphRange.glyphRangeInRun.location
                let upper = min(NSMaxRange(glyphRange.glyphRangeInRun), glyphCount)
                guard lower < upper else { continue }
                for g in lower..<upper {
                    context.saveGState()
                    context.textMatrix = glyphTransform ?? .identity
                    if glyphRange.drawMode != .horizontal {
                        let w = advances[g].width * 0.5
                        let shift = glyphRange.drawMode == .verticalRotateMove ? w : 0
                        context.textPosition = CGPoint(
                            x: line.position.x + verticalOffset + positions[g].y + (ofs - w) + shift,
                            y: -line.position.y + size.height - positions[g].x - (ofs + w) + shift
                        )
                    } else {
                        context.rotate(by: -.pi / 2)
                        context.textPosition = CGPoint(
                            x: line.position.y - size.height + positions[g].x,
                            y: line.position.x + verticalOffset + positions[g].y
                        )
                    }
                    showGlyph(at: g)
                    context.restoreGState()
                }
            }
        } else if let glyphTransform {
            for g in 0..<glyphCount {
                context.saveGState()
                context.textMatrix = glyphTransform
                context.textPosition = CGPoint(
                    x: line.position.x + positions[g].x,
                    y: size.height - (line.position.y + positions[g].y)
                )
                showGlyph(at: g)
                context.restoreGState()
            }
        }
    }

    static func cgColor(_ value: Any?) -> CGColor? {
        guard let value else { return nil }
        if let color = value as? UIColor {
            return color.cgColor
        }
        if CFGetTypeID(value as CFTypeRef) == CGColor.typeID {
            return (value as! CGColor)
        }
        return nil
    }

    func withCoreTextOrientation(_ body: () -> Void) {
        context.saveGState()
        context.translateBy(x: point.x, y: point.y)
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        body()
        context.restoreGState()
    }

    /// Runs `body` once per shadow in `head`'s linked chain, shifted offscreen so only the shadow lands inside.
    func withShadowChain(_ head: TextShadow?, _ body: () -> Void) {
        let offsetAlterX = size.width + 0xFFFF
        var shadow = head
        while let current = shadow {
            shadow = current.subShadow
            guard let color = current.color else { continue }
            context.saveGState()
            context.setShadow(
                offset: CGSize(width: current.offset.width - offsetAlterX, height: current.offset.height),
                blur: current.radius,
                color: color.cgColor
            )
            context.setBlendMode(current.blendMode)
            context.translateBy(x: offsetAlterX, y: 0)
            body()
            context.restoreGState()
        }
    }

    // MARK: Text

    private static let glyphTransformKey = CoreTextBox<CFString>.attributeKey(.textGlyphTransform)

    var mayTransformGlyphs: Bool {
        let key = Self.glyphTransformKey.value
        if TextLayout.contains(key, in: layout.text.attributedString, range: layout.range) {
            return true
        }
        guard layout.truncatedLine != nil, let token = layout.container.truncationToken else { return false }
        return TextLayout.contains(key, in: token.attributedString, range: NSRange(location: 0, length: token.length))
    }

    func drawText() {
        let drawsRunsDirectly = !isVertical && !mayTransformGlyphs
        withCoreTextOrientation {
            for line in drawnLines {
                let positionX = line.position.x + verticalOffset
                let positionY = size.height - line.position.y
                let runs = CTLineGetGlyphRuns(line.ctLine)
                for r in 0..<CFArrayGetCount(runs) {
                    let run = TextLine.run(runs, r)
                    context.textMatrix = .identity
                    context.textPosition = CGPoint(x: positionX, y: positionY)
                    if drawsRunsDirectly {
                        drawRunDirectly(run)
                    } else {
                        drawRun(line: line, run: run, runRanges: line.verticalRotateRange?[safe: r])
                    }
                }
                if cancelled {
                    break
                }
            }
        }
    }

    func drawRunDirectly(_ run: CTRun) {
        let runTextMatrix = CTRunGetTextMatrix(run)
        if !runTextMatrix.isIdentity {
            context.saveGState()
            context.textMatrix = context.textMatrix.concatenating(runTextMatrix)
        }
        CTRunDraw(run, context, CFRange(location: 0, length: 0))
        if !runTextMatrix.isIdentity {
            context.restoreGState()
        }
    }

    // MARK: Shadows

    func drawShadow() {
        withCoreTextOrientation {
            for line in drawnLines {
                if cancelled {
                    break
                }
                let position = CGPoint(x: line.position.x, y: size.height - line.position.y)
                for (r, run) in (CTLineGetGlyphRuns(line.ctLine) as! [CTRun]).enumerated() {
                    context.textMatrix = .identity
                    context.textPosition = position
                    let attributes = CTRunGetAttributes(run) as NSDictionary
                    var shadow = attributes[NSAttributedString.Key.textShadow] as? TextShadow
                    if let nsShadow = attributes[NSAttributedString.Key.shadow] as? NSShadow {
                        var converted = TextShadow(nsShadow: nsShadow)
                        converted.subShadow = shadow
                        shadow = converted
                    }
                    withShadowChain(shadow) {
                        drawRun(line: line, run: run, runRanges: line.verticalRotateRange?[safe: r])
                    }
                }
            }
        }
    }

    func drawInnerShadow() {
        withCoreTextOrientation {
            context.textMatrix = .identity
            for line in drawnLines {
                if cancelled {
                    break
                }
                let position = CGPoint(x: line.position.x, y: size.height - line.position.y)
                for (r, run) in (CTLineGetGlyphRuns(line.ctLine) as! [CTRun]).enumerated()
                    where CTRunGetGlyphCount(run) > 0 {
                    context.textMatrix = .identity
                    context.textPosition = position
                    let attributes = CTRunGetAttributes(run) as NSDictionary
                    var shadow = attributes[NSAttributedString.Key.textInnerShadow] as? TextShadow
                    while let current = shadow {
                        shadow = current.subShadow
                        guard let color = current.color else { continue }
                        var runPosition = CGPoint.zero
                        CTRunGetPositions(run, CFRange(location: 0, length: 1), &runPosition)
                        var imageBounds = CTRunGetImageBounds(run, context, CFRange(location: 0, length: 0))
                        imageBounds.origin.x += runPosition.x
                        if imageBounds.width < 0.1 || imageBounds.height < 0.1 {
                            continue
                        }
                        if attributes[NSAttributedString.Key.textGlyphTransform] != nil {
                            imageBounds = CGRect(origin: .zero, size: size)
                        }
                        let opaque = color.withAlphaComponent(1).cgColor
                        context.saveGState()
                        context.setBlendMode(current.blendMode)
                        context.setShadow(offset: .zero, blur: 0, color: nil)
                        context.setAlpha(color.cgColor.alpha)
                        context.clip(to: imageBounds)
                        context.beginTransparencyLayer(auxiliaryInfo: nil)
                        context.setShadow(offset: current.offset, blur: current.radius, color: opaque)
                        context.setFillColor(opaque)
                        context.setBlendMode(.sourceOut)
                        context.beginTransparencyLayer(auxiliaryInfo: nil)
                        context.fill(imageBounds)
                        context.setBlendMode(.destinationIn)
                        context.beginTransparencyLayer(auxiliaryInfo: nil)
                        drawRun(line: line, run: run, runRanges: line.verticalRotateRange?[safe: r])
                        context.endTransparencyLayer()
                        context.endTransparencyLayer()
                        context.endTransparencyLayer()
                        context.restoreGState()
                    }
                }
            }
        }
    }

    // MARK: Decorations

    func drawDecoration(underline drawUnderline: Bool) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: point.x + verticalOffset, y: point.y)
        let key: NSAttributedString.Key = drawUnderline ? .textUnderline : .textStrikethrough
        let string = layout.text.string as NSString

        for line in drawnLines {
            if cancelled {
                break
            }
            let runs = CTLineGetGlyphRuns(line.ctLine) as! [CTRun]
            for run in runs where CTRunGetGlyphCount(run) > 0 {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard let decoration = attributes[key] as? TextDecoration,
                      decoration.style.basicStyle != .none else { continue }
                let runRange = CTRunGetStringRange(run)
                guard runRange.location != kCFNotFound, runRange.length > 0,
                      runRange.location + runRange.length <= string.length,
                      !TextUtilities.isLinebreak(string.substring(with: NSRange(runRange))) else { continue }

                let (xHeight, underlinePosition, lineThickness) = Self.maxMetrics(runs)
                var runPosition = CGPoint.zero
                CTRunGetPositions(run, CFRange(location: 0, length: 1), &runPosition)
                let length = CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), nil, nil, nil))
                let delta = drawUnderline ? underlinePosition : xHeight / 2
                let start = isVertical
                    ? CGPoint(x: line.position.x + delta, y: runPosition.x + line.position.y)
                    : CGPoint(x: runPosition.x + line.position.x, y: line.position.y - delta)

                let color = decoration.color?.cgColor
                    ?? Self.cgColor(attributes[kCTForegroundColorAttributeName as String])
                    ?? Self.cgColor(attributes[NSAttributedString.Key.foregroundColor])
                    ?? UIColor.black.cgColor
                let thickness = decoration.width ?? lineThickness
                let draw = {
                    drawLineStyle(
                        length: length,
                        lineWidth: thickness,
                        style: decoration.style,
                        position: start,
                        color: color
                    )
                }
                withShadowChain(decoration.shadow, draw)
                draw()
            }
        }
    }

    static func maxMetrics(_ runs: [CTRun]) -> (xHeight: CGFloat, underlinePosition: CGFloat, lineThickness: CGFloat) {
        var xHeight: CGFloat = 0, underlinePosition: CGFloat = 0, lineThickness: CGFloat = 0
        for run in runs {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = attributes[kCTFontAttributeName as String] else { continue }
            let font = value as! CTFont
            xHeight = max(xHeight, CTFontGetXHeight(font))
            underlinePosition = min(underlinePosition, CTFontGetUnderlinePosition(font))
            lineThickness = max(lineThickness, CTFontGetUnderlineThickness(font))
        }
        return (xHeight, underlinePosition, lineThickness)
    }

    func setLinePattern(_ style: TextLineStyle, width: CGFloat, phase: CGFloat) {
        context.setLineWidth(width)
        context.setLineCap(.butt)
        context.setLineJoin(.miter)
        let dash: CGFloat = 12, dot: CGFloat = 5, space: CGFloat = 3
        switch style.pattern {
        case .patternDot: context.setLineDash(phase: phase, lengths: [width * dot, width * space])
        case .patternDash: context.setLineDash(phase: phase, lengths: [width * dash, width * space])
        case .patternDashDot:
            context.setLineDash(phase: phase, lengths: [width * dash, width * space, width * dot, width * space])
        case .patternDashDotDot:
            context.setLineDash(phase: phase, lengths: [
                width * dash, width * space, width * dot, width * space, width * dot, width * space,
            ])
        case .patternCircleDot:
            context.setLineDash(phase: phase, lengths: [0, width * 3])
            context.setLineCap(.round)
            context.setLineJoin(.round)
        default:
            context.setLineDash(phase: phase, lengths: [])
        }
    }

    func drawLineStyle(length: CGFloat, lineWidth: CGFloat, style: TextLineStyle, position: CGPoint, color: CGColor) {
        let basic = style.basicStyle
        guard basic != .none else { return }
        context.saveGState()
        defer { context.restoreGState() }
        let w = basic == .thick ? lineWidth * 2 : lineWidth
        let linePixel = w * ScreenScale.current
        func aligned(_ value: CGFloat) -> CGFloat {
            guard abs(linePixel - linePixel.rounded(.down)) < 0.1 else { return value }
            let pixels = Int(linePixel)
            return pixels == 0 || pixels % 2 == 1 ? TextUtilities.pixelHalf(value) : value.flooredToPixel()
        }
        context.setStrokeColor(color)
        let major = isVertical ? position.y : position.x
        let minor = aligned(isVertical ? position.x : position.y)
        let a = major.roundedToPixel(), b = (major + length).roundedToPixel()
        setLinePattern(style, width: lineWidth, phase: major)
        context.setLineWidth(w)
        for delta in basic == .double ? [-w, w] : [0] {
            context.move(to: isVertical ? CGPoint(x: minor + delta, y: a) : CGPoint(x: a, y: minor + delta))
            context.addLine(to: isVertical ? CGPoint(x: minor + delta, y: b) : CGPoint(x: b, y: minor + delta))
            context.strokePath()
        }
    }

    // MARK: Borders

    func drawBorderRects(_ border: TextBorder, rects: [CGRect]) {
        guard !rects.isEmpty else { return }
        let shadowColor = border.shadow?.color
        if let shadow = border.shadow, let shadowColor {
            context.saveGState()
            context.setShadow(offset: shadow.offset, blur: shadow.radius, color: shadowColor.cgColor)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
        }
        let insets = isVertical ? Self.rotatedVertical(border.insets) : border.insets
        let paths = rects.map {
            UIBezierPath(
                roundedRect: TextUtilities.pixelRounded($0.inset(by: insets)),
                cornerRadius: border.cornerRadius
            ).cgPath
        }

        if let fillColor = border.fillColor {
            context.saveGState()
            context.setFillColor(fillColor.cgColor)
            for path in paths {
                context.addPath(path)
            }
            context.fillPath()
            context.restoreGState()
        }

        if let strokeColor = border.strokeColor, border.lineStyle.rawValue > 0, border.strokeWidth > 0 {
            func strokePass(
                clipPaths: [CGPath], rectInsets: UIEdgeInsets, strokeInset: CGFloat, radiusDelta: CGFloat,
                lineWidth: CGFloat?
            ) {
                context.saveGState()
                for path in clipPaths {
                    let bounds = path.boundingBox.union(CGRect(origin: .zero, size: size))
                        .insetBy(dx: -2 * border.strokeWidth, dy: -2 * border.strokeWidth)
                    context.addRect(bounds)
                    context.addPath(path)
                    context.clip(using: .evenOdd)
                }
                context.setStrokeColor(strokeColor.cgColor)
                setLinePattern(border.lineStyle, width: border.strokeWidth, phase: 0)
                if let lineWidth {
                    context.setLineWidth(lineWidth)
                }
                context.setLineJoin(border.lineJoin)
                for rect in rects {
                    let r = rect.inset(by: rectInsets).insetBy(dx: strokeInset, dy: strokeInset)
                    context
                        .addPath(UIBezierPath(roundedRect: r, cornerRadius: border.cornerRadius + radiusDelta).cgPath)
                }
                context.strokePath()
                context.restoreGState()
            }

            let isThick = border.lineStyle.basicStyle == .thick
            let firstInset = -border.strokeWidth * (isThick ? 1 : 0.5)
            strokePass(
                clipPaths: paths,
                rectInsets: insets,
                strokeInset: firstInset,
                radiusDelta: border.cornerRadius <= 0 ? 0 : -firstInset,
                lineWidth: isThick ? border.strokeWidth * 2 : nil
            )
            if border.lineStyle.basicStyle == .double {
                let clipInset = -border.strokeWidth * 2
                let clipPaths = rects.map {
                    UIBezierPath(
                        roundedRect: $0.inset(by: border.insets).insetBy(dx: clipInset, dy: clipInset),
                        cornerRadius: border.cornerRadius + 2 * border.strokeWidth
                    ).cgPath
                }
                strokePass(
                    clipPaths: clipPaths,
                    rectInsets: border.insets,
                    strokeInset: -border.strokeWidth * 2.5,
                    radiusDelta: border.cornerRadius <= 0 ? 0 : border.strokeWidth * 2,
                    lineWidth: nil
                )
            }
        }

        if shadowColor != nil {
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }

    static func rotatedVertical(_ insets: UIEdgeInsets) -> UIEdgeInsets {
        UIEdgeInsets(top: insets.left, left: insets.bottom, bottom: insets.right, right: insets.top)
    }

    func drawBlockBorder() {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: point.x, y: point.y)
        let lines = drawnLines
        var l = 0
        while l < lines.count {
            if cancelled {
                break
            }
            let line = lines[l]
            for run in CTLineGetGlyphRuns(line.ctLine) as! [CTRun] where CTRunGetGlyphCount(run) > 0 {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                guard let border = attributes[NSAttributedString.Key.textBlockBorder] as? TextBorder else { continue }

                var lineStartIndex = line.index
                while lineStartIndex > 0, lines[lineStartIndex - 1].row == line.row {
                    lineStartIndex -= 1
                }
                var unionRect = CGRect.zero
                var continueIndex = lineStartIndex
                var continueRow = lines[lineStartIndex].row
                while true {
                    let one = lines[continueIndex]
                    unionRect = continueIndex == lineStartIndex ? one.bounds : unionRect.union(one.bounds)
                    if continueIndex + 1 == lines.count {
                        break
                    }
                    let next = lines[continueIndex + 1]
                    if next.row != continueRow {
                        guard layout.text.attributedString
                            .textAttribute(key: .blockBorder, index: next.range.location) == border else { break }
                        continueRow += 1
                    }
                    continueIndex += 1
                }

                let insets = layout.container.insets
                if isVertical {
                    unionRect.origin.y = insets.top
                    unionRect.size.height = layout.container.size.height - insets.top - insets.bottom
                } else {
                    unionRect.origin.x = insets.left
                    unionRect.size.width = layout.container.size.width - insets.left - insets.right
                }
                unionRect.origin.x += verticalOffset
                drawBorderRects(border, rects: [unionRect])
                l = continueIndex
                break
            }
            l += 1
        }
    }

    func drawBorder(key: NSAttributedString.Key) {
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: point.x, y: point.y)
        let lines = drawnLines
        var needJumpRun = false
        var jumpRunIndex = 0
        var l = 0
        while l < lines.count {
            if cancelled {
                break
            }
            let runs = CTLineGetGlyphRuns(lines[l].ctLine) as! [CTRun]
            var r = 0
            while r < runs.count {
                if needJumpRun {
                    needJumpRun = false
                    r = jumpRunIndex + 1
                    if r >= runs.count {
                        break
                    }
                }
                let run = runs[r]
                let attributes = CTRunGetAttributes(run) as NSDictionary
                let runRange = CTRunGetStringRange(run)
                guard CTRunGetGlyphCount(run) > 0,
                      let border = attributes[key] as? TextBorder,
                      runRange.location != kCFNotFound, runRange.length > 0,
                      runRange.location + runRange.length <= layout.text.length else {
                    r += 1
                    continue
                }

                var runRects: [CGRect] = []
                var endLineIndex = l, endRunIndex = r, endFound = false
                for ll in l..<lines.count {
                    if endFound {
                        break
                    }
                    let iLine = lines[ll]
                    let iRuns = CTLineGetGlyphRuns(iLine.ctLine) as! [CTRun]
                    var lineRect = CGRect.null
                    let firstRun = ll == l ? r : 0
                    for rr in firstRun..<max(iRuns.count, firstRun) {
                        let iRun = iRuns[rr]
                        guard (CTRunGetAttributes(iRun) as NSDictionary)[key] as? TextBorder == border else {
                            endFound = true
                            break
                        }
                        endLineIndex = ll
                        endRunIndex = rr
                        var iRunPosition = CGPoint.zero
                        CTRunGetPositions(iRun, CFRange(location: 0, length: 1), &iRunPosition)
                        var ascent: CGFloat = 0, descent: CGFloat = 0
                        let iRunWidth = CGFloat(CTRunGetTypographicBounds(
                            iRun,
                            CFRange(location: 0, length: 0),
                            &ascent,
                            &descent,
                            nil
                        ))
                        let iRect = isVertical
                            ? CGRect(
                                x: verticalOffset + iLine.position.x - descent,
                                y: iRunPosition.x + iLine.position.y,
                                width: ascent + descent,
                                height: iRunWidth
                            )
                            : CGRect(
                                x: iRunPosition.x + iLine.position.x,
                                y: iLine.position.y - ascent,
                                width: iRunWidth,
                                height: ascent + descent
                            )
                        lineRect = lineRect.isNull ? iRect : lineRect.union(iRect)
                    }
                    if !lineRect.isNull {
                        runRects.append(lineRect)
                    }
                }

                var drawRects: [CGRect] = []
                var current = runRects.first ?? .zero
                for rect in runRects {
                    let sameLine = isVertical ? abs(rect.minX - current.minX) < 1 : abs(rect.minY - current.minY) < 1
                    if sameLine {
                        current = Self.mergeRectsInSameLine(rect, current, isVertical: isVertical)
                    } else {
                        drawRects.append(current)
                        current = rect
                    }
                }
                if current != .zero {
                    drawRects.append(current)
                }
                drawBorderRects(border, rects: drawRects)

                if l == endLineIndex {
                    r = endRunIndex + 1
                } else {
                    l = endLineIndex - 1
                    needJumpRun = true
                    jumpRunIndex = endRunIndex
                    break
                }
            }
            l += 1
        }
    }

    static func mergeRectsInSameLine(_ rect1: CGRect, _ rect2: CGRect, isVertical: Bool) -> CGRect {
        if isVertical {
            let top = min(rect1.minY, rect2.minY)
            return CGRect(
                x: rect1.minX,
                y: top,
                width: max(rect1.width, rect2.width),
                height: max(rect1.maxY, rect2.maxY) - top
            )
        }
        let left = min(rect1.minX, rect2.minX)
        return CGRect(
            x: left,
            y: rect1.minY,
            width: max(rect1.maxX, rect2.maxX) - left,
            height: max(rect1.height, rect2.height)
        )
    }

    // MARK: Attachments

    func drawImageAttachments() {
        for (attachment, rect) in zip(layout.attachments, layout.attachmentRects) {
            guard case .image(let image)? = attachment.content else { continue }
            if cancelled {
                break
            }
            guard let cgImage = image.cgImage else { continue }
            var frame = Self.fittedRect(rect, attachment: attachment, contentSize: image.size, isVertical: isVertical)
            frame.origin.x += point.x + verticalOffset
            frame.origin.y += point.y
            context.saveGState()
            context.translateBy(x: 0, y: frame.maxY + frame.minY)
            context.scaleBy(x: 1, y: -1)
            context.draw(cgImage, in: frame)
            context.restoreGState()
        }
    }

    static func fittedRect(
        _ rect: CGRect,
        attachment: TextAttachment,
        contentSize: CGSize,
        isVertical: Bool
    ) -> CGRect {
        let insets = isVertical ? rotatedVertical(attachment.contentInsets) : attachment.contentInsets
        return TextUtilities.pixelRounded(
            TextUtilities.rect(rect.inset(by: insets), fitting: contentSize, contentMode: attachment.contentMode)
        ).standardized
    }

    // MARK: Debug

    private func drawDebugRect(_ rect: CGRect, fill: UIColor?, border: UIColor?) {
        if let fill {
            context.setFillColor(fill.cgColor)
            context.addRect(TextUtilities.pixelRounded(rect))
            context.fillPath()
        }
        if let border {
            context.setStrokeColor(border.cgColor)
            context.addRect(TextUtilities.pixelHalf(rect))
            context.strokePath()
        }
    }

    func drawDebug(_ option: TextDebugOption) {
        UIGraphicsPushContext(context)
        defer { UIGraphicsPopContext() }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: point.x + verticalOffset, y: point.y)
        context.setLineWidth(1 / ScreenScale.current)
        context.setLineDash(phase: 0, lengths: [])
        context.setLineJoin(.miter)
        context.setLineCap(.butt)
        let container = layout.container

        if option.ctFrameBorderColor != nil || option.ctFrameFillColor != nil {
            let path = CGMutablePath()
            if let containerPath = container.path {
                path.addPath(containerPath.cgPath)
            } else {
                let rect = CGRect(origin: .zero, size: container.size).inset(by: container.insets)
                path
                    .addRect(option.ctFrameBorderColor != nil ? TextUtilities.pixelHalf(rect) : TextUtilities
                        .pixelRounded(rect))
            }
            path.closeSubpath()
            for exclusion in container.exclusionPaths {
                path.addPath(exclusion.cgPath)
            }
            if let fill = option.ctFrameFillColor {
                let rule: CGPathFillRule = container.isPathFillEvenOdd ? .evenOdd : .winding
                context.setFillColor(fill.cgColor)
                if container.pathLineWidth > 0 {
                    context.saveGState()
                    context.beginTransparencyLayer(auxiliaryInfo: nil)
                    context.addPath(path)
                    context.fillPath(using: rule)
                    context.setBlendMode(.destinationOut)
                    context.setFillColor(UIColor.black.cgColor)
                    context.addPath(path.copy(
                        strokingWithWidth: container.pathLineWidth,
                        lineCap: .butt,
                        lineJoin: .miter,
                        miterLimit: 0
                    ))
                    context.fillPath()
                    context.endTransparencyLayer()
                    context.restoreGState()
                } else {
                    context.addPath(path)
                    context.fillPath(using: rule)
                }
            }
            if let border = option.ctFrameBorderColor {
                context.saveGState()
                if container.pathLineWidth > 0 {
                    context.setLineWidth(container.pathLineWidth)
                }
                context.setStrokeColor(border.cgColor)
                context.addPath(path)
                context.strokePath()
                context.restoreGState()
            }
        }

        for (l, line) in drawnLines.enumerated() {
            let lineBounds = line.bounds
            drawDebugRect(lineBounds, fill: option.ctLineFillColor, border: option.ctLineBorderColor)
            if let baseline = option.baselineColor {
                context.setStrokeColor(baseline.cgColor)
                if isVertical {
                    let x = TextUtilities.pixelHalf(line.position.x)
                    context.move(to: CGPoint(x: x, y: TextUtilities.pixelHalf(line.top)))
                    context.addLine(to: CGPoint(x: x, y: TextUtilities.pixelHalf(line.bottom)))
                } else {
                    let y = TextUtilities.pixelHalf(line.position.y)
                    context.move(to: CGPoint(x: TextUtilities.pixelHalf(lineBounds.minX), y: y))
                    context.addLine(to: CGPoint(x: TextUtilities.pixelHalf(lineBounds.maxX), y: y))
                }
                context.strokePath()
            }
            if let numberColor = option.ctLineNumberColor {
                Self.drawNumber(
                    l,
                    color: numberColor,
                    at: CGPoint(x: line.position.x, y: line.position.y - (isVertical ? 1 : 6))
                )
            }
            guard option.ctRunFillColor != nil || option.ctRunBorderColor != nil || option.ctRunNumberColor != nil
                || option.cgGlyphFillColor != nil || option.cgGlyphBorderColor != nil else { continue }
            for (r, run) in (CTLineGetGlyphRuns(line.ctLine) as! [CTRun]).enumerated() {
                let glyphCount = CTRunGetGlyphCount(run)
                guard glyphCount > 0 else { continue }
                var positions = [CGPoint](repeating: .zero, count: glyphCount)
                var advances = [CGSize](repeating: .zero, count: glyphCount)
                CTRunGetPositions(run, CFRange(location: 0, length: glyphCount), &positions)
                CTRunGetAdvances(run, CFRange(location: 0, length: glyphCount), &advances)
                let runPosition = isVertical
                    ? CGPoint(x: line.position.x, y: positions[0].x + line.position.y)
                    : CGPoint(x: positions[0].x + line.position.x, y: line.position.y - positions[0].y)
                var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
                let width = CGFloat(CTRunGetTypographicBounds(
                    run,
                    CFRange(location: 0, length: 0),
                    &ascent,
                    &descent,
                    &leading
                ))
                let runBounds = isVertical
                    ? CGRect(x: runPosition.x - descent, y: runPosition.y, width: ascent + descent, height: width)
                    : CGRect(x: runPosition.x, y: line.position.y - ascent, width: width, height: ascent + descent)
                drawDebugRect(runBounds, fill: option.ctRunFillColor, border: option.ctRunBorderColor)
                if let numberColor = option.ctRunNumberColor {
                    Self.drawNumber(r, color: numberColor, at: CGPoint(x: runBounds.minX, y: runBounds.minY - 1))
                }
                guard option.cgGlyphBorderColor != nil || option.cgGlyphFillColor != nil else { continue }
                for g in 0..<glyphCount {
                    let glyphRect = isVertical
                        ? CGRect(
                            x: runPosition.x - descent,
                            y: positions[g].x + line.position.y,
                            width: runBounds.width,
                            height: advances[g].width
                        )
                        : CGRect(
                            x: positions[g].x + line.position.x,
                            y: runPosition.y - ascent,
                            width: advances[g].width,
                            height: runBounds.height
                        )
                    drawDebugRect(glyphRect, fill: option.cgGlyphFillColor, border: option.cgGlyphBorderColor)
                }
            }
        }
    }

    static func drawNumber(_ number: Int, color: UIColor, at point: CGPoint) {
        NSAttributedString(
            string: String(number),
            attributes: [.foregroundColor: color, .font: UIFont.systemFont(ofSize: 6)]
        ).draw(at: point)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
