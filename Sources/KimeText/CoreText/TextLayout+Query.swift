import CoreGraphics
import CoreText
import KimeCore
import UIKit

public extension TextLayout {
    // MARK: Rows and lines

    func lineIndex(row: Int) -> Int? {
        guard row >= 0, row < rowCount else { return nil }
        return lineRowsIndex[row]
    }

    func lineCount(row: Int) -> Int? {
        guard row >= 0, row < rowCount else { return nil }
        return lineIndices(inRow: row).count
    }

    func rowIndex(line: Int) -> Int? {
        guard line >= 0, line < lines.count else { return nil }
        return lines[line].row
    }

    func lineIndex(point: CGPoint) -> Int? {
        guard !lines.isEmpty, rowCount > 0,
              let row = rowIndex(forEdge: container.isVerticalForm ? point.x : point.y) else { return nil }
        return lineIndices(inRow: row).first { lines[$0].bounds.contains(point) }
    }

    func closestLineIndex(point: CGPoint) -> Int? {
        let isVertical = container.isVerticalForm
        guard !lines.isEmpty, rowCount > 0,
              let row = closestRowIndex(forEdge: isVertical ? point.x : point.y) else { return nil }
        let indices = lineIndices(inRow: row)
        if indices.count == 1 {
            return indices.lowerBound
        }
        var minDistance = CGFloat.greatestFiniteMagnitude
        var minIndex = indices.lowerBound
        for i in indices {
            let bounds = lines[i].bounds
            let (low, high, value) = isVertical ? (bounds.minY, bounds.maxY, point.y) : (
                bounds.minX,
                bounds.maxX,
                point.x
            )
            if low <= value, value <= high {
                return i
            }
            let distance = value < low ? low - value : value - high
            if distance < minDistance {
                minDistance = distance
                minIndex = i
            }
        }
        return minIndex
    }

    func lineIndex(position: TextPosition) -> Int? {
        guard !lines.isEmpty else { return nil }
        let location = position.offset
        let backward = position.affinity == .backward
        var lo = 0, hi = lines.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let range = lines[mid].range
            if Self.rangeContains(location: range.location, length: range.length, position: position) {
                return mid
            }
            if backward ? (location <= range.location) : (location < range.location) {
                hi = mid - 1
            } else {
                lo = mid + 1
            }
        }
        return nil
    }

    // MARK: Offsets and positions

    func offset(textPosition: Int, lineIndex: Int) -> CGFloat? {
        guard lineIndex >= 0, lineIndex < lines.count else { return nil }
        let line = lines[lineIndex]
        let range = CTLineGetStringRange(line.ctLine)
        guard textPosition >= range.location, textPosition <= range.location + range.length else { return nil }
        let offset = CTLineGetOffsetForStringIndex(line.ctLine, textPosition, nil)
        return offset + (container.isVerticalForm ? line.position.y : line.position.x)
    }

    func textPosition(point: CGPoint, lineIndex: Int) -> Int? {
        guard lineIndex >= 0, lineIndex < lines.count else { return nil }
        let line = lines[lineIndex]
        let x = container.isVerticalForm ? point.y - line.position.y : point.x - line.position.x
        var index = CTLineGetStringIndexForPosition(line.ctLine, CGPoint(x: x, y: 0))
        if index == kCFNotFound {
            return nil
        }

        let string = text.string as NSString
        for run in CTLineGetGlyphRuns(line.ctLine) as! [CTRun] {
            let range = CTRunGetStringRange(run)
            guard range.location <= index, index < range.location + range.length else { continue }
            let glyphCount = CTRunGetGlyphCount(run)
            guard glyphCount > 0, Self.runHasColorGlyphs(run) else { break }
            var indices = [CFIndex](repeating: 0, count: glyphCount)
            var positions = [CGPoint](repeating: .zero, count: glyphCount)
            CTRunGetStringIndices(run, CFRange(location: 0, length: glyphCount), &indices)
            CTRunGetPositions(run, CFRange(location: 0, length: glyphCount), &positions)
            for g in 0..<glyphCount where indices[g] == index && g + 1 < glyphCount {
                if x < positions[g + 1].x {
                    break
                }
                var next = indices[g + 1]
                while next != range.location + range.length {
                    let c = string.character(at: next)
                    guard c == 0xFE0E || c == 0xFE0F else { break }
                    next += 1
                }
                if next != indices[g + 1] {
                    index = next
                }
                break
            }
            break
        }
        return index
    }

    func closestPosition(point: CGPoint) -> TextPosition? {
        let isVertical = container.isVerticalForm
        var point = point
        if isVertical {
            point.y += 0.00001234
        } else {
            point.x += 0.00001234
        }

        guard var lineIndex = closestLineIndex(point: point) else { return nil }
        var line = lines[lineIndex]
        var position = textPosition(point: point, lineIndex: lineIndex) ?? line.range.location
        let visibleStart = visibleRange.location
        let visibleEnd = NSMaxRange(visibleRange)
        if position <= visibleStart {
            return TextPosition(offset: visibleStart, affinity: .forward)
        }
        if position >= visibleEnd {
            return TextPosition(offset: visibleEnd, affinity: .backward)
        }

        var finalAffinity = TextAffinity.forward
        var finalAffinityDetected = false
        func snap(_ target: Int, _ affinity: TextAffinity, line newLine: Int? = nil) {
            if let newLine {
                lineIndex = newLine
                line = lines[newLine]
            }
            position = target
            finalAffinity = affinity
            finalAffinityDetected = true
        }

        // Binding range.
        var bindingRange = NSRange()
        let binding = text.attributedString.attribute(
            .textBinding, at: position, longestEffectiveRange: &bindingRange, in: text.fullRange
        )
        if binding != nil, bindingRange.length > 0 {
            let startOffset = bindingRange.location, endOffset = NSMaxRange(bindingRange)
            let headLine = self.lineIndex(position: TextPosition(offset: startOffset))
            let tailLine = self.lineIndex(position: TextPosition(offset: endOffset, affinity: .backward))
            if headLine == lineIndex, lineIndex == tailLine {
                let left = offset(textPosition: startOffset, lineIndex: lineIndex)
                let right = offset(textPosition: endOffset, lineIndex: lineIndex)
                let value = isVertical ? point.y : point.x
                if let left, let right {
                    if abs(value - left) < abs(value - right) {
                        snap(startOffset, .forward)
                    } else {
                        snap(
                            endOffset,
                            .backward
                        )
                    }
                } else if left != nil {
                    snap(startOffset, .forward)
                } else if right != nil {
                    snap(endOffset, .backward)
                } else {
                    finalAffinityDetected = true
                }
            } else if headLine == lineIndex, offset(textPosition: startOffset, lineIndex: lineIndex) != nil {
                snap(startOffset, .forward)
            } else if tailLine == lineIndex, offset(textPosition: endOffset, lineIndex: lineIndex) != nil {
                snap(endOffset, .backward)
            } else if headLine != lineIndex, tailLine != lineIndex {
                let targetLine: (Int, Int, TextAffinity)? = if let headLine, let tailLine {
                    abs(headLine - lineIndex) < abs(tailLine - lineIndex)
                        ? (headLine, startOffset, .forward) : (tailLine, endOffset, .backward)
                } else if let headLine {
                    (headLine, startOffset, .forward)
                } else if let tailLine {
                    (tailLine, endOffset, .backward)
                } else {
                    nil
                }
                if let (chosenLine, chosenOffset, chosenAffinity) = targetLine,
                   offset(textPosition: chosenOffset, lineIndex: chosenLine) != nil {
                    snap(chosenOffset, chosenAffinity, line: chosenLine)
                }
            }
        }

        if line.range.length == 0 {
            let behind = lines.count > 1 && lineIndex == lines.count - 1
            return TextPosition(offset: line.range.location, affinity: behind ? .backward : .forward)
        }

        let string = text.string as NSString
        if line.range.length <= 2, TextUtilities.isLinebreak(string.substring(with: line.range)) {
            return TextPosition(offset: line.range.location)
        }

        if lineIndex == 0, isVertical ? point.x > line.right : point.y < line.top {
            snap(0, .forward)
        }
        if lineIndex == lines.count - 1, isVertical ? point.x < line.left : point.y > line.bottom {
            snap(NSMaxRange(line.range), .backward)
        }

        if position >= NSMaxRange(line.range) - 1, position > line.range.location,
           TextUtilities.isLinebreak(string.character(at: position - 1)) {
            position -= 1
            if position > line.range.location, TextUtilities.isLinebreak(string.character(at: position - 1)) {
                position -= 1
            }
        }
        if position == line.range.location {
            return TextPosition(offset: position)
        }
        if position == NSMaxRange(line.range) {
            return TextPosition(offset: position, affinity: .backward)
        }

        let value = isVertical ? point.y : point.x
        if let (left, right, previous, next) = composedCharacterSequence(in: line, around: position) {
            position = abs(left - value) < abs(right - value) ? previous : next
        }
        if let (left, right, previous, next) = emoji(in: line, around: position) {
            position = abs(left - value) < abs(right - value) ? previous : next
        }

        position = min(max(position, visibleStart), visibleEnd)

        if !finalAffinityDetected, let ofs = offset(textPosition: position, lineIndex: lineIndex) {
            let isRTL = isRightToLeft(in: line, at: point)
            if position >= NSMaxRange(line.range) {
                finalAffinity = isRTL ? .forward : .backward
            } else if position <= line.range.location {
                finalAffinity = isRTL ? .backward : .forward
            } else {
                finalAffinity = (ofs < value && !isRTL) ? .forward : .backward
            }
        }
        return TextPosition(offset: position, affinity: finalAffinity)
    }

    func position(point: CGPoint, oldPosition: TextPosition, otherPosition: TextPosition) -> TextPosition? {
        func sameSide(_ position: TextPosition) -> Bool {
            Self.compare(position, otherPosition) == Self.compare(oldPosition, otherPosition)
                && position.offset != otherPosition.offset
        }
        guard let initial = closestPosition(point: point) else { return oldPosition }
        if sameSide(initial) {
            return initial
        }
        guard let lineIndex = lineIndex(position: otherPosition) else { return oldPosition }
        let edge = lineRowsEdge[lines[lineIndex].row]
        var point = point
        let mid = (edge.head + edge.foot) * 0.5
        if container.isVerticalForm {
            point.x = mid
        } else {
            point.y = mid
        }
        if let adjusted = closestPosition(point: point), sameSide(adjusted) {
            return adjusted
        }

        let backward = Self.compare(oldPosition, otherPosition) < 0
        let direction: UITextLayoutDirection = container.isVerticalForm
            ? (backward ? .up : .down)
            : (backward ? .left : .right)
        if let range = extendedTextRange(position: otherPosition, direction: direction, offset: 1) {
            return backward ? range.start : range.end
        }
        return oldPosition
    }

    func linePosition(position: TextPosition) -> CGPoint? {
        guard let lineIndex = lineIndex(position: position),
              let offset = offset(textPosition: position.offset, lineIndex: lineIndex) else { return nil }
        let line = lines[lineIndex]
        return container.isVerticalForm ? CGPoint(x: line.position.x, y: offset) : CGPoint(
            x: offset,
            y: line.position.y
        )
    }

    func caretRect(position: TextPosition) -> CGRect? {
        guard let lineIndex = lineIndex(position: position),
              let offset = offset(textPosition: position.offset, lineIndex: lineIndex) else { return nil }
        return lineSliceRect(lines[lineIndex], start: offset, length: 0)
    }

    // MARK: Ranges

    func textRange(point: CGPoint) -> TextRange? {
        guard let lineIndex = lineIndex(point: point),
              textPosition(point: point, lineIndex: lineIndex) != nil,
              let position = closestPosition(point: point),
              let rect = caretRect(position: position) else { return nil }
        let isRTL = isRightToLeft(in: lines[lineIndex], at: point)
        let direction: UITextLayoutDirection = container.isVerticalForm
            ? ((rect.minY >= point.y && !isRTL) ? .up : .down)
            : ((rect.minX >= point.x && !isRTL) ? .left : .right)
        return extendedTextRange(position: position, direction: direction, offset: 1)
    }

    func closestTextRange(point: CGPoint) -> TextRange? {
        guard let position = closestPosition(point: point),
              let lineIndex = lineIndex(position: position),
              let rect = caretRect(position: position) else { return nil }
        let line = lines[lineIndex]
        let isVertical = container.isVerticalForm
        let isRTL = isRightToLeft(in: line, at: point)
        let direction: UITextLayoutDirection = if position.offset >= NSMaxRange(line.range) {
            isVertical ? .up : .left
        } else if position.offset <= line.range.location {
            isVertical ? .down : .right
        } else if isVertical {
            (rect.minY >= point.y && !isRTL) ? .up : .down
        } else {
            (rect.minX >= point.x && !isRTL) ? .left : .right
        }
        return extendedTextRange(position: position, direction: direction, offset: 1)
    }

    func extendedTextRange(position: TextPosition) -> TextRange? {
        let visibleStart = visibleRange.location
        let visibleEnd = NSMaxRange(visibleRange)
        guard position.offset >= visibleStart, position.offset <= visibleEnd else { return nil }
        if position.offset == visibleStart {
            return TextRange(range: NSRange(location: position.offset, length: 0))
        }
        if position.offset == visibleEnd {
            return TextRange(
                range: NSRange(location: position.offset, length: 0),
                affinity: .backward
            )
        }

        var bindingRange = NSRange()
        let binding = text.attributedString.attribute(
            .textBinding, at: position.offset, longestEffectiveRange: &bindingRange, in: visibleRange
        )
        if binding != nil, bindingRange.length > 0, bindingRange.location < position.offset {
            return TextRange(range: bindingRange)
        }

        if let lineIndex = lineIndex(position: position) {
            let line = lines[lineIndex]
            if let (_, _, previous, next) = emoji(in: line, around: position.offset)
                ?? composedCharacterSequence(in: line, around: position.offset) {
                return TextRange(range: NSRange(location: previous, length: next - previous))
            }
        }

        let string = text.string as NSString
        let c0 = string.character(at: position.offset - 1)
        if c0 == 0x0D, string.character(at: position.offset) == 0x0A {
            return TextRange(
                start: TextPosition(offset: position.offset - 1),
                end: TextPosition(offset: position.offset + 1)
            )
        }
        if TextUtilities.isLinebreak(c0), position.affinity == .backward {
            let length = TextUtilities.linebreakTailLength(string.substring(to: position.offset))
            return TextRange(
                start: TextPosition(offset: position.offset - length),
                end: TextPosition(offset: position.offset)
            )
        }

        return TextRange(range: NSRange(location: position.offset, length: 0), affinity: position.affinity)
    }

    func extendedTextRange(position: TextPosition, direction: UITextLayoutDirection, offset: Int) -> TextRange? {
        let visibleStart = visibleRange.location
        let visibleEnd = NSMaxRange(visibleRange)
        guard position.offset >= visibleStart, position.offset <= visibleEnd else { return nil }
        if offset == 0 {
            return extendedTextRange(position: position)
        }

        let isVertical = container.isVerticalForm
        let verticalMove = isVertical ? (direction == .left || direction == .right) :
            (direction == .up || direction == .down)
        var forwardMove = isVertical ? (direction == .left || direction == .down) :
            (direction == .down || direction == .right)
        var offset = offset
        if offset < 0 {
            forwardMove.toggle()
            offset = -offset
        }

        if !forwardMove,
           position.offset == visibleStart {
            return TextRange(range: NSRange(location: visibleStart, length: 0))
        }
        if forwardMove, position.offset == visibleEnd {
            return TextRange(
                range: NSRange(location: position.offset, length: 0),
                affinity: .backward
            )
        }

        guard let fromRange = extendedTextRange(position: position) else { return nil }
        let allForward = TextRange(start: fromRange.start, end: TextPosition(offset: visibleEnd))
        let allBackward = TextRange(start: TextPosition(offset: visibleStart), end: fromRange.end)

        if verticalMove {
            guard let lineIndex = lineIndex(position: position) else { return nil }
            let targetRow = lines[lineIndex].row + (forwardMove ? offset : -offset)
            if targetRow < 0 {
                return allBackward
            }
            if targetRow >= rowCount {
                return allForward
            }

            guard let ofs = self.offset(textPosition: position.offset, lineIndex: lineIndex),
                  let firstIndex = self.lineIndex(row: targetRow),
                  let count = lineCount(row: targetRow), count > 0 else { return nil }
            var mostLeft = CGFloat.greatestFiniteMagnitude, mostRight = -CGFloat.greatestFiniteMagnitude
            var mostLeftLine = firstIndex, mostRightLine = firstIndex
            var insideIndex: Int?
            for candidate in lines[firstIndex..<(firstIndex + count)] {
                let (low, high) = isVertical ? (candidate.top, candidate.bottom) : (candidate.left, candidate.right)
                if low <= ofs, ofs <= high {
                    insideIndex = candidate.index
                    break
                }
                if low < mostLeft {
                    mostLeft = low; mostLeftLine = candidate.index
                }
                if high > mostRight {
                    mostRight = high; mostRightLine = candidate.index
                }
            }
            let affinityEdge = insideIndex == nil
            let resolvedIndex = insideIndex ?? (ofs <= mostLeft ? mostLeftLine : mostRightLine)
            let insideLine = lines[resolvedIndex]
            let point = isVertical ? CGPoint(x: insideLine.position.x, y: ofs) : CGPoint(
                x: ofs,
                y: insideLine.position.y
            )
            guard let target = textPosition(point: point, lineIndex: resolvedIndex) else { return nil }
            var extended = TextPosition(offset: target)
            if affinityEdge, target == NSMaxRange(insideLine.range) {
                let lineString = (text.string as NSString).substring(with: insideLine.range)
                extended = TextPosition(offset: target - TextUtilities.linebreakTailLength(lineString))
            }
            guard let ext = extendedTextRange(position: extended) else { return nil }
            return forwardMove ? TextRange(start: fromRange.start, end: ext.end) : TextRange(
                start: ext.start,
                end: fromRange.end
            )
        } else {
            let toPosition = TextPosition(offset: position.offset + (forwardMove ? offset : -offset))
            if toPosition.offset <= visibleStart {
                return allBackward
            }
            if toPosition.offset >= visibleEnd {
                return allForward
            }
            guard let toRange = extendedTextRange(position: toPosition) else { return nil }
            let start = min(fromRange.start.offset, toRange.start.offset)
            let end = max(fromRange.end.offset, toRange.end.offset)
            return TextRange(range: NSRange(location: start, length: end - start))
        }
    }

    // MARK: Rects

    func firstRect(range: TextRange) -> CGRect? {
        let range = correctedRangeWithEdge(range)
        guard let startLineIndex = lineIndex(position: range.start),
              let endLineIndex = lineIndex(position: range.end),
              startLineIndex <= endLineIndex else { return nil }
        let startLine = lines[startLineIndex]
        guard var low = offset(textPosition: range.start.offset, lineIndex: startLineIndex) else { return nil }
        let lineEnd = container.isVerticalForm ? startLine.bottom : startLine.right
        guard var high = startLineIndex == endLineIndex
            ? offset(textPosition: range.end.offset, lineIndex: startLineIndex)
            : lineEnd else { return nil }
        if low > high {
            swap(&low, &high)
        }
        return lineSliceRect(startLine, start: low, length: high - low)
    }

    func rect(range: TextRange) -> CGRect? {
        let rects = selectionRects(range: range)
        guard let first = rects.first else { return nil }
        return rects.dropFirst().reduce(first.rect) { $0.union($1.rect) }
    }

    func selectionRects(range: TextRange) -> [TextSelectionRect] {
        let range = correctedRangeWithEdge(range)
        let isVertical = container.isVerticalForm
        guard var startLineIndex = lineIndex(position: range.start),
              var endLineIndex = lineIndex(position: range.end) else { return [] }
        if startLineIndex > endLineIndex {
            swap(&startLineIndex, &endLineIndex)
        }
        let startLine = lines[startLineIndex]
        let endLine = lines[endLineIndex]
        var offsetStart = offset(textPosition: range.start.offset, lineIndex: startLineIndex) ??
            .greatestFiniteMagnitude
        var offsetEnd = offset(textPosition: range.end.offset, lineIndex: endLineIndex) ?? .greatestFiniteMagnitude

        var rects = [
            TextSelectionRect(
                rect: lineSliceRect(startLine, start: offsetStart, length: 0),
                containsStart: true,
                isVertical: isVertical
            ),
            TextSelectionRect(
                rect: lineSliceRect(endLine, start: offsetEnd, length: 0),
                containsEnd: true,
                isVertical: isVertical
            ),
        ]

        if startLine.row == endLine.row {
            if offsetStart > offsetEnd {
                swap(&offsetStart, &offsetEnd)
            }
            let rect = isVertical
                ? CGRect(
                    x: startLine.bounds.minX,
                    y: offsetStart,
                    width: max(startLine.width, endLine.width),
                    height: offsetEnd - offsetStart
                )
                : CGRect(
                    x: offsetStart,
                    y: startLine.bounds.minY,
                    width: offsetEnd - offsetStart,
                    height: max(startLine.height, endLine.height)
                )
            rects.append(TextSelectionRect(rect: rect, isVertical: isVertical))
            return rects
        }

        let hasPath = container.path != nil
        let size = container.size
        let insets = container.insets

        // Start line.
        var topRect = TextSelectionRect(rect: .zero, isVertical: isVertical)
        if let run = run(in: startLine, at: range.start), CTRunGetStatus(run).contains(.rightToLeft) {
            let edge = isVertical ? (hasPath ? startLine.top : insets.top) : (hasPath ? startLine.left : insets.left)
            let lineOrigin = isVertical ? startLine.top : startLine.left
            topRect.rect = lineSliceRect(startLine, start: edge, length: offsetStart - lineOrigin)
            topRect.writingDirection = .rightToLeft
        } else if isVertical {
            topRect.rect = lineSliceRect(
                startLine, start: offsetStart,
                length: (hasPath ? startLine.bottom : size.height - insets.bottom) - offsetStart
            )
        } else {
            let width = (hasPath ? startLine.right : size.width - insets.right) - offsetStart
                - (size.width - insets.right - startLine.right)
            topRect.rect = lineSliceRect(startLine, start: offsetStart, length: width)
        }

        // End line.
        var bottomRect = TextSelectionRect(rect: .zero, isVertical: isVertical)
        if let run = run(in: endLine, at: range.end), CTRunGetStatus(run).contains(.rightToLeft) {
            let limit = isVertical
                ? (hasPath ? endLine.bottom : size.height - insets.bottom)
                : (hasPath ? endLine.right : size.width - insets.right)
            bottomRect.rect = lineSliceRect(endLine, start: offsetEnd, length: limit - offsetEnd)
            bottomRect.writingDirection = .rightToLeft
        } else {
            let edge = isVertical ? (hasPath ? endLine.top : insets.top) : (hasPath ? endLine.left : insets.left)
            bottomRect.rect = lineSliceRect(endLine, start: edge, length: offsetEnd - edge)
        }

        var middle: TextSelectionRect?
        if endLineIndex - startLineIndex >= 2 {
            var r = CGRect.zero
            var found = false
            for line in lines[(startLineIndex + 1)..<endLineIndex]
                where line.row != startLine.row && line.row != endLine.row {
                r = found ? r.union(line.bounds) : line.bounds
                found = true
            }
            if found {
                if isVertical {
                    if !hasPath {
                        r.origin.y = insets.top; r.size.height = size.height - insets.bottom - insets.top
                    }
                    r.size.width = topRect.rect.minX - bottomRect.rect.maxX
                    r.origin.x = bottomRect.rect.maxX
                } else {
                    if !hasPath {
                        r.origin.x = insets.left; r.size.width = size.width - insets.right - insets.left
                    }
                    r.origin.y = topRect.rect.maxY
                    r.size.height = bottomRect.rect.minY - r.origin.y
                }
                middle = TextSelectionRect(rect: r, isVertical: isVertical)
            }
        } else if isVertical {
            let mid = (bottomRect.rect.maxX + topRect.rect.minX) * 0.5
            bottomRect.rect.size.width = mid - bottomRect.rect.origin.x
            let delta = topRect.rect.origin.x - mid
            topRect.rect.origin.x -= delta
            topRect.rect.size.width += delta
        } else {
            let mid = (topRect.rect.maxY + bottomRect.rect.minY) * 0.5
            topRect.rect.size.height = mid - topRect.rect.origin.y
            let delta = bottomRect.rect.origin.y - mid
            bottomRect.rect.origin.y -= delta
            bottomRect.rect.size.height += delta
        }

        rects.append(topRect)
        rects.append(bottomRect)
        if let middle {
            rects.append(middle)
        }
        return rects
    }

    func selectionRectsWithoutStartAndEnd(range: TextRange) -> [TextSelectionRect] {
        selectionRects(range: range).filter { !$0.containsStart && !$0.containsEnd }
    }

    func selectionRectsWithOnlyStartAndEnd(range: TextRange) -> [TextSelectionRect] {
        selectionRects(range: range).filter { $0.containsStart || $0.containsEnd }
    }

    // MARK: Helpers

    private func lineSliceRect(_ line: TextLine, start: CGFloat, length: CGFloat) -> CGRect {
        container.isVerticalForm
            ? CGRect(x: line.left, y: start, width: line.width, height: length)
            : CGRect(x: start, y: line.top, width: length, height: line.height)
    }

    private static func rangeContains(location: Int, length: Int, position: TextPosition) -> Bool {
        position.affinity == .backward
            ? (location < position.offset && position.offset <= location + length)
            : (location <= position.offset && position.offset < location + length)
    }

    private func lineIndices(inRow row: Int) -> Range<Int> {
        lineRowsIndex[row]..<(row == rowCount - 1 ? lines.count : lineRowsIndex[row + 1])
    }

    private func rowIndex(forEdge edge: CGFloat) -> Int? {
        guard rowCount > 0 else { return nil }
        let isVertical = container.isVerticalForm
        var lo = 0, hi = rowCount - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let rowEdge = lineRowsEdge[mid]
            if isVertical ? (rowEdge.foot <= edge && edge <= rowEdge.head) :
                (rowEdge.head <= edge && edge <= rowEdge.foot) {
                return mid
            }
            if isVertical ? edge > rowEdge.head : edge < rowEdge.head {
                hi = mid - 1
            } else {
                lo = mid + 1
            }
        }
        return nil
    }

    private func closestRowIndex(forEdge edge: CGFloat) -> Int? {
        guard rowCount > 0 else { return nil }
        if let row = rowIndex(forEdge: edge) {
            return row
        }
        let isVertical = container.isVerticalForm
        if isVertical ? edge > lineRowsEdge[0].head : edge < lineRowsEdge[0].head {
            return 0
        }
        if isVertical ? edge < lineRowsEdge[rowCount - 1].foot : edge > lineRowsEdge[rowCount - 1]
            .foot {
            return rowCount - 1
        }
        return nil
    }

    private func run(in line: TextLine, at position: TextPosition) -> CTRun? {
        (CTLineGetGlyphRuns(line.ctLine) as! [CTRun]).first { run in
            let range = CTRunGetStringRange(run)
            return Self.rangeContains(location: range.location, length: range.length, position: position)
        }
    }

    private func composedCharacterSequence(in line: TextLine, around position: Int) -> (CGFloat, CGFloat, Int, Int)? {
        guard line.range.length > 0 else { return nil }
        var found: (Int, Int)?
        (text.string as NSString)
            .enumerateSubstrings(in: line.range, options: .byComposedCharacterSequences) { _, range, _, stop in
                let previous = range.location, next = NSMaxRange(range)
                if previous == position || next == position {
                    stop.pointee = true
                }
                if previous < position, position < next {
                    found = (previous, next)
                    stop.pointee = true
                }
            }
        guard let (previous, next) = found else { return nil }
        let left = offset(textPosition: previous, lineIndex: line.index) ?? .greatestFiniteMagnitude
        let right = offset(textPosition: next, lineIndex: line.index) ?? .greatestFiniteMagnitude
        return (left, right, previous, next)
    }

    private func emoji(in line: TextLine, around position: Int) -> (CGFloat, CGFloat, Int, Int)? {
        for run in CTLineGetGlyphRuns(line.ctLine) as! [CTRun] {
            let glyphCount = CTRunGetGlyphCount(run)
            guard glyphCount > 0 else { continue }
            let range = CTRunGetStringRange(run)
            guard range.length > 1, position > range.location, position < range.location + range.length,
                  Self.runHasColorGlyphs(run) else { continue }
            var indices = [CFIndex](repeating: 0, count: glyphCount)
            CTRunGetStringIndices(run, CFRange(location: 0, length: glyphCount), &indices)
            for g in 0..<glyphCount {
                let previous = indices[g]
                let next = g + 1 < glyphCount ? indices[g + 1] : range.location + range.length
                if position == previous {
                    break
                }
                if previous < position, position < next {
                    var glyphPosition = CGPoint.zero, advance = CGSize.zero
                    CTRunGetPositions(run, CFRange(location: g, length: 1), &glyphPosition)
                    CTRunGetAdvances(run, CFRange(location: g, length: 1), &advance)
                    return (
                        line.position.x + glyphPosition.x,
                        line.position.x + glyphPosition.x + advance.width,
                        previous,
                        next
                    )
                }
            }
        }
        return nil
    }

    private func isRightToLeft(in line: TextLine, at point: CGPoint) -> Bool {
        for run in CTLineGetGlyphRuns(line.ctLine) as! [CTRun] {
            var glyphPosition = CGPoint.zero
            CTRunGetPositions(run, CFRange(location: 0, length: 1), &glyphPosition)
            let runWidth = CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), nil, nil, nil))
            let (runX, value) = container.isVerticalForm
                ? (glyphPosition.x + line.position.y, point.y)
                : (glyphPosition.x + line.position.x, point.x)
            if runX <= value, value <= runX + runWidth {
                return CTRunGetStatus(run).contains(.rightToLeft)
            }
        }
        return false
    }

    private func correctedRangeWithEdge(_ range: TextRange) -> TextRange {
        var start = range.start, end = range.end
        if start.offset == visibleRange.location, start.affinity == .backward {
            start = TextPosition(offset: start.offset, affinity: .forward)
        }
        if end.offset == NSMaxRange(visibleRange), start.affinity == .forward {
            end = TextPosition(offset: end.offset, affinity: .backward)
        }
        return TextRange(start: start, end: end)
    }

    private static func compare(_ lhs: TextPosition, _ rhs: TextPosition) -> Int {
        lhs < rhs ? -1 : (rhs < lhs ? 1 : 0)
    }

    internal static func runHasColorGlyphs(_ run: CTRun) -> Bool {
        let attributes = CTRunGetAttributes(run) as NSDictionary
        guard let font = attributes[kCTFontAttributeName as String] else { return false }
        return TextUtilities.fontContainsColorBitmapGlyphs(font as! CTFont)
    }
}
