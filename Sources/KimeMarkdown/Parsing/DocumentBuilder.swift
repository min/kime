/// Hands out block identifiers. A block whose parent identifier and start offset match a block of the
/// previous document gets that block's identifier back; any other block gets a new one.
struct BlockIDAllocator {
    struct Key: Hashable {
        var parent: UInt64
        var start: Int
    }

    var next: UInt64 = 1
    var previous: [Key: MarkdownBlockID] = [:]

    mutating func id(parent: UInt64, start: Int) -> MarkdownBlockID {
        if let id = previous[Key(parent: parent, start: start)] {
            return id
        }
        let id = MarkdownBlockID(next)
        next += 1
        return id
    }

    /// Remembers the identifiers of `blocks` (and everything inside them) for the next round.
    mutating func remember(_ blocks: some Sequence<MarkdownBlock>, parent: UInt64 = 0) {
        for block in blocks {
            if let start = block.sourceRange?.lowerBound {
                previous[Key(parent: parent, start: start)] = block.id
            }
            let id = block.id.rawValue
            switch block.content {
            case .blockQuote(let children): remember(children, parent: id)
            case .details(let details): remember(details.blocks, parent: id)
            case .list(let list):
                for item in list.items {
                    if let start = item.sourceRange?.lowerBound {
                        previous[Key(parent: id, start: start)] = item.id
                    }
                    remember(item.blocks, parent: item.id.rawValue)
                }
            default: break
            }
        }
    }
}

/// A top-level block with what the stream needs to know about it.
struct TopLevelBlock {
    var block: MarkdownBlock
    /// The start of the source line where the block begins.
    var lineStart: Int
    /// The normalized labels its inline content looked up.
    var lookups: Set<String>
}

struct DocumentBuilder {
    let src: Bytes
    let nodes: [BlockNode]
    let inlineOptions: InlineOptions
    var resolver: ReferenceResolver
    var ids: BlockIDAllocator

    init(
        src: Bytes,
        tree: BlockTree,
        options: MarkdownOptions.Extensions,
        resolver: ReferenceResolver,
        ids: BlockIDAllocator
    ) {
        self.src = src
        nodes = tree.nodes
        inlineOptions = InlineOptions.cached(for: options)
        self.resolver = resolver
        self.ids = ids
    }

    mutating func build() -> [TopLevelBlock] {
        nodes[0].children.map { child in
            resolver.lookups.removeAll(keepingCapacity: true)
            return TopLevelBlock(
                block: makeBlock(child, parent: 0),
                lineStart: nodes[child].lineStart,
                lookups: resolver.lookups
            )
        }
    }

    func range(_ node: BlockNode) -> Range<Int> {
        node.start..<max(node.start, node.end)
    }

    mutating func makeChildren(_ indices: [Int], parent: MarkdownBlockID) -> [MarkdownBlock] {
        indices.map { makeBlock($0, parent: parent.rawValue) }
    }

    mutating func makeBlock(_ index: Int, parent: UInt64) -> MarkdownBlock {
        let node = nodes[index]
        let id = ids.id(parent: parent, start: node.start)
        let content: MarkdownBlock.Content = switch node.kind {
        case .paragraph:
            {
                let (inlines, math) = parseInlines(node.content, rightTrim: true, detectDisplayMath: inlineOptions.math)
                return math.map(MarkdownBlock.Content.mathBlock) ?? .paragraph(inlines)
            }()
        case .heading:
            .heading(level: node.level, content: parseInlines(node.content, rightTrim: true).0)
        case .blockQuote, .document, .item:
            .blockQuote(makeChildren(node.children, parent: id))
        case .list:
            .list(MarkdownList(
                isOrdered: node.list.isOrdered,
                start: node.list.start,
                isTight: node.isTight,
                items: node.children.map { itemIndex in
                    let item = nodes[itemIndex]
                    let itemID = ids.id(parent: id.rawValue, start: item.start)
                    return MarkdownListItem(
                        id: itemID,
                        task: item.task,
                        blocks: makeChildren(item.children, parent: itemID),
                        sourceRange: range(item)
                    )
                }
            ))
        case .codeBlock:
            .codeBlock(MarkdownCodeBlock(
                info: String(markdownBytes: node.info),
                code: String(markdownBytes: node.content),
                isFenced: node.isFenced
            ))
        case .htmlBlock:
            .html(String(markdownBytes: node.content))
        case .thematicBreak:
            .thematicBreak
        case .table:
            .table(MarkdownTable(
                alignments: node.alignments,
                header: node.headerCells.map { MarkdownTable.Cell(parseInlines($0, rightTrim: false).0) },
                rows: node.rows.map { row in row.map { MarkdownTable.Cell(parseInlines($0, rightTrim: false).0) } }
            ))
        case .mathBlock:
            .mathBlock(node.content.withBytes { b in
                String(markdownBytes: node.content[Scan.trimWhitespace(b, 0..<b.count)])
            })
        case .details:
            .details(MarkdownDetails(
                summary: node.summary.map { bytes in
                    let lo = bytes.withBytes { Scan.skipWhitespace($0, 0, $0.count) }
                    return parseInlines(Array(bytes[lo...]), rightTrim: true).0
                } ?? [],
                blocks: makeChildren(node.children, parent: id),
                isOpen: node.detailsIsOpen
            ))
        }
        return MarkdownBlock(id: id, content: content, sourceRange: range(node))
    }

    mutating func parseInlines(_ bytes: [UInt8], rightTrim: Bool, detectDisplayMath: Bool = false)
        -> ([MarkdownInline], String?) {
        var end = bytes.count
        if rightTrim {
            while end > 0, bytes[end - 1].isASCIIWhitespace {
                end -= 1
            }
        }
        guard end > 0 else { return ([], nil) }
        let options = inlineOptions
        return bytes.withBytes { b in
            var parser = InlineParser(b, end: end, options: options)
            parser.parse(resolver: &resolver)
            let math = detectDisplayMath ? parser.soleDisplayMath() : nil
            return (math == nil ? parser.makeInlines() : [], math)
        }
    }
}
