import UIKit

/// Lays out and draws text with TextKit-1.
public final class TextKitRenderer: Sendable {
    public let attributes: TextKitAttributes
    public let constrainedSize: CGSize
    package let context: TextKitContext
    public let truncater: any TextKitTruncating
    package let fontSizeAdjuster: TextKitFontSizeAdjuster
    package let shadower: TextKitShadower
    public let currentScaleFactor: CGFloat
    public let size: CGSize

    public init(attributes: TextKitAttributes, constrainedSize: CGSize) {
        self.attributes = attributes
        self.constrainedSize = constrainedSize

        let shadower = TextKitShadower(
            shadowOffset: attributes.shadowOffset, shadowColor: attributes.shadowColor,
            shadowOpacity: attributes.shadowOpacity, shadowRadius: attributes.shadowRadius
        )
        self.shadower = shadower
        let shadowConstrainedSize = shadower.insetSize(constrainedSize: constrainedSize)

        let context = TextKitContext(
            attributedString: attributes.attributedString, tintColor: attributes.tintColor,
            lineBreakMode: attributes.lineBreakMode, maximumNumberOfLines: attributes.maximumNumberOfLines,
            exclusionPaths: attributes.exclusionPaths, constrainedSize: shadowConstrainedSize
        )
        self.context = context
        let truncater = TextKitTailTruncater(
            context: context, truncationAttributedString: attributes.truncationAttributedString,
            avoidTailTruncationSet: attributes.avoidTailTruncationSet ?? TextKitAttributes.defaultAvoidTailTruncationSet
        )
        self.truncater = truncater
        let fontSizeAdjuster = TextKitFontSizeAdjuster(
            context: context, constrainedSize: shadowConstrainedSize, attributes: attributes
        )
        self.fontSizeAdjuster = fontSizeAdjuster

        let scaleFactor: CGFloat = (!constrainedSize.width.isInfinite && !attributes.pointSizeScaleFactors.isEmpty)
            ? fontSizeAdjuster.scaleFactor : 1
        currentScaleFactor = scaleFactor

        let boundingRect = context.withLockedComponents { layoutManager, textStorage, textContainer in
            Self.withScaledTextStorage(scaleFactor, layoutManager: layoutManager, textStorage: textStorage) {
                truncater.truncate(layoutManager: layoutManager, textStorage: textStorage, textContainer: textContainer)
                layoutManager.ensureLayout(for: textContainer)
                return layoutManager.usedRect(for: textContainer)
            }
        }
        let clipped = boundingRect.intersection(CGRect(origin: .zero, size: constrainedSize))
        size = shadower.outsetSize(insetSize: clipped.isNull ? .zero : clipped.size)
    }

    public func draw(context: CGContext, bounds: CGRect) {
        let bounds = bounds.intersection(CGRect(origin: .zero, size: constrainedSize))
        guard !bounds.isNull else { return }
        let origin = shadower.insetRect(constrainedRect: bounds).origin
        let scaleFactor = currentScaleFactor

        context.saveGState()
        shadower.setShadow(in: context)
        UIGraphicsPushContext(context)
        self.context.withLockedComponents { layoutManager, textStorage, textContainer in
            Self.withScaledTextStorage(scaleFactor, layoutManager: layoutManager, textStorage: textStorage) {
                let glyphRange = layoutManager.glyphRange(
                    forBoundingRect: CGRect(origin: .zero, size: textContainer.size), in: textContainer
                )
                layoutManager.drawBackground(forGlyphRange: glyphRange, at: origin)
                layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: origin)
            }
        }
        UIGraphicsPopContext()
        context.restoreGState()
    }

    public var visibleRanges: [NSRange] {
        truncater.visibleRanges
    }

    public var firstVisibleRange: NSRange {
        truncater.firstVisibleRange
    }

    public var lineCount: Int {
        context.withLockedComponents { layoutManager, _, textContainer in
            let glyphRange = layoutManager.glyphRange(for: textContainer)
            var lineCount = 0
            var lineRange = NSRange(location: glyphRange.location, length: 0)
            while NSMaxRange(lineRange) < NSMaxRange(glyphRange) {
                let start = NSMaxRange(lineRange)
                layoutManager.lineFragmentRect(forGlyphAt: start, effectiveRange: &lineRange)
                guard NSMaxRange(lineRange) > start else { break }
                lineCount += 1
            }
            return lineCount
        }
    }

    public var isTruncated: Bool {
        firstVisibleRange.length < (attributes.attributedString?.length ?? 0)
    }

    var isScaled: Bool {
        currentScaleFactor > 0 && currentScaleFactor < 1
    }

    static func withScaledTextStorage<Result>(
        _ scaleFactor: CGFloat,
        layoutManager: NSLayoutManager,
        textStorage: NSTextStorage,
        _ body: () -> Result
    ) -> Result {
        guard scaleFactor > 0, scaleFactor < 1 else { return body() }
        let scaledString = NSMutableAttributedString(attributedString: textStorage)
        TextKitFontSizeAdjuster.adjustFontSize(in: scaledString, scaleFactor: scaleFactor)
        let scaledTextStorage = NSTextStorage(attributedString: scaledString)
        textStorage.removeLayoutManager(layoutManager)
        scaledTextStorage.addLayoutManager(layoutManager)
        defer {
            scaledTextStorage.removeLayoutManager(layoutManager)
            textStorage.addLayoutManager(layoutManager)
        }
        return body()
    }
}
