import Foundation
@testable import KimeNodes
import KimeText
import Testing
import UIKit

// Group: T (text). New: measuring the intrinsic size keeps a natural alignment when every paragraph
// runs left to right (it lays out exactly like the left alignment upstream forced), so the measured
// text is also the drawn text. Right-to-left text still gets the forced left alignment.

private let noShadow = TextNode.inheritedShadow

private func text(
    _ string: String,
    alignment: NSTextAlignment,
    direction: NSWritingDirection = .natural
) -> AttributedText {
    let style = NSMutableParagraphStyle()
    style.alignment = alignment
    style.baseWritingDirection = direction
    style.lineSpacing = 2
    return AttributedText(attributedString: NSAttributedString(
        string: string,
        attributes: [.font: UIFont.systemFont(ofSize: 15), .paragraphStyle: style]
    ))
}

private func alignment(of text: AttributedText) -> NSTextAlignment? {
    (text.attributedString.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.alignment
}

private let latin = "The quick brown fox jumps over the lazy dog, then keeps running across the field until it is out of sight."

@Suite struct TextNodePreparedTextTests {
    @Test func naturalLeftToRightTextIsUnchanged() {
        let original = text(latin, alignment: .natural)
        let prepared = TextNode.prepared(
            original,
            truncationMode: .byWordWrapping,
            shadow: noShadow,
            isForIntrinsicSize: true
        )
        #expect(prepared == original)
    }

    @Test func naturalRightToLeftTextIsForcedLeft() {
        for string in ["שלום עולם, זהו טקסט ארוך", "Hello \u{200F}world", "مرحبا بالعالم"] {
            let prepared = TextNode.prepared(
                text(string, alignment: .natural),
                truncationMode: .byWordWrapping,
                shadow: noShadow,
                isForIntrinsicSize: true
            )
            #expect(alignment(of: prepared) == .left, "\(string)")
        }
        let explicit = TextNode.prepared(
            text(latin, alignment: .natural, direction: .rightToLeft), truncationMode: .byWordWrapping,
            shadow: noShadow,
            isForIntrinsicSize: true
        )
        #expect(alignment(of: explicit) == .left)
    }

    @Test func otherAlignmentsAreStillForcedLeft() {
        for value in [NSTextAlignment.center, .right] {
            let prepared = TextNode.prepared(
                text(latin, alignment: value),
                truncationMode: .byWordWrapping,
                shadow: noShadow,
                isForIntrinsicSize: true
            )
            #expect(alignment(of: prepared) == .left)
        }
    }

    /// The kept natural alignment measures exactly like the forced left alignment.
    @Test func naturalMeasuresLikeLeft() throws {
        for width in [80.0, 150, 320] {
            var container = TextContainer(size: CGSize(width: width, height: TextContainer.maxSize.height))
            container.maximumNumberOfRows = 3
            container.truncationType = .end
            let natural = try #require(TextLayout(container: container, text: text(latin, alignment: .natural)))
            let left = try #require(TextLayout(container: container, text: text(latin, alignment: .left)))
            #expect(natural.lines.map(\.range) == left.lines.map(\.range))
            #expect(natural.lines.map(\.position) == left.lines.map(\.position))
            #expect(natural.textBoundingSize == left.textBoundingSize)
            #expect(natural.truncatedLine?.range == left.truncatedLine?.range)
        }
    }
}
