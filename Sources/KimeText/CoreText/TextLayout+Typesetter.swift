import CoreGraphics
import CoreText
import Foundation
import Synchronization
import UIKit

/// A layout's CoreText frame, created on first use when built with `PlainTypesetter`.
final class FrameSource: Sendable {
    enum Shape: Sendable {
        case rect(CGRect)
        case path(CoreTextBox<CGPath>)

        var rect: CGRect? {
            switch self {
            case .rect(let rect): return rect
            case .path(let path):
                var rect = CGRect.zero
                return path.value.isRect(&rect) ? rect : nil
            }
        }
    }

    private let string: CoreTextBox<CFAttributedString>
    private let range: NSRange
    private let shape: Shape
    private let isPathFillEvenOdd: Bool
    private let pathLineWidth: CGFloat
    private let isVertical: Bool
    private let storage = Mutex<CoreTextBox<CTFrame>?>(nil)

    init(
        string: CFAttributedString, range: NSRange, shape: Shape,
        isPathFillEvenOdd: Bool, pathLineWidth: CGFloat, isVertical: Bool
    ) {
        self.string = CoreTextBox(string)
        self.range = range
        self.shape = shape
        self.isPathFillEvenOdd = isPathFillEvenOdd
        self.pathLineWidth = pathLineWidth
        self.isVertical = isVertical
    }

    var frame: CTFrame {
        storage.withLock { frame in
            if let frame {
                return frame.value
            }
            let path = switch shape {
            case .rect(let rect): CGPath(rect: rect, transform: nil)
            case .path(let path): path.value
            }
            var attributes: [CFString: Any] = [:]
            if !isPathFillEvenOdd {
                attributes[kCTFramePathFillRuleAttributeName] = CTFramePathFillRule.windingNumber.rawValue
            }
            if pathLineWidth > 0 {
                attributes[kCTFramePathWidthAttributeName] = pathLineWidth
            }
            if isVertical {
                attributes[kCTFrameProgressionAttributeName] = CTFrameProgression.rightToLeft.rawValue
            }
            let setter = CTFramesetterCreateWithAttributedString(string.value)
            let created = CTFramesetterCreateFrame(setter, CFRange(range), path, attributes as CFDictionary)
            frame = CoreTextBox(created)
            return created
        }
    }
}

/// Lines of a plain layout from `CTTypesetterSuggestLineBreak` and `CTTypesetterCreateLine`, matching
/// `CTFramesetterCreateFrame` line origins for plain left-to-right system-UI-font text.
enum PlainTypesetter {
    /// Where a line's successor starts its baseline: the line's baseline and its rounded-from metrics.
    struct LineState: Sendable {
        var baseline: CGFloat
        var descent: CGFloat
        var leading: CGFloat
    }

    /// The lines of a complete plain layout, kept so that a layout of grown text can resume from them.
    struct Lines: Sendable {
        var lines: [CoreTextBox<CTLine>]
        var origins: [CGPoint]
        var states: [LineState]
        var lineSpacing: CGFloat
        var width: CGFloat
        var height: CGFloat
    }

    struct Result {
        var lines: [CTLine]
        var origins: [CGPoint]
        var states: [LineState]
        var lineSpacing: CGFloat
        var isComplete: Bool
        /// The typesetter of `string`, or nil when resumed (the typesetter then has a stand-in prefix).
        var typesetter: CTTypesetter?
        var resumedLineCount = 0
    }

    static func lines(
        string: CFAttributedString, range: NSRange, width: CGFloat, height: CGFloat,
        lineLimit: Int? = nil, gathersForEndTruncation: Bool = false
    ) -> Result? {
        guard range.location == 0, range.length == CFAttributedStringGetLength(string), range.length > 0,
              let (lineSpacing, fontRuns) = plainAttributes(string, range: range),
              !containsSpecialCharacters(CFAttributedStringGetString(string), range: range) else { return nil }

        let typesetter = CTTypesetterCreateWithAttributedString(string)
        var result = Result(
            lines: [], origins: [], states: [], lineSpacing: lineSpacing, isComplete: true, typesetter: typesetter
        )
        guard typeset(
            into: &result, typesetter: typesetter, start: range.location, end: NSMaxRange(range),
            fontRuns: fontRuns, width: width, height: height,
            lineLimit: lineLimit, gathersForEndTruncation: gathersForEndTruncation
        ) else { return nil }
        return result
    }

    /// The lines of `string` (the text of `previous` grown or changed after `unchangedLength` characters),
    /// keeping `previous`'s lines up to two lines before the end of the unchanged text and typesetting the
    /// rest only. The rest is typeset with everything before it replaced by spaces and a line feed: a plain
    /// paragraph's lines after a line start depend only on the text from there, and the stand-in prefix keeps
    /// string indices while costing almost nothing to typeset. Nil when nothing can be kept or the rest is not
    /// plain text with `previous`'s line spacing.
    static func lines(
        string: CFAttributedString, width: CGFloat, height: CGFloat, resuming previous: Lines, unchangedLength: Int
    ) -> Result? {
        let length = CFAttributedStringGetLength(string)
        // Keep line j when line j + 1 is not `previous`'s last line and ends within the unchanged text: line j's
        // break depends on the text up to the first break opportunity after it, which lies within line j + 1.
        var kept = previous.lines.count - 2
        while kept > 0, NSMaxRange(NSRange(CTLineGetStringRange(previous.lines[kept].value))) > unchangedLength {
            kept -= 1
        }
        guard kept > 0, width == previous.width, height == previous.height else { return nil }
        let start = NSMaxRange(NSRange(CTLineGetStringRange(previous.lines[kept - 1].value)))
        guard start < length else { return nil }
        let rest = NSRange(location: start, length: length - start)
        guard let (lineSpacing, fontRuns) = plainAttributes(string, range: rest), lineSpacing == previous.lineSpacing,
              !containsSpecialCharacters(CFAttributedStringGetString(string), range: rest) else { return nil }

        guard let standIn = CFAttributedStringCreateMutable(nil, length) else { return nil }
        let padding = String(repeating: " ", count: start - 1) + "\n"
        CFAttributedStringReplaceString(standIn, CFRange(location: 0, length: 0), padding as CFString)
        let font = CFAttributedStringGetAttribute(string, start, fontKey.value, nil)
        if let font {
            CFAttributedStringSetAttribute(standIn, CFRange(location: 0, length: start), fontKey.value, font)
        }
        guard let restString = CFAttributedStringCreateWithSubstring(nil, string, CFRange(rest)) else { return nil }
        CFAttributedStringReplaceAttributedString(standIn, CFRange(location: start, length: 0), restString)
        let typesetter = CTTypesetterCreateWithAttributedString(standIn)

        var result = Result(
            lines: previous.lines.prefix(kept).map(\.value), origins: Array(previous.origins.prefix(kept)),
            states: Array(previous.states.prefix(kept)), lineSpacing: lineSpacing, isComplete: true,
            typesetter: nil, resumedLineCount: kept
        )
        guard typeset(
            into: &result, typesetter: typesetter, start: start, end: length, fontRuns: fontRuns,
            width: width, height: height, lineLimit: nil, gathersForEndTruncation: false
        ), !result.lines[kept...].contains(where: hasUndocumentedRunStatus) else { return nil }
        return result
    }

    /// Whether a run of `line` has a status CoreText does not document. CoreText sets one on the lines of a
    /// typesetter that has broken a word too long for the width; lines typeset from another position do not
    /// have it, so text with such lines is always typeset whole (see `Lines`).
    static func hasUndocumentedRunStatus(_ line: CTLine) -> Bool {
        let documented: CTRunStatus = [.rightToLeft, .nonMonotonic, .hasNonIdentityMatrix]
        let runs = CTLineGetGlyphRuns(line)
        let count = CFArrayGetCount(runs)
        for index in 0..<count {
            guard let raw = CFArrayGetValueAtIndex(runs, index) else { continue }
            let run = Unmanaged<CTRun>.fromOpaque(raw).takeUnretainedValue()
            if !CTRunGetStatus(run).isSubset(of: documented) {
                return true
            }
        }
        return false
    }

    /// Appends the lines from `start` to `end`, continuing the baselines of `result`'s lines.
    private static func typeset(
        into result: inout Result, typesetter: CTTypesetter, start startIndex: Int, end: Int, fontRuns: [FontRun],
        width: CGFloat, height: CGFloat, lineLimit: Int?, gathersForEndTruncation: Bool
    ) -> Bool {
        var start = startIndex
        let lineSpacing = result.lineSpacing
        var baseline = result.states.last?.baseline ?? 0
        var previousDescent = result.states.last?.descent ?? 0
        var previousLeading = result.states.last?.leading ?? 0
        var fontRun = 0
        var gatheredWidth: CGFloat = 0
        while start < end {
            if let lineLimit, result.lines.count > lineLimit, !gathersForEndTruncation || gatheredWidth >= width {
                result.isComplete = false
                return true
            }
            let count = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
            guard count > 0 else { return false }
            let line = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
            var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
            let lineWidth = CGFloat(CTLineGetTypographicBounds(line, &ascent, &descent, &leading))
            if let lineLimit, result.lines.count >= lineLimit - 1 {
                gatheredWidth += lineWidth
            }
            while fontRuns[fontRun].end <= start {
                fontRun += 1
            }
            var run = fontRun
            while run < fontRuns.count {
                ascent = max(ascent, fontRuns[run].ascent)
                descent = max(descent, fontRuns[run].descent)
                if fontRuns[run].end >= start + count {
                    break
                }
                run += 1
            }
            if result.lines.isEmpty {
                baseline = ascent.rounded()
            } else {
                baseline += previousDescent.rounded() + previousLeading.rounded() + lineSpacing + ascent.rounded()
            }
            guard baseline + descent <= height else { return false }
            result.lines.append(line)
            result.origins.append(CGPoint(x: 0, y: height - baseline))
            result.states.append(LineState(baseline: baseline, descent: descent, leading: leading))
            previousDescent = descent
            previousLeading = leading
            start += count
        }
        return true
    }

    // MARK: Preconditions

    private static let fontKey = CoreTextBox<CFString>.attributeKey(.font)
    private static let paragraphStyleKey = CoreTextBox<CFString>.attributeKey(.paragraphStyle)

    private static let layoutNeutralKeys: [CoreTextBox<CFString>] = [
        .attributeKey(.foregroundColor),
        .attributeKey(NSAttributedString.Key(kCTForegroundColorAttributeName as String)),
        .attributeKey(.backgroundColor), .attributeKey(.link), .attributeKey(.shadow),
        .attributeKey(.underlineStyle), .attributeKey(.underlineColor),
        .attributeKey(.strikethroughStyle), .attributeKey(.strikethroughColor),
        .attributeKey(.textShadow), .attributeKey(.textInnerShadow),
        .attributeKey(.textUnderline), .attributeKey(.textStrikethrough),
        .attributeKey(.textBorder), .attributeKey(.textBackgroundBorder),
        .attributeKey(.textHighlight), .attributeKey(.textBackedString),
        .attributeKey(NSAttributedString.Key("ASTextNodeTruncationAttribute")),
    ]

    struct FontRun {
        var end: Int
        var ascent: CGFloat
        var descent: CGFloat
    }

    private struct PlainFontMetrics: Sendable {
        var isPlain: Bool
        var ascent: CGFloat
        var descent: CGFloat
    }

    private static let plainFontCache = Mutex<[UIFont: PlainFontMetrics]>([:])

    private static func plainAttributes(
        _ string: CFAttributedString, range: NSRange
    ) -> (lineSpacing: CGFloat, fontRuns: [FontRun])? {
        var lineSpacing: CGFloat?
        var fontRuns: [FontRun] = []
        var index = range.location
        let end = NSMaxRange(range)
        var lastFont: AnyObject?
        var lastAscent: CGFloat = 0
        var lastDescent: CGFloat = 0
        var lastStyle: AnyObject?
        var lastStyleSpacing: CGFloat = 0
        while index < end {
            var runRange = CFRange()
            guard let attributes = CFAttributedStringGetAttributes(string, index, &runRange) else { return nil }
            let count = CFDictionaryGetCount(attributes)
            var spacing: CGFloat = 0
            var hasFont = false
            var runAscent: CGFloat = 0
            var runDescent: CGFloat = 0
            let plain = withUnsafeTemporaryAllocation(of: UnsafeRawPointer?.self, capacity: 2 * max(
                count,
                1
            )) { buffer -> Bool in
                guard let keys = buffer.baseAddress else { return false }
                let values = keys + count
                CFDictionaryGetKeysAndValues(attributes, keys, values)
                for i in 0..<count {
                    guard let rawKey = keys[i], let rawValue = values[i] else { return false }
                    let key = Unmanaged<CFString>.fromOpaque(rawKey).takeUnretainedValue()
                    let value = Unmanaged<AnyObject>.fromOpaque(rawValue).takeUnretainedValue()
                    if CFEqual(key, fontKey.value) {
                        if let cachedFont = lastFont, value === cachedFont {
                            hasFont = true
                            runAscent = lastAscent
                            runDescent = lastDescent
                        } else {
                            guard CFGetTypeID(value) == CTFontGetTypeID() else { return false }
                            let ctFont = value as! CTFont // swiftlint:disable:this force_cast
                            let metrics = plainFontMetrics(ctFont)
                            guard metrics.isPlain else { return false }
                            lastFont = value
                            lastAscent = metrics.ascent
                            lastDescent = metrics.descent
                            hasFont = true
                            runAscent = metrics.ascent
                            runDescent = metrics.descent
                        }
                    } else if CFEqual(key, paragraphStyleKey.value) {
                        if let cachedStyle = lastStyle, value === cachedStyle {
                            spacing = lastStyleSpacing
                        } else {
                            guard let style = value as? NSParagraphStyle,
                                  let valueSpacing = plainLineSpacing(style) else { return false }
                            lastStyle = value
                            lastStyleSpacing = valueSpacing
                            spacing = valueSpacing
                        }
                    } else if !layoutNeutralKeys.contains(where: { CFEqual(key, $0.value) }) {
                        return false
                    }
                }
                return true
            }
            guard plain, hasFont else { return nil }
            if let lineSpacing, lineSpacing != spacing {
                return nil
            }
            lineSpacing = spacing
            index = max(runRange.location + runRange.length, index + 1)
            if let last = fontRuns.last, last.ascent == runAscent, last.descent == runDescent {
                fontRuns[fontRuns.count - 1].end = index
            } else {
                fontRuns.append(FontRun(end: index, ascent: runAscent, descent: runDescent))
            }
        }
        guard let lineSpacing else { return nil }
        return (lineSpacing, fontRuns)
    }

    private static func plainFontMetrics(_ font: CTFont) -> PlainFontMetrics {
        let uiFont = font as UIFont
        if let cached = plainFontCache.withLock({ $0[uiFont] }) {
            return cached
        }
        let plain = isPlainFont(font)
        let metrics = PlainFontMetrics(
            isPlain: plain,
            ascent: plain ? CTFontGetAscent(font) : 0,
            descent: plain ? CTFontGetDescent(font) : 0
        )
        plainFontCache.withLock { cache in
            if cache.count >= 64 {
                cache.removeAll(keepingCapacity: true)
            }
            cache[uiFont] = metrics
        }
        return metrics
    }

    private static func plainLineSpacing(_ style: NSParagraphStyle) -> CGFloat? {
        guard style.alignment == .left || style.alignment == .natural,
              style.baseWritingDirection != .rightToLeft,
              style.firstLineHeadIndent == 0, style.headIndent == 0, style.tailIndent == 0,
              style.lineHeightMultiple == 0, style.minimumLineHeight == 0, style.maximumLineHeight == 0,
              style.paragraphSpacing == 0, style.paragraphSpacingBefore == 0,
              style.lineBreakMode == .byWordWrapping, style.lineBreakStrategy.isEmpty,
              style.hyphenationFactor == 0, !style.usesDefaultHyphenation,
              !style.allowsDefaultTighteningForTruncation, style.textLists.isEmpty,
              style.lineSpacing >= 0, style.lineSpacing.isFinite else { return nil }
        return style.lineSpacing
    }

    private static func isPlainFont(_ font: CTFont) -> Bool {
        guard CTFontGetLeading(font) == 0,
              !CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs) else { return false }
        let name = CTFontCopyPostScriptName(font)
        return CFStringGetLength(name) > 0 && CFStringGetCharacterAtIndex(name, 0) == 0x2E
    }

    private static func containsSpecialCharacters(_ string: CFString, range: NSRange) -> Bool {
        let chunk = 256
        return withUnsafeTemporaryAllocation(of: UniChar.self, capacity: chunk) { buffer in
            guard let base = buffer.baseAddress else { return true }
            var location = range.location
            let end = NSMaxRange(range)
            while location < end {
                let count = min(chunk, end - location)
                CFStringGetCharacters(string, CFRange(location: location, length: count), base)
                for i in 0..<count {
                    let c = buffer[i]
                    if c < 0x0590 {
                        if c == 0x09 {
                            return true
                        }
                        continue
                    }
                    switch c {
                    case 0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFF,
                         0x200F, 0x202B, 0x202E, 0x2067, 0x2028, 0x2029,
                         0xD802...0xD803, 0xD83A...0xD83B:
                        return true
                    default:
                        continue
                    }
                }
                location += count
            }
            return false
        }
    }
}
