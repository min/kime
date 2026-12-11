import Synchronization
import UIKit

/// Finds the largest of the attributes' `pointSizeScaleFactors` at which the text fits.
package final class TextKitFontSizeAdjuster: Sendable {
    private let context: TextKitContext
    private let attributes: TextKitAttributes
    package let constrainedSize: CGSize
    private let cachedScaleFactor = Mutex<CGFloat?>(nil)

    package init(context: TextKitContext, constrainedSize: CGSize, attributes: TextKitAttributes) {
        self.context = context
        self.constrainedSize = constrainedSize
        self.attributes = attributes
    }

    package var scaleFactor: CGFloat {
        if let cached = cachedScaleFactor.withLock({ $0 }) {
            return cached
        }
        let factor = computeScaleFactor()
        cachedScaleFactor.withLock { $0 = factor }
        return factor
    }

    package static func adjustFontSize(in string: NSMutableAttributedString, scaleFactor: CGFloat) {
        guard scaleFactor != 1 else { return }
        string.beginEditing()
        defer { string.endEditing() }

        let original = string.copy() as! NSAttributedString
        original.enumerateAttributes(in: NSRange(location: 0, length: original.length)) { attributes, range, _ in
            if let font = attributes[.font] as? UIFont {
                string.removeAttribute(.font, range: range)
                string.addAttribute(.font, value: font.withSize((font.pointSize * scaleFactor).rounded()), range: range)
            }
            if let kerning = attributes[.kern] as? NSNumber {
                string.removeAttribute(.kern, range: range)
                string.addAttribute(
                    .kern,
                    value: NSNumber(value: Double(kerning.floatValue) * Double(scaleFactor)),
                    range: range
                )
            }
            if let style = attributes[.paragraphStyle] as? NSParagraphStyle,
               let paragraphStyle = style.mutableCopy() as? NSMutableParagraphStyle {
                paragraphStyle.lineSpacing *= scaleFactor
                paragraphStyle.paragraphSpacing *= scaleFactor
                paragraphStyle.firstLineHeadIndent *= scaleFactor
                paragraphStyle.headIndent *= scaleFactor
                paragraphStyle.tailIndent *= scaleFactor
                paragraphStyle.minimumLineHeight *= scaleFactor
                paragraphStyle.maximumLineHeight *= scaleFactor
                string.removeAttribute(.paragraphStyle, range: range)
                string.addAttribute(.paragraphStyle, value: paragraphStyle, range: range)
            }
        }
    }

    private func computeScaleFactor() -> CGFloat {
        guard !attributes.pointSizeScaleFactors.isEmpty, !constrainedSize.width.isInfinite else { return 1 }
        let scaleFactors = [1] + attributes.pointSizeScaleFactors
        let maximumNumberOfLines = attributes.maximumNumberOfLines
        let constrainedSize = constrainedSize

        return context.withLockedComponents { _, textStorage, _ in
            let string = textStorage.string as NSString
            var longestWord = ""
            for word in string.components(separatedBy: .whitespaces)
                where (word as NSString).length > (longestWord as NSString).length {
                longestWord = word
            }

            var longestWordFits = longestWord.isEmpty
            var maxLinesFits = maximumNumberOfLines <= 0
            var heightFits = constrainedSize.height.isInfinite

            let longestWordSize: CGSize = longestWordFits ? .zero : textStorage
                .attributedSubstring(from: string.range(of: longestWord))
                .boundingRect(
                    with: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude),
                    options: .usesLineFragmentOrigin, context: nil
                ).size

            var adjustedScale: CGFloat = 1
            for scale in scaleFactors {
                if longestWordFits, maxLinesFits, heightFits {
                    break
                }
                adjustedScale = scale
                if !longestWordFits {
                    longestWordFits = longestWordSize.width * scale <= constrainedSize.width
                }
                guard longestWordFits else { continue }

                let scaledString = NSMutableAttributedString(attributedString: textStorage)
                Self.adjustFontSize(in: scaledString, scaleFactor: scale)
                let sizing = SizingStack(
                    constrainedWidth: constrainedSize.width,
                    attributes: attributes,
                    string: scaledString
                )
                if !maxLinesFits {
                    maxLinesFits = sizing.lineCount(upTo: maximumNumberOfLines) <= maximumNumberOfLines
                }
                if maxLinesFits, !heightFits {
                    heightFits = sizing.boundingSize.height <= constrainedSize.height
                }
            }
            return adjustedScale
        }
    }
}

private struct SizingStack {
    let layoutManager: NSLayoutManager
    let textContainer: NSTextContainer
    let textStorage: NSTextStorage

    init(constrainedWidth: CGFloat, attributes: TextKitAttributes, string: NSAttributedString) {
        layoutManager = TextKitLayoutManager()
        layoutManager.usesFontLeading = false
        textContainer = NSTextContainer(size: CGSize(width: constrainedWidth, height: .greatestFiniteMagnitude))
        textContainer.lineFragmentPadding = 0
        textContainer.maximumNumberOfLines = 0
        textContainer.lineBreakMode = attributes.lineBreakMode
        textContainer.exclusionPaths = attributes.exclusionPaths.map { UIBezierPath(cgPath: $0.cgPath) }
        layoutManager.addTextContainer(textContainer)
        textStorage = NSTextStorage(attributedString: string)
        textStorage.addLayoutManager(layoutManager)
        layoutManager.ensureLayout(for: textContainer)
    }

    func lineCount(upTo limit: Int) -> Int {
        var lineCount = 0
        var lineRange = NSRange(location: 0, length: 0)
        while NSMaxRange(lineRange) < layoutManager.numberOfGlyphs, lineCount <= limit {
            layoutManager.lineFragmentRect(forGlyphAt: NSMaxRange(lineRange), effectiveRange: &lineRange)
            lineCount += 1
        }
        return lineCount
    }

    var boundingSize: CGSize {
        layoutManager.boundingRect(
            forGlyphRange: NSRange(location: 0, length: layoutManager.numberOfGlyphs),
            in: textContainer
        ).size
    }
}
