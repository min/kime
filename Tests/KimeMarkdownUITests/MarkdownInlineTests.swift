import CoreText
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeNodes
import KimeText
import Testing
import UIKit

/// Inline formatting: what the attributed strings of paragraphs contain.
@Suite struct MarkdownInlineTests {
    func rendered(
        _ inlines: [MarkdownInline],
        environment: MarkdownEnvironment = MarkdownEnvironment()
    ) -> NSAttributedString {
        let node = MarkdownBlockNode.node(block: paragraph(1, inlines: inlines), reusing: nil, environment: environment)
        return attributedText(node)
    }

    // new: emphasis and strong change the font's traits, nested they combine
    @Test func emphasisAndStrong() throws {
        let string = rendered([
            .emphasis([text("soft")]),
            text(" "),
            .strong([text("loud"), .emphasis([text("both")])]),
        ])
        let soft = try #require(font(in: string, of: "soft"))
        let loud = try #require(font(in: string, of: "loud"))
        let both = try #require(font(in: string, of: "both"))
        #expect(soft.fontDescriptor.symbolicTraits.contains(.traitItalic))
        #expect(!soft.fontDescriptor.symbolicTraits.contains(.traitBold))
        #expect(loud.fontDescriptor.symbolicTraits.contains(.traitBold))
        #expect(both.fontDescriptor.symbolicTraits.contains([.traitBold, .traitItalic]))
        #expect(soft.pointSize == MarkdownStyle.default.body.font.font.pointSize)
    }

    // new: inline code is monospaced with a rounded background, padded by hair spaces that copy as nothing
    @Test func inlineCode() throws {
        let string = rendered([text("call "), .code("run()"), text(" now")])
        let codeFont = try #require(font(in: string, of: "run()"))
        #expect(codeFont.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
        let border: TextBorder = try #require(attribute(.textBackgroundBorder, in: string, of: "run()"))
        #expect(border.fillColor == MarkdownStyle.default.inlineCode.backgroundColor)
        #expect(border.cornerRadius == MarkdownStyle.default.inlineCode.cornerRadius)
        #expect(string.string == "call \u{200A}run()\u{200A} now")
        #expect(string.plainText(range: NSRange(location: 0, length: string.length)) == "call run() now")
    }

    // new: links carry the resolved URL, the link colour, and are relative to the base URL
    @Test func links() throws {
        let environment = MarkdownEnvironment(baseURL: URL(string: "https://example.com/docs/")!)
        let string = rendered([
            .link(MarkdownLink(destination: "guide.md", content: [text("guide")])),
            text(" and "),
            .link(MarkdownLink(destination: "https://kime.dev", content: [.strong([text("site")])])),
        ], environment: environment)
        let relative: URL = try #require(attribute(.link, in: string, of: "guide"))
        #expect(relative.absoluteString == "https://example.com/docs/guide.md")
        let absolute: URL = try #require(attribute(.link, in: string, of: "site"))
        #expect(absolute.absoluteString == "https://kime.dev")
        let color: UIColor = try #require(attribute(.foregroundColor, in: string, of: "guide"))
        #expect(color == MarkdownStyle.default.link.color)
        #expect(font(in: string, of: "site")?.fontDescriptor.symbolicTraits.contains(.traitBold) == true)
        let plain: URL? = attribute(.link, in: string, of: "and")
        #expect(plain == nil)
    }

    // new: strikethrough, underline, highlight and keyboard spans use Kime's decoration and border attributes
    @Test func decorations() throws {
        let string = rendered([
            .strikethrough([text("gone")]), text(" "),
            .span(.underline, [text("under")]), text(" "),
            .span(.highlight, [text("marked")]), text(" "),
            .span(.keyboard, [text("⌘K")]),
        ])
        let strike: TextDecoration? = attribute(.textStrikethrough, in: string, of: "gone")
        #expect(strike?.style == .single)
        let underline: TextDecoration? = attribute(.textUnderline, in: string, of: "under")
        #expect(underline?.style == .single)
        let mark: TextBorder = try #require(attribute(.textBackgroundBorder, in: string, of: "marked"))
        #expect(mark.fillColor == MarkdownStyle.default.spans.highlightColor)
        let key: TextBorder = try #require(attribute(.textBackgroundBorder, in: string, of: "⌘K"))
        #expect(key.strokeWidth == 1)
        #expect(key.strokeColor == MarkdownStyle.default.spans.keyboardBorderColor)
        #expect(font(in: string, of: "⌘K")?.fontDescriptor.symbolicTraits.contains(.traitMonoSpace) == true)
    }

    // new: sub- and superscripts are smaller and shifted down / up from the baseline
    @Test func scripts() throws {
        let string = rendered([
            text("H"),
            .span(.subscript, [text("2")]),
            text("O e"),
            .span(.superscript, [text("x")]),
        ])
        let body = MarkdownStyle.default.body.font.font.pointSize
        let baselineKey = NSAttributedString.Key(kCTBaselineOffsetAttributeName as String)
        let sub = try #require(font(in: string, of: "2"))
        let sup = try #require(font(in: string, of: "x"))
        #expect(sub.pointSize < body)
        #expect(sup.pointSize < body)
        let subOffset: CGFloat = try #require(attribute(baselineKey, in: string, of: "2"))
        let supOffset: CGFloat = try #require(attribute(baselineKey, in: string, of: "x"))
        #expect(subOffset < 0)
        #expect(supOffset > 0)
    }

    // new: a soft break is a space, a hard break a line separator (no paragraph spacing inside the block)
    @Test func breaks() {
        let string = rendered([text("one"), .softBreak, text("two"), .lineBreak, text("three")])
        #expect(string.string == "one two\u{2028}three")
    }

    // new: inline HTML shows as source or not at all; comments never show
    @Test func inlineHTML() {
        #expect(rendered([text("a "), .html("<span>"), text("b")]).string == "a <span>b")
        #expect(rendered([text("a "), .html("<!-- note -->"), text("b")]).string == "a b")
        var style = MarkdownStyle.default
        style.html.display = .hidden
        #expect(rendered([text("a "), .html("<span>"), text("b")], environment: MarkdownEnvironment(style: style))
            .string == "a b")
    }

    // new: without a math renderer, inline math shows its LaTeX source in the math source font
    @Test func inlineMathSource() throws {
        let string = rendered([text("so "), .math("x^2"), text(" holds")])
        #expect(string.string == "so x^2 holds")
        let mathFont = try #require(font(in: string, of: "x^2"))
        #expect(mathFont.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
        let color: UIColor? = attribute(.foregroundColor, in: string, of: "x^2")
        #expect(color == MarkdownStyle.default.math.sourceColor)
    }

    // new: an image inside running text shows its description until it loads
    @Test func inlineImageDescription() {
        // The loader never answers: a loader that does could deliver the image before the text is read.
        let environment = MarkdownEnvironment(imageLoader: PendingImageLoader())
        let string = rendered(
            [text("see "), .image(MarkdownImage(source: "https://example.com/a.png", alternative: [text("badge")]))],
            environment: environment
        )
        #expect(string.string == "see badge")
    }

    // new: fonts scale with Dynamic Type through UIFontMetrics; fixed fonts do not
    @Test func dynamicType() {
        let large = MarkdownStyle.default.body.font.resolved(contentSizeCategory: .unspecified)
        let huge = MarkdownStyle.default.body.font.resolved(
            contentSizeCategory: TraitCollection
                .ContentSizeCategory(rawValue: UIContentSizeCategory.accessibilityExtraLarge.rawValue)
        )
        let small = MarkdownStyle.default.body.font.resolved(
            contentSizeCategory: TraitCollection.ContentSizeCategory(rawValue: UIContentSizeCategory.small.rawValue)
        )
        #expect(huge.pointSize > large.pointSize * 1.5)
        #expect(small.pointSize < large.pointSize)
        let fixed = MarkdownFont(font: .systemFont(ofSize: 12), relativeTo: nil)
        #expect(fixed
            .resolved(contentSizeCategory: TraitCollection
                .ContentSizeCategory(rawValue: UIContentSizeCategory.accessibilityExtraLarge.rawValue)).pointSize == 12)
    }

    // new: headings use their level's font and colour
    @Test func headingFonts() throws {
        let environment = MarkdownEnvironment()
        for level in 1...6 {
            let node = MarkdownBlockNode.node(
                block: heading(1, level: level, "Title"),
                reusing: nil,
                environment: environment
            )
            let headingFont = try #require(font(in: attributedText(node), of: "Title"))
            #expect(headingFont.pointSize == MarkdownStyle.default.heading(level: level).text.font.font.pointSize)
        }
    }
}

/// An image loader whose request stays pending until it is cancelled.
private final class PendingImageLoader: ImageLoader {
    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse {
        try await Task.sleep(for: .seconds(3600))
        throw CancellationError()
    }
}
