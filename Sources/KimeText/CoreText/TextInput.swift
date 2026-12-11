import CoreGraphics
import UIKit

// The editable view converts these value types to UIKit text input objects at its boundary.

/// Text position affinity. An offset after the last character of a line has backward affinity;
/// before the first character of the following line, forward affinity.
public enum TextAffinity: Int, Sendable, Hashable {
    /// The offset appears before the character.
    case forward = 0
    /// The offset appears after the character.
    case backward = 1
}

/// A position in the backing string: an offset plus an affinity.
public struct TextPosition: Sendable, Hashable, Comparable, CustomStringConvertible {
    public var offset: Int
    public var affinity: TextAffinity

    public init(offset: Int, affinity: TextAffinity = .forward) {
        self.offset = offset
        self.affinity = affinity
    }

    /// Ordered by offset; at the same offset a backward position sorts before a forward one.
    public static func < (lhs: TextPosition, rhs: TextPosition) -> Bool {
        if lhs.offset != rhs.offset {
            return lhs.offset < rhs.offset
        }
        return lhs.affinity == .backward && rhs.affinity == .forward
    }

    public var description: String {
        "(\(offset)\(affinity == .forward ? "F" : "B"))"
    }
}

/// A range of the backing string between two positions. `start <= end` always holds.
public struct TextRange: Sendable, Hashable, CustomStringConvertible {
    public let start: TextPosition
    public let end: TextPosition

    /// Creates a range; the positions are swapped if `start > end`.
    public init(start: TextPosition, end: TextPosition) {
        if start > end {
            self.start = end
            self.end = start
        } else {
            self.start = start
            self.end = end
        }
    }

    /// A range whose two ends both have `affinity`.
    public init(range: NSRange, affinity: TextAffinity = .forward) {
        self.init(
            start: TextPosition(offset: range.location, affinity: affinity),
            end: TextPosition(offset: range.location + range.length, affinity: affinity)
        )
    }

    /// `{0, 0}` with forward affinity.
    public static let `default` = TextRange(range: NSRange(location: 0, length: 0))

    /// Whether both ends have the same offset.
    public var isEmpty: Bool {
        start.offset == end.offset
    }

    /// The range as an `NSRange`.
    public var nsRange: NSRange {
        NSRange(location: start.offset, length: end.offset - start.offset)
    }

    public var description: String {
        "(\(start.offset), \(end.offset - start.offset))\(end.affinity == .forward ? "F" : "B")"
    }
}

/// One rectangle of a selection, in layout coordinates.
public struct TextSelectionRect: Sendable, Hashable {
    public var rect: CGRect
    public var writingDirection: NSWritingDirection
    public var containsStart: Bool
    public var containsEnd: Bool
    public var isVertical: Bool

    public init(
        rect: CGRect,
        writingDirection: NSWritingDirection = .natural,
        containsStart: Bool = false,
        containsEnd: Bool = false,
        isVertical: Bool = false
    ) {
        self.rect = rect
        self.writingDirection = writingDirection
        self.containsStart = containsStart
        self.containsEnd = containsEnd
        self.isVertical = isVertical
    }
}
