import Foundation

/// An immutable attributed string that can cross isolation boundaries.
///
/// `NSAttributedString` is not `Sendable`. Both text engines take their input through this wrapper, which
/// owns a private immutable copy: callers keep no reference that could be mutated later, and
/// `NSAttributedString` is safe to read from several threads once it is immutable.
public struct AttributedText: @unchecked Sendable, Hashable, CustomStringConvertible {
    /// The wrapped immutable string. Never mutated, never handed out as a mutable object.
    public let attributedString: NSAttributedString

    /// Wraps an immutable copy of `attributedString`.
    public init(attributedString: NSAttributedString) {
        // `copy()` of an immutable NSAttributedString returns the receiver; of a mutable one, a new
        // immutable instance. Either way nobody else can mutate what we hold.
        self.attributedString = attributedString.copy() as! NSAttributedString
    }

    /// Wraps `string` with the given attributes.
    public init(string: String, attributes: [NSAttributedString.Key: Any]? = nil) {
        attributedString = NSAttributedString(string: string, attributes: attributes)
    }

    /// The empty string.
    public static let empty = AttributedText(string: "")

    /// The length in UTF-16 code units.
    public var length: Int {
        attributedString.length
    }

    /// Whether the string has no characters.
    public var isEmpty: Bool {
        attributedString.length == 0
    }

    /// The plain characters.
    public var string: String {
        attributedString.string
    }

    /// The full range, `0..<length`.
    public var fullRange: NSRange {
        NSRange(location: 0, length: attributedString.length)
    }

    /// A mutable copy for building a derived string. The copy is owned by the caller.
    public func mutableCopy() -> NSMutableAttributedString {
        attributedString.mutableCopy() as! NSMutableAttributedString
    }

    public static func == (lhs: AttributedText, rhs: AttributedText) -> Bool {
        lhs.attributedString === rhs.attributedString || lhs.attributedString.isEqual(to: rhs.attributedString)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(attributedString.hash)
    }

    public var description: String {
        attributedString.description
    }
}
