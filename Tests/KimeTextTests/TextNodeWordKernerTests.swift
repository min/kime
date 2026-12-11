import Foundation
@testable import KimeText
import Testing
import UIKit

private func components(_ string: NSAttributedString) -> TextKitComponents {
    TextKitComponents(
        attributedSeedString: AttributedText(attributedString: string),
        textContainerSize: CGSize(width: 200, height: 200)
    )
}

private func boundingBox(
    _ kerner: TextNodeWordKerner,
    _ components: TextKitComponents,
    index: Int,
    glyphPosition: CGPoint = .zero
) -> CGRect {
    components.withLockedComponents { layoutManager, _, textContainer in
        kerner.layoutManager(
            layoutManager, boundingBoxForControlGlyphAt: index, for: textContainer,
            proposedLineFragment: .zero, glyphPosition: glyphPosition, characterIndex: index
        )
    }
}

/// Upstream's `_layoutManagerShouldGenerateGlyphs`: calls the delegate for the whole string. Upstream
/// passed uninitialised glyph and property buffers; these are zeroed.
private func shouldGenerateGlyphs(_ kerner: TextNodeWordKerner, _ components: TextKitComponents) -> Int {
    components.withLockedComponents { layoutManager, textStorage, _ in
        let stringRange = NSRange(location: 0, length: textStorage.length)
        let glyphCount = layoutManager.glyphRange(forCharacterRange: stringRange, actualCharacterRange: nil).length
        let characterIndexes = Array(0..<max(glyphCount, stringRange.length))
        let properties = [NSLayoutManager.GlyphProperty](repeating: [], count: glyphCount)
        let glyphs = [CGGlyph](repeating: 0, count: glyphCount)
        return glyphs.withUnsafeBufferPointer { glyphs in
            properties.withUnsafeBufferPointer { properties in
                characterIndexes.withUnsafeBufferPointer { characterIndexes in
                    kerner.layoutManager(
                        layoutManager, shouldGenerateGlyphs: glyphs.baseAddress!, properties: properties.baseAddress!,
                        characterIndexes: characterIndexes.baseAddress!, font: Fonts.system(12),
                        forGlyphRange: stringRange
                    )
                }
            }
        }
    }
}

private func spaceWidth(_ font: UIFont) -> CGFloat {
    (" " as NSString).size(withAttributes: [.font: font]).width
}

@Suite struct TextNodeWordKernerTests {
    let kerner = TextNodeWordKerner()

    // upstream: ASTextNodeWordKernerTests.testSomeGlyphsToChangeIfWordKerning
    @Test func someGlyphsToChangeIfWordKerning() {
        let string = NSAttributedString(string: "Hello world", attributes: [.textNodeWordKerning: ".5"])
        #expect(
            shouldGenerateGlyphs(kerner, components(string)) > 0,
            "Should have changed the properties on some glyphs"
        )
    }

    // upstream: ASTextNodeWordKernerTests.testSpaceBoundingBoxForNoWordKerning
    @Test func spaceBoundingBoxForNoWordKerning() {
        let font = Fonts.system(12)
        let box = boundingBox(kerner, components(NSAttributedString(string: " ", attributes: [.font: font])), index: 0)
        #expect(
            abs(box.width - spaceWidth(font)) <= CGFloat(Float.ulpOfOne),
            "Word kerning shouldn't alter the default width"
        )
    }

    // upstream: ASTextNodeWordKernerTests.testSpaceBoundingBoxForWordKerning
    @Test func spaceBoundingBoxForWordKerning() {
        let font = Fonts.system(12)
        let kern: CGFloat = 0.5
        let string = NSAttributedString(string: " ", attributes: [.textNodeWordKerning: kern, .font: font])
        let box = boundingBox(kerner, components(string), index: 0)
        #expect(abs(box.width - (spaceWidth(font) + kern)) <= CGFloat(Float.ulpOfOne))
    }

    // upstream: ASTextNodeWordKernerTests.testPerCharacterWordKerning
    @Test func perCharacterWordKerning() {
        let string = NSMutableAttributedString(string: "  ", attributes: [.textNodeWordKerning: ".5"])
        string.addAttribute(.font, value: Fonts.system(36), range: NSRange(location: 0, length: 1))
        string.addAttribute(.font, value: Fonts.system(12), range: NSRange(location: 1, length: 1))
        let parts = components(string)
        let big = boundingBox(kerner, parts, index: 0)
        let normal = boundingBox(kerner, parts, index: 1)
        #expect(big.width > normal.width, "Spaces in different fonts should have different widths")
    }

    // upstream: ASTextNodeWordKernerTests.testWordKerningDoesNotAlterGlyphOrigin
    @Test func wordKerningDoesNotAlterGlyphOrigin() {
        let string = NSMutableAttributedString(string: " ", attributes: [.textNodeWordKerning: ".5"])
        string.addAttribute(.font, value: Fonts.system(12), range: NSRange(location: 0, length: 1))
        let position = CGPoint(x: 42, y: 54)
        let box = boundingBox(kerner, components(string), index: 0, glyphPosition: position)
        #expect(box.origin == position, "Word kerning shouldn't alter the origin point of a glyph")
    }

    // new: -[ASTextNodeWordKerner layoutManager:shouldGenerateGlyphs:…] returns 0 without word kerning
    @Test func noGlyphsChangeWithoutWordKerning() {
        let string = NSAttributedString(string: "Hello world", attributes: [:])
        #expect(shouldGenerateGlyphs(kerner, components(string)) == 0)
    }

    // new: -[ASTextNodeWordKerner layoutManager:shouldUseAction:forControlCharacterAtIndex:] marks
    // kerned spaces as whitespace and leaves other characters to TextKit
    @Test func controlCharacterAction() {
        let string = NSMutableAttributedString(string: "a b\nc", attributes: [:])
        string.addAttribute(.textNodeWordKerning, value: 1, range: NSRange(location: 0, length: 3))
        let actions = components(string).withLockedComponents { layoutManager, _, _ in
            (
                kerner.layoutManager(layoutManager, shouldUse: .zeroAdvancement, forControlCharacterAt: 1),
                kerner.layoutManager(layoutManager, shouldUse: .paragraphBreak, forControlCharacterAt: 3)
            )
        }
        #expect(actions.0 == .whitespace)
        #expect(actions.1 == .paragraphBreak)
    }
}
