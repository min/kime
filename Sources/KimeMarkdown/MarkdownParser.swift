/// Parses a whole source at once. A value type with no state: use it from any thread.
public struct MarkdownParser: Sendable {
    public var options: MarkdownOptions

    public init(options: MarkdownOptions = .default) {
        self.options = options
    }

    /// Parses `source`. Blocks get identifiers 1, 2, 3, … in document order (a block before the blocks
    /// inside it), so the same source always gives the same document.
    public func parse(_ source: String) -> MarkdownDocument {
        var source = source
        return source.withUTF8 { bytes in
            let tree = BlockParser.parse(
                bytes,
                range: 0..<bytes.count,
                completeEnd: bytes.count,
                options: options.extensions
            )
            var definitions: [String: LinkTarget] = [:]
            for definition in tree.definitions where definitions[definition.label] == nil {
                definitions[definition.label] = LinkTarget(destination: definition.destination, title: definition.title)
            }
            var builder = DocumentBuilder(
                src: bytes,
                tree: tree,
                options: options.extensions,
                resolver: ReferenceResolver(definitions: definitions, recordsLookups: false),
                ids: BlockIDAllocator()
            )
            return MarkdownDocument(blocks: builder.build().map(\.block))
        }
    }
}

public extension MarkdownDocument {
    init(parsing source: String, options: MarkdownOptions = .default) {
        self = MarkdownParser(options: options).parse(source)
    }
}
