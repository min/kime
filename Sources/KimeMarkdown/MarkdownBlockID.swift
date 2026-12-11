/// Identifies a block across re-parses of a growing source.
///
/// A parser that sees the same source again with more text appended gives every block that was already
/// there the identifier it had before, including a block whose content grew (a paragraph that gained a
/// sentence, a list that gained an item). A renderer keeps what it built for an identifier and updates it
/// only if the block's `content` differs.
///
/// The identity rule of `MarkdownParser` and `MarkdownStream`: a block (or list item) is the same block
/// as one in the previous document when it has the same parent (the parent's identifier, or the document)
/// and starts at the same UTF-8 offset; it then keeps that identifier, whatever its kind became (a
/// paragraph that turns into a setext heading or a table keeps its identifier). Any other block gets a
/// new identifier, larger than every one handed out before, so identifiers are unique within a document
/// and never reused by a stream. `MarkdownParser.parse` numbers blocks 1, 2, 3, … in document order
/// (pre-order, list items included), so the same source always gives the same identifiers.
public struct MarkdownBlockID: Sendable, Hashable, CustomStringConvertible {
    public var rawValue: UInt64

    public init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public var description: String {
        "#\(rawValue)"
    }
}
