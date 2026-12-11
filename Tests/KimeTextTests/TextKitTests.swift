import Foundation
@testable import KimeText
import Testing
import UIKit

// Upstream compared a UITextView snapshot with a renderer snapshot using FBSnapshotTestController
// (tolerance 0). Here both are rendered at a fixed scale and compared pixel by pixel in the test.

private let sentence = "90's cray photo booth tote bag bespoke Carles. Plaid wayfarers Odd Future master cleanse tattooed four dollar toast small batch kale chips leggings meh photo booth occupy irony.  "

/// Both images are rendered at the device scale, as upstream's snapshots were. `layer.render(in:)`
/// composites the text view's backing store, which UIKit draws at the device scale; at any other
/// scale it is resampled and differs from the renderer's directly drawn glyphs at every
/// anti-aliased edge.
private func imageFormat() -> UIGraphicsImageRendererFormat {
    let format = UIGraphicsImageRendererFormat.preferred()
    format.opaque = false
    return format
}

@MainActor private func textViewImage(
    _ attributes: TextKitAttributes,
    size: CGSize,
    linkTextAttributes: [NSAttributedString.Key: Any]?
) -> CGImage {
    let textView = UITextView(frame: CGRect(origin: .zero, size: size))
    textView.backgroundColor = .clear
    textView.textContainer.lineBreakMode = attributes.lineBreakMode
    textView.textContainer.lineFragmentPadding = 0
    textView.textContainer.maximumNumberOfLines = attributes.maximumNumberOfLines
    textView.textContainerInset = .zero
    textView.layoutManager.usesFontLeading = false
    textView.attributedText = attributes.attributedString?.attributedString
    textView.linkTextAttributes = linkTextAttributes
    return UIGraphicsImageRenderer(size: size, format: imageFormat()).image { context in
        textView.layer.render(in: context.cgContext)
    }.cgImage!
}

private func rendererImage(_ attributes: TextKitAttributes, size: CGSize) -> CGImage {
    let renderer = TextKitRenderer(attributes: attributes, constrainedSize: size)
    return UIGraphicsImageRenderer(size: size, format: imageFormat()).image { context in
        renderer.draw(context: context.cgContext, bounds: CGRect(origin: .zero, size: size))
    }.cgImage!
}

@MainActor private func checkAttributes(
    _ attributes: TextKitAttributes,
    size: CGSize,
    linkTextAttributes: [NSAttributedString.Key: Any]? = nil
) -> Bool {
    imagesAreIdentical(
        textViewImage(attributes, size: size, linkTextAttributes: linkTextAttributes),
        rendererImage(attributes, size: size)
    )
}

@Suite struct TextKitTests {
    // upstream: ASTextKitTests.testSimpleStrings
    @MainActor
    @Test func simpleStrings() {
        let attributes = TextKitAttributes(attributedString: AttributedText(attributedString: attributed(
            "hello",
            font: Fonts.system(12)
        )))
        #expect(checkAttributes(attributes, size: CGSize(width: 100, height: 100)))
    }

    // upstream: ASTextKitTests.testChangingAPropertyChangesHash
    @Test func changingAPropertyChangesHash() {
        let string = AttributedText(attributedString: attributed("hello", font: Fonts.system(12)))
        let clipping = TextKitAttributes(attributedString: string, lineBreakMode: .byClipping)
        let plain = TextKitAttributes(attributedString: string)
        #expect(clipping.hashValue != plain.hashValue, "Hashes should differ when NSLineBreakByClipping changes.")
        #expect(clipping != plain)
    }

    // upstream: ASTextKitTests.testSameStringHashesSame
    @Test func sameStringHashesSame() {
        let first = TextKitAttributes(attributedString: AttributedText(attributedString: attributed(
            "hello",
            font: Fonts.system(12)
        )))
        let second = TextKitAttributes(attributedString: AttributedText(attributedString: attributed(
            "hello",
            font: Fonts.system(12)
        )))
        #expect(first.hashValue == second.hashValue, "Hashes should be the same!")
        #expect(first == second)
    }

    // upstream: ASTextKitTests.testStringsWithVariableAttributes
    @MainActor
    @Test func stringsWithVariableAttributes() {
        let string = NSMutableAttributedString(attributedString: attributed("hello", font: Fonts.system(12)))
        for i in 0..<string.length {
            // Color each character differently.
            let factor = CGFloat(i) / CGFloat(string.length)
            string.addAttribute(
                .foregroundColor,
                value: UIColor(red: factor, green: 1 - factor, blue: 0, alpha: 1),
                range: NSRange(location: i, length: 1)
            )
        }
        let attributes = TextKitAttributes(attributedString: AttributedText(attributedString: string))
        #expect(checkAttributes(attributes, size: CGSize(width: 100, height: 100)))
    }

    // upstream: ASTextKitTests.testLinkInTextUsesForegroundColor
    @MainActor
    @Test func linkInTextUsesForegroundColor() throws {
        // UITextView underlines links and that cannot be turned off, so the test picks a style and
        // color and applies them to the TextKit version too.
        let linkTextAttributes: [NSAttributedString.Key: Any] = [
            .foregroundColor: UIColor.red,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .underlineColor: UIColor.blue,
        ]
        let prefix = "click ", link = "this link"
        let string = NSMutableAttributedString(attributedString: attributed(prefix + link, font: Fonts.system(12)))
        let selected = NSRange(location: (prefix as NSString).length, length: (link as NSString).length)
        try string.addAttribute(
            .link,
            value: #require(URL(string: "https://github.com/facebook/AsyncDisplayKit/issues/967")),
            range: selected
        )
        string.addAttributes(linkTextAttributes, range: selected)
        let attributes = TextKitAttributes(attributedString: AttributedText(attributedString: string))
        #expect(checkAttributes(
            attributes,
            size: CGSize(width: 100, height: 100),
            linkTextAttributes: linkTextAttributes
        ))
    }

    // upstream: ASTextKitTests.testRectsForRangeBeyondTruncationSizeReturnsNonZeroNumberOfRects
    @Test func rectsForRangeBeyondTruncationSizeReturnsNonZeroNumberOfRects() {
        let string = NSAttributedString(
            string: sentence,
            attributes: [.textKitEntity: TextKitEntityAttribute(entity: "entity")]
        )
        let renderer = TextKitRenderer(
            attributes: TextKitAttributes(
                attributedString: AttributedText(attributedString: string),
                truncationAttributedString: AttributedText(string: "... Continue Reading"),
                maximumNumberOfLines: 1
            ),
            constrainedSize: CGSize(width: 100, height: 100)
        )
        #expect(!renderer.rects(range: NSRange(location: 0, length: string.length), measureOption: .block).isEmpty)
    }

    // upstream: ASTextKitTests.testTextKitComponentsCanCalculateSizeInBackground
    @MainActor
    @Test func textKitComponentsCanCalculateSizeInBackground() async {
        let string = NSAttributedString(
            string: sentence,
            attributes: [.textKitEntity: TextKitEntityAttribute(entity: "entity")]
        )
        let components = TextKitComponents(
            attributedSeedString: AttributedText(attributedString: string),
            textContainerSize: .zero
        )
        let textView = components.makeTextView(frame: .zero)
        textView.frame = CGRect(x: 0, y: 0, width: 20, height: 1000)
        #expect(components.textView === textView)
        #expect(textView.threadSafeBounds == CGRect(x: 0, y: 0, width: 20, height: 1000))

        // Upstream waited up to 1 s on an expectation fulfilled from a background thread.
        let sizes = await Task.detached {
            (
                components.size(forConstrainedWidth: 100),
                components.size(forConstrainedWidth: 50, maximumNumberOfLines: 5)
            )
        }.value
        #expect(sizes.0.width <= 100)
        #expect(sizes.0.height > 0)
        #expect(sizes.1.width <= 50)
        #expect(sizes.1.height == sizes.1.height.rounded(.up))
    }

    // MARK: New tests for TextKit behaviour the upstream suite did not cover

    // new: -[ASTextKitRenderer size] equals the used rect of an equivalent TextKit stack
    @Test func rendererSizeMatchesTextKit() {
        let string = attributed(sentence, font: Fonts.system(14))
        let constrained = CGSize(width: 120, height: 10000)
        let storage = NSTextStorage(attributedString: string)
        let layoutManager = NSLayoutManager()
        layoutManager.usesFontLeading = false
        let container = NSTextContainer(size: constrained)
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)
        storage.addLayoutManager(layoutManager)
        let used = layoutManager.usedRect(for: container)

        let renderer = TextKitRenderer(
            attributes: TextKitAttributes(attributedString: AttributedText(attributedString: string)),
            constrainedSize: constrained
        )
        #expect(abs(renderer.size.width - used.width) < 0.001)
        #expect(abs(renderer.size.height - used.height) < 0.001)
        #expect(!renderer.isTruncated)
        #expect(renderer.lineCount == lineCount(layoutManager))
    }

    // new: -[ASTextKitRenderer isTruncated] / -lineCount with maximumNumberOfLines
    @Test func rendererTruncation() {
        let renderer = TextKitRenderer(
            attributes: TextKitAttributes(
                attributedString: AttributedText(attributedString: attributed(sentence)),
                truncationAttributedString: AttributedText(string: "…"),
                maximumNumberOfLines: 2
            ),
            constrainedSize: CGSize(width: 120, height: 10000)
        )
        #expect(renderer.isTruncated)
        #expect(renderer.lineCount == 2)
        #expect(renderer.firstVisibleRange.location == 0)
        #expect(renderer.firstVisibleRange.length < (sentence as NSString).length)
    }

    // new: -[ASTextKitRenderer textCheckingResultAtPoint:] finds entities and the truncation token
    @Test func rendererTextChecking() throws {
        let string = NSMutableAttributedString(attributedString: attributed(sentence))
        let entityRange = NSRange(location: 0, length: 4)
        string.addAttribute(.textKitEntity, value: TextKitEntityAttribute(entity: "link"), range: entityRange)
        let token = NSMutableAttributedString(attributedString: attributed("… more"))
        token.addAttribute(.textKitTruncation, value: true, range: NSRange(location: 2, length: 4))
        let renderer = TextKitRenderer(
            attributes: TextKitAttributes(
                attributedString: AttributedText(attributedString: string),
                truncationAttributedString: AttributedText(attributedString: token),
                maximumNumberOfLines: 1
            ),
            constrainedSize: CGSize(width: 200, height: 100)
        )
        let entityRect = renderer.frame(range: NSRange(location: 1, length: 1))
        let entity = try #require(renderer.textCheckingResult(point: entityRect.center))
        #expect(entity.kind == .entity(attribute: TextKitEntityAttribute(entity: "link")))
        #expect(entity.range == entityRange)

        // trailingRect runs from the last glyph's line down to the container's bottom, so its midY
        // lies far below the single line; probe on the line itself (the entity's line).
        let trailing = renderer.trailingRect
        let truncation = try #require(renderer.textCheckingResult(point: CGPoint(
            x: trailing.minX - 5,
            y: entityRect.midY
        )))
        #expect(truncation.kind == .truncation)
    }

    // new: ASTextKitShadower shadowPadding covers offset and radius; inset/outset round-trip
    @Test func shadowerPadding() {
        let shadower = TextKitShadower(
            shadowOffset: CGSize(width: 2, height: 3),
            shadowColor: .black,
            shadowOpacity: 1,
            shadowRadius: 4
        )
        let padding = shadower.shadowPadding
        // Upstream: each edge is min(0, ±offset - radius).
        #expect(padding == UIEdgeInsets(top: -1, left: -2, bottom: -7, right: -6))
        let size = CGSize(width: 100, height: 50)
        #expect(shadower.outsetSize(insetSize: shadower.insetSize(constrainedSize: size)) == size)
        let rect = CGRect(x: 10, y: 20, width: 100, height: 50)
        #expect(shadower.outsetRect(insetRect: shadower.insetRect(constrainedRect: rect)) == rect)
        let point = CGPoint(x: 7, y: 9)
        #expect(shadower.offsetPoint(externalPoint: shadower.offsetPoint(internalPoint: point)) == point)

        let none = TextKitShadower(shadowOffset: .zero, shadowColor: nil, shadowOpacity: 0, shadowRadius: 0)
        #expect(none.shadowPadding == .zero)
    }

    // new: -[ASTextKitRenderer size] grows by the shadow padding
    @Test func rendererSizeIncludesShadow() {
        let string = AttributedText(attributedString: attributed("hello"))
        let plain = TextKitRenderer(
            attributes: TextKitAttributes(attributedString: string),
            constrainedSize: CGSize(width: 300, height: 300)
        )
        let shadowed = TextKitRenderer(
            attributes: TextKitAttributes(
                attributedString: string,
                shadowOffset: CGSize(width: 0, height: 2),
                shadowColor: .black,
                shadowOpacity: 1,
                shadowRadius: 3
            ),
            constrainedSize: CGSize(width: 300, height: 300)
        )
        let padding = shadowed.shadower.shadowPadding
        #expect(abs(shadowed.size.width - (plain.size.width - padding.left - padding.right)) < 0.001)
        #expect(abs(shadowed.size.height - (plain.size.height - padding.top - padding.bottom)) < 0.001)
    }

    // new: ASTextKitEntityAttribute equality compares entities
    @Test func entityAttributeEquality() {
        #expect(TextKitEntityAttribute(entity: "a") == TextKitEntityAttribute(entity: "a"))
        #expect(TextKitEntityAttribute(entity: "a").hash == TextKitEntityAttribute(entity: "a").hash)
        #expect(TextKitEntityAttribute(entity: "a") != TextKitEntityAttribute(entity: "b"))
        #expect(TextKitEntityAttribute(entity: 1) != TextKitEntityAttribute(entity: "1"))
    }

    // new: ASTextKitAttributes default avoid-truncation set
    @Test func defaultAvoidTailTruncationSet() {
        let set = TextKitAttributes.defaultAvoidTailTruncationSet
        for scalar in " \n\t.,!?:;".unicodeScalars {
            #expect(set.contains(scalar))
        }
        #expect(!set.contains("a"))
    }
}

/// Line fragments counted from a layout manager.
private func lineCount(_ layoutManager: NSLayoutManager) -> Int {
    var count = 0
    layoutManager.enumerateLineFragments(forGlyphRange: NSRange(
        location: 0,
        length: layoutManager.numberOfGlyphs
    )) { _, _, _, _, _ in
        count += 1
    }
    return count
}
