import Foundation
import UIKit

// Conveniences for building `AttributedText` from Swift strings and `AttributedString`.

extension AttributedText: ExpressibleByStringLiteral, ExpressibleByStringInterpolation {
    /// A string with no attributes: `textNode.attributedText = "Hello"`.
    public init(stringLiteral value: String) {
        self.init(string: value)
    }
}

public extension AttributedText {
    /// A string with a font, a foreground colour and, optionally, a paragraph alignment and line
    /// break mode; `nil` leaves the attribute out (the text engine's default).
    init(
        string: String,
        font: UIFont? = nil,
        color: UIColor? = nil,
        alignment: NSTextAlignment? = nil,
        lineBreakMode: NSLineBreakMode? = nil
    ) {
        var attributes: [NSAttributedString.Key: Any] = [:]
        if let font {
            attributes[.font] = font
        }
        if let color {
            attributes[.foregroundColor] = color
        }
        if alignment != nil || lineBreakMode != nil {
            let paragraph = NSMutableParagraphStyle()
            if let alignment {
                paragraph.alignment = alignment
            }
            if let lineBreakMode {
                paragraph.lineBreakMode = lineBreakMode
            }
            attributes[.paragraphStyle] = paragraph
        }
        self.init(string: string, attributes: attributes.isEmpty ? nil : attributes)
    }

    /// A string with the attributes of a Swift `AttributedString`, converted with the UIKit
    /// attribute scope (fonts, colours, paragraph styles, links), falling back to the Foundation
    /// scope when the UIKit conversion fails.
    init(swiftAttributedString: AttributedString) {
        let converted = (try? NSAttributedString(swiftAttributedString, including: \.uiKit)) ??
            NSAttributedString(swiftAttributedString)
        self.init(attributedString: converted)
    }

    /// The string as a Swift `AttributedString` (UIKit attribute scope).
    var swiftAttributedString: AttributedString {
        (try? AttributedString(attributedString, including: \.uiKit)) ?? AttributedString(attributedString)
    }

    /// The concatenation of two strings, each keeping its attributes.
    static func + (lhs: AttributedText, rhs: AttributedText) -> AttributedText {
        let result = lhs.mutableCopy()
        result.append(rhs.attributedString)
        return AttributedText(attributedString: result)
    }
}
