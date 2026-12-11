import CoreText
import Foundation
@testable import KimeText
import Testing
import UIKit

@Suite struct TextKitCoreTextAdditionsTests {
    // upstream: ASTextKitCoreTextAdditionsTests.testAttributeCleansing
    @Test func attributeCleansing() {
        let string = NSMutableAttributedString(string: "Test", attributes: [.font: Fonts.system(12)])
        let blue = UIColor.blue.cgColor
        string.addAttribute(
            NSAttributedString.Key(kCTForegroundColorAttributeName as String),
            value: blue,
            range: NSRange(location: 0, length: string.length)
        )
        let cleansed = TextKitCoreTextAdditions.cleansingCoreTextAttributes(from: string)
        let color = cleansed.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
        #expect(color == UIColor(cgColor: blue), "Expected the CoreText foreground color to become a UIKit one")
    }

    // upstream: ASTextKitCoreTextAdditionsTests.testNoAttributeCleansing
    @Test func noAttributeCleansing() {
        let string = NSAttributedString(
            string: "Test",
            attributes: [.font: Fonts.system(12), .foregroundColor: UIColor.blue]
        )
        let cleansed = TextKitCoreTextAdditions.cleansingCoreTextAttributes(from: string)
        #expect(
            string.isEqual(to: cleansed),
            "Expected the output to equal the input when there are no CoreText attributes"
        )
    }

    // upstream: ASTextKitCoreTextAdditionsTests.testNSParagraphStyleNoCleansing
    @Test func paragraphStyleNoCleansing() throws {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 10
        // The underline style flags the unsupported-CoreText-attribute check.
        let string = NSAttributedString(
            string: "Test",
            attributes: [.paragraphStyle: style, .underlineStyle: NSUnderlineStyle.single.rawValue]
        )
        let cleansed = TextKitCoreTextAdditions.cleansingCoreTextAttributes(from: string)
        let cleansedStyle = try #require(cleansed.attribute(
            .paragraphStyle,
            at: 0,
            effectiveRange: nil
        ) as? NSParagraphStyle)
        #expect(abs(cleansedStyle.lineSpacing - style.lineSpacing) < 0.0001)
    }

    // new: ASAttributedStringAttributeIsUnsupportedCoreTextAttribute
    @Test func unsupportedAttributes() {
        #expect(TextKitCoreTextAdditions
            .isUnsupportedCoreTextAttribute(NSAttributedString.Key(kCTRunDelegateAttributeName as String)))
        #expect(TextKitCoreTextAdditions
            .isUnsupportedCoreTextAttribute(NSAttributedString
                .Key(kCTForegroundColorFromContextAttributeName as String)))
        #expect(TextKitCoreTextAdditions
            .isUnsupportedCoreTextAttribute(NSAttributedString.Key(kCTUnderlineColorAttributeName as String)))
        #expect(!TextKitCoreTextAdditions.isUnsupportedCoreTextAttribute(.font))
        #expect(!TextKitCoreTextAdditions
            .isUnsupportedCoreTextAttribute(NSAttributedString.Key(kCTForegroundColorAttributeName as String)))
    }

    // new: NSAttributedStringAttributesForCoreTextAttributes converts colors and drops unsupported keys
    @Test func attributeConversion() {
        let converted = TextKitCoreTextAdditions.attributedStringAttributes(forCoreTextAttributes: [
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): UIColor.red.cgColor,
            NSAttributedString.Key(kCTStrokeColorAttributeName as String): UIColor.green.cgColor,
            NSAttributedString.Key(kCTStrokeWidthAttributeName as String): 2,
            NSAttributedString.Key(kCTRunDelegateAttributeName as String): "dropped",
        ])
        #expect(converted[.foregroundColor] as? UIColor == UIColor(cgColor: UIColor.red.cgColor))
        #expect(converted[.strokeColor] as? UIColor == UIColor(cgColor: UIColor.green.cgColor))
        #expect((converted[.strokeWidth] as? NSNumber)?.doubleValue == 2)
        #expect(converted[NSAttributedString.Key(kCTRunDelegateAttributeName as String)] == nil)
    }

    // new: +[NSParagraphStyle paragraphStyleWithCTParagraphStyle:] keeps the supported settings
    @Test func paragraphStyleFromCoreText() {
        var alignment = CTTextAlignment.center
        var lineSpacing: CGFloat = 4
        var headIndent: CGFloat = 6
        let ctStyle = withUnsafeBytes(of: &alignment) { a in
            withUnsafeBytes(of: &lineSpacing) { l in
                withUnsafeBytes(of: &headIndent) { h in
                    let settings = [
                        CTParagraphStyleSetting(
                            spec: .alignment,
                            valueSize: MemoryLayout<CTTextAlignment>.size,
                            value: a.baseAddress!
                        ),
                        CTParagraphStyleSetting(
                            spec: .lineSpacingAdjustment,
                            valueSize: MemoryLayout<CGFloat>.size,
                            value: l.baseAddress!
                        ),
                        CTParagraphStyleSetting(
                            spec: .headIndent,
                            valueSize: MemoryLayout<CGFloat>.size,
                            value: h.baseAddress!
                        ),
                    ]
                    return CTParagraphStyleCreate(settings, settings.count)
                }
            }
        }
        let style = NSParagraphStyle.textKitParagraphStyle(from: ctStyle)
        #expect(style.alignment == .center)
        #expect(style.headIndent == 6)
    }
}
