import CoreText
import KimeCore
import UIKit

/// A typed key for a Kime text attribute.
public struct TextAttributeKey<Value: Sendable>: Sendable, Hashable {
    public let name: NSAttributedString.Key
    public init(name: NSAttributedString.Key) {
        self.name = name
    }
}

public extension TextAttributeKey where Value == TextShadow {
    static var shadow: Self {
        Self(name: .textShadow)
    }

    static var innerShadow: Self {
        Self(name: .textInnerShadow)
    }
}

public extension TextAttributeKey where Value == TextDecoration {
    static var underline: Self {
        Self(name: .textUnderline)
    }

    static var strikethrough: Self {
        Self(name: .textStrikethrough)
    }
}

public extension TextAttributeKey where Value == TextBorder {
    static var border: Self {
        Self(name: .textBorder)
    }

    static var backgroundBorder: Self {
        Self(name: .textBackgroundBorder)
    }

    static var blockBorder: Self {
        Self(name: .textBlockBorder)
    }
}

public extension TextAttributeKey where Value == TextAttachment {
    static var attachment: Self {
        Self(name: .textAttachment)
    }
}

public extension TextAttributeKey where Value == TextHighlight {
    static var highlight: Self {
        Self(name: .textHighlight)
    }
}

public extension TextAttributeKey where Value == TextBackedString {
    static var backedString: Self {
        Self(name: .textBackedString)
    }
}

public extension TextAttributeKey where Value == TextBinding {
    static var binding: Self {
        Self(name: .textBinding)
    }
}

public extension TextAttributeKey where Value == CGAffineTransform {
    static var glyphTransform: Self {
        Self(name: .textGlyphTransform)
    }
}

public extension NSAttributedString {
    func textAttribute<Value>(key: TextAttributeKey<Value>, index: Int) -> Value? {
        guard length > 0, index >= 0, index <= length else { return nil }
        return attribute(key.name, at: index == length ? index - 1 : index, effectiveRange: nil) as? Value
    }

    func plainText(range: NSRange) -> String? {
        guard range.location != NSNotFound, range.length != NSNotFound else { return nil }
        if range.length == 0 {
            return ""
        }
        let string = string as NSString
        var result = ""
        enumerateAttribute(.textBackedString, in: range, options: []) { value, subrange, _ in
            if let backed = value as? TextBackedString, let backedString = backed.string {
                result += backedString
            } else {
                result += string.substring(with: subrange)
            }
        }
        return result
    }

    var hasUniformAttributes: Bool {
        var shared = true
        var firstAttributes: NSDictionary?
        enumerateAttributes(
            in: NSRange(location: 0, length: length),
            options: .longestEffectiveRangeNotRequired
        ) { attributes, range, stop in
            let dictionary = attributes as NSDictionary
            if range.location == 0 {
                firstAttributes = dictionary
            } else if let firstAttributes, !firstAttributes.isEqual(dictionary) {
                shared = false
                stop.pointee = true
            }
        }
        return shared
    }

    var canDrawWithUIKit: Bool {
        var result = true
        let paragraphStyleTypeID = CTParagraphStyleGetTypeID()
        let colorPairs: [(NSAttributedString.Key, NSAttributedString.Key)] = [
            (ctKey(kCTForegroundColorAttributeName), .foregroundColor),
            (ctKey(kCTStrokeColorAttributeName), .strokeColor),
            (ctKey(kCTUnderlineColorAttributeName), .underlineColor),
        ]
        enumerateAttributes(
            in: NSRange(location: 0, length: length),
            options: .longestEffectiveRangeNotRequired
        ) { attributes, _, stop in
            guard !attributes.isEmpty else { return }
            let hasIncompatible = attributes.keys.contains { uiKitIncompatibleAttributeKeys.contains($0) }
                || colorPairs.contains { attributes[$0.0] != nil && attributes[$0.1] == nil }
                || attributes[.paragraphStyle].map { CFGetTypeID($0 as CFTypeRef) == paragraphStyleTypeID } == true
            if hasIncompatible {
                result = false
                stop.pointee = true
            }
        }
        return result
    }

    static func attachmentString(
        content: TextAttachment.Content?,
        contentMode: UIView.ContentMode,
        width: CGFloat,
        ascent: CGFloat,
        descent: CGFloat
    ) -> NSMutableAttributedString {
        let string = NSMutableAttributedString(string: TextToken.attachment)
        let all = NSRange(location: 0, length: string.length)
        string.set(
            textAttribute: .attachment,
            value: TextAttachment(content: content, contentMode: contentMode),
            range: all
        )
        string.set(
            runDelegate:
            TextRunDelegate(ascent: ascent, descent: descent, width: width).makeCTRunDelegate(),
            range: all
        )
        return string
    }

    static func attachmentString(
        content: TextAttachment.Content?,
        contentMode: UIView.ContentMode,
        attachmentSize: CGSize,
        font: UIFont,
        alignment: TextVerticalAlignment
    ) -> NSMutableAttributedString {
        var ascent: CGFloat
        var descent: CGFloat
        switch alignment {
        case .top:
            ascent = font.ascender
            descent = attachmentSize.height - font.ascender
            if descent < 0 {
                descent = 0; ascent = attachmentSize.height
            }
        case .center:
            let yOffset = font.ascender - (font.ascender - font.descender) * 0.5
            ascent = attachmentSize.height * 0.5 + yOffset
            descent = attachmentSize.height - ascent
            if descent < 0 {
                descent = 0; ascent = attachmentSize.height
            }
        case .bottom:
            ascent = attachmentSize.height + font.descender
            descent = -font.descender
            if ascent < 0 {
                ascent = 0; descent = attachmentSize.height
            }
        }
        return attachmentString(
            content: content,
            contentMode: contentMode,
            width: attachmentSize.width,
            ascent: ascent,
            descent: descent
        )
    }

    static func attachmentString(emojiImage: UIImage, fontSize: CGFloat) -> NSMutableAttributedString? {
        guard fontSize > 0 else { return nil }
        let ascent = TextUtilities.emojiAscent(fontSize: fontSize)
        let descent = TextUtilities.emojiDescent(fontSize: fontSize)
        let bounding = TextUtilities.emojiGlyphBoundingRect(fontSize: fontSize)
        let delegate = TextRunDelegate(ascent: ascent, descent: descent, width: bounding.width + 2 * bounding.minX)
        let attachment = TextAttachment(
            content: .image(image: emojiImage),
            contentMode: .scaleAspectFit,
            contentInsets: UIEdgeInsets(
                top: ascent - (bounding.height + bounding.minY),
                left: bounding.minX,
                bottom: descent + bounding.minY,
                right: bounding.minX
            )
        )
        let string = NSMutableAttributedString(string: TextToken.attachment)
        let all = NSRange(location: 0, length: string.length)
        string.set(textAttribute: .attachment, value: attachment, range: all)
        string.set(runDelegate: delegate.makeCTRunDelegate(), range: all)
        return string
    }
}

public extension NSMutableAttributedString {
    func set<Value>(textAttribute: TextAttributeKey<Value>, value: Value?, range: NSRange) {
        guard let value, !((value as? CGAffineTransform)?.isIdentity ?? false) else {
            removeAttribute(textAttribute.name, range: range)
            return
        }
        addAttribute(textAttribute.name, value: value, range: range)
    }

    func set(runDelegate: CTRunDelegate?, range: NSRange) {
        let key = ctKey(kCTRunDelegateAttributeName)
        if let runDelegate {
            addAttribute(key, value: runDelegate, range: range)
        } else {
            removeAttribute(
                key,
                range: range
            )
        }
    }

    func setTextHighlight(range: NSRange, color: UIColor?, backgroundColor: UIColor?) {
        if let color {
            addAttribute(ctKey(kCTForegroundColorAttributeName), value: color.cgColor, range: range)
            addAttribute(.foregroundColor, value: color, range: range)
        }
        set(textAttribute: .highlight, value: TextHighlight(backgroundColor: backgroundColor), range: range)
    }

    func insert(text: String, location: Int) {
        replaceCharacters(in: NSRange(location: location, length: 0), with: text)
        removeDiscontinuousAttributes(range: NSRange(location: location, length: (text as NSString).length))
    }

    func append(text: String) {
        insert(text: text, location: length)
    }

    func removeDiscontinuousAttributes(range: NSRange) {
        for key in Self.discontinuousAttributeKeys {
            removeAttribute(key, range: range)
        }
    }

    static let discontinuousAttributeKeys: [NSAttributedString.Key] = [
        ctKey(kCTSuperscriptAttributeName),
        ctKey(kCTRunDelegateAttributeName),
        .textBackedString,
        .textBinding,
        .textAttachment,
        ctKey(kCTRubyAnnotationAttributeName),
        .attachment,
    ]
}

private func ctKey(_ name: CFString) -> NSAttributedString.Key {
    NSAttributedString.Key(name as String)
}

private let uiKitIncompatibleAttributeKeys: Set<NSAttributedString.Key> = [
    ctKey(kCTGlyphInfoAttributeName), ctKey(kCTLanguageAttributeName), ctKey(kCTRunDelegateAttributeName),
    ctKey(kCTBaselineClassAttributeName), ctKey(kCTBaselineInfoAttributeName),
    ctKey(kCTBaselineReferenceInfoAttributeName), ctKey(kCTRubyAnnotationAttributeName),
    .textShadow, .textInnerShadow, .textUnderline, .textStrikethrough,
    .textBorder, .textBackgroundBorder, .textBlockBorder,
    .textAttachment, .textHighlight, .textGlyphTransform,
]
