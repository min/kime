import CoreText
import Foundation
@testable import KimeText
import Testing
import UIKit

// New: a layout of text that grew from the text of an earlier layout (streamed text) keeps the earlier
// layout's lines up to shortly before the end of what did not change and typesets only the rest
// (`TextLayout(container:text:previous:)`). Every such layout must equal a fresh layout of the same text and
// container exactly: lines, string ranges, origins, glyphs and their positions, rows, bounds, truncation.

private struct Generator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func int(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(next() % UInt64(range.count))
    }

    mutating func chance(_ probability: Double) -> Bool {
        Double(next() % 10000) / 10000 < probability
    }

    mutating func pick<T>(_ items: [T]) -> T {
        items[int(0...items.count - 1)]
    }
}

private let latinWords = """
lorem ipsum dolor sit amet consectetur adipiscing elit aliquam gravida metus non tincidunt arcu quam \
vulputate magna nec semper libero café naïve façade über straße office affluence fjord waffle 1234 56.78 \
(parenthesised) "quoted" don't — – … supercalifragilisticexpialidocious https://example.com/a/very/long/path?q=1 \
a-hyphenated-word 12% $5 (a) [b] {c} x/y e.g. U.S.A. 3.14159
""".split(separator: " ").map(String.init)

private let otherWords = [
    "日本語のテキスト", "한국어", "中文字。", "「引用」", "🎉", "👍🏽", "👩‍👩‍👧‍👦", "🇰🇷🇫🇷", "Ελληνικά", "русский",
    "ภาษาไทย", "हिन्दी", "x\u{0301}\u{0323}", "ﬁﬂ", "\u{00A0}", "e\u{0300}", "∑∫√", "©®™", "١٢٣",
]

private let rightToLeftWords = ["שלום", "עולם", "مرحبا", "بالعالم", "\u{200F}", "abc\u{202B}def\u{202C}"]

private let breaks = ["\n", "\n\n", "\u{2028}", "\r\n", "\t"]

private func font(size: CGFloat, using rng: inout Generator) -> UIFont {
    switch rng.int(0...7) {
    case 0: .boldSystemFont(ofSize: size)
    case 1: .italicSystemFont(ofSize: size)
    case 2: .monospacedSystemFont(ofSize: size, weight: .regular)
    case 3: .systemFont(ofSize: size + 6, weight: .semibold)
    case 4: UIFont(name: "Georgia", size: size) ?? .systemFont(ofSize: size)
    default: .systemFont(ofSize: size)
    }
}

/// One streamed text: the whole text with its attributes, revealed a random-sized piece at a time.
private struct Stream {
    var whole: NSAttributedString
    var cuts: [Int]
}

/// Mostly plain text (the typesetter's case) with, per stream, a mix of scripts, fonts, breaks, attachments.
private func makeStream(seed: UInt64) -> Stream {
    var rng = Generator(state: seed)
    let size = CGFloat(rng.int(11...22)) + (rng.chance(0.2) ? 0.5 : 0)
    let base = UIFont.systemFont(ofSize: size)
    var baseAttributes: [NSAttributedString.Key: Any] = [.font: base]
    if rng.chance(0.4) {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = CGFloat(rng.int(0...6))
        style.lineBreakMode = .byWordWrapping
        baseAttributes[.paragraphStyle] = style
    }
    let otherRate = rng.pick([0.0, 0.0, 0.03, 0.1])
    let rightToLeftRate = rng.pick([0.0, 0.0, 0.0, 0.05])
    let breakRate = rng.pick([0.0, 0.02, 0.06])
    let attachmentRate = rng.pick([0.0, 0.0, 0.02])
    let fontRate = rng.pick([0.0, 0.05, 0.15])

    let whole = NSMutableAttributedString()
    for _ in 0..<rng.int(20...260) {
        var attributes = baseAttributes
        if rng.chance(fontRate) {
            attributes[.font] = font(size: size, using: &rng)
        }
        if rng.chance(0.05) {
            attributes[.foregroundColor] = UIColor.systemBlue
        }
        if rng.chance(attachmentRate) {
            let attachment = NSMutableAttributedString.attachmentString(
                content: nil, contentMode: .center, width: CGFloat(rng.int(4...40)),
                ascent: CGFloat(rng.int(2...30)), descent: CGFloat(rng.int(0...8))
            )
            whole.append(attachment)
            continue
        }
        let word = if rng.chance(rightToLeftRate) {
            rng.pick(rightToLeftWords)
        } else if rng.chance(otherRate) {
            rng.pick(otherWords)
        } else {
            rng.pick(latinWords)
        }
        whole.append(NSAttributedString(string: word, attributes: attributes))
        let separator = rng.chance(breakRate) ? rng.pick(breaks) : (rng.chance(0.05) ? "  " : " ")
        whole.append(NSAttributedString(string: separator, attributes: baseAttributes))
    }

    // Random-sized pieces, never inside a composed character.
    let string = whole.string as NSString
    var cuts: [Int] = []
    var position = 0
    while position < string.length {
        var next = min(string.length, position + rng.int(1...rng.pick([4, 12, 40])))
        if next < string.length {
            next = string.rangeOfComposedCharacterSequence(at: next).location
        }
        if next <= position {
            next = NSMaxRange(string.rangeOfComposedCharacterSequence(at: position))
        }
        cuts.append(next)
        position = next
    }
    return Stream(whole: whole, cuts: cuts)
}

/// The text shown after `cut` characters: the prefix, sometimes with its last characters restyled (as a
/// Markdown span that closes changes the style of what came before) or a few characters held back.
private func shownText(_ stream: Stream, cut: Int, using rng: inout Generator) -> AttributedText {
    let prefix = NSMutableAttributedString(attributedString: stream.whole.attributedSubstring(
        from: NSRange(location: 0, length: cut)
    ))
    if rng.chance(0.1), prefix.length > 2 {
        let length = min(prefix.length, rng.int(1...12))
        let range = (prefix.string as NSString).rangeOfComposedCharacterSequences(
            for: NSRange(location: prefix.length - length, length: length)
        )
        let font = (prefix.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont)
            ?? .systemFont(ofSize: 15)
        prefix.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: font.pointSize), range: range)
    }
    return AttributedText(attributedString: prefix)
}

/// A line's glyph runs: what must match exactly (glyphs, their string indices, run status and count) and the
/// measured values (positions and advances).
private struct Glyphs {
    var exact: [Int] = []
    var measured: [CGFloat] = []

    init(_ line: CTLine?) {
        guard let line else { return }
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            var positions = [CGPoint](repeating: .zero, count: count)
            var advances = [CGSize](repeating: .zero, count: count)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            CTRunGetPositions(run, CFRange(), &positions)
            CTRunGetAdvances(run, CFRange(), &advances)
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            CTRunGetStringIndices(run, CFRange(), &indices)
            exact += [count, Int(CTRunGetStatus(run).rawValue)] + glyphs.map { Int($0) } + indices
            measured += positions.flatMap { [$0.x, $0.y] } + advances.flatMap { [$0.width, $0.height] }
        }
    }
}

/// CoreText adds advances in an order that varies between typesetters: two typesetters of the same string can
/// place a glyph a few 1e-8 pt apart (`identicalLayoutsDifferInTheLastBits`). Measured values are compared
/// within a tolerance far below a pixel; everything else (string ranges, line origins, rows, glyphs, rounded
/// sizes) exactly.
private func close(_ a: [CGFloat], _ b: [CGFloat]) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { abs($0 - $1) <= 1e-5 }
}

private func expectSameGlyphs(_ a: CTLine?, _ b: CTLine?, _ comment: Comment) {
    let (glyphsA, glyphsB) = (Glyphs(a), Glyphs(b))
    #expect(glyphsA.exact == glyphsB.exact, comment)
    #expect(close(glyphsA.measured, glyphsB.measured), comment)
}

private func expectSameLayout(_ incremental: TextLayout, _ fresh: TextLayout, _ comment: Comment) {
    #expect(incremental.lines.map(\.range) == fresh.lines.map(\.range), comment)
    #expect(incremental.lines.map(\.position) == fresh.lines.map(\.position), comment)
    #expect(incremental.lines.map(\.row) == fresh.lines.map(\.row), comment)
    #expect(incremental.lines.map(\.index) == fresh.lines.map(\.index), comment)
    #expect(incremental.lines.map(\.ascent) == fresh.lines.map(\.ascent), comment)
    #expect(incremental.lines.map(\.descent) == fresh.lines.map(\.descent), comment)
    #expect(incremental.lines.map(\.leading) == fresh.lines.map(\.leading), comment)
    #expect(close(incremental.lines.map(\.lineWidth), fresh.lines.map(\.lineWidth)), comment)
    #expect(close(
        incremental.lines.map(\.trailingWhitespaceWidth),
        fresh.lines.map(\.trailingWhitespaceWidth)
    ), comment)
    #expect(incremental.lines.count == fresh.lines.count, comment)
    for (a, b) in zip(incremental.lines, fresh.lines) {
        expectSameGlyphs(a.ctLine, b.ctLine, comment)
    }
    #expect(incremental.truncatedLine?.range == fresh.truncatedLine?.range, comment)
    #expect(incremental.truncatedLine?.position == fresh.truncatedLine?.position, comment)
    expectSameGlyphs(incremental.truncatedLine?.ctLine, fresh.truncatedLine?.ctLine, comment)
    #expect(incremental.visibleRange == fresh.visibleRange, comment)
    #expect(incremental.rowCount == fresh.rowCount, comment)
    let (rectA, rectB) = (incremental.textBoundingRect, fresh.textBoundingRect)
    #expect(
        close([rectA.minX, rectA.minY, rectA.width, rectA.height], [rectB.minX, rectB.minY, rectB.width, rectB.height]),
        comment
    )
    #expect(incremental.textBoundingSize == fresh.textBoundingSize, comment)
    #expect(incremental.drawingNeeds == fresh.drawingNeeds, comment)
    #expect(incremental.containsHighlight == fresh.containsHighlight, comment)
    #expect(incremental.lineRowsIndex == fresh.lineRowsIndex, comment)
    #expect(incremental.lineRowsEdge == fresh.lineRowsEdge, comment)
    #expect(incremental.attachmentRanges == fresh.attachmentRanges, comment)
    #expect(incremental.attachmentRects == fresh.attachmentRects, comment)
    #expect(incremental.isTypeset == fresh.isTypeset, comment)
}

private func containers(seed: UInt64) -> [TextContainer] {
    var rng = Generator(state: seed)
    var result: [TextContainer] = []
    for width in [rng.pick([96.5, 143.0, 200.0]), 358.0, rng.pick([390.0, 1000.0])] {
        result.append(TextContainer(size: CGSize(width: width, height: TextContainer.maxSize.height)))
    }
    var inset = result[1]
    inset.insets = UIEdgeInsets(top: 3, left: 5, bottom: 2, right: 7)
    result.append(inset)
    var limited = result[1]
    limited.maximumNumberOfRows = rng.int(1...5)
    limited.truncationType = .end
    result.append(limited)
    var short = result[1]
    short.size.height = CGFloat(rng.int(40...200))
    short.truncationType = .end
    result.append(short)
    return result
}

@Suite struct IncrementalTypesettingTests {
    /// Random streams in random pieces, in several containers: at every step the layout built from the
    /// previous step's layout equals a fresh layout.
    @Test(arguments: 0..<24) func incrementalLayoutsEqualFreshLayouts(seed: Int) {
        let stream = makeStream(seed: 0x1A7E_0000 + UInt64(seed))
        var rng = Generator(state: UInt64(seed) &* 7919)
        var steps = 0
        for container in containers(seed: UInt64(seed)) {
            var previous: TextLayout?
            for (step, cut) in stream.cuts.enumerated() {
                let text = shownText(stream, cut: cut, using: &rng)
                let fresh = TextLayout(container: container, text: text)
                let incremental = TextLayout(container: container, text: text, previous: previous)
                #expect((fresh == nil) == (incremental == nil))
                guard let fresh, let incremental else { continue }
                steps += 1
                expectSameLayout(
                    incremental,
                    fresh,
                    "seed \(seed), step \(step), width \(container.size.width), \(text.string.suffix(30).debugDescription)"
                )
                previous = incremental
            }
        }
        #expect(steps > 0)
    }

    /// Over all streams, most layouts in unbounded containers keep earlier lines (so the property above is
    /// exercised on resumed layouts, not only on fallbacks).
    @Test func streamsMostlyResume() {
        var resumed = 0, eligible = 0
        for seed in 0..<24 {
            let stream = makeStream(seed: 0x1A7E_0000 + UInt64(seed))
            var rng = Generator(state: UInt64(seed) &* 7919)
            let container = TextContainer(size: CGSize(width: 358, height: TextContainer.maxSize.height))
            var previous: TextLayout?
            for cut in stream.cuts {
                let layout = TextLayout(
                    container: container,
                    text: shownText(stream, cut: cut, using: &rng),
                    previous: previous
                )
                if let layout, layout.isTypeset, layout.lines.count > 3 {
                    eligible += 1
                    resumed += layout.resumedLineCount > 0 ? 1 : 0
                }
                previous = layout
            }
        }
        #expect(eligible > 300)
        #expect(resumed * 10 > eligible * 9, "\(resumed) of \(eligible) plain layouts past three lines resumed")
    }

    /// The control for the tolerance: two fresh layouts of the same text, typeset by two typesetters, agree in
    /// everything but the last bits of glyph positions.
    @Test func identicalLayoutsDifferInTheLastBits() {
        let stream = makeStream(seed: 0x1A7E_0005)
        var rng = Generator(state: 1)
        let container = TextContainer(size: CGSize(width: 358, height: TextContainer.maxSize.height))
        for cut in stream.cuts {
            let text = shownText(stream, cut: cut, using: &rng)
            guard let a = TextLayout(container: container, text: text),
                  let b = TextLayout(container: container, text: text) else { continue }
            expectSameLayout(a, b, "\(cut)")
        }
    }

    /// Plain text streamed into a wide container reuses earlier lines on most steps.
    @Test func plainStreamResumesFromEarlierLines() throws {
        var rng = Generator(state: 3)
        let words = (0..<400).map { _ in rng.pick(latinWords) }.joined(separator: " ")
        let whole = NSAttributedString(string: words, attributes: [.font: UIFont.systemFont(ofSize: 16)])
        let container = TextContainer(size: CGSize(width: 358, height: TextContainer.maxSize.height))
        var previous: TextLayout?
        var resumed = 0, steps = 0
        var cut = 0
        while cut < whole.length {
            cut = min(whole.length, cut + 24)
            let text = AttributedText(attributedString: whole.attributedSubstring(from: NSRange(
                location: 0,
                length: cut
            )))
            let layout = try #require(TextLayout(container: container, text: text, previous: previous))
            #expect(layout.isTypeset)
            if layout.lines.count > 3 {
                steps += 1
                if layout.resumedLineCount >= layout.lines.count - 3 {
                    resumed += 1
                }
            }
            previous = layout
        }
        #expect(steps > 50)
        #expect(resumed == steps, "every step past three lines keeps all but the last lines")
    }

    /// The cache builds a layout for grown text from the previous layout it is given.
    @Test func cacheUsesThePreviousLayout() throws {
        let cache = TextLayoutCache()
        let container = TextContainer(size: CGSize(width: 200, height: TextContainer.maxSize.height))
        let font = UIFont.systemFont(ofSize: 15)
        let first = String(repeating: "streamed words in a paragraph ", count: 20)
        let firstText = AttributedText(attributedString: NSAttributedString(string: first, attributes: [.font: font]))
        let previous = try #require(cache.layout(container: container, text: firstText))
        let grownText = AttributedText(attributedString: NSAttributedString(
            string: first + "and more",
            attributes: [.font: font]
        ))
        let grown = try #require(cache.layout(container: container, text: grownText, previous: previous))
        #expect(grown.resumedLineCount > 0)
        let fresh = try #require(TextLayout(container: container, text: grownText))
        expectSameLayout(grown, fresh, "cache")
    }
}
