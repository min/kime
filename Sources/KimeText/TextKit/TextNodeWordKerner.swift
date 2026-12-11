import UIKit

// Upstream: TextKit/ASTextNodeWordKerner.h/.mm

/// Layout manager delegate that applies word kerning: each space whose character carries
/// `.textNodeWordKerning` is widened by that value. Stateless.
///
/// Remove it as delegate when word kerning is not needed.
package final class TextNodeWordKerner: NSObject, NSLayoutManagerDelegate, Sendable {
    package override init() {
        super.init()
    }

    /// Marks spaces with a word-kerning attribute as control characters so their width can be set.
    /// Returns the number of glyphs generated (0 when nothing changes, letting TextKit proceed).
    package func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes charIndexes: UnsafePointer<Int>,
        font aFont: UIFont,
        forGlyphRange glyphRange: NSRange
    ) -> Int {
        guard let textStorage = layoutManager.textStorage else { return 0 }
        let string = textStorage.string as NSString
        let glyphCount = glyphRange.length
        var newProperties: [NSLayoutManager.GlyphProperty]?
        var usesWordKerning = false

        // Spaces with word kerning become whitespace control characters so their width can be set.
        for arrayIndex in 0..<glyphCount {
            let characterIndex = charIndexes[arrayIndex]
            guard Self.isWordKernedSpace(textStorage, string, at: characterIndex) else { continue }

            // Already a control character: nothing to change.
            if props[arrayIndex] == .controlCharacter {
                usesWordKerning = true
                continue
            }
            if newProperties == nil {
                newProperties = Array(UnsafeBufferPointer(start: props, count: glyphCount))
            }
            newProperties![arrayIndex] = .controlCharacter
        }

        guard let newProperties else {
            // With word kerning in use, the glyph count must be returned, or the layout manager uses
            // the default properties and ignores the kerning.
            guard usesWordKerning else { return 0 }
            layoutManager.setGlyphs(
                glyphs,
                properties: props,
                characterIndexes: charIndexes,
                font: aFont,
                forGlyphRange: glyphRange
            )
            return glyphCount
        }
        newProperties.withUnsafeBufferPointer { buffer in
            layoutManager.setGlyphs(
                glyphs,
                properties: buffer.baseAddress!,
                characterIndexes: charIndexes,
                font: aFont,
                forGlyphRange: glyphRange
            )
        }
        return glyphCount
    }

    /// Spaces with word kerning get a whitespace action so their bounding box is asked for.
    package func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldUse action: NSLayoutManager.ControlCharacterAction,
        forControlCharacterAt charIndex: Int
    ) -> NSLayoutManager.ControlCharacterAction {
        guard let textStorage = layoutManager.textStorage,
              Self.isWordKernedSpace(textStorage, textStorage.string as NSString, at: charIndex) else { return action }
        return .whitespace
    }

    /// The space's natural width (in its own font) plus its word-kerning value, at `glyphPosition`.
    package func layoutManager(
        _ layoutManager: NSLayoutManager,
        boundingBoxForControlGlyphAt glyphIndex: Int,
        for textContainer: NSTextContainer,
        proposedLineFragment proposedRect: CGRect,
        glyphPosition: CGPoint,
        characterIndex charIndex: Int
    ) -> CGRect {
        let width = wordKernedSpaceWidth(
            at: charIndex,
            glyphPosition: glyphPosition,
            textContainer: textContainer,
            layoutManager: layoutManager
        )
        return CGRect(x: glyphPosition.x, y: glyphPosition.y, width: width, height: proposedRect.height)
    }

    // MARK: Private

    private static let space = unichar(0x20)

    /// TextKit's default font, used when the space carries none.
    private static func defaultFont() -> UIFont {
        UIFont(name: "Helvetica", size: 12) ?? .systemFont(ofSize: 12)
    }

    private static func isWordKernedSpace(_ textStorage: NSTextStorage, _ string: NSString, at index: Int) -> Bool {
        index < string.length && string.character(at: index) == space && wordKerning(in: textStorage, at: index) != nil
    }

    /// The word-kerning value at `index` (number or numeric string), or `nil` when there is none.
    private static func wordKerning(in textStorage: NSTextStorage, at index: Int) -> CGFloat? {
        switch textStorage.attribute(.textNodeWordKerning, at: index, effectiveRange: nil) {
        case let number as NSNumber: CGFloat(number.doubleValue)
        case let string as NSString: CGFloat(string.doubleValue)
        default: nil
        }
    }

    private func wordKernedSpaceWidth(
        at characterIndex: Int,
        glyphPosition: CGPoint,
        textContainer: NSTextContainer,
        layoutManager: NSLayoutManager
    ) -> CGFloat {
        guard let textStorage = layoutManager.textStorage, characterIndex < textStorage.length else { return 0 }
        let font = textStorage.attribute(.font, at: characterIndex, effectiveRange: nil) as? UIFont ?? Self
            .defaultFont()
        let wordKerning = Self.wordKerning(in: textStorage, at: characterIndex) ?? 0
        // Upstream cached the space width per font in a global map; measuring is cheap enough that
        // Kime keeps no shared mutable state here.
        let ordinarySpaceWidth = (" " as NSString).size(withAttributes: [.font: font]).width
        let totalKernedWidth = ordinarySpaceWidth + wordKerning

        // TextKit counts this whitespace glyph when breaking lines. A space that would run past the
        // container is trailing whitespace: give it only the rest of the line so the text does not
        // wrap early.
        if glyphPosition.x + totalKernedWidth > textContainer.size.width {
            return textContainer.size.width - glyphPosition.x
        }
        return totalKernedWidth
    }
}
