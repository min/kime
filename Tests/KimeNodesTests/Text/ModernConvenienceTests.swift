import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeText
import KimeUITestSupport
import Testing
import UIKit

// new: the convenience initialisers of the modern API layer.
@Suite @MainActor struct ModernConvenienceTests {
    @Test func attributedTextFromStrings() {
        let literal: AttributedText = "Hello"
        #expect(literal == AttributedText(string: "Hello"))
        let name = "Kime"
        let interpolated: AttributedText = "Hi \(name)"
        #expect(interpolated.string == "Hi Kime")

        let font = UIFont.systemFont(ofSize: 21)
        let styled = AttributedText(string: "Title", font: font, color: .red, alignment: .center)
        #expect(styled.attributedString.attribute(.font, at: 0, effectiveRange: nil) as? UIFont == font)
        #expect(styled.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor == .red)
        let paragraph = styled.attributedString.attribute(
            .paragraphStyle,
            at: 0,
            effectiveRange: nil
        ) as? NSParagraphStyle
        #expect(paragraph?.alignment == .center)
        #expect(AttributedText(string: "plain").attributedString.attributes(at: 0, effectiveRange: nil).isEmpty)

        let joined = styled + " and more"
        #expect(joined.string == "Title and more")
        #expect(joined.attributedString.attribute(.font, at: 0, effectiveRange: nil) as? UIFont == font)
        #expect(joined.attributedString.attribute(.font, at: 6, effectiveRange: nil) == nil)

        var swift = AttributedString("Swift")
        swift.uiKit.font = font
        let converted = AttributedText(swiftAttributedString: swift)
        #expect(converted.string == "Swift")
        #expect(converted.attributedString.attribute(.font, at: 0, effectiveRange: nil) as? UIFont == font)
        #expect(converted.swiftAttributedString.uiKit.font == font)
    }

    @Test func nodeInitialisers() {
        let text = TextNode(text: "Body", font: .systemFont(ofSize: 12), lineLimit: 2)
        #expect(text.attributedText?.string == "Body")
        #expect(text.lineLimit == 2)
        text.set(text: "Changed")
        #expect(text.attributedText == AttributedText(string: "Changed"))
        #expect(TextNode(attributedText: "A").attributedText?.string == "A")
        #expect(TextNode(swiftAttributedString: AttributedString("B")).attributedText?.string == "B")

        let image = UIImage()
        #expect(ImageNode(image: image).image === image)

        let tapped = Counter()
        let button = ButtonNode(title: "Go") { _ in tapped.increment() }
        #expect(button.titleNode.attributedText?.string == "Go")
        #if os(tvOS)
            button.sendActions(events: .primaryActionTriggered, event: nil)
        #else
            button.sendActions(events: .touchUpInside, event: nil)
        #endif
        #expect(tapped.count == 1)
    }

    @Test func layoutBuilderOnNodes() {
        let node = Node()
        let a = FixedSizeTestNode(CGSize(width: 10, height: 10))
        let b = FixedSizeTestNode(CGSize(width: 20, height: 10))
        node.managesSubnodes = true
        node.set { _, _ in
            Row(spacing: 5) { a; b }
        }
        let layout = node.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: 100, height: 100)))
        #expect(layout.size == CGSize(width: 35, height: 10))
    }
}

/// A node with a fixed intrinsic size.
private final class FixedSizeTestNode: Node {
    nonisolated let size: CGSize

    nonisolated init(_ size: CGSize) {
        self.size = size
        super.init()
    }

    nonisolated override func size(fitting constrainedSize: CGSize) -> CGSize {
        size
    }
}
