import Foundation
import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeText
import Testing
import UIKit

// Group: T (text). Upstream: Tests/ASTextNode2Tests.mm. Upstream ASTextNode2 is Kime's `TextNode`.

@Suite @MainActor struct TextNode2Tests {
    let textNode: TextNode
    let attributedText: AttributedText

    init() {
        attributedText = textTestLoremIpsum(didotSmallCaps: true)
        textNode = TextNode()
        textNode.attributedText = attributedText
    }

    // upstream: ASTextNode2Tests.testTruncation
    @Test func truncation() {
        #expect(
            textNode.shouldTruncate(sizeRange: SizeRange(size: CGSize(width: 100, height: 100))),
            "Text Node should truncate"
        )

        textNode.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        #expect(textNode.isTruncated, "Text Node should be truncated")
    }

    // upstream: ASTextNode2Tests.testAccessibility
    @Test func accessibility() {
        #expect(textNode.isAccessibilityElement, "Should be an accessibility element")
        #expect(textNode.accessibilityTraits == .staticText, "Should have static text accessibility trait")
        #expect(
            textNode.defaultAccessibilityTraits == .staticText,
            "Default accessibility traits should return static text accessibility trait"
        )

        #expect(textNode.accessibilityLabel == attributedText.string)
        #expect(textNode.defaultAccessibilityLabel == attributedText.string)
    }

    // upstream: ASTextNode2Tests.testRespectingAccessibilitySetting
    @Test func respectingAccessibilitySetting() {
        let node = TextNode()
        node.attributedText = attributedText
        node.isAccessibilityElement = false

        node.attributedText = AttributedText(string: "new string")
        #expect(!node.isAccessibilityElement)

        // Removing the string of an accessible text node updates the setting.
        let accessibleNode = TextNode()
        accessibleNode.attributedText = attributedText
        accessibleNode.attributedText = nil
        #expect(!accessibleNode.isAccessibilityElement)
    }

    // upstream: ASTextNode2Tests.testSupportsLayerBacking
    @Test func supportsLayerBacking() {
        let node = TextNode()
        node.attributedText = AttributedText(string: "new string")
        #expect(node.supportsLayerBacking)

        let link = "https://texturegroup.com"
        let text = NSMutableAttributedString(string: "Texture Website: \(link)")
        let linkRange = (text.string as NSString).range(of: link)
        text.addAttribute(.link, value: link, range: linkRange)
        node.attributedText = AttributedText(attributedString: text)
        #expect(!node.supportsLayerBacking)
    }

    // upstream: ASTextNode2Tests.testEmptyStringSize
    @Test func emptyStringSize() {
        textNode.attributedText = AttributedText(string: "")
        let sizeWithEmptyString = textNode.measure(sizeRange: textTestRange(100, .greatestFiniteMagnitude)).size
        #expect(textTestIsValidForSize(sizeWithEmptyString))
        #expect(sizeWithEmptyString.width == 0)
    }
}
