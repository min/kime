import Synchronization
import UIKit

/// Configures a context's TextKit stack so the drawn text is truncated, and remembers the result.
public protocol TextKitTruncating: Sendable {
    var visibleRanges: [NSRange] { get }
    func truncate()
}

public extension TextKitTruncating {
    var firstVisibleRange: NSRange {
        visibleRanges.first ?? NSRange(location: 0, length: 0)
    }
}

/// Truncates the tail of the text, inserting a truncation string and avoiding ugly trailing characters.
public final class TextKitTailTruncater: TextKitTruncating {
    private let context: TextKitContext
    private let truncationAttributedString: AttributedText?
    private let avoidTailTruncationSet: CharacterSet?
    private let state = Mutex<[NSRange]>([])

    package init(
        context: TextKitContext,
        truncationAttributedString: AttributedText?,
        avoidTailTruncationSet: CharacterSet?
    ) {
        self.context = context
        self.truncationAttributedString = truncationAttributedString
        self.avoidTailTruncationSet = avoidTailTruncationSet
    }

    public var visibleRanges: [NSRange] {
        state.withLock { $0 }
    }

    public func truncate() {
        context.withLockedComponents { layoutManager, textStorage, textContainer in
            truncate(layoutManager: layoutManager, textStorage: textStorage, textContainer: textContainer)
        }
    }

    func truncate(layoutManager: NSLayoutManager, textStorage: NSTextStorage, textContainer: NSTextContainer) {
        let originalStringLength = textStorage.length
        layoutManager.ensureLayout(for: textContainer)

        let visibleGlyphRange = layoutManager.glyphRange(
            forBoundingRect: CGRect(origin: .zero, size: textContainer.size), in: textContainer
        )
        var visibleCharacterRange = layoutManager.characterRange(
            forGlyphRange: visibleGlyphRange,
            actualGlyphRange: nil
        )

        if visibleCharacterRange.length < originalStringLength, let truncation = truncationAttributedString,
           truncation.length > 0 {
            guard let firstIndex = characterIndexBeforeTruncationMessage(
                truncation, layoutManager: layoutManager, textStorage: textStorage, textContainer: textContainer
            ), firstIndex != 0 else { return }

            visibleCharacterRange = NSRange(location: 0, length: firstIndex)
            let replacementRange = NSRange(location: firstIndex, length: textStorage.length - firstIndex)
            textStorage.replaceCharacters(in: replacementRange, with: truncation.attributedString)
        }

        state.withLock { $0 = [visibleCharacterRange] }
    }

    private func characterIndexBeforeTruncationMessage(
        _ truncation: AttributedText,
        layoutManager: NSLayoutManager,
        textStorage: NSTextStorage,
        textContainer: NSTextContainer
    ) -> Int? {
        let constrainedRect = CGRect(origin: .zero, size: textContainer.size)
        let visibleGlyphRange = layoutManager.glyphRange(forBoundingRect: constrainedRect, in: textContainer)
        let lastVisibleGlyphIndex = NSMaxRange(visibleGlyphRange) - 1
        guard lastVisibleGlyphIndex >= 0 else { return nil }

        let lastLineRect = layoutManager.lineFragmentRect(forGlyphAt: lastVisibleGlyphIndex, effectiveRange: nil)
        let lastLineUsedRect = layoutManager.lineFragmentUsedRect(
            forGlyphAt: lastVisibleGlyphIndex,
            effectiveRange: nil
        )
        let lastCharacterIndex = layoutManager.characterIndexForGlyph(at: lastVisibleGlyphIndex)
        let paragraphStyle = textStorage.attribute(
            .paragraphStyle,
            at: lastCharacterIndex,
            effectiveRange: nil
        ) as? NSParagraphStyle
        let leftAligned = lastLineRect.minX == lastLineUsedRect.minX || paragraphStyle?
            .baseWritingDirection != .rightToLeft

        let truncationContext = TextKitContext(
            attributedString: truncation, tintColor: nil, lineBreakMode: .byWordWrapping,
            maximumNumberOfLines: 1, exclusionPaths: [], constrainedSize: constrainedRect.size
        )
        let truncationUsedRect = truncationContext.withLockedComponents { lm, _, tc in
            lm.ensureLayout(for: tc)
            return lm.boundingRect(forGlyphRange: lm.glyphRange(for: tc), in: tc)
        }
        let truncationOriginX = leftAligned ? constrainedRect.maxX - truncationUsedRect.width : constrainedRect.minX
        let translatedRect = CGRect(
            x: truncationOriginX, y: lastLineRect.minY,
            width: truncationUsedRect.width, height: truncationUsedRect.height
        )
        let targetPoint = CGPoint(x: leftAligned ? translatedRect.minX : translatedRect.maxX, y: translatedRect.midY)
        let firstClippedGlyph = layoutManager.glyphIndex(
            for: targetPoint,
            in: textContainer,
            fractionOfDistanceThroughGlyph: nil
        )
        guard firstClippedGlyph != NSNotFound else { return lastCharacterIndex }

        return truncationInsertionPoint(
            atOrBefore: layoutManager.characterIndexForGlyph(at: firstClippedGlyph),
            layoutManager: layoutManager, textStorage: textStorage
        )
    }

    private func truncationInsertionPoint(
        atOrBefore firstCharacterIndexToReplace: Int,
        layoutManager: NSLayoutManager,
        textStorage: NSTextStorage
    ) -> Int {
        guard firstCharacterIndexToReplace < textStorage.length else { return 0 }
        var lineGlyphRange = NSRange(location: 0, length: 0)
        layoutManager.lineFragmentRect(
            forGlyphAt: layoutManager.glyphIndexForCharacter(at: firstCharacterIndexToReplace),
            effectiveRange: &lineGlyphRange
        )
        let startingSearchIndex = layoutManager.characterIndexForGlyph(at: lineGlyphRange.location)
        let rangeToSearch = NSRange(
            location: startingSearchIndex,
            length: firstCharacterIndexToReplace - startingSearchIndex
        )

        guard let avoidTailTruncationSet else { return firstCharacterIndexToReplace }
        let found = (textStorage.string as NSString).rangeOfCharacter(
            from: avoidTailTruncationSet, options: .backwards, range: rangeToSearch
        )
        return found.location == NSNotFound ? firstCharacterIndexToReplace : found.location
    }
}
