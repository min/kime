import Foundation
@testable import KimeDisplay
@testable import KimeLayout
@testable import KimeLists
import KimeNodes
import KimeText
import KimeUITestSupport
import Testing
import UIKit

// New suite (upstream has no test file for ASTextCellNode; its tests only use it as a cell). Pins
// `TextCellNode` against upstream ASCellNode.mm's `ASTextCellNode`: default attributes and insets,
// the attributed text built from `text` and `textAttributes`, the inset layout spec, and the text
// node's accessibility.

@Suite("TextCellNodeTests") struct TextCellNodeTests {
    private static let width: CGFloat = 320

    private static func measure(_ node: TextCellNode) -> ComputedLayout {
        node.measure(sizeRange: SizeRange(
            min: CGSize(width: width, height: 0),
            max: CGSize(width: width, height: .greatestFiniteMagnitude)
        ))
    }

    // new: defaults are the 18 pt system font and 11/15 pt insets (upstream defaultTextAttributes / defaultTextInsets)
    @Test func defaults() {
        let node = TextCellNode()
        let font = node.textAttributes[.font] as? UIFont
        #expect(font == UIFont.systemFont(ofSize: 18))
        #expect(node.textAttributes.count == 1)
        #expect(node.textInsets == UIEdgeInsets(top: 11, left: 15, bottom: 11, right: 15))
        #expect(TextCellNode.defaultTextInsets == UIEdgeInsets(top: 11, left: 15, bottom: 11, right: 15))
        #expect(node.text == nil)
        #expect((node.textNode.attributedText?.length ?? 0) == 0)
        #expect(node.managesSubnodes)
    }

    // new: initWithAttributes:insets: stores both
    @Test func customAttributesAndInsets() {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: 12),
            .foregroundColor: UIColor.red,
        ]
        let insets = UIEdgeInsets(top: 1, left: 2, bottom: 3, right: 4)
        let node = TextCellNode(textAttributes: attributes, textInsets: insets)
        #expect(node.textAttributes[.font] as? UIFont == UIFont.boldSystemFont(ofSize: 12))
        #expect(node.textAttributes[.foregroundColor] as? UIColor == UIColor.red)
        #expect(node.textInsets == insets)
    }

    // new: setting text gives the text node the text with textAttributes; nil clears it (locked_updateAttributedText)
    @Test func textUsesTextAttributes() {
        let node = TextCellNode()
        node.text = "Hello"
        #expect(node.text == "Hello")
        #expect(node.textNode.attributedText == AttributedText(
            string: "Hello",
            attributes: TextCellNode.defaultTextAttributes
        ))

        node.text = nil
        #expect(node.text == nil)
        #expect((node.textNode.attributedText?.length ?? 0) == 0)
    }

    // new: changing textAttributes restyles the current text
    @Test func changingAttributesRestylesText() {
        let node = TextCellNode()
        node.text = "Hello"
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 30),
            .foregroundColor: UIColor.blue,
        ]
        node.textAttributes = attributes
        #expect(node.textNode.attributedText == AttributedText(string: "Hello", attributes: attributes))
    }

    // new: the layout is the text node inset by textInsets (upstream layoutSpecThatFits:)
    @Test func layoutInsetsTextNode() throws {
        let node = TextCellNode()
        node.text = "Hello"
        let layout = Self.measure(node)
        let textLayout = try #require(layout.sublayouts.first { $0.element === node.textNode })
        #expect(textLayout.position == CGPoint(x: 15, y: 11))
        #expect(textLayout.size.height > 0)
        #expect(textLayout.size.width <= Self.width - 30)
        #expect(layout.size.width == Self.width)
        #expect(layout.size.height == textLayout.size.height + 22)
    }

    // new: changing textInsets invalidates the layout and the next measurement uses them
    @Test func changingInsetsRelayouts() throws {
        let node = TextCellNode()
        node.text = "Hello"
        let before = Self.measure(node)
        let textHeight = try #require(before.sublayouts.first).size.height

        node.textInsets = UIEdgeInsets(top: 5, left: 6, bottom: 7, right: 8)
        let after = Self.measure(node)
        let textLayout = try #require(after.sublayouts.first { $0.element === node.textNode })
        #expect(textLayout.position == CGPoint(x: 6, y: 5))
        #expect(after.size.height == textHeight + 12)
    }

    // new: the text node is an accessibility element labelled with the text
    @Test @MainActor func textNodeAccessibility() {
        let node = TextCellNode()
        node.text = "Hello"
        #expect(node.textNode.isAccessibilityElement)
        #expect(node.textNode.accessibilityLabel == "Hello")
        node.text = "World"
        #expect(node.textNode.accessibilityLabel == "World")
    }
}
