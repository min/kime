import CoreText
import UIKit

/// How `rects(for:measureOption:)` measures line height.
public enum TextKitRendererMeasureOption: Sendable, Hashable {
    case lineHeight
    case capHeight
    case block
}

private let glyphTouchHitSlop: CGFloat = 5
private let textCapHeightPadding: CGFloat = 1.3

public extension TextKitRenderer {
    func frame(range: NSRange) -> CGRect {
        let shadower = shadower
        return context.withLockedComponents { layoutManager, textStorage, textContainer in
            guard NSMaxRange(range) <= textStorage.length else { return .null }
            layoutManager.ensureLayout(for: textContainer)
            let glyphRange = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            return shadower.offsetRect(internalRect: layoutManager.boundingRect(
                forGlyphRange: glyphRange,
                in: textContainer
            ))
        }
    }

    func rects(range: NSRange, measureOption: TextKitRendererMeasureOption) -> [CGRect] {
        let shadower = shadower
        return context.withLockedComponents { layoutManager, textStorage, textContainer in
            Self.lockedRects(
                for: range, measureOption: measureOption, shadower: shadower,
                layoutManager: layoutManager, textStorage: textStorage, textContainer: textContainer
            )
        }
    }

    func enumerateTextIndexes(
        position: CGPoint,
        body: (Int, CGRect, inout Bool) -> Void
    ) {
        let internalPosition = shadower.offsetPoint(externalPoint: position)
        let isInvalid = context.withLockedComponents { _, _, textContainer in
            internalPosition.x > textContainer.size.width || internalPosition.y > textContainer.size.height
        }
        guard !isInvalid else { return }

        let pointSeparation: CGFloat = 44.0 / 3.0
        var stop = false
        for i in -1...1 {
            for j in -1...1 {
                if stop {
                    return
                }
                let currentPoint = CGPoint(
                    x: internalPosition.x + CGFloat(i) * pointSeparation,
                    y: internalPosition.y + CGFloat(j) * pointSeparation
                )
                let hit: (characterIndex: Int, glyphRect: CGRect)? = context
                    .withLockedComponents { layoutManager, textStorage, textContainer in
                        let glyphIndex = layoutManager.glyphIndex(for: currentPoint, in: textContainer)
                        var isValidGlyph: ObjCBool = false
                        layoutManager.glyph(at: glyphIndex, isValidIndex: &isValidGlyph)
                        guard isValidGlyph.boolValue else { return nil }
                        let characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
                        let glyphRect = Self.internalRect(
                            forGlyphAt: glyphIndex, measureOption: .lineHeight,
                            layoutManager: layoutManager, textContainer: textContainer, textStorage: textStorage
                        )
                        return (characterIndex, glyphRect)
                    }
                guard let hit,
                      hit.glyphRect.insetBy(dx: -glyphTouchHitSlop, dy: -glyphTouchHitSlop).contains(currentPoint) else { continue }
                body(hit.characterIndex, shadower.offsetRect(internalRect: hit.glyphRect), &stop)
            }
        }
    }

    func nearestTextIndex(position: CGPoint) -> Int? {
        var minimumDistance = CGFloat.greatestFiniteMagnitude
        var nearestIndex: Int?
        enumerateTextIndexes(position: position) { characterIndex, glyphBoundingRect, _ in
            let distance = hypot(position.x - glyphBoundingRect.midX, position.y - glyphBoundingRect.midY)
            if distance < minimumDistance {
                minimumDistance = distance
                nearestIndex = characterIndex
            }
        }
        return nearestIndex
    }

    var trailingRect: CGRect {
        let shadower = shadower
        return context.withLockedComponents { layoutManager, textStorage, textContainer in
            let calculatedSize = textContainer.size
            guard textStorage.length > 0 else { return CGRect(origin: .zero, size: calculatedSize) }
            let finalRects = Self.lockedRects(
                for: NSRange(location: textStorage.length - 1, length: 1), measureOption: .lineHeight,
                shadower: shadower, layoutManager: layoutManager, textStorage: textStorage, textContainer: textContainer
            )
            let finalGlyphRect = finalRects.last ?? .zero
            let origin = CGPoint(x: finalGlyphRect.maxX, y: finalGlyphRect.minY)
            return CGRect(
                origin: origin,
                size: CGSize(width: calculatedSize.width - origin.x, height: calculatedSize.height - origin.y)
            )
        }
    }

    // MARK: Locked helpers

    internal static func lockedRects(
        for textRange: NSRange,
        measureOption: TextKitRendererMeasureOption,
        shadower: TextKitShadower,
        layoutManager: NSLayoutManager,
        textStorage: NSTextStorage,
        textContainer: NSTextContainer
    ) -> [CGRect] {
        guard let clampedRange = textRange.intersection(NSRange(location: 0, length: textStorage.length)),
              clampedRange.length > 0 else { return [] }

        var firstRect = CGRect.null
        var lastRect = CGRect.null
        var blockRect = CGRect.null
        var textRects: [CGRect] = []
        let stringLength = textStorage.length
        let totalGlyphRange = layoutManager.glyphRange(forCharacterRange: clampedRange, actualCharacterRange: nil)

        layoutManager.enumerateLineFragments(forGlyphRange: totalGlyphRange) { _, usedRect, _, glyphRange, _ in
            var lineRect = CGRect.null
            if usedRect.isEmpty {
                lineRect = usedRect
            } else if let lineGlyphRange = totalGlyphRange.intersection(glyphRange) {
                for index in lineGlyphRange.location..<min(NSMaxRange(lineGlyphRange), stringLength) {
                    let properGlyphRect = internalRect(
                        forGlyphAt: index, measureOption: measureOption,
                        layoutManager: layoutManager, textContainer: textContainer, textStorage: textStorage
                    )
                    if !properGlyphRect.isEmpty {
                        lineRect = lineRect.isNull ? properGlyphRect : lineRect.union(properGlyphRect)
                    }
                }
            }

            guard !lineRect.isNull else { return }
            if measureOption == .block {
                if firstRect.isNull {
                    firstRect = lineRect
                } else if lastRect.isNull {
                    lastRect = lineRect
                } else {
                    blockRect = blockRect.isNull ? lastRect : blockRect.union(lastRect)
                    lastRect = lineRect
                }
            } else {
                textRects.append(shadower.offsetRect(internalRect: lineRect))
            }
        }

        if measureOption == .block {
            if !firstRect.isNull {
                if !blockRect.isNull {
                    let rightEdge = max(blockRect.maxX, lastRect.maxX)
                    if rightEdge > firstRect.maxX {
                        firstRect.size.width += rightEdge - firstRect.maxX
                    }
                    blockRect.origin.x = min(firstRect.minX, lastRect.minX)
                    blockRect.size.width += max(firstRect.maxX, lastRect.maxX) - blockRect.maxX
                }
                if !lastRect.isNull {
                    let leftEdge = min(blockRect.minX, firstRect.minX)
                    let nudge = max(lastRect.minX - leftEdge, 0)
                    lastRect.origin.x = min(leftEdge, lastRect.minX)
                    lastRect.size.width += nudge
                }
                textRects.append(shadower.offsetRect(internalRect: firstRect))
            }
            if !blockRect.isNull {
                textRects.append(shadower.offsetRect(internalRect: blockRect))
            }
            if !lastRect.isNull {
                textRects.append(shadower.offsetRect(internalRect: lastRect))
            }
        }
        return textRects
    }

    internal static func internalRect(
        forGlyphAt glyphIndex: Int,
        measureOption: TextKitRendererMeasureOption,
        layoutManager: NSLayoutManager,
        textContainer: NSTextContainer,
        textStorage: NSTextStorage
    ) -> CGRect {
        let characterIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)
        var glyph = layoutManager.cgGlyph(at: glyphIndex)
        let font = (textStorage
            .attribute(.font, at: characterIndex, effectiveRange: nil) as? UIFont ?? .systemFont(ofSize: 12)) as CTFont
        let glyphRect = layoutManager.boundingRect(
            forGlyphRange: NSRange(location: glyphIndex, length: 1),
            in: textContainer
        )
        let advance = glyph == CGGlyph(0xFFFF)
            ? glyphRect.width
            : CGFloat(CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, nil, 1))
        let glyphCenter = CGPoint(x: glyphRect.midX, y: glyphRect.midY)

        switch measureOption {
        case .capHeight, .block:
            let ascent = CTFontGetAscent(font)
            let descent = CTFontGetDescent(font)
            let capHeight = CTFontGetCapHeight(font)
            let leading = CTFontGetLeading(font)
            let padding = textCapHeightPadding * descent
            return CGRect(
                x: glyphCenter.x - advance * 0.5,
                y: glyphCenter.y - (ascent + descent) * 0.5 + (ascent - capHeight) - padding + leading,
                width: advance,
                height: capHeight + 2 * padding
            )
        case .lineHeight:
            return CGRect(
                x: glyphCenter.x - advance * 0.5,
                y: glyphRect.origin.y,
                width: advance,
                height: glyphRect.height
            )
        }
    }
}
