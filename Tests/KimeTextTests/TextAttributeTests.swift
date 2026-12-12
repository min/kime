import CoreText
import Foundation
@testable import KimeText
import Testing
import UIKit

// Custom attributes, attributed-string helpers and utilities of the CoreText engine
// (upstream ASTextAttribute, NSAttributedString+ASText, NSParagraphStyle+ASText, ASTextUtilities).

@Suite struct TextAttributeTests {
    // new: ASTextAttributeGetType classifies UIKit, CoreText and ASText attribute names
    @Test func attributeTypes() {
        #expect(TextAttributeType.of(name: .font) == [.uiKit, .coreText, .kimeText])
        #expect(TextAttributeType.of(name: .foregroundColor) == .uiKit)
        #expect(TextAttributeType
            .of(name: NSAttributedString.Key(kCTForegroundColorAttributeName as String)) == .coreText)
        #expect(TextAttributeType.of(name: .shadow) == [.uiKit, .kimeText])
        #expect(TextAttributeType.of(name: .underlineStyle) == [.uiKit, .coreText])
        #expect(TextAttributeType.of(name: NSAttributedString.Key(kCTRunDelegateAttributeName as String)) == [
            .coreText,
            .kimeText,
        ])
        #expect(TextAttributeType.of(name: .textShadow) == .kimeText)
        #expect(TextAttributeType.of(name: .textAttachment) == .kimeText)
        #expect(TextAttributeType.of(name: NSAttributedString.Key("unknown")) == [])
        #expect(TextAttributeType.of(name: NSAttributedString.Key("")) == [])
    }

    // new: ASText attribute name constants keep upstream's raw values
    @Test func attributeNames() {
        #expect(NSAttributedString.Key.textBackedString.rawValue == "ASTextBackedString")
        #expect(NSAttributedString.Key.textHighlight.rawValue == "ASTextHighlight")
        #expect(NSAttributedString.Key.textGlyphTransform.rawValue == "ASTextGlyphTransform")
        #expect(TextToken.attachment == "\u{FFFC}")
        #expect(TextToken.truncation == "\u{2026}")
    }

    // new: typed attribute accessors round-trip each ASText attribute value
    @Test func typedAttributesRoundTrip() {
        let string = NSMutableAttributedString(string: "abcdef")
        let all = NSRange(location: 0, length: 6)
        let shadow = TextShadow(color: .red, offset: CGSize(width: 1, height: 2), radius: 3)
        let border = TextBorder(lineStyle: .double, lineWidth: 2, strokeColor: .blue)
        let decoration = TextDecoration(style: [.single, .patternDot], width: 1, color: .green)
        string.set(textAttribute: .shadow, value: shadow, range: all)
        string.set(textAttribute: .border, value: border, range: all)
        string.set(textAttribute: .underline, value: decoration, range: all)
        string.set(
            textAttribute: .binding,
            value: TextBinding(deleteConfirm: true),
            range: NSRange(location: 1, length: 2)
        )

        #expect(string.textAttribute(key: .shadow, index: 3) == shadow)
        #expect(string.textAttribute(key: .border, index: 0) == border)
        #expect(string.textAttribute(key: .underline, index: 5) == decoration)
        #expect(string.textAttribute(key: .binding, index: 2) == TextBinding(deleteConfirm: true))
        #expect(string.textAttribute(key: .binding, index: 0) == nil)
        #expect(string.textAttribute(key: .innerShadow, index: 0) == nil)
        #expect(string.textAttribute(key: .shadow, index: 99) == nil)

        string.set(textAttribute: .shadow, value: nil, range: all)
        #expect(string.textAttribute(key: .shadow, index: 3) == nil)
    }

    // new: -as_setTextGlyphTransform:range: removes the attribute for the identity transform
    @Test func identityGlyphTransformIsRemoved() {
        let string = NSMutableAttributedString(string: "abc")
        let all = NSRange(location: 0, length: 3)
        string.set(textAttribute: .glyphTransform, value: CGAffineTransform(rotationAngle: 0.5), range: all)
        #expect(string.textAttribute(key: .glyphTransform, index: 1) == CGAffineTransform(rotationAngle: 0.5))
        string.set(textAttribute: .glyphTransform, value: .identity, range: all)
        #expect(string.attribute(.textGlyphTransform, at: 1, effectiveRange: nil) == nil)
    }

    // new: equal attribute values coalesce into one attribute run
    @Test func equalValuesCoalesce() {
        let string = NSMutableAttributedString(string: "abcdef")
        string.set(
            textAttribute: .border,
            value: TextBorder(fillColor: .red, cornerRadius: 2),
            range: NSRange(location: 0, length: 3)
        )
        string.set(
            textAttribute: .border,
            value: TextBorder(fillColor: .red, cornerRadius: 2),
            range: NSRange(location: 3, length: 3)
        )
        var range = NSRange()
        _ = string.attribute(.textBorder, at: 0, longestEffectiveRange: &range, in: NSRange(location: 0, length: 6))
        #expect(range == NSRange(location: 0, length: 6))
    }

    // new: -as_plainTextForRange: substitutes backed strings
    @Test func plainTextUsesBackedString() {
        let string = NSMutableAttributedString(string: "a\u{FFFC}b")
        string.set(
            textAttribute: .backedString,
            value: TextBackedString(string: ":)"),
            range: NSRange(location: 1, length: 1)
        )
        #expect(string.plainText(range: NSRange(location: 0, length: 3)) == "a:)b")
        #expect(string.plainText(range: NSRange(location: 0, length: 0))?.isEmpty == true)
        #expect(string.plainText(range: NSRange(location: NSNotFound, length: 0)) == nil)
    }

    // new: -as_appendString: / -as_insertString:atIndex: do not extend discontinuous attributes
    @Test func appendingDoesNotExtendDiscontinuousAttributes() {
        let string = NSMutableAttributedString(string: "ab")
        string.set(
            textAttribute: .binding,
            value: TextBinding(deleteConfirm: false),
            range: NSRange(location: 0, length: 2)
        )
        string.addAttribute(.foregroundColor, value: UIColor.red, range: NSRange(location: 0, length: 2))
        string.append(text: "cd")
        #expect(string.string == "abcd")
        #expect(string.textAttribute(key: .binding, index: 3) == nil)
        #expect(string.attribute(.foregroundColor, at: 3, effectiveRange: nil) as? UIColor == .red)
        string.insert(text: "X", location: 1)
        #expect(string.string == "aXbcd")
        #expect(string.textAttribute(key: .binding, index: 1) == nil)
        #expect(string.textAttribute(key: .binding, index: 2) != nil)
    }

    // new: +as_allDiscontinuousAttributeKeys
    @Test func discontinuousKeys() {
        let keys = Set(NSMutableAttributedString.discontinuousAttributeKeys)
        #expect(keys.contains(.textAttachment))
        #expect(keys.contains(.textBinding))
        #expect(keys.contains(.textBackedString))
        #expect(keys.contains(.attachment))
        #expect(keys.contains(NSAttributedString.Key(kCTRunDelegateAttributeName as String)))
        #expect(keys.count == 7)
    }

    // new: -as_isSharedAttributesInAllRange
    @Test func uniformAttributes() {
        let uniform = NSAttributedString(string: "abc", attributes: [.font: Fonts.system()])
        #expect(uniform.hasUniformAttributes)
        let mixed = NSMutableAttributedString(attributedString: uniform)
        mixed.addAttribute(.foregroundColor, value: UIColor.red, range: NSRange(location: 1, length: 1))
        #expect(!mixed.hasUniformAttributes)
    }

    // new: -as_canDrawWithUIKit is false once CoreText-only or ASText attributes are present
    @Test func canDrawWithUIKit() {
        let plain = NSMutableAttributedString(
            string: "abc",
            attributes: [.font: Fonts.system(), .foregroundColor: UIColor.red]
        )
        #expect(plain.canDrawWithUIKit)
        plain.set(
            textAttribute: .underline,
            value: TextDecoration(style: .single),
            range: NSRange(location: 0, length: 1)
        )
        #expect(!plain.canDrawWithUIKit)
    }

    // new: +[ASTextShadow shadowWithNSShadow:] / -nsShadow
    @Test func shadowConversion() {
        let nsShadow = NSShadow()
        nsShadow.shadowOffset = CGSize(width: 2, height: 3)
        nsShadow.shadowBlurRadius = 4
        nsShadow.shadowColor = UIColor.blue
        let shadow = TextShadow(nsShadow: nsShadow)
        #expect(shadow.offset == CGSize(width: 2, height: 3))
        #expect(shadow.radius == 4)
        #expect(shadow.color == .blue)
        #expect(shadow.blendMode == .normal)
        let back = shadow.makeNSShadow()
        #expect(back.shadowOffset == nsShadow.shadowOffset)
        #expect(back.shadowBlurRadius == 4)
        #expect(back.shadowColor as? UIColor == .blue)
    }

    // new: ASTextShadow subShadow nests
    @Test func subShadow() {
        var shadow = TextShadow(color: .black, offset: .zero, radius: 1)
        shadow.subShadow = TextShadow(color: .white, offset: CGSize(width: 1, height: 1), radius: 2)
        #expect(shadow.subShadow?.radius == 2)
        #expect(shadow != TextShadow(color: .black, offset: .zero, radius: 1))
        shadow.subShadow = nil
        #expect(shadow == TextShadow(color: .black, offset: .zero, radius: 1))
    }

    // new: +[ASTextBorder borderWithFillColor:cornerRadius:] / borderWithLineStyle: defaults
    @Test func borderFactories() {
        let fill = TextBorder(fillColor: .red, cornerRadius: 3)
        #expect(fill.fillColor == .red)
        #expect(fill.cornerRadius == 3)
        #expect(fill.insets == UIEdgeInsets(top: -2, left: 0, bottom: 0, right: -2))
        #expect(fill.lineStyle == .single)
        let stroke = TextBorder(lineStyle: .thick, lineWidth: 2, strokeColor: .blue)
        #expect(stroke.strokeWidth == 2)
        #expect(stroke.insets == .zero)
    }

    // new: TextLineStyle splits into basic style and pattern bits
    @Test func lineStyleParts() {
        let style: TextLineStyle = [.double, .patternDashDot]
        #expect(style.basicStyle == .double)
        #expect(style.pattern == .patternDashDot)
    }

    // new: +[ASTextHighlight highlightWithBackgroundColor:] creates a rounded background border
    @Test func highlightWithBackgroundColor() throws {
        let highlight = TextHighlight(backgroundColor: .yellow)
        let border = try #require(highlight.backgroundBorder)
        #expect(border.fillColor == .yellow)
        #expect(border.cornerRadius == 3)
        #expect(border.insets == UIEdgeInsets(top: -2, left: -1, bottom: -2, right: -1))
        #expect(highlight.attributes[.textBackgroundBorder] != nil)
    }

    // new: ASTextHighlight attributes map removals to nil values
    @Test func highlightRemovals() {
        var highlight = TextHighlight()
        highlight.removedAttributes = [.textUnderline]
        highlight.color = .red
        let attributes = highlight.attributes
        #expect(attributes.keys.contains(.textUnderline))
        #expect(attributes[.textUnderline]! == nil)
        #expect(attributes[.foregroundColor] != nil)
    }

    // new: -as_setTextHighlightRange:color:backgroundColor:userInfo: sets color and highlight
    @Test func setTextHighlightRange() {
        let string = NSMutableAttributedString(string: "tap here")
        string.setTextHighlight(range: NSRange(location: 4, length: 4), color: .blue, backgroundColor: .gray)
        #expect(string.attribute(.foregroundColor, at: 5, effectiveRange: nil) as? UIColor == .blue)
        #expect(string.textAttribute(key: .highlight, index: 5)?.backgroundBorder?.fillColor == .gray)
        #expect(string.textAttribute(key: .highlight, index: 0) == nil)
    }

    // new: +as_attachmentStringWithEmojiImage:fontSize: uses Apple Color Emoji metrics; nil for size <= 0
    @Test func emojiAttachmentString() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 10, height: 10)).image { _ in }
        #expect(NSAttributedString.attachmentString(emojiImage: image, fontSize: 0) == nil)
        let string = try #require(NSAttributedString.attachmentString(emojiImage: image, fontSize: 20))
        #expect(string.string == TextToken.attachment)
        #expect(string.textAttribute(key: .attachment, index: 0)?.content == .image(image: image))
        let metrics = Reference.lineMetrics(string)
        // Apple Color Emoji metrics for the 20-point attachment.
        #expect(metrics.ascent == 22)
        #expect(metrics.descent == 6.875)
    }

    // new: TextAttachment equality compares content by identity
    @Test func attachmentEquality() {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
        let other = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }
        #expect(TextAttachment(content: .image(image: image)) == TextAttachment(content: .image(image: image)))
        #expect(TextAttachment(content: .image(image: image)) != TextAttachment(content: .image(image: other)))
        #expect(TextAttachment(content: .image(image: image), contentMode: .center) !=
            TextAttachment(content: .image(image: image)))
    }

    // MARK: Paragraph style

    // new: +[NSParagraphStyle as_styleWithCTStyle:] / -as_CTStyle round-trip
    @Test func paragraphStyleRoundTrip() {
        let style = NSMutableParagraphStyle()
        style.alignment = .center
        style.lineSpacing = 5
        style.paragraphSpacing = 7
        style.firstLineHeadIndent = 3
        style.headIndent = 2
        style.tailIndent = -4
        style.lineBreakMode = .byCharWrapping
        style.minimumLineHeight = 10
        style.maximumLineHeight = 30
        style.lineHeightMultiple = 1.5
        style.baseWritingDirection = .rightToLeft
        style.paragraphSpacingBefore = 6
        let back = NSParagraphStyle.make(ctParagraphStyle: style.makeCTParagraphStyle())
        #expect(back.alignment == .center)
        #expect(back.lineSpacing == 5)
        #expect(back.paragraphSpacing == 7)
        #expect(back.firstLineHeadIndent == 3)
        #expect(back.headIndent == 2)
        #expect(back.tailIndent == -4)
        #expect(back.lineBreakMode == .byCharWrapping)
        #expect(back.minimumLineHeight == 10)
        #expect(back.maximumLineHeight == 30)
        #expect(back.lineHeightMultiple == 1.5)
        #expect(back.baseWritingDirection == .rightToLeft)
        #expect(back.paragraphSpacingBefore == 6)
    }

    // MARK: Utilities

    // new: ASTextIsLinebreakChar / ASTextIsLinebreakString / ASTextLinebreakTailLength
    @Test func linebreakHelpers() {
        for c: unichar in [0x0D, 0x0A, 0x2028, 0x2029] {
            #expect(TextUtilities.isLinebreak(c))
        }
        #expect(!TextUtilities.isLinebreak(unichar(0x20)))
        #expect(TextUtilities.isLinebreak("\n"))
        #expect(TextUtilities.isLinebreak("\r\n"))
        #expect(!TextUtilities.isLinebreak("\n\r"))
        #expect(!TextUtilities.isLinebreak(""))
        #expect(!TextUtilities.isLinebreak("a\n"))
        #expect(TextUtilities.linebreakTailLength("abc\r\n") == 2)
        #expect(TextUtilities.linebreakTailLength("abc\n") == 1)
        #expect(TextUtilities.linebreakTailLength("\u{2029}") == 1)
        #expect(TextUtilities.linebreakTailLength("abc") == 0)
        #expect(TextUtilities.linebreakTailLength("") == 0)
    }

    // new: ASTextEmojiGetAscentWithFontSize / ASTextEmojiGetDescentWithFontSize / ASTextEmojiGetGlyphBoundingRectWithFontSize
    @Test func emojiMetrics() {
        #expect(TextUtilities.emojiAscent(fontSize: 12) == 15)
        #expect(TextUtilities.emojiAscent(fontSize: 20) == 22)
        #expect(TextUtilities.emojiAscent(fontSize: 30) == 30)
        let rect = TextUtilities.emojiGlyphBoundingRect(fontSize: 30)
        #expect(rect.width == 30 && rect.height == 30)
        #expect(abs(rect.minY - -0.1275 * 30) < 0.0001)
        #expect(TextUtilities.fontContainsColorBitmapGlyphs(CTFontCreateWithName(
            "AppleColorEmoji" as CFString,
            20,
            nil
        )))
        #expect(!TextUtilities.fontContainsColorBitmapGlyphs(Fonts.system() as CTFont))
    }

    // new: ASTextCGRectFitWithContentMode
    @Test func rectFittingContentMode() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 50)
        let size = CGSize(width: 20, height: 20)
        #expect(TextUtilities.rect(rect, fitting: size, contentMode: .scaleToFill) == rect)
        #expect(TextUtilities.rect(rect, fitting: size, contentMode: .scaleAspectFit) == CGRect(
            x: 25,
            y: 0,
            width: 50,
            height: 50
        ))
        #expect(TextUtilities.rect(rect, fitting: size, contentMode: .scaleAspectFill) == CGRect(
            x: 0,
            y: -25,
            width: 100,
            height: 100
        ))
        #expect(TextUtilities.rect(rect, fitting: size, contentMode: .center) == CGRect(
            x: 40,
            y: 15,
            width: 20,
            height: 20
        ))
        #expect(TextUtilities.rect(rect, fitting: size, contentMode: .topLeft) == CGRect(
            x: 0,
            y: 0,
            width: 20,
            height: 20
        ))
        #expect(TextUtilities.rect(rect, fitting: size, contentMode: .bottomRight) == CGRect(
            x: 80,
            y: 30,
            width: 20,
            height: 20
        ))
    }

    // MARK: AttributedText

    // new: AttributedText owns an immutable copy of its input
    @Test func attributedTextCopiesInput() {
        let mutable = NSMutableAttributedString(string: "abc")
        let text = AttributedText(attributedString: mutable)
        mutable.append(NSAttributedString(string: "def"))
        #expect(text.string == "abc")
        #expect(text.length == 3)
        #expect(!(text.attributedString is NSMutableAttributedString) || text.attributedString !== mutable)
        #expect(AttributedText(string: "abc") == text)
        #expect(AttributedText(string: "abc").hashValue == text.hashValue)
        #expect(AttributedText.empty.isEmpty)
    }
}
