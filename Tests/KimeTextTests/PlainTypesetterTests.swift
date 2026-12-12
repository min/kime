import Foundation
@testable import KimeText
import Testing
import UIKit

// New: plain layouts are built with a typesetter instead of a CoreText frame (`PlainTypesetter`).
// Each must equal the frame-built layout of the same container exactly: line breaks, origins,
// rows, truncation and bounds.

private func style(_ configure: (NSMutableParagraphStyle) -> Void) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    configure(style)
    return style
}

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
vulputate magna nec semper libero in quisque turpis erat congue eros at lacus café naïve façade über \
straße smörgåsbord office affluence fjord waffle 1234 56.78 (parenthesised) "quoted" don't — – … \
supercalifragilisticexpialidocious https://example.com/a/very/long/path?query=1&b=2 a-hyphenated-word
""".split(separator: " ").map(String.init)

/// Words in other scripts and symbols (font fallback, clusters, combining marks, emoji sequences).
private let otherWords = [
    "日本語のテキスト", "한국어", "中文字", "🎉", "👍🏽", "👩‍👩‍👧‍👦", "🇰🇷🇫🇷", "Ελληνικά", "русский", "ภาษาไทย", "हिन्दी",
    "x\u{0301}\u{0323}", "ﬁﬂ", "\u{00A0}", "e\u{0300}", "∑∫√", "♠︎", "©®™", "\n", "\n\n", "\r\n", " ", "   ",
]

private func systemFonts(size: CGFloat, using rng: inout Generator) -> UIFont {
    switch rng.int(0...9) {
    case 0: return .boldSystemFont(ofSize: size)
    case 1: return .italicSystemFont(ofSize: size)
    case 2: return .systemFont(
            ofSize: size,
            weight: rng.pick([.ultraLight, .thin, .light, .medium, .semibold, .heavy, .black])
        )
    case 3: return .monospacedSystemFont(ofSize: size, weight: .regular)
    case 4: return .monospacedDigitSystemFont(ofSize: size, weight: .regular)
    case 5: return .preferredFont(forTextStyle: rng.pick([
            .body,
            .headline,
            .caption1,
            .footnote,
            .largeTitle,
            .title3,
        ]))
    case 6:
        let design = rng.pick([UIFontDescriptor.SystemDesign.rounded, .serif, .monospaced])
        let descriptor = UIFont.systemFont(ofSize: size).fontDescriptor.withDesign(design) ?? UIFont
            .systemFont(ofSize: size).fontDescriptor
        return UIFont(descriptor: descriptor, size: size)
    default: return .systemFont(ofSize: size)
    }
}

/// Texts in system fonts, mostly plain, some with settings that rule the typesetter out.
private func makeCorpus(count: Int, seed: UInt64) -> [NSAttributedString] {
    var rng = Generator(state: seed)
    return (0..<count).map { _ in
        var parts: [String] = []
        for _ in 0..<rng.int(1...90) {
            parts.append(rng.chance(0.1) ? rng.pick(otherWords) : rng.pick(latinWords))
        }
        let text = parts.joined(separator: rng.chance(0.9) ? " " : "  ")
        let size = CGFloat(rng.int(8...40)) + (rng.chance(0.2) ? 0.5 : 0)
        var attributes: [NSAttributedString.Key: Any] = [.font: systemFonts(size: size, using: &rng)]
        if rng.chance(0.6) {
            let spacing = CGFloat(rng.int(0...8)) * (rng.chance(0.3) ? 0.75 : 1)
            attributes[.paragraphStyle] = style {
                $0.lineSpacing = spacing
                $0.lineBreakMode = .byWordWrapping
                if rng.chance(0.1) {
                    $0.alignment = .left
                }
            }
        }
        if rng.chance(0.3) {
            attributes[.foregroundColor] = UIColor.red
        }
        let string = NSMutableAttributedString(string: text, attributes: attributes)
        let length = string.length
        for _ in 0..<rng.int(0...3) where length > 0 {
            let start = rng.int(0...length - 1)
            let span = NSRange(location: start, length: min(length - start, rng.int(1...30)))
            switch rng.int(0...5) {
            case 0, 1: string.addAttribute(
                    .font,
                    value: systemFonts(size: CGFloat(rng.int(8...44)), using: &rng),
                    range: span
                )
            case 2: string.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: span)
            case 3: string.addAttribute(.link, value: "https://example.com", range: span)
            case 4: string.addAttribute(.textUnderline, value: TextDecoration(style: .single), range: span)
            default: string.addAttribute(.backgroundColor, value: UIColor.yellow, range: span)
            }
        }
        return string
    }
}

/// A line's width is the sum of its advances, which CoreText adds up in a different order in the
/// frame than in `CTTypesetterCreateLine` (seen as 3e-9 pt, up to ~1.1e-6 pt on 1000 pt truncated
/// lines; two identical frames can also differ in the last bits, see `TextLayoutReuseTests`).
/// Widths are compared within a tolerance far below a pixel; ranges, positions, rows and the
/// rounded bounding size exactly.
private func close(_ a: CGFloat, _ b: CGFloat) -> Bool {
    abs(a - b) <= 1e-5
}

private func close(
    _ a: [CGFloat],
    _ b: [CGFloat]
) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { close($0, $1) }
}

private func close(_ a: CGRect, _ b: CGRect) -> Bool {
    close(a.minX, b.minX) && close(a.minY, b.minY) && close(a.width, b.width) && close(a.height, b.height)
}

private func expectSameLayout(_ typeset: TextLayout, _ framed: TextLayout, _ comment: Comment) {
    #expect(typeset.lines.map(\.range) == framed.lines.map(\.range), comment)
    #expect(typeset.lines.map(\.position) == framed.lines.map(\.position), comment)
    #expect(typeset.lines.map(\.row) == framed.lines.map(\.row), comment)
    #expect(typeset.lines.map(\.ascent) == framed.lines.map(\.ascent), comment)
    #expect(typeset.lines.map(\.descent) == framed.lines.map(\.descent), comment)
    #expect(close(typeset.lines.map(\.lineWidth), framed.lines.map(\.lineWidth)), comment)
    #expect(close(typeset.lines.map(\.trailingWhitespaceWidth), framed.lines.map(\.trailingWhitespaceWidth)), comment)
    #expect(typeset.truncatedLine?.range == framed.truncatedLine?.range, comment)
    #expect(typeset.truncatedLine?.position == framed.truncatedLine?.position, comment)
    #expect(
        close(typeset.truncatedLine.map { [$0.lineWidth] } ?? [], framed.truncatedLine.map { [$0.lineWidth] } ?? []),
        comment
    )
    #expect(typeset.visibleRange == framed.visibleRange, comment)
    #expect(typeset.rowCount == framed.rowCount, comment)
    #expect(close(typeset.textBoundingRect, framed.textBoundingRect), comment)
    #expect(typeset.textBoundingSize == framed.textBoundingSize, comment)
    #expect(typeset.drawingNeeds == framed.drawingNeeds, comment)
    #expect(typeset.lineRowsIndex == framed.lineRowsIndex, comment)
    #expect(typeset.lineRowsEdge == framed.lineRowsEdge, comment)
    // Hit-testing and glyph positions within the lines.
    for (a, b) in zip(typeset.lines, framed.lines) {
        let end = NSMaxRange(a.range)
        for index in stride(from: a.range.location, through: end, by: max(1, a.range.length / 4)) {
            #expect(
                close(CTLineGetOffsetForStringIndex(a.ctLine, index, nil), CTLineGetOffsetForStringIndex(
                    b.ctLine,
                    index,
                    nil
                )),
                comment
            )
        }
        #expect(CTLineGetGlyphCount(a.ctLine) == CTLineGetGlyphCount(b.ctLine), comment)
    }
}

@Suite struct PlainTypesetterTests {
    /// Over a varied corpus, widths, row limits, truncation and insets, every layout built by the
    /// typesetter equals the layout built from a frame.
    @Test func typesetLayoutsEqualFrameLayouts() throws {
        var typesetCount = 0, checked = 0
        for (t, string) in makeCorpus(count: 600, seed: 0x5459_5045).enumerated() {
            let text = AttributedText(attributedString: string)
            for width in [24.0, 97.3, 143.5, 200, 358, 1000] {
                var container = TextContainer(size: CGSize(width: width, height: TextContainer.maxSize.height))
                switch t % 8 {
                case 1: container.maximumNumberOfRows = 3; container.truncationType = .end
                case 2: container.maximumNumberOfRows = 2
                case 3: container.size.height = 80; container.truncationType = .end
                case 4: container.insets = UIEdgeInsets(top: 3, left: 5, bottom: 2, right: 7)
                case 5: container.maximumNumberOfRows = 1; container.truncationType = .end
                case 6: container.maximumNumberOfRows = 4; container.truncationType = t % 16 == 6 ? .middle : .start
                case 7: container.maximumNumberOfRows = 6; container.size.height = 60; container.truncationType = .end
                default: break
                }
                guard let framed = TextLayout(container: container, text: text, range: nil, allowsTypesetter: false) else { continue }
                let typeset = try #require(TextLayout(container: container, text: text))
                #expect(!framed.isTypeset)
                checked += 1
                if typeset.isTypeset {
                    typesetCount += 1
                }
                expectSameLayout(
                    typeset,
                    framed,
                    "text \(t) \(string.string.prefix(40).debugDescription), width \(width)"
                )
            }
        }
        // Most of the corpus is plain.
        #expect(typesetCount > checked / 2)
    }

    /// The benchmark's measurement strings (system font, a bold range, line spacing in half).
    @Test func benchmarkLikeTextIsTypeset() throws {
        var rng = Generator(state: 7)
        for _ in 0..<200 {
            let size = CGFloat(rng.int(12...20))
            var attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: size)]
            if rng.chance(0.5) {
                attributes[.paragraphStyle] = style {
                    $0.lineSpacing = CGFloat(rng.int(0...4)); $0.lineBreakMode = .byWordWrapping
                }
            }
            let words = (0..<rng.int(1...120))
                .map { _ in rng.chance(0.03) ? rng.pick(otherWords) : rng.pick(latinWords) }
            let string = NSMutableAttributedString(string: words.joined(separator: " ") + ".", attributes: attributes)
            if rng.chance(0.33) {
                let start = rng.int(0...string.length - 1)
                string.addAttribute(
                    .font,
                    value: UIFont.boldSystemFont(ofSize: size),
                    range: NSRange(location: start, length: min(string.length - start, 40))
                )
            }
            let text = AttributedText(attributedString: string)
            let container = TextContainer(size: CGSize(width: 358, height: TextContainer.maxSize.height))
            let typeset = try #require(TextLayout(container: container, text: text))
            let framed = try #require(TextLayout(container: container, text: text, range: nil, allowsTypesetter: false))
            if !words.contains(where: { $0.contains("\r") }) {
                #expect(typeset.isTypeset)
            }
            expectSameLayout(typeset, framed, "\(string.string.prefix(40).debugDescription)")
        }
    }

    /// Settings the typesetter does not reproduce use the frame.
    @Test func otherTextUsesTheFrame() throws {
        let latin = "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt."
        let font = UIFont.systemFont(ofSize: 15)
        let notPlain: [[NSAttributedString.Key: Any]] = [
            [.font: font, .paragraphStyle: style { $0.alignment = .center }],
            [.font: font, .paragraphStyle: style { $0.alignment = .justified }],
            [.font: font, .paragraphStyle: style { $0.firstLineHeadIndent = 10 }],
            [.font: font, .paragraphStyle: style { $0.paragraphSpacing = 4 }],
            [.font: font, .paragraphStyle: style { $0.minimumLineHeight = 30 }],
            [.font: font, .paragraphStyle: style { $0.lineHeightMultiple = 1.2 }],
            [.font: font, .paragraphStyle: style { $0.lineBreakMode = .byCharWrapping }],
            [.font: font, .paragraphStyle: style { $0.hyphenationFactor = 1 }],
            [.font: font, .paragraphStyle: style { $0.baseWritingDirection = .rightToLeft }],
            [.font: font, .kern: 1.5],
            [.font: font, .baselineOffset: 2],
            [.font: UIFont(name: "Helvetica", size: 15)!],
            [.font: UIFont(name: "Georgia", size: 15)!],
            [:],
        ]
        var container = TextContainer(size: CGSize(width: 200, height: TextContainer.maxSize.height))
        for attributes in notPlain {
            let text = AttributedText(attributedString: NSAttributedString(string: latin, attributes: attributes))
            let layout = try #require(TextLayout(container: container, text: text))
            #expect(!layout.isTypeset, "\(attributes)")
        }
        let plain = AttributedText(attributedString: NSAttributedString(string: latin, attributes: [.font: font]))
        #expect(try #require(TextLayout(container: container, text: plain)).isTypeset)
        for special in ["Tab\tseparated", "Hebrew עברית", "Arabic مرحبا", "Mark\u{200F}", "Separator\u{2028}line"] {
            let text = AttributedText(attributedString: NSAttributedString(string: special, attributes: [.font: font]))
            #expect(try #require(TextLayout(container: container, text: text)).isTypeset == false, "\(special)")
        }
        container.isVerticalForm = true
        #expect(try #require(TextLayout(container: container, text: plain)).isTypeset == false)
        container.isVerticalForm = false
        container.exclusionPaths = [TextPath(rect: CGRect(x: 0, y: 0, width: 20, height: 20))]
        #expect(try #require(TextLayout(container: container, text: plain)).isTypeset == false)
        // Two paragraphs with different line spacing.
        let mixed = NSMutableAttributedString(
            string: "One paragraph.\n",
            attributes: [.font: font, .paragraphStyle: style { $0.lineSpacing = 2 }]
        )
        mixed.append(NSAttributedString(
            string: "Another paragraph.",
            attributes: [.font: font, .paragraphStyle: style { $0.lineSpacing = 5 }]
        ))
        let mixedLayout = try #require(TextLayout(
            containerSize: CGSize(width: 200, height: 1000),
            text: AttributedText(attributedString: mixed)
        ))
        #expect(!mixedLayout.isTypeset)
    }

    /// A typeset layout creates its frame on first use; it equals the frame a frame-built layout has.
    @Test func frameIsCreatedOnDemand() throws {
        let text = AttributedText(attributedString: NSAttributedString(
            string: "Lorem ipsum dolor sit amet, consectetur adipiscing elit.",
            attributes: [.font: UIFont.systemFont(ofSize: 15)]
        ))
        let container = TextContainer(size: CGSize(width: 120, height: TextContainer.maxSize.height))
        let typeset = try #require(TextLayout(container: container, text: text))
        let framed = try #require(TextLayout(container: container, text: text, range: nil, allowsTypesetter: false))
        #expect(typeset.isTypeset)
        let frame = typeset.frame
        #expect(typeset.frame === frame)
        let lines = CTFrameGetLines(frame) as! [CTLine]
        #expect(lines.map { NSRange(CTLineGetStringRange($0)) } == (CTFrameGetLines(framed.frame) as! [CTLine])
            .map { NSRange(CTLineGetStringRange($0)) })
        #expect(NSRange(CTFrameGetVisibleStringRange(frame)) == typeset.visibleRange)
    }
}
