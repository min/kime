import CoreText
import UIKit

/// Converts CoreText attributes to their UIKit (`NSAttributedString`) equivalents for TextKit.
package enum TextKitCoreTextAdditions {
    package static func isUnsupportedCoreTextAttribute(_ name: NSAttributedString.Key) -> Bool {
        unsupportedAttributes.contains(name)
    }

    package static func attributedStringAttributes(
        forCoreTextAttributes attributes: [NSAttributedString.Key: Any]
    ) -> [NSAttributedString.Key: Any] {
        var clean: [NSAttributedString.Key: Any] = [:]
        clean.reserveCapacity(attributes.count)
        for (key, value) in attributes {
            switch key {
            case Keys.font:
                if let font = value as? UIFont {
                    clean[.font] = font
                } else if CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID() {
                    clean[.font] = (value as! CTFont) as UIFont
                }
            case Keys.kern: clean[.kern] = value
            case Keys.ligature: clean[.ligature] = value
            case Keys.foregroundColor: if let color = uiColor(value) {
                    clean[.foregroundColor] = color
                }
            case Keys.paragraphStyle:
                if let style = value as? NSParagraphStyle {
                    clean[.paragraphStyle] = style
                } else if CFGetTypeID(value as CFTypeRef) == CTParagraphStyleGetTypeID() {
                    clean[.paragraphStyle] = NSParagraphStyle.textKitParagraphStyle(from: value as! CTParagraphStyle)
                }
            case Keys.strokeWidth: clean[.strokeWidth] = value
            case Keys.strokeColor: if let color = uiColor(value) {
                    clean[.strokeColor] = color
                }
            case Keys.underlineStyle: clean[.underlineStyle] = value
            case Keys.verticalForms:
                clean[.verticalGlyphForm] = NSNumber(value: (value as? NSNumber)?.boolValue == true ? 1 : 0)
            default:
                if !isUnsupportedCoreTextAttribute(key) {
                    clean[key] = value
                }
            }
        }
        return clean
    }

    package static func cleansingCoreTextAttributes(from string: NSAttributedString) -> NSAttributedString {
        let fullRange = NSRange(location: 0, length: string.length)
        var containsCoreTextAttributes = false
        string.enumerateAttributes(in: fullRange) { attributes, _, stop in
            if attributes.keys.contains(where: coreTextAttributes.contains) {
                containsCoreTextAttributes = true
                stop.pointee = true
            }
        }
        guard containsCoreTextAttributes else { return string.copy() as! NSAttributedString }

        let clean = NSMutableAttributedString(string: string.string)
        string.enumerateAttributes(in: fullRange) { attributes, range, _ in
            clean.addAttributes(attributedStringAttributes(forCoreTextAttributes: attributes), range: range)
        }
        return clean
    }

    private enum Keys {
        static let font = NSAttributedString.Key(kCTFontAttributeName as String)
        static let kern = NSAttributedString.Key(kCTKernAttributeName as String)
        static let ligature = NSAttributedString.Key(kCTLigatureAttributeName as String)
        static let foregroundColor = NSAttributedString.Key(kCTForegroundColorAttributeName as String)
        static let foregroundColorFromContext = NSAttributedString
            .Key(kCTForegroundColorFromContextAttributeName as String)
        static let paragraphStyle = NSAttributedString.Key(kCTParagraphStyleAttributeName as String)
        static let strokeWidth = NSAttributedString.Key(kCTStrokeWidthAttributeName as String)
        static let strokeColor = NSAttributedString.Key(kCTStrokeColorAttributeName as String)
        static let underlineStyle = NSAttributedString.Key(kCTUnderlineStyleAttributeName as String)
        static let underlineColor = NSAttributedString.Key(kCTUnderlineColorAttributeName as String)
        static let verticalForms = NSAttributedString.Key(kCTVerticalFormsAttributeName as String)
        static let runDelegate = NSAttributedString.Key(kCTRunDelegateAttributeName as String)
        static let baselineClass = NSAttributedString.Key(kCTBaselineClassAttributeName as String)
        static let baselineInfo = NSAttributedString.Key(kCTBaselineInfoAttributeName as String)
        static let baselineReferenceInfo = NSAttributedString.Key(kCTBaselineReferenceInfoAttributeName as String)
    }

    private static let coreTextAttributes: Set<NSAttributedString.Key> = [
        Keys.foregroundColor, Keys.foregroundColorFromContext, Keys.strokeColor, Keys.underlineStyle,
        Keys.verticalForms, Keys.runDelegate, Keys.baselineClass, Keys.baselineInfo,
        Keys.baselineReferenceInfo, Keys.underlineColor, Keys.paragraphStyle,
    ]

    private static let unsupportedAttributes: Set<NSAttributedString.Key> = [
        Keys.foregroundColorFromContext, Keys.runDelegate, Keys.baselineClass, Keys.baselineInfo,
        Keys.baselineReferenceInfo, Keys.underlineColor,
    ]

    private static func uiColor(_ value: Any) -> UIColor? {
        if let color = value as? UIColor {
            return color
        }
        if CFGetTypeID(value as CFTypeRef) == CGColor.typeID {
            return UIColor(cgColor: value as! CGColor)
        }
        return nil
    }
}

package extension NSParagraphStyle {
    static func textKitParagraphStyle(from coreTextParagraphStyle: CTParagraphStyle) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()

        func value<T>(_ specifier: CTParagraphStyleSpecifier, _ initial: T) -> T? {
            var result = initial
            let found = withUnsafeMutableBytes(of: &result) { buffer in
                guard let base = buffer.baseAddress else { return false }
                return CTParagraphStyleGetValueForSpecifier(coreTextParagraphStyle, specifier, buffer.count, base)
            }
            return found ? result : nil
        }

        if let alignment = value(.alignment, CTTextAlignment.natural) {
            style.alignment = NSTextAlignment(alignment)
        }
        if let indent = value(.firstLineHeadIndent, CGFloat(0)) {
            style.firstLineHeadIndent = indent
        }
        if let indent = value(.headIndent, CGFloat(0)) {
            style.headIndent = indent
        }
        if let indent = value(.tailIndent, CGFloat(0)) {
            style.tailIndent = indent
        }
        if let mode = value(.lineBreakMode, CTLineBreakMode.byWordWrapping),
           let lineBreakMode = NSLineBreakMode(rawValue: Int(mode.rawValue)) {
            style.lineBreakMode = lineBreakMode
        }
        if let multiple = value(.lineHeightMultiple, CGFloat(0)) {
            style.lineHeightMultiple = multiple
        }
        if let height = value(.maximumLineHeight, CGFloat(0)) {
            style.maximumLineHeight = height
        }
        if let height = value(.minimumLineHeight, CGFloat(0)) {
            style.minimumLineHeight = height
        }

        for specifier in [CTParagraphStyleSpecifier.minimumLineSpacing, .maximumLineSpacing, .lineSpacingAdjustment] {
            if let spacing = value(specifier, CGFloat(0)), abs(spacing) > CGFloat(Float.ulpOfOne) {
                style.lineSpacing = spacing
                break
            }
        }

        if let spacing = value(.paragraphSpacing, CGFloat(0)) {
            style.paragraphSpacing = spacing
        }
        if let spacing = value(.paragraphSpacingBefore, CGFloat(0)) {
            style.paragraphSpacingBefore = spacing
        }
        if let direction = value(.baseWritingDirection, CTWritingDirection.natural),
           let writingDirection = NSWritingDirection(rawValue: Int(direction.rawValue)) {
            style.baseWritingDirection = writingDirection
        }
        return style
    }
}
