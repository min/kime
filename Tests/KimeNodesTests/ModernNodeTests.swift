import KimeDisplay
import KimeLayout
import KimeNodes
import KimeText
import Testing
import UIKit

@Suite struct ModernNodeTests {
    private final class Card: LayoutNode {
        let title = TextNode("Hello").lineLimit(1)
        nonisolated override var body: LayoutBody {
            title.padding(.leading, 12)
        }
    }

    @Test func declarativeLayoutAndTraits() async {
        let card = Card()
        #expect(card.managesSubnodes)
        let range = SizeRange(min: .zero, max: CGSize(width: 200, height: 100))
        let initial = await card.measure(in: range)
        #expect(initial.sublayouts.first?.element === card.title)
        var traits = card.traitCollection
        traits.layoutDirection = .rightToLeft
        card.traitCollection = traits
        let mirrored = await card.measure(in: range)
        #expect(mirrored.sublayouts.first?.position?.x == 0)
        card.semanticContentAttribute = .forceLeftToRight
        let forced = await card.measure(in: range)
        #expect(forced.sublayouts.first?.position?.x == 12)
    }

    @Test func textStylesFollowDynamicType() throws {
        let title = TextNode("").font(.headline).foregroundColor(.red).lineLimit(2)
        title.text = "A title"
        let first = try #require(title.attributedText?.attributedString.attributes(at: 0, effectiveRange: nil))
        #expect(first[.foregroundColor] as? UIColor == .red)
        #expect(title.lineLimit == 2)
        var traits = title.traitCollection
        traits.preferredContentSizeCategory = .init(rawValue: UIContentSizeCategory.accessibilityExtraLarge.rawValue)
        title.traitCollection = traits
        let last = try #require(title.attributedText?.attributedString.attributes(at: 0, effectiveRange: nil))
        let font = try #require(last[.font] as? UIFont)
        #expect(font.pointSize == UIFont
            .preferredFont(forTextStyle: .headline, compatibleWith: traits.uiTraitCollection).pointSize)
        #expect(last[.foregroundColor] as? UIColor == .red)
        #expect(TextNode(AttributedString("Native")).text == "Native")
    }

    @Test func imageAndButton() {
        let avatar = AsyncImageNode(url: nil).placeholder(nil).contentMode(.scaleAspectFill).cornerRadius(8)
        #expect(avatar.cornerRadius == 8)
        let button = ButtonNode("Save") {}
        button.setTitle("Saved", for: .selected)
        #expect(button.attributedTitle(state: .selected)?.string == "Saved")
    }
}
