import Foundation
@testable import KimeNodes
import KimeText
import Testing
import UIKit

// Group: T (text). New: `TextNodeSupport.composedTruncationText` reuses recent compositions when
// its inputs are the same; every input must still be honoured.

@Suite struct TextNodeComposedTruncationTests {
    private func text(_ string: String, font: UIFont, color: UIColor = .black) -> AttributedText {
        AttributedText(attributedString: NSAttributedString(
            string: string,
            attributes: [.font: font, .foregroundColor: color]
        ))
    }

    private func compose(
        truncation: AttributedText? = nil,
        additional: AttributedText? = nil,
        text: AttributedText?
    ) -> NSAttributedString {
        TextNodeSupport.composedTruncationText(
            truncation: truncation, additionalMessage: additional, text: text, cleansingCoreText: false
        ).attributedString
    }

    @Test func takesTheStyleOfTheEndOfEachText() {
        let small = UIFont.systemFont(ofSize: 10)
        let large = UIFont.systemFont(ofSize: 30)
        for _ in 0..<2 {
            let first = compose(text: text("one", font: small))
            #expect(first.string == "\u{2026}")
            #expect(first.attribute(.font, at: 0, effectiveRange: nil) as? UIFont == small)

            let second = compose(text: text("two", font: large))
            #expect(second.attribute(.font, at: 0, effectiveRange: nil) as? UIFont == large)

            let red = compose(text: text("two", font: large, color: .red))
            #expect(red.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor == .red)
        }
    }

    @Test func honoursTheTruncationTextAndMessage() {
        let font = UIFont.systemFont(ofSize: 12)
        let body = text("body", font: font)
        #expect(compose(text: body).string == "\u{2026}")
        #expect(compose(truncation: AttributedText(string: "More"), text: body).string == "More")
        #expect(compose(additional: AttributedText(string: "Read"), text: body).string == "Read")
        #expect(compose(truncation: AttributedText(string: "…"), additional: AttributedText(string: "Read"), text: body)
            .string == "… Read")
        #expect(compose(text: nil).attribute(.font, at: 0, effectiveRange: nil) == nil)
        #expect(compose(text: body).attribute(.font, at: 0, effectiveRange: nil) as? UIFont == font)
    }

    /// Several compositions are kept: alternating styles (a feed cell's name, time and body) and more
    /// styles than are kept each still get their own.
    @Test func alternatingAndManyStyles() {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        let styles: [[NSAttributedString.Key: Any]] = [
            [.font: UIFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: UIColor.label],
            [.font: UIFont.systemFont(ofSize: 13), .foregroundColor: UIColor.secondaryLabel],
            [.font: UIFont.systemFont(ofSize: 15), .foregroundColor: UIColor.label, .paragraphStyle: paragraph],
        ]
        for round in 0..<4 {
            for style in styles {
                // A new but equal attribute dictionary each time, as in separately built strings.
                let composed = compose(text: AttributedText(attributedString: NSAttributedString(
                    string: "text \(round)",
                    attributes: style
                )))
                #expect(composed.attribute(.font, at: 0, effectiveRange: nil) as? UIFont == style[.font] as? UIFont)
                #expect(composed
                    .attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor ==
                    style[.foregroundColor] as? UIColor)
                #expect((composed.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle) ==
                    style[.paragraphStyle] as? NSParagraphStyle)
            }
        }
        for size in stride(from: 6.0, through: 60, by: 0.5) {
            let font = UIFont.systemFont(ofSize: size)
            #expect(compose(text: text("x", font: font))
                .attribute(.font, at: 0, effectiveRange: nil) as? UIFont == font)
        }
        for size in stride(from: 6.0, through: 60, by: 0.5) {
            let font = UIFont.systemFont(ofSize: size)
            #expect(compose(text: text("y", font: font, color: .green)).attribute(
                .font,
                at: 0,
                effectiveRange: nil
            ) as? UIFont == font)
        }
    }

    @Test func tokenAttributesWinOverTheText() {
        let font = UIFont.systemFont(ofSize: 12)
        let token = AttributedText(attributedString: NSAttributedString(
            string: "More",
            attributes: [.foregroundColor: UIColor.blue]
        ))
        let composed = compose(truncation: token, text: text("body", font: font, color: .red))
        #expect(composed.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor == .blue)
        #expect(composed.attribute(.font, at: 0, effectiveRange: nil) as? UIFont == font)
    }
}
