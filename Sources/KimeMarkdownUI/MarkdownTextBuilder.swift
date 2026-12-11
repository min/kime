import CoreText
import KimeMarkdown
import KimeText
import UIKit

struct MarkdownTextLink: Sendable, Hashable {
    var range: NSRange
    var url: URL
    var label: String
}

struct MarkdownText: Sendable {
    var attributedText: AttributedText
    var links: [MarkdownTextLink] = []
    var pendingMath: [MarkdownEnvironment.MathKey] = []
    var pendingImages: [URL] = []
    var string: String {
        attributedText.string
    }
}

struct InlineFormat: Sendable, Equatable {
    var baseFont: UIFont
    var color: UIColor
    var sizeScale: CGFloat = 1
    var isBold = false
    var isItalic = false
    var isStrikethrough = false
    var isUnderlined = false
    var isHighlighted = false
    var baselineOffset: CGFloat = 0
    var link: URL?

    var isSimple: Bool {
        link == nil && !isStrikethrough && !isUnderlined && !isHighlighted && baselineOffset == 0
    }

    var font: UIFont {
        guard sizeScale != 1 || isBold || isItalic else { return baseFont }
        return FontVariants.font(
            baseFont, size: (baseFont.pointSize * sizeScale).rounded(toPlaces: 2), bold: isBold, italic: isItalic
        )
    }
}

struct ParagraphOptions: Sendable {
    var alignment: NSTextAlignment = .natural
    var lineSpacing: CGFloat = 0
    var lineBreakMode: NSLineBreakMode = .byWordWrapping
    var isRightToLeft = false
    var headIndent: CGFloat = 0
}

/// Builds `MarkdownText` from Markdown inlines off the main thread.
struct MarkdownTextBuilder {
    static let lineSeparator = "\u{2028}"

    let environment: MarkdownEnvironment
    let resolved: ResolvedMarkdownStyle
    private var outputStorage: NSMutableAttributedString?
    private var singlePlainRun: (text: String, format: InlineFormat)?
    private var links: [MarkdownTextLink] = []
    private var pendingMath: [MarkdownEnvironment.MathKey] = []
    private var pendingImages: [URL] = []

    init(environment: MarkdownEnvironment, resolved: ResolvedMarkdownStyle) {
        self.environment = environment
        self.resolved = resolved
    }

    var style: MarkdownStyle {
        resolved.style
    }

    private mutating func ensureOutput() -> NSMutableAttributedString {
        if let output = outputStorage {
            return output
        }
        let output = NSMutableAttributedString()
        if let single = singlePlainRun {
            singlePlainRun = nil
            output.append(NSAttributedString(string: single.text, attributes: attributes(single.format)))
        }
        outputStorage = output
        return output
    }

    mutating func append(_ inlines: [MarkdownInline], format: InlineFormat) {
        for inline in inlines {
            append(inline, format: format)
        }
    }

    mutating func append(text: String, format: InlineFormat) {
        guard !text.isEmpty else { return }
        if let output = outputStorage {
            output.append(NSAttributedString(string: text, attributes: attributes(format)))
        } else if var single = singlePlainRun {
            if single.format == format {
                single.text += text
                singlePlainRun = single
            } else {
                ensureOutput().append(NSAttributedString(string: text, attributes: attributes(format)))
            }
        } else {
            singlePlainRun = (text, format)
        }
    }

    mutating func append(attachment: NSAttributedString) {
        ensureOutput().append(attachment)
    }

    mutating func append(_ inline: MarkdownInline, format: InlineFormat) {
        var inner = format
        switch inline {
        case .text(let string): append(text: string, format: format)
        case .softBreak: append(text: " ", format: format)
        case .lineBreak: append(text: Self.lineSeparator, format: format)
        case .code(let code): appendCode(code, format: format)
        case .emphasis(let content): inner.isItalic = true; append(content, format: inner)
        case .strong(let content): inner.isBold = true; append(content, format: inner)
        case .strikethrough(let content): inner.isStrikethrough = true; append(content, format: inner)
        case .link(let link): appendLink(link, format: format)
        case .image(let image): appendInlineImage(image, format: format)
        case .math(let latex): appendMath(latex, format: format)
        case .span(let span, let content): appendSpan(span, content: content, format: format)
        case .html(let html):
            guard style.html.display == .source, !Self.isComment(html) else { return }
            inner.color = style.html.color
            append(text: html, format: inner)
        }
    }

    private mutating func appendCode(_ code: String, format: InlineFormat) {
        let inlineStyle = style.inlineCode
        let size = inlineStyle.scalesWithText
            ? (format.baseFont.pointSize * format.sizeScale * inlineStyle.relativeSize).rounded(toPlaces: 2)
            : resolved.inlineCode.pointSize
        var attrs = attributes(format)
        attrs[.font] = FontVariants.font(resolved.inlineCode, size: size, bold: format.isBold)
        attrs[.foregroundColor] = format.link == nil ? inlineStyle.color : style.link.color
        attrs[.textBackgroundBorder] = Self.pillBorder(
            fill: inlineStyle.backgroundColor,
            radius: inlineStyle.cornerRadius
        )
        let padding = paddingSpace(format)
        let output = ensureOutput()
        output.append(padding)
        output.append(NSAttributedString(string: code, attributes: attrs))
        output.append(padding)
    }

    private mutating func appendLink(_ link: MarkdownLink, format: InlineFormat) {
        guard let url = environment.url(destination: link.destination) else {
            append(link.content, format: format)
            return
        }
        var inner = format
        inner.link = url
        inner.color = style.link.color
        if style.link.isUnderlined {
            inner.isUnderlined = true
        }
        let output = ensureOutput()
        let start = output.length
        append(link.content, format: inner)
        let range = NSRange(location: start, length: output.length - start)
        guard range.length > 0 else { return }
        let label = link.content.plainText
        links.append(MarkdownTextLink(range: range, url: url, label: label.isEmpty ? url.absoluteString : label))
    }

    private mutating func appendSpan(_ span: MarkdownSpan, content: [MarkdownInline], format: InlineFormat) {
        var inner = format
        let spans = style.spans
        switch span {
        case .subscript, .superscript:
            let fontSize = format.baseFont.pointSize * format.sizeScale
            inner.sizeScale *= spans.scriptScale
            inner.baselineOffset += fontSize * (span == .superscript ? spans.superscriptOffset : -spans.subscriptOffset)
            append(content, format: inner)
        case .highlight: inner.isHighlighted = true; append(content, format: inner)
        case .underline: inner.isUnderlined = true; append(content, format: inner)
        case .keyboard:
            let output = ensureOutput()
            let start = output.length
            append(content, format: inner)
            let range = NSRange(location: start, length: output.length - start)
            guard range.length > 0 else { return }
            let size = (format.baseFont.pointSize * format.sizeScale * 0.88).rounded(toPlaces: 2)
            let border = Self.pillBorder(
                fill: spans.keyboardBackgroundColor,
                radius: 4,
                stroke: spans.keyboardBorderColor
            )
            output.addAttributes([
                .font: FontVariants.font(resolved.keyboard, size: size),
                .foregroundColor: spans.keyboardColor,
                .textBackgroundBorder: border,
            ], range: range)
            let padding = paddingSpace(format)
            output.insert(padding, at: start)
            output.append(padding)
        }
    }

    private static func pillBorder(fill: UIColor, radius: CGFloat, stroke: UIColor? = nil) -> TextBorder {
        var border = TextBorder(fillColor: fill, cornerRadius: radius)
        if let stroke {
            border.strokeWidth = 1; border.strokeColor = stroke
        }
        border.insets = UIEdgeInsets(top: -1, left: -3, bottom: -1, right: -3)
        return border
    }

    static func isComment(_ html: String) -> Bool {
        let trimmed = html.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("<!--") && trimmed.hasSuffix("-->")
    }

    private mutating func appendMath(_ latex: String, format: InlineFormat) {
        let fontSize = (format.baseFont.pointSize * format.sizeScale).rounded(toPlaces: 2)
        if environment.mathRenderer != nil {
            let key = MarkdownEnvironment.MathKey(
                latex: latex, isDisplay: false, fontSize: fontSize,
                color: resolvedMathColor(format: format), scale: environment.displayScale
            )
            switch environment.math(key: key) {
            case .ready(let math):
                appendAttachment(
                    image: math.image,
                    size: math.image.size,
                    descent: math.descent,
                    backing: "$\(latex)$",
                    format: format
                )
                return
            case .missing: pendingMath.append(key)
            case .failed: break
            }
        }
        var attrs = attributes(format)
        attrs[.font] = FontVariants.font(resolved.mathSource, size: (fontSize * 0.9).rounded(toPlaces: 2))
        attrs[.foregroundColor] = style.math.sourceColor
        ensureOutput().append(NSAttributedString(string: latex, attributes: attrs))
    }

    func resolvedMathColor(format: InlineFormat) -> UIColor {
        let uiStyle = UIUserInterfaceStyle(rawValue: environment.traits.userInterfaceStyle.rawValue) ?? .unspecified
        return (style.math.color ?? format.color).resolvedColor(with: UITraitCollection(userInterfaceStyle: uiStyle))
    }

    private mutating func appendInlineImage(_ image: MarkdownImage, format: InlineFormat) {
        let description = image.alternative.plainText
        if let url = environment.imageURL(destination: image.source) {
            if let loaded = environment.inlineImage(url: url) {
                let font = format.font
                let maxH = font.lineHeight * style.image.inlineMaximumLineHeights
                let s = loaded.size
                let size = s.height > maxH && s.height > 0 ? CGSize(width: s.width * maxH / s.height, height: maxH) : s
                appendAttachment(
                    image: loaded,
                    size: size,
                    descent: -font.descender,
                    backing: description,
                    format: format
                )
                return
            }
            pendingImages.append(url)
        }
        guard !description.isEmpty else { return }
        var inner = format
        inner.color = .secondaryLabel
        append(text: description, format: inner)
    }

    private mutating func appendAttachment(
        image: UIImage, size: CGSize, descent: CGFloat, backing: String, format: InlineFormat
    ) {
        let attachment = NSMutableAttributedString.attachmentString(
            content: .image(image: image), contentMode: .scaleAspectFit,
            width: size.width, ascent: max(size.height - descent, 0), descent: descent
        )
        let range = NSRange(location: 0, length: attachment.length)
        attachment.addAttributes(attributes(format), range: range)
        attachment.set(textAttribute: .backedString, value: TextBackedString(string: backing), range: range)
        ensureOutput().append(attachment)
    }

    func paddingSpace(_ format: InlineFormat) -> NSAttributedString {
        var attrs = attributes(format)
        attrs[.textBackedString] = TextBackedString(string: "")
        attrs[.link] = nil
        return NSAttributedString(string: "\u{200A}", attributes: attrs)
    }

    func attributes(_ format: InlineFormat) -> [NSAttributedString.Key: Any] {
        var attrs: [NSAttributedString.Key: Any] = [.font: format.font, .foregroundColor: format.color]
        if let link = format.link {
            attrs[.link] = link
        }
        if format.isStrikethrough {
            attrs[.textStrikethrough] = TextDecoration(style: .single, color: style.spans.strikethroughColor)
        }
        if format.isUnderlined {
            attrs[.textUnderline] = TextDecoration(style: .single)
        }
        if format.isHighlighted {
            var border = TextBorder(fillColor: style.spans.highlightColor, cornerRadius: 3)
            border.insets = UIEdgeInsets(top: -1, left: -1, bottom: -1, right: -1)
            attrs[.textBackgroundBorder] = border
        }
        if format.baselineOffset != 0 {
            attrs[NSAttributedString.Key(kCTBaselineOffsetAttributeName as String)] = format.baselineOffset
        }
        return attrs
    }

    static func symbolAttachment(
        _ name: String, pointSize: CGFloat, weight: UIImage.SymbolWeight = .regular, color: UIColor,
        font: UIFont, env: MarkdownEnvironment, contentMode: UIView.ContentMode = .scaleAspectFit,
        minWidth: CGFloat = 0, trailingSpace: Bool = false, alignment: NSTextAlignment? = nil, backing: String
    ) -> NSMutableAttributedString? {
        guard let image = MarkdownSymbols.image(
            name: name, pointSize: pointSize, weight: weight, color: color,
            style: env.traits.userInterfaceStyle, scale: env.displayScale
        ) else { return nil }
        let size = CGSize(width: max(image.size.width, minWidth), height: image.size.height)
        let att = NSMutableAttributedString.attachmentString(
            content: .image(image: image), contentMode: contentMode, attachmentSize: size, font: font,
            alignment: .center
        )
        if trailingSpace {
            att.append(NSAttributedString(string: " "))
        }
        let range = NSRange(location: 0, length: att.length)
        var attrs: [NSAttributedString.Key: Any] = [.font: font]
        if let alignment {
            let p = NSMutableParagraphStyle()
            p.alignment = alignment
            attrs[.paragraphStyle] = p
        }
        att.addAttributes(attrs, range: range)
        att.set(textAttribute: .backedString, value: TextBackedString(string: backing), range: range)
        return att
    }

    func finish(paragraph: ParagraphOptions) -> MarkdownText {
        let attributedText: AttributedText
        if let single = singlePlainRun {
            var attrs = single.format.isSimple
                ? [.font: single.format.font, .foregroundColor: single.format.color] as [NSAttributedString.Key: Any]
                : attributes(single.format)
            attrs[.paragraphStyle] = resolved.paragraphStyle(for: paragraph)
            attributedText = AttributedText(attributedString: NSAttributedString(
                string: single.text,
                attributes: attrs
            ))
        } else if let text = outputStorage, text.length > 0 {
            text.addAttribute(
                .paragraphStyle,
                value: resolved.paragraphStyle(for: paragraph),
                range: NSRange(location: 0, length: text.length)
            )
            attributedText = AttributedText(attributedString: text)
        } else {
            attributedText = .empty
        }
        return MarkdownText(
            attributedText: attributedText,
            links: links,
            pendingMath: pendingMath,
            pendingImages: pendingImages
        )
    }
}

extension CGFloat {
    func rounded(toPlaces places: Int) -> CGFloat {
        let factor = pow(10, CGFloat(places))
        return (self * factor).rounded() / factor
    }
}
