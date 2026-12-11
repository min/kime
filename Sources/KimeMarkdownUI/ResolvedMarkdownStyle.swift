import KimeDisplay
import KimeLayout
import KimeText
import Synchronization
import UIKit

/// `MarkdownStyle` with fonts and cached `NSParagraphStyle` instances resolved for one content size.
final class ResolvedMarkdownStyle: Sendable {
    private struct ParagraphKey: Hashable, Sendable {
        var alignment: Int
        var lineSpacing: CGFloat
        var lineBreakMode: Int
        var headIndent: CGFloat
    }

    let style: MarkdownStyle
    let traits: MarkdownEnvironment.Traits
    let body: UIFont
    let headings: [UIFont]
    let inlineCode: UIFont
    let keyboard: UIFont
    let code: UIFont
    let codeHeader: UIFont
    let tableHeader: UIFont
    let mathSource: UIFont
    let summary: UIFont
    let html: UIFont
    private let bodyParagraphStyleLTRBox: AttributedText
    private let bodyParagraphStyleRTLBox: AttributedText
    private let codeParagraphStyleBox: AttributedText
    private let paragraphStyles = BoundedCache<ParagraphKey, AttributedText>(limit: 65)

    init(style: MarkdownStyle, traits: MarkdownEnvironment.Traits) {
        let category = traits.contentSizeCategory
        self.style = style
        self.traits = traits
        body = style.body.font.resolved(contentSizeCategory: category)
        headings = style.headings.map { $0.text.font.resolved(contentSizeCategory: category) }
        inlineCode = style.inlineCode.font.resolved(contentSizeCategory: category)
        keyboard = style.spans.keyboardFont.resolved(contentSizeCategory: category)
        code = style.codeBlock.font.resolved(contentSizeCategory: category)
        codeHeader = style.codeBlock.headerFont.resolved(contentSizeCategory: category)
        tableHeader = style.table.headerFont.resolved(contentSizeCategory: category)
        mathSource = style.math.sourceFont.resolved(contentSizeCategory: category)
        summary = style.details.summary.font.resolved(contentSizeCategory: category)
        html = style.html.font.resolved(contentSizeCategory: category)
        bodyParagraphStyleLTRBox = Self.makeParagraphStyleBox(
            alignment: .left, lineSpacing: style.body.lineSpacing, lineBreakMode: .byWordWrapping, headIndent: 0,
            baseWritingDirection: .natural
        )
        bodyParagraphStyleRTLBox = Self.makeParagraphStyleBox(
            alignment: .right, lineSpacing: style.body.lineSpacing, lineBreakMode: .byWordWrapping, headIndent: 0,
            baseWritingDirection: .natural
        )
        codeParagraphStyleBox = Self.makeParagraphStyleBox(
            alignment: .left,
            lineSpacing: style.codeBlock.lineSpacing,
            lineBreakMode: style.codeBlock.wrapsLines ? .byCharWrapping : .byWordWrapping,
            headIndent: 0,
            baseWritingDirection: .leftToRight
        )
    }

    var codeParagraphStyle: NSParagraphStyle {
        Self.unpackParagraphStyle(codeParagraphStyleBox)
    }

    func heading(level: Int) -> UIFont {
        headings[min(max(level, 1), 6) - 1]
    }

    func paragraphStyle(for options: ParagraphOptions) -> NSParagraphStyle {
        if options.alignment == .natural, options.lineSpacing == style.body.lineSpacing,
           options.lineBreakMode == .byWordWrapping, options.headIndent == 0 {
            return Self
                .unpackParagraphStyle(options.isRightToLeft ? bodyParagraphStyleRTLBox : bodyParagraphStyleLTRBox)
        }
        let alignment: NSTextAlignment = options
            .alignment == .natural ? (options.isRightToLeft ? .right : .left) : options.alignment
        let key = ParagraphKey(
            alignment: alignment.rawValue,
            lineSpacing: options.lineSpacing,
            lineBreakMode: options.lineBreakMode.rawValue,
            headIndent: options.headIndent
        )
        let box = paragraphStyles.value(for: key) {
            Self.makeParagraphStyleBox(
                alignment: alignment,
                lineSpacing: options.lineSpacing,
                lineBreakMode: options.lineBreakMode,
                headIndent: options.headIndent,
                baseWritingDirection: .natural
            )
        }
        return Self.unpackParagraphStyle(box)
    }

    private static func makeParagraphStyleBox(
        alignment: NSTextAlignment,
        lineSpacing: CGFloat,
        lineBreakMode: NSLineBreakMode,
        headIndent: CGFloat,
        baseWritingDirection: NSWritingDirection
    ) -> AttributedText {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = alignment
        paragraphStyle.baseWritingDirection = baseWritingDirection
        paragraphStyle.lineSpacing = lineSpacing
        paragraphStyle.lineBreakMode = lineBreakMode
        paragraphStyle.headIndent = headIndent
        let immutable = (paragraphStyle.copy() as? NSParagraphStyle) ?? paragraphStyle
        return AttributedText(string: " ", attributes: [.paragraphStyle: immutable])
    }

    private static func unpackParagraphStyle(_ box: AttributedText) -> NSParagraphStyle {
        (box.attributedString.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle) ?? .default
    }
}

/// Process-wide cache of bold, italic, and resized `UIFont` variants.
enum FontVariants {
    private struct Key: Hashable, Sendable {
        var font: UIFont
        var size: CGFloat
        var bold: Bool
        var italic: Bool
    }

    private static let cache = BoundedCache<Key, UIFont>(limit: 513)

    static func font(_ font: UIFont, size: CGFloat? = nil, bold: Bool = false, italic: Bool = false) -> UIFont {
        let size = size ?? font.pointSize
        guard size != font.pointSize || bold || italic else { return font }
        return cache.value(for: Key(font: font, size: size, bold: bold, italic: italic)) {
            var descriptor = font.fontDescriptor
            var traits = descriptor.symbolicTraits
            if bold {
                traits.insert(.traitBold)
            }
            if italic {
                traits.insert(.traitItalic)
            }
            if traits != descriptor.symbolicTraits, let withTraits = descriptor.withSymbolicTraits(traits) {
                descriptor = withTraits
            }
            let result = UIFont(descriptor: descriptor, size: size)
            guard italic, !result.fontDescriptor.symbolicTraits.contains(.traitItalic) else { return result }
            return UIFont(
                descriptor: descriptor.withMatrix(CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)),
                size: size
            )
        }
    }
}

/// Process-wide bitmap cache for tinted SF Symbols used in text attachments.
enum MarkdownSymbols {
    private struct Key: Hashable, Sendable {
        var name: String
        var pointSize: CGFloat
        var weight: UIImage.SymbolWeight
        var color: UIColor
        var style: TraitCollection.UserInterfaceStyle
        var scale: CGFloat
    }

    private static let cache = BoundedCache<Key, UIImage>(limit: 65)

    static func image(
        name: String,
        pointSize: CGFloat,
        weight: UIImage.SymbolWeight = .regular,
        color: UIColor,
        style: TraitCollection.UserInterfaceStyle,
        scale: CGFloat
    ) -> UIImage? {
        let key = Key(name: name, pointSize: pointSize, weight: weight, color: color, style: style, scale: scale)
        return cache.optionalValue(for: key) {
            let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            guard let symbol = UIImage(systemName: name, withConfiguration: config) else { return nil }
            var traits = TraitCollection()
            traits.userInterfaceStyle = style
            traits.displayScale = scale
            let tinted = symbol.withTintColor(
                color.resolvedColor(with: traits.uiTraitCollection),
                renderingMode: .alwaysOriginal
            )
            return NodeGraphics
                .makeImage(traitCollection: traits, size: tinted.size, opaque: false, scale: scale) { _ in
                    tinted.draw(at: .zero)
                }
        }
    }
}
