import UIKit

/// What is under a point in rendered text.
public struct TextKitTextCheckingResult: Sendable, Hashable {
    public enum Kind: Sendable, Hashable {
        /// A `.textKitEntity` attribute.
        case entity(attribute: TextKitEntityAttribute)
        /// The truncation string (or its `.textKitTruncation` part).
        case truncation
    }

    public let kind: Kind
    /// The range in the original string (for truncation: the token's range after the visible text).
    public let range: NSRange

    public init(kind: Kind, range: NSRange) {
        self.kind = kind
        self.range = range
    }
}

public extension TextKitRenderer {
    /// The entity or truncation token at `point` (external coordinates), preferring the entity whose
    /// glyph centroid is nearest; `nil` if neither is there.
    func textCheckingResult(point: CGPoint) -> TextKitTextCheckingResult? {
        let attributedString = attributes.attributedString?.attributedString
        let truncationString = attributes.truncationAttributedString?.attributedString
        let truncationLength = truncationString?.length ?? 0

        // The tappable part of the truncation string: the last range marked `.textKitTruncation`,
        // or the whole string when nothing is marked.
        var truncationTokenRange = NSRange(location: NSNotFound, length: 0)
        truncationString?.enumerateAttribute(.textKitTruncation, in: NSRange(
            location: 0,
            length: truncationLength
        )) { value, range, _ in
            if value != nil, range.length > 0 {
                truncationTokenRange = range
            }
        }
        if truncationTokenRange.location == NSNotFound {
            truncationTokenRange = NSRange(location: 0, length: truncationLength)
        }
        // The token follows the visible text in the drawn string.
        truncationTokenRange.location += NSMaxRange(truncater.firstVisibleRange)

        var result: TextKitTextCheckingResult?
        var minimumDistance = CGFloat.greatestFiniteMagnitude
        enumerateTextIndexes(position: point) { index, glyphBoundingRect, _ in
            if index >= truncationTokenRange.location {
                result = TextKitTextCheckingResult(kind: .truncation, range: truncationTokenRange)
            } else if let attributedString, index < attributedString.length {
                var range = NSRange(location: 0, length: 0)
                let entity = attributedString.attribute(
                    .textKitEntity,
                    at: index,
                    effectiveRange: &range
                ) as? TextKitEntityAttribute
                let distance = hypot(glyphBoundingRect.midX - point.x, glyphBoundingRect.midY - point.y)
                if let entity, distance < minimumDistance {
                    result = TextKitTextCheckingResult(kind: .entity(attribute: entity), range: range)
                    minimumDistance = distance
                }
            }
        }
        return result
    }
}
