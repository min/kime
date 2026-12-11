import Foundation
@testable import KimeText
import Testing
import UIKit

@Suite struct TextKitFontSizeAdjusterTests {
    // upstream: ASFontSizeAdjusterTests.testFontSizeAdjusterAttributes
    @Test func fontSizeAdjusterAttributes() throws {
        let style = NSMutableParagraphStyle()
        style.lineHeightMultiple = 2
        style.lineSpacing = 2
        style.paragraphSpacing = 4
        style.firstLineHeadIndent = 6
        style.headIndent = 8
        style.tailIndent = 10
        style.minimumLineHeight = 12
        style.maximumLineHeight = 14
        let string = NSMutableAttributedString(
            string: "Lorem ipsum dolor sit amet",
            attributes: [.paragraphStyle: style]
        )

        TextKitFontSizeAdjuster.adjustFontSize(in: string, scaleFactor: 0.5)

        let adjusted = try #require(string.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        #expect(adjusted.lineHeightMultiple == 2)
        #expect(adjusted.lineSpacing == 1)
        #expect(adjusted.paragraphSpacing == 2)
        #expect(adjusted.firstLineHeadIndent == 3)
        #expect(adjusted.headIndent == 4)
        #expect(adjusted.tailIndent == 5)
        #expect(adjusted.minimumLineHeight == 6)
        #expect(adjusted.maximumLineHeight == 7)
    }

    // new: +[ASTextKitFontSizeAdjuster adjustFontSizeForAttributeString:withScaleFactor:] scales fonts
    @Test func fontsAreScaled() {
        let string = NSMutableAttributedString(string: "ab", attributes: [.font: Fonts.system(20)])
        string.addAttribute(.font, value: Fonts.system(10), range: NSRange(location: 1, length: 1))
        TextKitFontSizeAdjuster.adjustFontSize(in: string, scaleFactor: 0.5)
        #expect((string.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)?.pointSize == 10)
        #expect((string.attribute(.font, at: 1, effectiveRange: nil) as? UIFont)?.pointSize == 5)
    }

    // new: -[ASTextKitFontSizeAdjuster scaleFactor] is 1 when the text fits and the first fitting
    // factor otherwise
    @Test func scaleFactorChoice() {
        let text = AttributedText(attributedString: attributed(
            "A fairly long single line of text",
            font: Fonts.system(20)
        ))
        func factor(width: CGFloat) -> CGFloat {
            let attributes = TextKitAttributes(
                attributedString: text,
                maximumNumberOfLines: 1,
                pointSizeScaleFactors: [0.75, 0.5, 0.25]
            )
            let size = CGSize(width: width, height: 1000)
            let context = TextKitContext(
                attributedString: text,
                tintColor: nil,
                lineBreakMode: .byWordWrapping,
                maximumNumberOfLines: 1,
                exclusionPaths: [],
                constrainedSize: size
            )
            return TextKitFontSizeAdjuster(context: context, constrainedSize: size, attributes: attributes).scaleFactor
        }
        let full = Reference.lineMetrics(attributed("A fairly long single line of text", font: Fonts.system(20))).width
        #expect(factor(width: full + 20) == 1)
        #expect(factor(width: full * 0.6) == 0.5)
        let renderer = TextKitRenderer(
            attributes: TextKitAttributes(
                attributedString: text,
                maximumNumberOfLines: 1,
                pointSizeScaleFactors: [0.75, 0.5, 0.25]
            ),
            constrainedSize: CGSize(width: full * 0.6, height: 1000)
        )
        #expect(renderer.currentScaleFactor == 0.5)
    }
}
