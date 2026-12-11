/// Parses a source that arrives in pieces (a reply being generated, a file being downloaded).
///
/// After every `append`, `document` is what `MarkdownParser.parse` returns for all the text so far,
/// except for block identifiers: a block that was in the previous `document` keeps its identifier, so a
/// renderer rebuilds only what changed (see `MarkdownBlockID` for the exact rule). Appending costs time
/// in proportion to the text that can still change (as a rule the last top-level block), not to the
/// whole source.
///
/// How it works: the stream remembers the start of the last top-level block that is still open after
/// the last complete line. Blocks before it can no longer change, except through a link reference
/// definition that arrives later; an `append` parses only the text from that point on, and re-parses
/// an earlier block only when a definition it looked up appears, changes or disappears.
public struct MarkdownStream: Sendable {
    public let options: MarkdownOptions
    /// The document for all the text appended so far.
    public internal(set) var document = MarkdownDocument()
    /// The indexes in `document.blocks` of the top-level blocks that the last `append` added or changed,
    /// in increasing order. A block that kept its identifier and its value is not listed.
    public internal(set) var changedBlockIndexes: [Int] = []
    /// The identifiers of the top-level blocks that the last `append` removed from the document.
    public internal(set) var removedBlockIDs: [MarkdownBlockID] = []

    var bytes: [UInt8] = []
    /// Where the part of the source that can still change starts (a line start).
    var checkpoint = 0
    /// `document.blocks[..<closedCount]` are final.
    var closedCount = 0
    /// For each final block, the source lines it was parsed from, to re-parse it for a late definition.
    var closedSlices: [Range<Int>] = []
    /// Labels looked up by final blocks, with the indexes of those blocks.
    var closedLookups: [String: Set<Int>] = [:]
    /// Link reference definitions from the final part of the source (the first one of a label wins).
    var closedDefinitions: [String: LinkTarget] = [:]
    /// Link reference definitions from the part that can still change, as of the last `append`.
    var openDefinitions: [ReferenceDefinition] = []
    /// Non-nil when the sole open top-level block is an open fenced code block whose opening line is complete.
    var openFencedCode: OpenFencedCodeState?
    var nextID: UInt64 = 1
    /// The number of source bytes the last `append` parsed (for tests of the cost model).
    var lastParsedByteCount = 0

    public init(options: MarkdownOptions = .default) {
        self.options = options
    }

    /// All the text appended so far.
    public var source: String {
        String(repairingUTF8: bytes)
    }

    /// Forgets everything appended so far.
    public mutating func reset() {
        self = MarkdownStream(options: options)
    }

    /// Adds text to the end of the source and updates `document`.
    public mutating func append(_ text: String) {
        guard !text.isEmpty else {
            changedBlockIndexes = []
            removedBlockIDs = []
            return
        }
        let oldCount = bytes.count
        bytes.append(contentsOf: text.utf8)
        if !tryAppendToOpenFencedCode(from: oldCount) {
            openFencedCode = nil
            update()
        }
    }
}
