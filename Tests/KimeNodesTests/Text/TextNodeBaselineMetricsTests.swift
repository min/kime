@testable import KimeNodes
import KimeText
import Testing
import UIKit

// Kime addition: `TextNodeSupport.baselineMetrics(of:)` (one font lookup for both values, used by
// the text setters) must equal the separate `ascender(of:)` / `descender(of:)` it replaces.

@Suite struct TextNodeBaselineMetricsTests {
    private static func texts() -> [NSAttributedString] {
        let small = UIFont.systemFont(ofSize: 11)
        let large = UIFont.boldSystemFont(ofSize: 30)
        let tall = NSMutableParagraphStyle()
        tall.minimumLineHeight = 40
        let capped = NSMutableParagraphStyle()
        capped.maximumLineHeight = 8

        var result: [NSAttributedString] = [
            NSAttributedString(string: "plain, no attributes"),
            NSAttributedString(string: "x", attributes: [.font: large]),
            NSAttributedString(string: "one font", attributes: [.font: small]),
            NSAttributedString(string: "tall line", attributes: [.font: small, .paragraphStyle: tall]),
            NSAttributedString(string: "capped line", attributes: [.font: large, .paragraphStyle: capped]),
            NSAttributedString(string: "style only", attributes: [.paragraphStyle: tall]),
        ]
        let mixed = NSMutableAttributedString(string: "small then large", attributes: [.font: small])
        mixed.addAttribute(.font, value: large, range: NSRange(location: 11, length: 5))
        result.append(mixed)
        let mixedReverse = NSMutableAttributedString(string: "large then small", attributes: [.font: small])
        mixedReverse.addAttribute(.font, value: large, range: NSRange(location: 0, length: 5))
        result.append(mixedReverse)
        let noFontAtEnd = NSMutableAttributedString(string: "font then none", attributes: [.font: large])
        noFontAtEnd.removeAttribute(.font, range: NSRange(location: 10, length: 4))
        result.append(noFontAtEnd)
        let noFontAtStart = NSMutableAttributedString(string: "none then font", attributes: [.font: large])
        noFontAtStart.removeAttribute(.font, range: NSRange(location: 0, length: 4))
        result.append(noFontAtStart)
        return result
    }

    @Test func equalsSeparateAscenderAndDescender() {
        for string in Self.texts() {
            let text = AttributedText(attributedString: string)
            let metrics = TextNodeSupport.baselineMetrics(of: text)
            #expect(metrics.ascender == TextNodeSupport.ascender(of: text), "\(string.string)")
            #expect(metrics.descender == TextNodeSupport.descender(of: text), "\(string.string)")
        }
    }

    @Test func emptyTextHasZeroMetrics() {
        let metrics = TextNodeSupport.baselineMetrics(of: .empty)
        #expect(metrics.ascender == 0)
        #expect(metrics.descender == 0)
    }

    @Test func setterStoresBothMetricsOnTheStyle() {
        let font = UIFont.systemFont(ofSize: 17)
        let node = TextNode()
        node.attributedText = AttributedText(attributedString: NSAttributedString(
            string: "Hello",
            attributes: [.font: font]
        ))
        #expect(node.style.ascender == font.ascender)
        #expect(node.style.descender == font.descender)
    }
}
