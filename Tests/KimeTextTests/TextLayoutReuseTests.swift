import Foundation
@testable import KimeText
import Testing
import UIKit

// New: `TextLayout.reused(in:)` lets the layout cache answer a request for another container size
// with a cached layout when laying out again would give the same result (typically the draw at the
// measured bounds). Every reused layout must equal a fresh layout of the requested container.

private func paragraph(_ configure: (NSMutableParagraphStyle) -> Void) -> NSParagraphStyle {
    let style = NSMutableParagraphStyle()
    configure(style)
    return style
}

private let latin = "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation."

/// Varied texts: scripts, fonts, sizes, paragraph styles, newlines, long words.
private func makeCorpus() -> [NSAttributedString] {
    var texts: [NSAttributedString] = []
    let fonts: [UIFont] = [
        .systemFont(ofSize: 12),
        .systemFont(ofSize: 17),
        .boldSystemFont(ofSize: 20),
        UIFont(name: "Georgia", size: 15) ?? .systemFont(ofSize: 15),
    ]
    let strings = [
        "Hi",
        latin,
        "Short line.\nSecond paragraph that is quite a lot longer than the first one.\n\nAfter an empty line.",
        "Supercalifragilisticexpialidocious-antidisestablishmentarianism-floccinaucinihilipilification words",
        "日本語のテキストはスペースなしで折り返されます。これは長い文章の例です。漢字とかなが混在しています。",
        "Emoji 👩‍👩‍👧‍👦 and flags 🇰🇷🇫🇷 mixed with text that wraps across several lines of the container.",
        "مرحبا بالعالم، هذا نص عربي طويل يلتف عبر عدة أسطر في الحاوية.",
        "Mixed English and עברית text in one paragraph that is long enough to wrap.",
        "tab\tseparated\tcolumns\tthat\tgo\ton\tand\ton\tfor\ta\twhile",
        "Office affluence: the official offering of waffles, fjords and fiery fluffy soufflés, efficiently.",
        "A  double  spaced   sentence    with     growing      gaps       between        its         words.",
    ]
    let styles: [NSParagraphStyle?] = [
        nil,
        paragraph { $0.lineSpacing = 4 },
        paragraph { $0.paragraphSpacing = 6; $0.firstLineHeadIndent = 12; $0.headIndent = 4 },
        paragraph { $0.alignment = .center },
        paragraph { $0.alignment = .right },
        paragraph { $0.alignment = .justified },
        paragraph { $0.minimumLineHeight = 30; $0.maximumLineHeight = 30 },
        paragraph { $0.tailIndent = -20 },
        paragraph { $0.lineBreakMode = .byCharWrapping },
        paragraph { $0.lineBreakMode = .byTruncatingTail },
        paragraph { $0.hyphenationFactor = 1 },
        paragraph { $0.baseWritingDirection = .rightToLeft },
    ]
    for (i, string) in strings.enumerated() {
        for (j, style) in styles.enumerated() where (i + j) % 3 == 0 || string == latin {
            var attributes: [NSAttributedString.Key: Any] = [.font: fonts[(i + j) % fonts.count]]
            if let style {
                attributes[.paragraphStyle] = style
            }
            let text = NSMutableAttributedString(string: string, attributes: attributes)
            if string.count > 20 {
                // A larger bold span changes line heights in the middle.
                text.addAttribute(
                    .font,
                    value: UIFont.boldSystemFont(ofSize: 24),
                    range: NSRange(location: 6, length: 8)
                )
            }
            texts.append(text)
        }
    }
    return texts
}

/// CoreText itself can differ in the last bits of a width between two identical layouts (seen
/// as 1e-10), so geometry is compared within a tolerance far below a pixel.
private func close(_ a: CGFloat, _ b: CGFloat) -> Bool {
    abs(a - b) <= 1e-6
}

private func close(_ a: CGPoint, _ b: CGPoint) -> Bool {
    close(a.x, b.x) && close(a.y, b.y)
}

private func close(_ a: CGRect, _ b: CGRect) -> Bool {
    close(a.origin, b.origin) && close(a.width, b.width) && close(a.height, b.height)
}

private func close(
    _ a: [CGFloat],
    _ b: [CGFloat]
) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { close($0, $1) }
}

private func close(
    _ a: [CGPoint],
    _ b: [CGPoint]
) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { close($0, $1) }
}

private func close(_ a: [CGRect], _ b: [CGRect]) -> Bool {
    a.count == b.count && zip(a, b).allSatisfy { close($0, $1) }
}

private func expectSameLayout(_ reused: TextLayout, _ fresh: TextLayout, _ comment: Comment) {
    #expect(reused.container.size == fresh.container.size, comment)
    #expect(reused.lines.map(\.range) == fresh.lines.map(\.range), comment)
    #expect(close(reused.lines.map(\.position), fresh.lines.map(\.position)), comment)
    #expect(reused.lines.map(\.row) == fresh.lines.map(\.row), comment)
    #expect(close(reused.lines.map(\.lineWidth), fresh.lines.map(\.lineWidth)), comment)
    #expect(reused.truncatedLine?.range == fresh.truncatedLine?.range, comment)
    #expect(
        close(reused.truncatedLine.map { [$0.position] } ?? [], fresh.truncatedLine.map { [$0.position] } ?? []),
        comment
    )
    #expect(
        close(reused.truncatedLine.map { [$0.lineWidth] } ?? [], fresh.truncatedLine.map { [$0.lineWidth] } ?? []),
        comment
    )
    #expect(reused.visibleRange == fresh.visibleRange, comment)
    #expect(reused.rowCount == fresh.rowCount, comment)
    #expect(close(reused.textBoundingRect, fresh.textBoundingRect), comment)
    #expect(reused.textBoundingSize == fresh.textBoundingSize, comment)
    #expect(close(reused.attachmentRects, fresh.attachmentRects), comment)
    #expect(reused.drawingNeeds == fresh.drawingNeeds, comment)
    #expect(reused.lineRowsIndex == fresh.lineRowsIndex, comment)
    #expect(
        close(reused.lineRowsEdge.flatMap { [$0.head, $0.foot] }, fresh.lineRowsEdge.flatMap { [$0.head, $0.foot] }),
        comment
    )
}

@Suite struct TextLayoutReuseTests {
    /// Every layout `reused(in:)` returns over the corpus equals a fresh layout of that container.
    @Test func reusedLayoutsEqualFreshLayouts() throws {
        var reusedCount = 0, narrowerCount = 0, checked = 0
        for (t, string) in makeCorpus().enumerated() {
            let text = AttributedText(attributedString: string)
            for width in [60.0, 97.3, 143.5, 200, 250, 320] {
                for (rows, truncation) in [(0, TextTruncationType.none), (1, .end), (3, .end), (2, .none)] {
                    for height in [TextContainer.maxSize.height, 70] {
                        var container = TextContainer(size: CGSize(width: width, height: height))
                        container.maximumNumberOfRows = rows
                        container.truncationType = truncation
                        if t % 4 == 1 {
                            container.insets = UIEdgeInsets(top: 3, left: 5, bottom: 2, right: 7)
                        }
                        guard let base = TextLayout(container: container, text: text) else { continue }
                        let measured = base.textBoundingSize
                        let candidates = [
                            CGSize(width: width, height: measured.height),
                            CGSize(width: width, height: measured.height + 13),
                            CGSize(width: width, height: max(measured.height - 9, 1)),
                            CGSize(width: measured.width, height: measured.height),
                            CGSize(width: measured.width + 0.5, height: measured.height),
                            CGSize(width: measured.width - 1, height: measured.height),
                            CGSize(width: (width + measured.width) / 2, height: measured.height + 40),
                            CGSize(width: width + 30, height: measured.height),
                        ] + (1...8).map { k in
                            // Narrower widths between the widest line and the container width.
                            CGSize(
                                width: measured.width - 3 + (width - measured.width + 3) * CGFloat(k) / 9,
                                height: measured.height
                            )
                        }
                        for size in candidates where size.width > 0 && size.height > 0 {
                            var other = container
                            other.size = size
                            checked += 1
                            guard let reused = base.reused(in: other) else { continue }
                            let fresh = try #require(TextLayout(container: other, text: text))
                            reusedCount += 1
                            if size.width != width {
                                narrowerCount += 1
                            }
                            expectSameLayout(
                                reused,
                                fresh,
                                "text \(t), width \(width), rows \(rows), height \(height) -> \(size)"
                            )
                        }
                    }
                }
            }
        }
        // The corpus exercises both kinds of reuse, and rejects many candidates.
        #expect(reusedCount > 200)
        #expect(narrowerCount > 50)
        #expect(reusedCount < checked)
    }

    @Test func widerOrRightAlignedIsNotReused() throws {
        let text = AttributedText(attributedString: NSAttributedString(
            string: latin,
            attributes: [.font: UIFont.systemFont(ofSize: 15)]
        ))
        let base = try #require(TextLayout(
            container: TextContainer(size: CGSize(width: 200, height: 1000)),
            text: text
        ))
        #expect(base.reused(in: TextContainer(size: CGSize(width: 260, height: 1000))) == nil)
        #expect(base.reused(in: TextContainer(size: CGSize(width: 200, height: base.textBoundingSize.height))) != nil)

        let right = AttributedText(attributedString: NSAttributedString(string: latin, attributes: [
            .font: UIFont.systemFont(ofSize: 15), .paragraphStyle: paragraph { $0.alignment = .right },
        ]))
        let rightBase = try #require(TextLayout(
            container: TextContainer(size: CGSize(width: 200, height: 1000)),
            text: right
        ))
        let size = rightBase.textBoundingSize
        #expect(rightBase.reused(in: TextContainer(size: CGSize(width: size.width - 0.5, height: size.height))) == nil)
    }

    @Test func otherParametersAreNotReused() throws {
        let text = AttributedText(attributedString: NSAttributedString(
            string: latin,
            attributes: [.font: UIFont.systemFont(ofSize: 15)]
        ))
        let container = TextContainer(size: CGSize(width: 200, height: 1000))
        let base = try #require(TextLayout(container: container, text: text))
        var variants: [TextContainer] = []
        var c = container; c.insets = UIEdgeInsets(top: 1, left: 1, bottom: 1, right: 1); variants.append(c)
        c = container; c.maximumNumberOfRows = 2; variants.append(c)
        c = container; c.truncationType = .end; variants.append(c)
        c = container; c.isVerticalForm = true; variants.append(c)
        c = container; c.linePositionModifier = TextLinePositionSimpleModifier(fixedLineHeight: 20); variants.append(c)
        c = container; c.exclusionPaths = [TextPath(rect: CGRect(x: 0, y: 0, width: 10, height: 10))]; variants
            .append(c)
        for variant in variants {
            #expect(base.reused(in: variant) == nil)
        }
    }

    /// The draw at the measured size after a measurement at the constrained size is served by the
    /// cache: at the same width with a truncated line, and at the narrower measured width without one.
    @Test func cacheServesTheMeasuredSize() throws {
        let cache = TextLayoutCache()
        let text = AttributedText(attributedString: NSAttributedString(
            string: latin,
            attributes: [.font: UIFont.systemFont(ofSize: 15)]
        ))
        for rows in [3, 0] {
            var container = TextContainer(size: CGSize(width: 200, height: TextContainer.maxSize.height))
            container.maximumNumberOfRows = rows
            container.truncationType = .end
            let measured = try #require(cache.layout(container: container, text: text))
            #expect((measured.truncatedLine != nil) == (rows == 3))
            var drawn = container
            if rows == 3 {
                drawn.size = CGSize(width: 200, height: measured.textBoundingSize.height)
            } else {
                // Narrower, but wide enough for every line without its trailing whitespace.
                let fit = try #require(measured.lines.map { $0.bounds.maxX - $0.trailingWhitespaceWidth }.max())
                drawn.size = CGSize(width: (fit + 0.5).rounded(.up), height: measured.textBoundingSize.height)
                #expect(drawn.size.width < 200)
            }
            let reused = try #require(cache.layout(container: drawn, text: text))
            #expect(reused !== measured)
            #expect(reused.frame === measured.frame)
            #expect(reused.container.size == drawn.size)
            try expectSameLayout(reused, #require(TextLayout(container: drawn, text: text)), "rows \(rows)")
        }
    }
}
