/// A run of code of one kind. Text between tokens is plain.
public struct CodeToken: Sendable, Hashable {
    public var kind: CodeTokenKind
    /// The token's extent in UTF-16 code units of the code, the unit `NSAttributedString` uses.
    public var range: Range<Int>

    public init(kind: CodeTokenKind, range: Range<Int>) {
        self.kind = kind
        self.range = range
    }
}
