import CoreText
import Foundation
@testable import KimeText
import Synchronization
import Testing
import UIKit

// The CoreText engine (upstream ASTextLayout) has no upstream tests. These specify its documented
// and implemented behaviour; expected values come from CoreText/UIKit metrics computed in the test.

private let sentence = "90's cray photo booth tote bag bespoke Carles. Plaid wayfarers Odd Future master cleanse tattooed four dollar toast small batch kale chips leggings meh photo booth occupy irony."

private func layout(_ string: NSAttributedString, size: CGSize, configure: (inout TextContainer) -> Void = { _ in
}) -> TextLayout? {
    var container = TextContainer(size: size)
    configure(&container)
    return TextLayout(container: container, text: AttributedText(attributedString: string))
}

@Suite struct TextLayoutTests {
    // MARK: Creation

    // new: +[ASTextLayout layoutWithContainer:text:range:] returns nil for a range beyond the text
    @Test func rangeBeyondTextReturnsNil() {
        let text = AttributedText(attributedString: attributed("Hello"))
        #expect(TextLayout(
            container: TextContainer(size: CGSize(width: 100, height: 100)),
            text: text,
            range: NSRange(location: 3, length: 5)
        ) == nil)
    }

    // new: +[ASTextLayout layoutWithContainer:text:range:] fails for a non-positive container size without path
    @Test func nonPositiveContainerSizeReturnsNil() {
        let text = AttributedText(attributedString: attributed("Hello"))
        #expect(TextLayout(containerSize: .zero, text: text) == nil)
        #expect(TextLayout(containerSize: CGSize(width: 0, height: 100), text: text) == nil)
        #expect(TextLayout(containerSize: CGSize(width: 100, height: -1), text: text) == nil)
    }

    // new: +[ASTextLayout layoutWithContainer:text:range:] lays out only the given range
    @Test func layoutOfSubrange() throws {
        let string = attributed("Hello World")
        let result = try #require(TextLayout(
            container: TextContainer(size: CGSize(width: 500, height: 100)),
            text: AttributedText(attributedString: string),
            range: NSRange(location: 6, length: 5)
        ))
        #expect(result.range == NSRange(location: 6, length: 5))
        #expect(result.visibleRange == NSRange(location: 6, length: 5))
        #expect(result.lines.count == 1)
        #expect(result.lines[0].range == NSRange(location: 6, length: 5))
        #expect(abs(result.textBoundingRect.width - Reference.lineMetrics(attributed("World")).width) < 0.001)
    }

    // new: +[ASTextLayout layoutWithContainerSize:text:] keeps the container (with clipped size) and text
    @Test func layoutKeepsInputs() throws {
        let string = attributed("Hello")
        let result = try #require(TextLayout(
            containerSize: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude),
            text: AttributedText(attributedString: string)
        ))
        #expect(result.text == AttributedText(attributedString: string))
        #expect(result.container.size == CGSize(width: 100, height: TextContainer.maxSize.height))
        #expect(result.range == NSRange(location: 0, length: 5))
    }

    // new: +[ASTextLayout layoutWithContainers:text:] makes one layout per container; the text flows,
    // so a container after one that showed everything gets the empty range at the end of the text
    @Test func layoutsForSeveralContainers() throws {
        let text = AttributedText(attributedString: attributed(sentence))
        let containers = [
            TextContainer(size: CGSize(width: 100, height: 1000)),
            TextContainer(size: CGSize(width: 300, height: 1000)),
        ]
        let layouts = try #require(TextLayout.layouts(containers: containers, text: text))
        #expect(layouts.count == 2)
        #expect(layouts[0].container.size.width == 100)
        #expect(layouts[1].container.size.width == 300)
        #expect(layouts[0].lines.count > layouts[1].lines.count)
        #expect(layouts[0].visibleRange == text.fullRange)
        #expect(layouts[1].range == NSRange(location: text.length, length: 0))
        #expect(layouts[1].visibleRange.length == 0)
    }

    // new: +[ASTextLayout layoutWithContainers:text:range:] continues each layout where the previous one stopped
    @Test func layoutsFlowAcrossContainers() throws {
        let text = AttributedText(attributedString: attributed(sentence))
        let first = TextContainer(size: CGSize(width: 120, height: Fonts.system().lineHeight * 2.5))
        let containers = [first, TextContainer(size: CGSize(width: 300, height: 1000))]
        let layouts = try #require(TextLayout.layouts(containers: containers, text: text))
        #expect(layouts[0].needsTruncation)
        let rest = NSMaxRange(layouts[0].visibleRange)
        #expect(layouts[1].range == NSRange(location: rest, length: text.length - rest))
        #expect(layouts[1].lines.first?.range.location == rest)
        #expect(NSMaxRange(layouts[1].visibleRange) == text.length)
    }

    // new: +[ASTextLayout layoutWithContainers:text:range:] fails when any container fails
    @Test func layoutsFailWhenOneContainerFails() {
        let text = AttributedText(attributedString: attributed("Hello"))
        let containers = [TextContainer(size: CGSize(width: 100, height: 100)), TextContainer(size: .zero)]
        #expect(TextLayout.layouts(containers: containers, text: text) == nil)
    }

    // MARK: Sizing

    // new: ASTextLayout textBoundingRect/textBoundingSize for a single line, from CoreText line metrics
    @Test func singleLineSizing() throws {
        let string = attributed("Hello, world")
        let metrics = Reference.lineMetrics(string)
        let result = try #require(layout(string, size: CGSize(width: 1000, height: 1000)))

        #expect(result.lines.count == 1)
        #expect(result.rowCount == 1)
        #expect(result.visibleRange == NSRange(location: 0, length: string.length))
        #expect(!result.needsTruncation)
        #expect(result.truncatedLine == nil)

        let rect = result.textBoundingRect
        #expect(rect.minX == 0)
        #expect(abs(rect.width - metrics.width) < 0.001)
        #expect(abs(rect.height - metrics.height) < 0.001)
        // CoreText rounds the first baseline, so the line box may start slightly above 0.
        #expect(abs(rect.minY) < 1)
        // Bounding size: rect extended to the container origin, each dimension rounded up.
        #expect(result.textBoundingSize == CGSize(width: ceil(rect.maxX), height: ceil(rect.maxY)))
        #expect(result.textBoundingSize.width == ceil(metrics.width))
    }

    // new: ASTextLine metrics (ascent/descent/leading/lineWidth/bounds) match CTLineGetTypographicBounds
    @Test func lineMetricsMatchCoreText() throws {
        let string = attributed("Typography", font: Fonts.system(24))
        let metrics = Reference.lineMetrics(string)
        let line = try #require(layout(string, size: CGSize(width: 1000, height: 1000))?.lines.first)
        #expect(abs(line.ascent - metrics.ascent) < 0.001)
        #expect(abs(line.descent - metrics.descent) < 0.001)
        #expect(abs(line.lineWidth - metrics.width) < 0.001)
        #expect(line.range == NSRange(location: 0, length: string.length))
        #expect(abs(line.bounds.height - metrics.height) < 0.001)
        #expect(abs(line.bounds.minY - (line.position.y - line.ascent)) < 0.001)
        #expect(line.top == line.bounds.minY && line.bottom == line.bounds.maxY)
        #expect(line.left == line.bounds.minX && line.right == line.bounds.maxX)
        #expect(line.index == 0 && line.row == 0)
        #expect(!line.isVertical)
    }

    // new: ASTextLayout multi-line layout wraps exactly where CoreText wraps, one row per line
    @Test func multiLineWrapsLikeCoreText() throws {
        let string = attributed(sentence)
        let width: CGFloat = 120
        let expected = Reference.lineRanges(string, width: width)
        let result = try #require(layout(string, size: CGSize(width: width, height: 10000)))

        #expect(expected.count > 3)
        #expect(result.lines.map(\.range) == expected)
        #expect(result.rowCount == expected.count)
        for (i, line) in result.lines.enumerated() {
            #expect(line.index == i)
            #expect(line.row == i)
            #expect(result.lineIndex(row: i) == i)
            #expect(result.lineCount(row: i) == 1)
            #expect(result.rowIndex(line: i) == i)
        }
        // Baselines advance by the font's line height.
        let font = Fonts.system()
        for i in 1..<result.lines.count {
            let advance = result.lines[i].position.y - result.lines[i - 1].position.y
            #expect(abs(advance - font.lineHeight) < 1)
        }
        // The bounding rect spans all lines.
        #expect(abs(result.textBoundingRect.minY - result.lines.first!.top) < 0.001)
        #expect(abs(result.textBoundingRect.maxY - result.lines.last!.bottom) < 0.001)
        #expect(result.textBoundingRect.maxX <= width + 0.001 + result.lines.map(\.trailingWhitespaceWidth).max()!)
    }

    // new: ASTextLayout multi-line bounding size is the line union rounded up
    @Test func multiLineBoundingSize() throws {
        let result = try #require(layout(attributed(sentence), size: CGSize(width: 150, height: 10000)))
        let union = result.lines.map(\.bounds).reduce(CGRect.null) { $0.union($1) }
        #expect(result.textBoundingRect == union)
        #expect(result.textBoundingSize == CGSize(width: ceil(union.maxX), height: ceil(union.maxY)))
    }

    // new: ASTextLayout with empty text: no lines, zero size, nothing visible, nothing to draw
    @Test func emptyString() throws {
        let result = try #require(layout(
            attributed(""),
            size: CGSize(width: 100, height: CGFloat.greatestFiniteMagnitude)
        ))
        #expect(result.lines.isEmpty)
        #expect(result.rowCount == 0)
        #expect(result.visibleRange == NSRange(location: 0, length: 0))
        #expect(result.textBoundingRect == .zero)
        #expect(result.textBoundingSize == .zero)
        #expect(!result.needsTruncation)
        #expect(result.truncatedLine == nil)
        #expect(!result.drawingNeeds.contains(.text))
        #expect(result.attachments.isEmpty)
    }

    // new: ASTextLayout with whitespace-only text: one line whose width includes the whitespace
    @Test func whitespaceOnlyString() throws {
        let string = attributed("   ")
        let metrics = Reference.lineMetrics(string)
        let result = try #require(layout(string, size: CGSize(width: 1000, height: 1000)))
        #expect(result.lines.count == 1)
        #expect(abs(result.lines[0].lineWidth - metrics.width) < 0.001)
        #expect(abs(result.lines[0].trailingWhitespaceWidth - metrics.width) < 0.001)
        #expect(result.textBoundingSize.height == ceil(result.textBoundingRect.maxY))
        #expect(result.textBoundingSize.height > 0)
        #expect(result.drawingNeeds.contains(.text))
    }

    // new: ASTextLayout with trailing and embedded newlines produces CoreText's lines (empty lines included)
    @Test func newlines() throws {
        for source in ["Hello\n", "Hello\n\nWorld", "\nHello", "Hello\r\nWorld\n\n"] {
            let string = attributed(source)
            let expected = Reference.lineRanges(string, width: 1000)
            let result = try #require(layout(string, size: CGSize(width: 1000, height: 1000)))
            #expect(result.lines.map(\.range) == expected, "lines of \(source.debugDescription)")
            #expect(result.visibleRange == NSRange(location: 0, length: string.length))
            #expect(!result.needsTruncation)
        }
    }

    // new: ASTextContainerMaxSize clips oversized containers; text still lays out in one line
    @Test func unboundedContainerMeasuresIntrinsicSize() throws {
        let string = attributed("Intrinsic")
        let result = try #require(layout(
            string,
            size: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        ))
        #expect(result.container.size == TextContainer.maxSize)
        #expect(result.lines.count == 1)
        #expect(result.textBoundingSize.width == ceil(Reference.lineMetrics(string).width))
    }

    // new: ASTextLayout textBoundingRect follows paragraph alignment; textBoundingSize extends to the origin
    @Test func boundingRectVersusBoundingSizeForCenteredText() throws {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        let string = attributed("Centered", [.paragraphStyle: style])
        let width = Reference.lineMetrics(string).width
        let result = try #require(layout(string, size: CGSize(width: 300, height: 100)))
        #expect(abs(result.textBoundingRect.minX - (300 - width) / 2) < 1)
        #expect(abs(result.textBoundingRect.width - width) < 0.001)
        #expect(result.textBoundingSize.width == ceil(result.textBoundingRect.maxX))
        #expect(result.textBoundingSize.width > ceil(width))
    }

    // MARK: Container insets

    // new: ASTextContainer insets shrink the line width and grow textBoundingSize
    @Test func containerInsets() throws {
        let string = attributed(sentence)
        let insets = UIEdgeInsets(top: 10, left: 20, bottom: 30, right: 40)
        let size = CGSize(width: 260, height: 10000)
        let result = try #require(layout(string, size: size) { $0.insets = insets })
        let expected = Reference.lineRanges(string, width: size.width - insets.left - insets.right)

        #expect(result.lines.map(\.range) == expected)
        for line in result.lines {
            #expect(line.left >= insets.left - 0.001)
        }
        let rect = result.textBoundingRect
        #expect(abs(rect.minX - insets.left) < 0.001)
        #expect(abs(rect.minY - insets.top) < 1)
        #expect(result.textBoundingSize == CGSize(
            width: ceil(rect.maxX + insets.right),
            height: ceil(rect.maxY + insets.bottom)
        ))
    }

    // MARK: Row limits and truncation

    // new: ASTextContainer maximumNumberOfRows limits lines, rowCount and visibleRange
    @Test func maximumNumberOfRows() throws {
        let string = attributed(sentence)
        let expected = Reference.lineRanges(string, width: 120)
        let result =
            try #require(layout(string, size: CGSize(width: 120, height: 10000)) { $0.maximumNumberOfRows = 2 })

        #expect(result.lines.map(\.range) == Array(expected.prefix(2)))
        #expect(result.rowCount == 2)
        #expect(result.visibleRange == NSRange(location: 0, length: NSMaxRange(expected[1])))
        #expect(result.needsTruncation)
        // Truncation type .none: truncated text is cut, no token line.
        #expect(result.truncatedLine == nil)
        // The bounding rect only covers the visible rows.
        #expect(abs(result.textBoundingRect.maxY - result.lines[1].bottom) < 0.001)
    }

    // new: ASTextLayout truncates when the container height runs out
    @Test func heightLimitTruncates() throws {
        let string = attributed(sentence)
        let font = Fonts.system()
        let expected = Reference.lineRanges(string, width: 120)
        let result =
            try #require(layout(string, size: CGSize(width: 120, height: font.lineHeight * 2.5)) {
                $0.truncationType = .end
            })

        #expect(result.lines.map(\.range) == Array(expected.prefix(2)))
        #expect(result.rowCount == 2)
        #expect(result.needsTruncation)
        #expect(result.visibleRange == NSRange(location: 0, length: NSMaxRange(expected[1])))
        #expect(result.truncatedLine != nil)
        #expect(result.textBoundingRect.maxY <= font.lineHeight * 2.5)
    }

    // new: upstream's old-iOS height workaround (lay out in an extended frame, cut at the container
    // height). On iOS 26 a frame of the exact container height shows the same lines, so CoreText no
    // longer needs it for line breaking...
    @Test func exactHeightFrameShowsSameLines() throws {
        let string = attributed(sentence)
        let size = CGSize(width: 120, height: Fonts.system().lineHeight * 2.5)
        let setter = CTFramesetterCreateWithAttributedString(string)
        let frame = CTFramesetterCreateFrame(
            setter,
            CFRange(location: 0, length: 0),
            CGPath(rect: CGRect(origin: .zero, size: size), transform: nil),
            nil
        )
        let exact = (CTFrameGetLines(frame) as! [CTLine]).map { line in
            let range = CTLineGetStringRange(line)
            return NSRange(location: range.location, length: range.length)
        }
        let result = try #require(layout(string, size: size))
        #expect(result.lines.map(\.range) == exact)
    }

    // new: ...but the lines measured past the height feed truncation: start truncation of a
    // height-limited layout shows the token followed by the end of the text, which a frame of the
    // exact height could not provide (-[ASTextLayout layoutWithContainer:text:range:], removedLines)
    @Test func heightLimitedStartTruncationUsesTextPastTheHeight() throws {
        let token = attributed("<<", font: Fonts.system(30))
        let font = Fonts.system(20)
        let result = try #require(layout(
            attributed(sentence, font: font),
            size: CGSize(width: 150, height: font.lineHeight * 2.5)
        ) {
            $0.truncationType = .start
            $0.truncationToken = AttributedText(attributedString: token)
        })
        #expect(result.rowCount == 2)
        let truncated = try #require(result.truncatedLine)
        #expect(runFonts(truncated.ctLine).first?.pointSize == 30)
        #expect(runFonts(truncated.ctLine).last?.pointSize == 20)
        #expect(truncated.lineWidth <= 150 + 0.5)
    }

    // new: ASTextTruncationTypeEnd puts the default token ("…" in the system font at 0.9x, with the
    // text's color) at the end of the last visible line
    @Test func endTruncationWithDefaultToken() throws {
        let font = Fonts.system(20)
        let string = attributed(sentence, font: font, [.foregroundColor: UIColor.red])
        let result = try #require(layout(string, size: CGSize(width: 150, height: 10000)) {
            $0.maximumNumberOfRows = 2
            $0.truncationType = .end
        })

        let truncated = try #require(result.truncatedLine)
        #expect(truncated.index == result.lines[1].index)
        #expect(truncated.row == 1)
        #expect(truncated.position == result.lines[1].position)
        #expect(truncated.lineWidth <= 150 + 0.5)

        let fonts = runFonts(truncated.ctLine)
        let tokenFont = try #require(fonts.last)
        #expect(abs(tokenFont.pointSize - 18) < 0.001)
        let tokenColor = runAttributes(truncated.ctLine).last?[NSAttributedString.Key.foregroundColor] as? UIColor
            ?? (runAttributes(truncated.ctLine).last?[kCTForegroundColorAttributeName as String])
            .map { UIColor(cgColor: $0 as! CGColor) }
        #expect(tokenColor == UIColor.red)
    }

    // new: ASTextTruncationTypeStart puts the token at the start of the truncated line
    @Test func startTruncation() throws {
        let font = Fonts.system(20)
        let token = attributed("<<", font: Fonts.system(30))
        let result = try #require(layout(attributed(sentence, font: font), size: CGSize(width: 150, height: 10000)) {
            $0.maximumNumberOfRows = 2
            $0.truncationType = .start
            $0.truncationToken = AttributedText(attributedString: token)
        })
        let truncated = try #require(result.truncatedLine)
        let fonts = runFonts(truncated.ctLine)
        #expect(fonts.first?.pointSize == 30)
        #expect(fonts.last?.pointSize == 20)
        #expect(truncated.lineWidth <= 150 + 0.5)
    }

    // new: ASTextTruncationTypeMiddle puts the token between text from before and after the cut
    @Test func middleTruncation() throws {
        let token = attributed("~~", font: Fonts.system(30))
        let result = try #require(layout(
            attributed(sentence, font: Fonts.system(20)),
            size: CGSize(width: 150, height: 10000)
        ) {
            $0.maximumNumberOfRows = 2
            $0.truncationType = .middle
            $0.truncationToken = AttributedText(attributedString: token)
        })
        let truncated = try #require(result.truncatedLine)
        let sizes = runFonts(truncated.ctLine).map(\.pointSize)
        #expect(sizes.contains(30))
        #expect(sizes.first == 20)
        #expect(sizes.last == 20)
    }

    // new: ASTextContainer truncationToken: a custom token replaces "…" and keeps its own attributes
    @Test func customTruncationToken() throws {
        let token = attributed(" more", font: Fonts.system(12), [.foregroundColor: UIColor.green])
        let result = try #require(layout(
            attributed(sentence, font: Fonts.system(20)),
            size: CGSize(width: 150, height: 10000)
        ) {
            $0.maximumNumberOfRows = 1
            $0.truncationType = .end
            $0.truncationToken = AttributedText(attributedString: token)
        })
        let truncated = try #require(result.truncatedLine)
        let last = try #require(runAttributes(truncated.ctLine).last)
        #expect((last[NSAttributedString.Key.font] as? UIFont)?.pointSize == 12)
        #expect(last[NSAttributedString.Key.foregroundColor] as? UIColor == UIColor.green)
        #expect(result.visibleRange.location == 0)
        #expect(result.visibleRange.length == result.lines[0].range.length)
    }

    // new: ASTextLayout does not truncate text that fits, whatever the truncation type
    @Test func noTruncationWhenTextFits() throws {
        for type in [TextTruncationType.none, .start, .middle, .end] {
            let result = try #require(layout(attributed("Short"), size: CGSize(width: 300, height: 300)) {
                $0.maximumNumberOfRows = 1
                $0.truncationType = type
            })
            #expect(!result.needsTruncation)
            #expect(result.truncatedLine == nil)
        }
    }

    // new: ASTextLayout end truncation stops at an explicit newline instead of pulling in the next paragraph
    @Test func endTruncationStopsAtNewline() throws {
        let string = attributed("First\nSecond line that is long\nThird")
        let result = try #require(layout(string, size: CGSize(width: 1000, height: 1000)) {
            $0.maximumNumberOfRows = 1
            $0.truncationType = .end
        })
        let truncated = try #require(result.truncatedLine)
        // "First" + token fits on one line; nothing from "Second" is pulled in.
        let tokenWidth = Reference.lineMetrics(attributed(TextToken.truncation, font: Fonts.system(17 * 0.9))).width
        #expect(truncated.lineWidth <= Reference.lineMetrics(attributed("First")).width + tokenWidth + 0.5)
        #expect(result.visibleRange == NSRange(location: 0, length: 6))
    }

    // MARK: Exclusion paths

    // new: ASTextContainer exclusionPaths: text flows around an excluded strip, two lines per row
    @Test func exclusionPathSplitsRows() throws {
        let size = CGSize(width: 240, height: 400)
        let strip = CGRect(x: 100, y: 0, width: 40, height: 400)
        let result =
            try #require(layout(attributed(sentence), size: size) { $0.exclusionPaths = [TextPath(rect: strip)] })

        #expect(result.lines.count > result.rowCount)
        for line in result.lines {
            #expect(line.bounds.intersection(strip).width < 1, "line \(line.index) overlaps the exclusion")
        }
        #expect(result.lineCount(row: 0) == 2)
        #expect(result.lineIndex(row: 1) == 2)
        #expect(result.rowIndex(line: 1) == 0)
        #expect(result.lines[0].row == result.lines[1].row)
    }

    // new: ASTextContainer exclusionPaths: an excluded left half pushes every line right
    @Test func exclusionPathPushesLines() throws {
        let result = try #require(layout(attributed(sentence), size: CGSize(width: 200, height: 1000)) {
            $0.exclusionPaths = [TextPath(rect: CGRect(x: 0, y: 0, width: 100, height: 1000))]
        })
        #expect(!result.lines.isEmpty)
        for line in result.lines {
            #expect(line.left >= 100 - 0.001)
        }
    }

    // new: ASTextContainer path: a custom rect path behaves like size + insets
    @Test func customPathContainer() throws {
        let string = attributed(sentence)
        let pathRect = CGRect(x: 10, y: 20, width: 150, height: 1000)
        let result = try #require(TextLayout(
            container: TextContainer(path: TextPath(rect: pathRect)),
            text: AttributedText(attributedString: string)
        ))
        #expect(result.lines.map(\.range) == Reference.lineRanges(string, width: 150))
        #expect(abs(result.textBoundingRect.minX - 10) < 0.001)
        #expect(abs(result.textBoundingRect.minY - 20) < 1)
    }

    // MARK: Line position modifiers

    // new: ASTextLinePositionSimpleModifier places baselines at row * h + 0.9 * h + insets.top
    // (decision: rows are assigned before the modifier runs; upstream ran it with every row still 0)
    @Test func simpleLinePositionModifier() throws {
        let height: CGFloat = 30
        let result = try #require(layout(attributed(sentence), size: CGSize(width: 120, height: 10000)) {
            $0.insets = UIEdgeInsets(top: 5, left: 0, bottom: 0, right: 0)
            $0.linePositionModifier = TextLinePositionSimpleModifier(fixedLineHeight: height)
        })
        #expect(result.lines.count > 2)
        for line in result.lines {
            #expect(abs(line.position.y - (CGFloat(line.row) * height + height * 0.9 + 5)) < 0.001)
        }
        #expect(abs(result.textBoundingRect.maxY - result.lines.last!.bottom) < 0.001)
    }

    // new: ASTextLinePositionModifier receives the lines, the text and the container before layout completes
    @Test func customLinePositionModifierIsApplied() throws {
        final class Recorder: Sendable {
            let calls = Mutex<[(lineCount: Int, text: String, containerWidth: CGFloat)]>([])
        }
        struct Shift: TextLinePositionModifier {
            let recorder: Recorder
            func modify(lines: inout [TextLine], text: AttributedText, container: TextContainer) {
                let count = lines.count
                recorder.calls.withLock { $0.append((count, text.string, container.size.width)) }
                for i in lines.indices {
                    lines[i].position.y += 100
                }
            }
        }
        let recorder = Recorder()
        let string = attributed(sentence)
        let plain = try #require(layout(string, size: CGSize(width: 120, height: 10000)))
        let shifted =
            try #require(layout(string, size: CGSize(width: 120, height: 10000)) {
                $0.linePositionModifier = Shift(recorder: recorder)
            })
        let calls = recorder.calls.withLock { $0 }
        #expect(calls.count == 1)
        #expect(calls.first?.lineCount == plain.lines.count)
        #expect(calls.first?.text == sentence)
        #expect(calls.first?.containerWidth == 120)
        #expect(shifted.lines.count == plain.lines.count)
        for (a, b) in zip(plain.lines, shifted.lines) {
            #expect(abs(b.position.y - a.position.y - 100) < 0.001)
            #expect(abs(b.bounds.minY - a.bounds.minY - 100) < 0.001)
        }
        #expect(abs(shifted.textBoundingRect.minY - plain.textBoundingRect.minY - 100) < 0.001)
    }

    // new: ASTextLine position setter moves bounds with it
    @Test func moveLine() throws {
        var line = try #require(layout(attributed("Hello"), size: CGSize(width: 300, height: 300))?.lines.first)
        let bounds = line.bounds
        line.position.x += 7
        line.position.y += 11
        #expect(abs(line.bounds.minX - bounds.minX - 7) < 0.001)
        #expect(abs(line.bounds.minY - bounds.minY - 11) < 0.001)
        #expect(line.bounds.size == bounds.size)
    }

    // MARK: Attachments

    // new: ASTextRunDelegate reports its metrics to CoreText and round-trips through CTRunDelegate
    @Test func runDelegate() throws {
        let delegate = TextRunDelegate(ascent: 20, descent: 4, width: 33)
        let ctDelegate = try #require(delegate.makeCTRunDelegate())
        #expect(TextRunDelegate(runDelegate: ctDelegate) == delegate)

        let string = NSMutableAttributedString(string: TextToken.attachment)
        string.set(runDelegate: ctDelegate, range: NSRange(location: 0, length: 1))
        let metrics = Reference.lineMetrics(string)
        #expect(metrics.width == 33)
        #expect(metrics.ascent == 20)
        #expect(metrics.descent == 4)
    }

    // new: ASTextLayout attachments/attachmentRanges/attachmentRects for an attachment run
    @Test func attachmentViaRunDelegate() throws {
        let font = Fonts.system()
        let image = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 40)).image { _ in }
        let string = NSMutableAttributedString(attributedString: attributed("a", font: font))
        string.append(NSAttributedString.attachmentString(
            content: .image(image: image), contentMode: .scaleAspectFit, width: 30, ascent: 32, descent: 8
        ))
        string.append(attributed("b", font: font))

        let result = try #require(layout(string, size: CGSize(width: 300, height: 300)))
        #expect(result.drawingNeeds.contains(.attachment))
        #expect(result.attachments.count == 1)
        #expect(result.attachments.first?.content == .image(image: image))
        #expect(result.attachments.first?.contentMode == .scaleAspectFit)
        #expect(result.attachmentRanges == [NSRange(location: 1, length: 1)])
        #expect(result.attachmentContents == [.image(image: image)])
        let rect = try #require(result.attachmentRects.first)
        let line = result.lines[0]
        #expect(abs(rect.width - 30) < 0.001)
        #expect(abs(rect.height - 40) < 0.001)
        #expect(abs(rect.minY - (line.position.y - 32)) < 0.001)
        let aWidth = Reference.lineMetrics(attributed("a", font: font)).width
        #expect(abs(rect.minX - (line.position.x + aWidth)) < 0.001)
        #expect(line.ascent >= 32 - 0.001)
        #expect(line.attachments == result.attachments)
        #expect(line.attachmentRects == result.attachmentRects)
    }

    // new: +[NSAttributedString as_attachmentStringWithContent:contentMode:attachmentSize:alignToFont:alignment:]
    // run metrics for each vertical alignment
    @Test func attachmentAlignmentToFont() {
        let font = Fonts.system(20)
        let size = CGSize(width: 10, height: 50)
        func metrics(_ alignment: TextVerticalAlignment) -> Reference.LineMetrics {
            Reference.lineMetrics(NSAttributedString.attachmentString(
                content: nil,
                contentMode: .center,
                attachmentSize: size,
                font: font,
                alignment: alignment
            ))
        }
        let top = metrics(.top)
        #expect(abs(top.ascent - font.ascender) < 0.001)
        #expect(abs(top.descent - (50 - font.ascender)) < 0.001)

        let center = metrics(.center)
        let yOffset = font.ascender - (font.ascender - font.descender) * 0.5
        #expect(abs(center.ascent - (25 + yOffset)) < 0.001)
        #expect(abs(center.descent - (50 - 25 - yOffset)) < 0.001)

        let bottom = metrics(.bottom)
        #expect(abs(bottom.ascent - (50 + font.descender)) < 0.001)
        #expect(abs(bottom.descent - -font.descender) < 0.001)
        #expect(top.width == 10 && center.width == 10 && bottom.width == 10)
    }

    // MARK: Drawing flags

    // new: ASTextLayout needDraw* flags reflect the attributes in the visible range
    @Test func drawingNeedsReflectAttributes() throws {
        let string = NSMutableAttributedString(attributedString: attributed("underline strike border shadow"))
        string.set(
            textAttribute: .underline,
            value: TextDecoration(style: .single),
            range: NSRange(location: 0, length: 9)
        )
        string.set(
            textAttribute: .strikethrough,
            value: TextDecoration(style: .single),
            range: NSRange(location: 10, length: 6)
        )
        string.set(
            textAttribute: .border,
            value: TextBorder(lineStyle: .single, lineWidth: 1, strokeColor: .black),
            range: NSRange(location: 17, length: 6)
        )
        string.set(
            textAttribute: .shadow,
            value: TextShadow(color: .black, offset: CGSize(width: 1, height: 1), radius: 1),
            range: NSRange(location: 24, length: 6)
        )
        let result = try #require(layout(string, size: CGSize(width: 1000, height: 100)))
        #expect(result.drawingNeeds.isSuperset(of: [.text, .underline, .strikethrough, .border, .shadow]))
        #expect(!result.drawingNeeds.contains(.innerShadow))
        #expect(!result.drawingNeeds.contains(.attachment))
        #expect(!result.containsHighlight)

        let plain = try #require(layout(attributed("plain"), size: CGSize(width: 1000, height: 100)))
        #expect(plain.drawingNeeds == [.text])
    }

    // new: ASTextLayout ignores attributes outside the visible range when computing needDraw* flags
    @Test func drawingNeedsIgnoreTruncatedText() throws {
        let string = NSMutableAttributedString(attributedString: attributed("visible\nhidden"))
        string.set(
            textAttribute: .underline,
            value: TextDecoration(style: .single),
            range: NSRange(location: 8, length: 6)
        )
        string.set(
            textAttribute: .highlight,
            value: TextHighlight(backgroundColor: .yellow),
            range: NSRange(location: 8, length: 6)
        )
        let result =
            try #require(layout(string, size: CGSize(width: 1000, height: 1000)) { $0.maximumNumberOfRows = 1 })
        #expect(!result.drawingNeeds.contains(.underline))
        #expect(!result.containsHighlight)
    }

    // MARK: Bidirectional text

    // new: ASTextLayout lays out right-to-left text right-aligned under natural alignment
    @Test func rightToLeftText() throws {
        let string = attributed("שלום עולם")
        let width = Reference.lineMetrics(string).width
        let result = try #require(layout(string, size: CGSize(width: 300, height: 100)))
        #expect(result.lines.count == 1)
        #expect(abs(result.lines[0].right - 300) < 1)
        #expect(abs(result.textBoundingRect.width - width) < 0.001)
        // The bounding size reaches from the origin to the right edge.
        #expect(result.textBoundingSize.width == ceil(result.textBoundingRect.maxX))
    }

    // new: ASTextLayout mixed-direction text keeps one line covering the whole string
    @Test func mixedDirectionText() throws {
        let string = attributed("abc אבג def")
        let result = try #require(layout(string, size: CGSize(width: 500, height: 100)))
        #expect(result.lines.count == 1)
        #expect(result.visibleRange == NSRange(location: 0, length: string.length))
        #expect(abs(result.lines[0].lineWidth - Reference.lineMetrics(string).width) < 0.001)
        #expect(result.lines[0].left < 1)
    }

    // MARK: Vertical form

    // new: ASTextContainer verticalForm lays lines out right to left with vertical line bounds
    @Test func verticalForm() throws {
        let string = attributed("縦書きのテキストです。縦書きのテキストです。縦書きのテキストです。", [.verticalGlyphForm: true])
        let result = try #require(layout(string, size: CGSize(width: 200, height: 120)) { $0.isVerticalForm = true })
        #expect(result.lines.count > 1)
        for line in result.lines {
            #expect(line.isVertical)
            #expect(line.verticalRotateRange != nil)
        }
        // Lines progress right to left.
        #expect(result.lines[1].position.x < result.lines[0].position.x)
    }

    // new: vertical form starts at the container's right edge and stays inside the container
    // (upstream extended the measuring frame to the right, away from the progression direction)
    @Test func verticalFormStaysInsideContainer() throws {
        // Pin the Japanese font so the simulator's preferred languages cannot change column advances.
        let font = try #require(UIFont(name: "HiraginoSans-W3", size: 17))
        let string = attributed(
            "縦書きのテキストです。縦書きのテキストです。縦書きのテキストです。",
            font: font, [.verticalGlyphForm: true]
        )
        let result = try #require(layout(string, size: CGSize(width: 300, height: 120)) { $0.isVerticalForm = true })
        #expect(!result.needsTruncation)
        // The first column sits within one column advance of the right edge.
        let advance = result.lines[0].position.x - result.lines[1].position.x
        #expect(result.lines[0].right <= 300 + 0.5)
        #expect(result.lines[0].right > 300 - advance)
        for line in result.lines {
            #expect(line.left >= -0.5)
            #expect(line.bottom <= 120 + 0.5)
        }
        #expect(result.textBoundingSize.width <= 300)
    }

    // MARK: Concurrency

    // new: ASTextLayout is thread-safe: the same input laid out concurrently gives identical results
    @Test func concurrentLayoutsAreIdentical() async throws {
        let text = AttributedText(attributedString: attributed(sentence + "\n" + sentence))
        var container = TextContainer(size: CGSize(width: 137, height: 10000))
        container.maximumNumberOfRows = 7
        container.truncationType = .end
        container.insets = UIEdgeInsets(top: 3, left: 4, bottom: 5, right: 6)
        let sharedContainer = container

        struct Summary: Equatable, Sendable {
            var lineRanges: [NSRange]
            var positions: [CGPoint]
            var visibleRange: NSRange
            var boundingRect: CGRect
            var boundingSize: CGSize
            var truncatedWidth: CGFloat?
        }

        let summaries = await withTaskGroup(of: Summary?.self) { group in
            for _ in 0..<16 {
                group.addTask {
                    guard let layout = TextLayout(container: sharedContainer, text: text) else { return nil }
                    return Summary(
                        lineRanges: layout.lines.map(\.range),
                        positions: layout.lines.map(\.position),
                        visibleRange: layout.visibleRange,
                        boundingRect: layout.textBoundingRect,
                        boundingSize: layout.textBoundingSize,
                        truncatedWidth: layout.truncatedLine?.lineWidth
                    )
                }
            }
            var results: [Summary?] = []
            for await summary in group {
                results.append(summary)
            }
            return results
        }
        #expect(summaries.count == 16)
        let first = try #require(summaries.first ?? nil)
        #expect(first.lineRanges.count == 7)
        for summary in summaries {
            #expect(summary == first)
        }
    }

    // new: TextLayout can be shared across tasks and queried concurrently
    @Test func concurrentQueriesOnSharedLayout() async throws {
        let shared = try #require(layout(attributed(sentence), size: CGSize(width: 150, height: 10000)))
        let expected = shared.lines.map { shared.closestPosition(point: $0.bounds.center) }
        let results = await withTaskGroup(of: [TextPosition?].self) { group in
            for _ in 0..<8 {
                group.addTask { shared.lines.map { shared.closestPosition(point: $0.bounds.center) } }
            }
            var all: [[TextPosition?]] = []
            for await result in group {
                all.append(result)
            }
            return all
        }
        for result in results {
            #expect(result == expected)
        }
    }
}
