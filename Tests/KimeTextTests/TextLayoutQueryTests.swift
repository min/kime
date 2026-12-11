import CoreText
import Foundation
@testable import KimeText
import Testing
import UIKit

// Range/rect/position queries of the CoreText engine (upstream ASTextLayout, "Query information from
// text layout"). Upstream has no tests for them; expected offsets come from standalone CTLines.

private let sentence = "90's cray photo booth tote bag bespoke Carles. Plaid wayfarers Odd Future master cleanse tattooed four dollar toast small batch kale chips leggings meh photo booth occupy irony."

private func singleLine(_ string: NSAttributedString, width: CGFloat = 1000) throws -> TextLayout {
    try #require(TextLayout(
        containerSize: CGSize(width: width, height: 200),
        text: AttributedText(attributedString: string)
    ))
}

private func multiLine(width: CGFloat = 120, configure: (inout TextContainer) -> Void = { _ in }) throws -> TextLayout {
    var container = TextContainer(size: CGSize(width: width, height: 10000))
    configure(&container)
    return try #require(TextLayout(container: container, text: AttributedText(attributedString: attributed(sentence))))
}

/// Caret x of string index `index` in a standalone line of `string`.
private func referenceOffset(_ string: NSAttributedString, _ index: Int) -> CGFloat {
    CTLineGetOffsetForStringIndex(Reference.line(string), index, nil)
}

@Suite struct TextLayoutQueryTests {
    // MARK: Rows and lines

    // new: -lineIndexForRow:, -lineCountForRow:, -rowIndexForLine: return not-found past the end
    @Test func rowQueriesOutOfRange() throws {
        let layout = try multiLine()
        #expect(layout.lineIndex(row: layout.rowCount) == nil)
        #expect(layout.lineCount(row: layout.rowCount) == nil)
        #expect(layout.rowIndex(line: layout.lines.count) == nil)
    }

    // new: -lineIndexForPoint: finds the line whose bounds contain the point, nil elsewhere
    @Test func lineIndexForPoint() throws {
        let layout = try multiLine()
        for line in layout.lines {
            #expect(layout.lineIndex(point: line.bounds.center) == line.index)
        }
        let first = layout.lines[0]
        #expect(layout.lineIndex(point: CGPoint(x: 5, y: first.top - 50)) == nil)
        #expect(layout.lineIndex(point: CGPoint(x: first.right + 5, y: first.bounds.midY)) == nil)
    }

    // new: -closestLineIndexForPoint: clamps to the first/last row and to the nearest line in a row
    @Test func closestLineIndexForPoint() throws {
        let layout = try multiLine()
        let first = layout.lines[0]
        let last = layout.lines[layout.lines.count - 1]
        #expect(layout.closestLineIndex(point: CGPoint(x: 5, y: first.top - 50)) == 0)
        #expect(layout.closestLineIndex(point: CGPoint(x: 5, y: last.bottom + 50)) == last.index)
        #expect(layout.closestLineIndex(point: CGPoint(x: first.right + 500, y: first.bounds.midY)) == 0)
        #expect(layout.closestLineIndex(point: layout.lines[2].bounds.center) == 2)
    }

    // new: -lineIndexForPoint: / -closestLineIndexForPoint: on a layout without lines
    @Test func lineQueriesOnEmptyLayout() throws {
        let layout = try singleLine(attributed(""))
        #expect(layout.lineIndex(point: .zero) == nil)
        #expect(layout.closestLineIndex(point: .zero) == nil)
        #expect(layout.closestPosition(point: .zero) == nil)
        #expect(layout.lineIndex(position: TextPosition(offset: 0)) == nil)
        #expect(layout.caretRect(position: TextPosition(offset: 0)) == nil)
        #expect(layout.selectionRects(range: TextRange(range: NSRange(location: 0, length: 0))).isEmpty)
        #expect(layout.rect(range: TextRange(range: NSRange(location: 0, length: 0))) == nil)
    }

    // new: -lineIndexForPosition: affinity — a line end belongs to the line with backward affinity and
    // to the next line with forward affinity
    @Test func lineIndexForPositionAffinity() throws {
        let layout = try multiLine()
        let end = NSMaxRange(layout.lines[0].range)
        #expect(layout.lineIndex(position: TextPosition(offset: end, affinity: .backward)) == 0)
        #expect(layout.lineIndex(position: TextPosition(offset: end, affinity: .forward)) == 1)
        #expect(layout.lineIndex(position: TextPosition(offset: 0, affinity: .forward)) == 0)
        #expect(layout.lineIndex(position: TextPosition(offset: 0, affinity: .backward)) == nil)
        let textEnd = (sentence as NSString).length
        #expect(layout.lineIndex(position: TextPosition(offset: textEnd, affinity: .backward)) == layout.lines
            .count - 1)
        #expect(layout.lineIndex(position: TextPosition(offset: textEnd, affinity: .forward)) == nil)
    }

    // MARK: Offsets and positions

    // new: -offsetForTextPosition:lineIndex: is the caret offset plus the line origin
    @Test func offsetForTextPosition() throws {
        let string = attributed("abcdef")
        let layout = try singleLine(string)
        let x0 = layout.lines[0].position.x
        for i in 0...6 {
            let offset = try #require(layout.offset(textPosition: i, lineIndex: 0))
            #expect(abs(offset - (x0 + referenceOffset(string, i))) < 0.001)
        }
        #expect(layout.offset(textPosition: 7, lineIndex: 0) == nil)
        #expect(layout.offset(textPosition: 0, lineIndex: 1) == nil)
    }

    // new: -textPositionForPoint:lineIndex: uses CTLineGetStringIndexForPosition on the line
    @Test func textPositionForPoint() throws {
        let string = attributed("abcdef")
        let layout = try singleLine(string)
        let y = layout.lines[0].position.y
        let x3 = referenceOffset(string, 3), x4 = referenceOffset(string, 4)
        #expect(layout.textPosition(point: CGPoint(x: x3 + (x4 - x3) * 0.2, y: y), lineIndex: 0) == 3)
        #expect(layout.textPosition(point: CGPoint(x: x3 + (x4 - x3) * 0.8, y: y), lineIndex: 0) == 4)
        #expect(layout.textPosition(point: CGPoint(x: 1, y: y), lineIndex: 1) == nil)
    }

    // new: -closestPositionToPoint: affinity inside a left-to-right line — forward when the point is
    // right of the caret, backward when left of it
    @Test func closestPositionAffinityInsideLine() throws {
        let string = attributed("abcdef")
        let layout = try singleLine(string)
        let y = layout.lines[0].bounds.midY
        let x3 = referenceOffset(string, 3)
        let w = referenceOffset(string, 4) - x3
        #expect(layout.closestPosition(point: CGPoint(x: x3 + w * 0.25, y: y)) == TextPosition(
            offset: 3,
            affinity: .forward
        ))
        #expect(layout.closestPosition(point: CGPoint(x: x3 - w * 0.25, y: y)) == TextPosition(
            offset: 3,
            affinity: .backward
        ))
    }

    // new: -closestPositionToPoint: at a wrapped line's end is the line end with backward affinity;
    // at a line's start, the start with forward affinity
    @Test func closestPositionAtLineEdges() throws {
        let layout = try multiLine()
        let line0 = layout.lines[0], line1 = layout.lines[1]
        #expect(layout.closestPosition(point: CGPoint(x: line0.right + 300, y: line0.bounds.midY))
            == TextPosition(offset: NSMaxRange(line0.range), affinity: .backward))
        #expect(layout.closestPosition(point: CGPoint(x: line1.left - 30, y: line1.bounds.midY))
            == TextPosition(offset: line1.range.location, affinity: .forward))
    }

    // new: -closestPositionToPoint: above the text is the start; below it, the end (backward)
    @Test func closestPositionAboveAndBelowText() throws {
        let layout = try multiLine()
        let length = (sentence as NSString).length
        #expect(layout.closestPosition(point: CGPoint(x: 60, y: -100)) == TextPosition(offset: 0, affinity: .forward))
        #expect(layout.closestPosition(point: CGPoint(x: 60, y: 50000)) == TextPosition(
            offset: length,
            affinity: .backward
        ))
    }

    // new: -closestPositionToPoint: on an empty line ("\n") returns the line start
    @Test func closestPositionOnEmptyLine() throws {
        let layout = try singleLine(attributed("Hello\n\nWorld"))
        #expect(layout.lines.count == 3)
        #expect(layout.closestPosition(point: layout.lines[1].bounds.center) == TextPosition(
            offset: 6,
            affinity: .forward
        ))
    }

    // new: -closestPositionToPoint: ignores the line-break character at a line end
    @Test func closestPositionSkipsTrailingLinebreak() throws {
        let layout = try singleLine(attributed("Hello\nWorld"))
        let line0 = layout.lines[0]
        #expect(layout.closestPosition(point: CGPoint(x: line0.right + 100, y: line0.bounds.midY)) == TextPosition(
            offset: 5,
            affinity: .forward
        ))
    }

    // new: -closestPositionToPoint: is clamped to the visible range of a truncated layout
    @Test func closestPositionClampedToVisibleRange() throws {
        let layout = try multiLine { $0.maximumNumberOfRows = 2 }
        let end = NSMaxRange(layout.visibleRange)
        #expect(layout.closestPosition(point: CGPoint(x: 60, y: 50000)) == TextPosition(
            offset: end,
            affinity: .backward
        ))
    }

    // new: -closestPositionToPoint: in right-to-left text — right of the line is the logical start,
    // left of it the logical end
    @Test func closestPositionInRightToLeftText() throws {
        let string = attributed("שלום עולם")
        let layout = try singleLine(string, width: 300)
        let line = layout.lines[0]
        #expect(layout.closestPosition(point: CGPoint(x: line.right + 5, y: line.bounds.midY)) == TextPosition(
            offset: 0,
            affinity: .forward
        ))
        #expect(layout.closestPosition(point: CGPoint(x: line.left - 5, y: line.bounds.midY)) == TextPosition(
            offset: string.length,
            affinity: .backward
        ))
    }

    // new: -positionForPoint:oldPosition:otherPosition: follows the point while the grabber stays on
    // its side, and stops one character past the other grabber otherwise
    @Test func grabberPositionCannotCrossOtherPosition() throws {
        let string = attributed("abcdefgh")
        let layout = try singleLine(string)
        let y = layout.lines[0].bounds.midY
        let other = TextPosition(offset: 2)
        let old = TextPosition(offset: 5)
        let x6 = referenceOffset(string, 6)
        #expect(layout.position(point: CGPoint(x: x6 + 0.5, y: y), oldPosition: old, otherPosition: other)?.offset == 6)
        #expect(layout.position(point: CGPoint(x: -20, y: y), oldPosition: old, otherPosition: other)?.offset == 3)
    }

    // new: -linePositionForPosition: is the baseline point at the caret offset
    @Test func linePositionForPosition() throws {
        let string = attributed("abcdef")
        let layout = try singleLine(string)
        let point = try #require(layout.linePosition(position: TextPosition(offset: 2)))
        #expect(abs(point.x - (layout.lines[0].position.x + referenceOffset(string, 2))) < 0.001)
        #expect(point.y == layout.lines[0].position.y)
        #expect(layout.linePosition(position: TextPosition(offset: 50)) == nil)
    }

    // new: -caretRectForPosition: has zero width and the line's height
    @Test func caretRect() throws {
        let string = attributed("abcdef")
        let layout = try singleLine(string)
        let line = layout.lines[0]
        let caret = try #require(layout.caretRect(position: TextPosition(offset: 4)))
        #expect(caret.width == 0)
        #expect(abs(caret.minX - (line.position.x + referenceOffset(string, 4))) < 0.001)
        #expect(caret.minY == line.top)
        #expect(caret.height == line.height)
        #expect(layout.caretRect(position: TextPosition(offset: 50)) == nil)
    }

    // MARK: Ranges

    // new: -textRangeByExtendingPosition: at the visible start/end returns an empty range there
    @Test func extendingAtVisibleEdges() throws {
        let layout = try singleLine(attributed("abcdef"))
        #expect(layout.extendedTextRange(position: TextPosition(offset: 0)) == TextRange(range: NSRange(
            location: 0,
            length: 0
        )))
        #expect(layout.extendedTextRange(position: TextPosition(offset: 6)) == TextRange(
            range: NSRange(location: 6, length: 0),
            affinity: .backward
        ))
        #expect(layout.extendedTextRange(position: TextPosition(offset: 7)) == nil)
        #expect(layout.extendedTextRange(position: TextPosition(offset: -1)) == nil)
    }

    // new: -textRangeByExtendingPosition: in plain text is an empty range keeping the affinity
    @Test func extendingPlainPosition() throws {
        let layout = try singleLine(attributed("abcdef"))
        #expect(layout.extendedTextRange(position: TextPosition(offset: 3, affinity: .backward)) == TextRange(
            range: NSRange(location: 3, length: 0),
            affinity: .backward
        ))
    }

    // new: -textRangeByExtendingPosition: covers an emoji, a composed character sequence and "\r\n"
    @Test func extendingInsideClusters() throws {
        let emoji = try singleLine(attributed("a👍b"))
        #expect(emoji.extendedTextRange(position: TextPosition(offset: 2))?.nsRange == NSRange(location: 1, length: 2))

        let composed = try singleLine(attributed("e\u{301}x"))
        #expect(composed.extendedTextRange(position: TextPosition(offset: 1))?.nsRange == NSRange(
            location: 0,
            length: 2
        ))

        let crlf = try singleLine(attributed("a\r\nb"))
        #expect(crlf.extendedTextRange(position: TextPosition(offset: 2))?.nsRange == NSRange(location: 1, length: 2))
    }

    // new: -textRangeByExtendingPosition: inside a TextBinding covers the whole binding
    @Test func extendingInsideBinding() throws {
        let string = NSMutableAttributedString(attributedString: attributed("abcdef"))
        string.set(
            textAttribute: .binding,
            value: TextBinding(deleteConfirm: false),
            range: NSRange(location: 1, length: 3)
        )
        let layout = try singleLine(string)
        #expect(layout.extendedTextRange(position: TextPosition(offset: 2)) == TextRange(range: NSRange(
            location: 1,
            length: 3
        )))
    }

    // new: -textRangeByExtendingPosition:inDirection:offset: left/right moves by characters
    @Test func extendingHorizontally() throws {
        let layout = try singleLine(attributed("abcdef"))
        let start = TextPosition(offset: 2)
        #expect(layout.extendedTextRange(position: start, direction: .right, offset: 1)?.nsRange == NSRange(
            location: 2,
            length: 1
        ))
        #expect(layout.extendedTextRange(position: start, direction: .left, offset: 1)?.nsRange == NSRange(
            location: 1,
            length: 1
        ))
        #expect(layout.extendedTextRange(position: start, direction: .right, offset: -1)?.nsRange == NSRange(
            location: 1,
            length: 1
        ))
        #expect(layout.extendedTextRange(position: start, direction: .right, offset: 10)?.nsRange == NSRange(
            location: 2,
            length: 4
        ))
        #expect(layout.extendedTextRange(position: start, direction: .left, offset: 10)?.nsRange == NSRange(
            location: 0,
            length: 2
        ))
        #expect(layout.extendedTextRange(position: start, direction: .right, offset: 0) == layout
            .extendedTextRange(position: start))
    }

    // new: -textRangeByExtendingPosition:inDirection:offset: up/down moves by rows
    @Test func extendingVertically() throws {
        let layout = try multiLine()
        let start = TextPosition(offset: 3)
        let down = try #require(layout.extendedTextRange(position: start, direction: .down, offset: 1))
        #expect(down.start.offset == 3)
        let endLine = try #require(layout.lineIndex(position: down.end))
        #expect(layout.rowIndex(line: endLine) == 1)
        // Moving up from the first row extends to the visible start.
        #expect(layout.extendedTextRange(position: start, direction: .up, offset: 1)?.nsRange == NSRange(
            location: 0,
            length: 3
        ))
        // Moving down past the last row extends to the visible end.
        let length = (sentence as NSString).length
        #expect(layout.extendedTextRange(position: start, direction: .down, offset: 1000)?.nsRange == NSRange(
            location: 3,
            length: length - 3
        ))
    }

    // new: -textRangeAtPoint: is the character under the point; nil where there is no text
    @Test func textRangeAtPoint() throws {
        let string = attributed("abcdef")
        let layout = try singleLine(string)
        let line = layout.lines[0]
        let x2 = referenceOffset(string, 2), w = referenceOffset(string, 3) - x2
        #expect(layout.textRange(point: CGPoint(x: x2 + w * 0.3, y: line.bounds.midY))?.nsRange == NSRange(
            location: 2,
            length: 1
        ))
        #expect(layout.textRange(point: CGPoint(x: x2 + w * 0.7, y: line.bounds.midY))?.nsRange == NSRange(
            location: 2,
            length: 1
        ))
        #expect(layout.textRange(point: CGPoint(x: line.right + 20, y: line.bounds.midY)) == nil)
    }

    // new: -closestTextRangeAtPoint: past a line end is the line's last character
    @Test func closestTextRangeAtPoint() throws {
        let layout = try singleLine(attributed("abcdef"))
        let line = layout.lines[0]
        #expect(layout.closestTextRange(point: CGPoint(x: line.right + 20, y: line.bounds.midY))?.nsRange == NSRange(
            location: 5,
            length: 1
        ))
        #expect(layout.closestTextRange(point: CGPoint(x: -20, y: line.bounds.midY))?.nsRange == NSRange(
            location: 0,
            length: 1
        ))
    }

    // MARK: Rects

    // new: -firstRectForRange: inside one line spans the caret offsets at the line's height
    @Test func firstRectInOneLine() throws {
        let string = attributed("abcdef")
        let layout = try singleLine(string)
        let line = layout.lines[0]
        let rect = try #require(layout.firstRect(range: TextRange(range: NSRange(location: 1, length: 3))))
        let x1 = line.position.x + referenceOffset(string, 1), x4 = line.position.x + referenceOffset(string, 4)
        #expect(abs(rect.minX - x1) < 0.001)
        #expect(abs(rect.width - (x4 - x1)) < 0.001)
        #expect(rect.minY == line.top)
        #expect(rect.height == line.height)
    }

    // new: -firstRectForRange: across rows covers only the first row, to the line's right edge
    @Test func firstRectAcrossRows() throws {
        let layout = try multiLine()
        let line0 = layout.lines[0]
        let range = TextRange(range: NSRange(location: 2, length: NSMaxRange(layout.lines[2].range) - 2))
        let rect = try #require(layout.firstRect(range: range))
        #expect(rect.minY == line0.top)
        #expect(rect.height == line0.height)
        #expect(abs(rect.maxX - line0.right) < 0.001)
        #expect(try abs(rect.minX - #require(layout.offset(textPosition: 2, lineIndex: 0))) < 0.001)
    }

    // new: -selectionRectsForRange: in one row: start caret, end caret, body; and the filtered variants
    @Test func selectionRectsInOneRow() throws {
        let string = attributed("abcdef")
        let layout = try singleLine(string)
        let line = layout.lines[0]
        let range = TextRange(range: NSRange(location: 1, length: 3))
        let rects = layout.selectionRects(range: range)
        #expect(rects.count == 3)
        let x1 = line.position.x + referenceOffset(string, 1), x4 = line.position.x + referenceOffset(string, 4)

        let start = try #require(rects.first { $0.containsStart })
        #expect(start.rect.width == 0)
        #expect(abs(start.rect.minX - x1) < 0.001)
        #expect(!start.containsEnd)
        let end = try #require(rects.first { $0.containsEnd })
        #expect(end.rect.width == 0)
        #expect(abs(end.rect.minX - x4) < 0.001)

        let body = layout.selectionRectsWithoutStartAndEnd(range: range)
        #expect(body.count == 1)
        #expect(abs(body[0].rect.minX - x1) < 0.001)
        #expect(abs(body[0].rect.width - (x4 - x1)) < 0.001)
        #expect(body[0].rect.minY == line.top)
        #expect(body[0].rect.height == line.height)

        let carets = layout.selectionRectsWithOnlyStartAndEnd(range: range)
        #expect(carets.count == 2)
        #expect(carets.allSatisfy { $0.containsStart || $0.containsEnd })
    }

    // new: -selectionRectsForRange: over three rows: top, bottom and a middle block spanning the container width
    @Test func selectionRectsAcrossThreeRows() throws {
        let layout = try multiLine(width: 120)
        let lines = layout.lines
        let range = TextRange(range: NSRange(location: 2, length: lines[2].range.location + 2 - 2))
        let body = layout.selectionRectsWithoutStartAndEnd(range: range)
        #expect(body.count == 3)
        let top = try #require(body.min { $0.rect.minY < $1.rect.minY })
        let bottom = try #require(body.max { $0.rect.minY < $1.rect.minY })
        let middle = try #require(body.first { $0 != top && $0 != bottom })
        #expect(top.rect.minY == lines[0].top)
        #expect(try abs(top.rect.minX - #require(layout.offset(textPosition: 2, lineIndex: 0))) < 0.001)
        #expect(bottom.rect.maxY == lines[2].bottom)
        #expect(bottom.rect.minX == 0)
        #expect(middle.rect.minX == 0)
        #expect(middle.rect.width == 120)
        #expect(middle.rect.minY == top.rect.maxY)
        #expect(middle.rect.maxY == bottom.rect.minY)
    }

    // new: -selectionRectsForRange: over two rows: the top and bottom rects meet halfway between the lines
    @Test func selectionRectsAcrossTwoRows() throws {
        let layout = try multiLine(width: 120)
        let lines = layout.lines
        let range = TextRange(range: NSRange(location: 2, length: lines[1].range.location + 2 - 2))
        let body = layout.selectionRectsWithoutStartAndEnd(range: range)
        #expect(body.count == 2)
        let top = try #require(body.min { $0.rect.minY < $1.rect.minY })
        let bottom = try #require(body.max { $0.rect.minY < $1.rect.minY })
        let mid = (lines[0].bottom + lines[1].top) / 2
        #expect(abs(top.rect.maxY - mid) < 0.001)
        #expect(abs(bottom.rect.minY - mid) < 0.001)
    }

    // new: -rectForRange: is the union of the selection rects
    @Test func rectForRangeIsUnion() throws {
        let layout = try multiLine()
        let range = TextRange(range: NSRange(location: 5, length: 40))
        let union = layout.selectionRects(range: range).map(\.rect).reduce(CGRect.null) { $0.union($1) }
        #expect(layout.rect(range: range) == union)
    }

    // new: -selectionRectsForRange: corrects edge affinity — a backward start at the visible start is
    // treated as forward
    @Test func selectionRectsCorrectEdgeAffinity() throws {
        let layout = try singleLine(attributed("abcdef"))
        let corrected = layout.selectionRects(range: TextRange(
            start: TextPosition(offset: 0, affinity: .backward),
            end: TextPosition(offset: 3)
        ))
        let plain = layout.selectionRects(range: TextRange(range: NSRange(location: 0, length: 3)))
        #expect(!corrected.isEmpty)
        #expect(corrected.map(\.rect) == plain.map(\.rect))
    }
}
