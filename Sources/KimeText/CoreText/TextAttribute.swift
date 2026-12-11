import CoreGraphics
import CoreText
import KimeCore
import UIKit

// MARK: - Enums

/// Which text systems understand an attribute.
public struct TextAttributeType: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let uiKit = TextAttributeType(rawValue: 1 << 0)
    public static let coreText = TextAttributeType(rawValue: 1 << 1)
    public static let kimeText = TextAttributeType(rawValue: 1 << 2)

    public static func of(name: NSAttributedString.Key) -> TextAttributeType {
        name.rawValue.isEmpty ? [] : (attributeTypes[name] ?? [])
    }

    private static let attributeTypes: [NSAttributedString.Key: TextAttributeType] = {
        let all: TextAttributeType = [.uiKit, .coreText, .kimeText]
        let coreTextKime: TextAttributeType = [.coreText, .kimeText]
        let uiKitKime: TextAttributeType = [.uiKit, .kimeText]
        let uiKitCoreText: TextAttributeType = [.uiKit, .coreText]
        func ct(_ name: CFString) -> NSAttributedString.Key {
            NSAttributedString.Key(name as String)
        }
        let entries: [(NSAttributedString.Key, TextAttributeType)] = [
            (.font, all), (.kern, all), (.foregroundColor, .uiKit),
            (ct(kCTForegroundColorAttributeName), .coreText),
            (ct(kCTForegroundColorFromContextAttributeName), .coreText),
            (.backgroundColor, .uiKit), (.strokeWidth, all), (.strokeColor, .uiKit),
            (ct(kCTStrokeColorAttributeName), coreTextKime), (.shadow, uiKitKime),
            (.strikethroughStyle, .uiKit), (.underlineStyle, uiKitCoreText),
            (ct(kCTUnderlineColorAttributeName), .coreText), (.ligature, all),
            (ct(kCTSuperscriptAttributeName), .uiKit), (.verticalGlyphForm, all),
            (ct(kCTGlyphInfoAttributeName), coreTextKime), (ct(kCTRunDelegateAttributeName), coreTextKime),
            (ct(kCTBaselineClassAttributeName), coreTextKime), (ct(kCTBaselineInfoAttributeName), coreTextKime),
            (ct(kCTBaselineReferenceInfoAttributeName), coreTextKime), (
                ct(kCTWritingDirectionAttributeName),
                coreTextKime
            ),
            (.paragraphStyle, all), (.strikethroughColor, .uiKit), (.underlineColor, .uiKit),
            (.textEffect, .uiKit), (.obliqueness, .uiKit), (.expansion, .uiKit),
            (ct(kCTLanguageAttributeName), coreTextKime), (.baselineOffset, .uiKit), (.writingDirection, all),
            (.attachment, .uiKit), (.link, .uiKit), (ct(kCTRubyAnnotationAttributeName), .coreText),
            (.textBackedString, .kimeText), (.textBinding, .kimeText), (.textShadow, .kimeText),
            (.textInnerShadow, .kimeText), (.textUnderline, .kimeText), (.textStrikethrough, .kimeText),
            (.textBorder, .kimeText), (.textBackgroundBorder, .kimeText), (.textBlockBorder, .kimeText),
            (.textAttachment, .kimeText), (.textHighlight, .kimeText), (.textGlyphTransform, .kimeText),
        ]
        return Dictionary(entries, uniquingKeysWith: { _, newer in newer })
    }()
}

/// Line style for decorations and borders (similar to `NSUnderlineStyle`).
public struct TextLineStyle: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    public static let none: TextLineStyle = []
    public static let single = TextLineStyle(rawValue: 0x01)
    public static let thick = TextLineStyle(rawValue: 0x02)
    public static let double = TextLineStyle(rawValue: 0x09)

    public static let patternSolid: TextLineStyle = []
    public static let patternDot = TextLineStyle(rawValue: 0x100)
    public static let patternDash = TextLineStyle(rawValue: 0x200)
    public static let patternDashDot = TextLineStyle(rawValue: 0x300)
    public static let patternDashDotDot = TextLineStyle(rawValue: 0x400)
    public static let patternCircleDot = TextLineStyle(rawValue: 0x900)

    public var basicStyle: TextLineStyle {
        TextLineStyle(rawValue: rawValue & 0xFF)
    }

    public var pattern: TextLineStyle {
        TextLineStyle(rawValue: rawValue & 0xF00)
    }
}

/// Vertical alignment of an attachment relative to a font.
public enum TextVerticalAlignment: Int, Sendable, Hashable {
    case top = 0, center = 1, bottom = 2
}

/// A set of edges.
public struct TextDirection: OptionSet, Sendable, Hashable {
    public let rawValue: UInt
    public init(rawValue: UInt) {
        self.rawValue = rawValue
    }

    public static let top = TextDirection(rawValue: 1 << 0)
    public static let right = TextDirection(rawValue: 1 << 1)
    public static let bottom = TextDirection(rawValue: 1 << 2)
    public static let left = TextDirection(rawValue: 1 << 3)
}

/// Which part of a line is replaced by the truncation token.
public enum TextTruncationType: Int, Sendable, Hashable {
    case none = 0, start = 1, end = 2, middle = 3
}

// MARK: - Attribute names and tokens

public extension NSAttributedString.Key {
    static let textBackedString = NSAttributedString.Key("ASTextBackedString")
    static let textBinding = NSAttributedString.Key("ASTextBinding")
    static let textShadow = NSAttributedString.Key("ASTextShadow")
    static let textInnerShadow = NSAttributedString.Key("ASTextInnerShadow")
    static let textUnderline = NSAttributedString.Key("ASTextUnderline")
    static let textStrikethrough = NSAttributedString.Key("ASTextStrikethrough")
    static let textBorder = NSAttributedString.Key("ASTextBorder")
    static let textBackgroundBorder = NSAttributedString.Key("ASTextBackgroundBorder")
    static let textBlockBorder = NSAttributedString.Key("ASTextBlockBorder")
    static let textAttachment = NSAttributedString.Key("ASTextAttachment")
    static let textHighlight = NSAttributedString.Key("ASTextHighlight")
    static let textGlyphTransform = NSAttributedString.Key("ASTextGlyphTransform")
}

public enum TextToken {
    public static let attachment = "\u{FFFC}"
    public static let truncation = "\u{2026}"
}

// MARK: - Attribute values

/// Plain text that backs a range, used when copying.
public struct TextBackedString: Sendable, Hashable {
    public var string: String?
    public init(string: String?) {
        self.string = string
    }
}

/// Binds a range of characters together so selection and editing treat it as one character.
public struct TextBinding: Sendable, Hashable {
    public var deleteConfirm: Bool
    public init(deleteConfirm: Bool) {
        self.deleteConfirm = deleteConfirm
    }
}

/// A text shadow, like `NSShadow` with blend mode and stacked sub-shadow.
public struct TextShadow: Sendable, Hashable {
    public var color: UIColor?
    public var offset: CGSize
    public var radius: CGFloat
    public var blendMode: CGBlendMode

    public var subShadow: TextShadow? {
        get { _subShadow.first }
        set { _subShadow = newValue.map { [$0] } ?? [] }
    }

    private var _subShadow: [TextShadow] = []

    public init(color: UIColor? = nil, offset: CGSize = .zero, radius: CGFloat = 0, blendMode: CGBlendMode = .normal) {
        self.color = color
        self.offset = offset
        self.radius = radius
        self.blendMode = blendMode
    }

    public init(nsShadow: NSShadow) {
        self.init(offset: nsShadow.shadowOffset, radius: nsShadow.shadowBlurRadius)
        if let color = nsShadow.shadowColor {
            if let uiColor = color as? UIColor {
                self.color = uiColor
            } else if CFGetTypeID(color as CFTypeRef) == CGColor.typeID {
                self.color = UIColor(cgColor: color as! CGColor)
            }
        }
    }

    public func makeNSShadow() -> NSShadow {
        let shadow = NSShadow()
        shadow.shadowOffset = offset
        shadow.shadowBlurRadius = radius
        shadow.shadowColor = color
        return shadow
    }
}

/// An underline or strikethrough.
public struct TextDecoration: Sendable, Hashable {
    public var style: TextLineStyle
    public var width: CGFloat?
    public var color: UIColor?
    public var shadow: TextShadow?

    public init(style: TextLineStyle, width: CGFloat? = nil, color: UIColor? = nil, shadow: TextShadow? = nil) {
        self.style = style
        self.width = width
        self.color = color
        self.shadow = shadow
    }
}

/// A border around, or background behind, a range of text.
public struct TextBorder: Sendable, Hashable {
    public var lineStyle: TextLineStyle = .single
    public var strokeWidth: CGFloat = 0
    public var strokeColor: UIColor?
    public var lineJoin: CGLineJoin = .miter
    public var insets: UIEdgeInsets = .zero
    public var cornerRadius: CGFloat = 0
    public var shadow: TextShadow?
    public var fillColor: UIColor?

    public init() {}

    public init(lineStyle: TextLineStyle, lineWidth: CGFloat, strokeColor: UIColor?) {
        self.lineStyle = lineStyle
        strokeWidth = lineWidth
        self.strokeColor = strokeColor
    }

    public init(fillColor: UIColor?, cornerRadius: CGFloat) {
        self.fillColor = fillColor
        self.cornerRadius = cornerRadius
        insets = UIEdgeInsets(top: -2, left: 0, bottom: 0, right: -2)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(lineStyle)
        hasher.combine(strokeWidth)
        hasher.combine(strokeColor)
        hasher.combine(lineJoin)
        hasher.combine(insets.top)
        hasher.combine(insets.left)
        hasher.combine(insets.bottom)
        hasher.combine(insets.right)
        hasher.combine(cornerRadius)
        hasher.combine(shadow)
        hasher.combine(fillColor)
    }
}

/// Content placed at an attachment token.
public struct TextAttachment: Sendable, Hashable {
    public enum Content: Sendable, Hashable {
        case image(image: UIImage)
        case view(view: UIView)

        public static func == (lhs: Content, rhs: Content) -> Bool {
            switch (lhs, rhs) {
            case (.image(let a), .image(let b)): a === b
            case (.view(let a), .view(let b)): a === b
            default: false
            }
        }

        public func hash(into hasher: inout Hasher) {
            switch self {
            case .image(let image): hasher.combine(ObjectIdentifier(image))
            case .view(let view): hasher.combine(ObjectIdentifier(view))
            }
        }
    }

    public var content: Content?
    public var contentMode: UIView.ContentMode
    public var contentInsets: UIEdgeInsets

    public init(
        content: Content?,
        contentMode: UIView.ContentMode = .scaleToFill,
        contentInsets: UIEdgeInsets = .zero
    ) {
        self.content = content
        self.contentMode = contentMode
        self.contentInsets = contentInsets
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(content)
        hasher.combine(contentMode)
        hasher.combine(contentInsets.top)
        hasher.combine(contentInsets.left)
        hasher.combine(contentInsets.bottom)
        hasher.combine(contentInsets.right)
    }
}

/// Attributes applied to a highlighted text range.
public struct TextHighlight: Sendable, Hashable {
    public var font: UIFont?
    public var color: UIColor?
    public var strokeWidth: CGFloat?
    public var strokeColor: UIColor?
    public var shadow: TextShadow?
    public var innerShadow: TextShadow?
    public var underline: TextDecoration?
    public var strikethrough: TextDecoration?
    public var backgroundBorder: TextBorder?
    public var border: TextBorder?
    public var attachment: TextAttachment?
    public var removedAttributes: Set<NSAttributedString.Key> = []

    public init() {}

    public init(backgroundColor: UIColor?) {
        var border = TextBorder()
        border.insets = UIEdgeInsets(top: -2, left: -1, bottom: -2, right: -1)
        border.cornerRadius = 3
        border.fillColor = backgroundColor
        backgroundBorder = border
    }

    public var attributes: [NSAttributedString.Key: (any Sendable)?] {
        var result: [NSAttributedString.Key: (any Sendable)?] = [:]
        for key in removedAttributes {
            result[key] = .some(nil)
        }
        if let font {
            result[.font] = font
        }
        if let color {
            result[.foregroundColor] = color
            result[NSAttributedString.Key(kCTForegroundColorAttributeName as String)] = color.cgColor
        }
        if let strokeWidth {
            result[.strokeWidth] = strokeWidth
        }
        if let strokeColor {
            result[.strokeColor] = strokeColor
            result[NSAttributedString.Key(kCTStrokeColorAttributeName as String)] = strokeColor.cgColor
        }
        if let shadow {
            result[.textShadow] = shadow
        }
        if let innerShadow {
            result[.textInnerShadow] = innerShadow
        }
        if let underline {
            result[.textUnderline] = underline
        }
        if let strikethrough {
            result[.textStrikethrough] = strikethrough
        }
        if let backgroundBorder {
            result[.textBackgroundBorder] = backgroundBorder
        }
        if let border {
            result[.textBorder] = border
        }
        if let attachment {
            result[.textAttachment] = attachment
        }
        return result
    }
}
