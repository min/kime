/// The deepest nesting of container blocks (block quotes, lists, list items, details). Container
/// markers beyond it are read as text, so a hostile source cannot make the tree arbitrarily deep.
let maxBlockNesting = 96

struct ReferenceDefinition {
    var label: String
    var destination: String
    var title: String?
    /// The start of the line where the definition's top-level block began.
    var topLevelLineStart: Int

    var target: LinkTarget {
        LinkTarget(destination: destination, title: title)
    }
}

struct ListMarker {
    var length = 0
    var isOrdered = false
    var bulletChar: UInt8 = 0
    var delimiter: UInt8 = 0
    var start = 1
    var padding = 0
    var markerOffset = 0

    func matches(_ other: ListMarker) -> Bool {
        isOrdered == other.isOrdered && bulletChar == other.bulletChar && delimiter == other.delimiter
    }
}

struct BlockNode {
    enum Kind: Equatable {
        case document, blockQuote, list, item, paragraph, heading, codeBlock, htmlBlock, thematicBreak, table
        case mathBlock, details
    }

    var kind: Kind
    var parent: Int
    var depth: Int
    var children: [Int] = []
    var isOpen = true
    var lastLineBlank = false
    /// Source offsets: where the block starts, where its last line ends, and the start of its first line.
    var start: Int
    var end: Int
    var lineStart: Int

    /// Accumulated text: paragraph lines, code, HTML, math.
    var content: [UInt8] = []
    /// For paragraphs: offset in `content` and in the source of each line.
    var lineOffsets: [Int] = []
    var lineSourceStarts: [Int] = []

    var list = ListMarker()
    var isTight = true
    var task: MarkdownListItem.Task?
    var level = 0
    var isSetext = false
    var isFenced = false
    var fenceChar: UInt8 = 0
    var fenceLength = 0
    var fenceOffset = 0
    var info: [UInt8] = []
    var lastNonBlankEnd = 0
    var htmlType = 0
    var alignments: [MarkdownTable.Alignment?] = []
    var headerCells: [[UInt8]] = []
    var rows: [[[UInt8]]] = []
    var paddedCells = 0
    var tableVisited = false
    var summary: [UInt8]?
    var detailsIsOpen = false
    var summaryAllowed = true

    init(kind: Kind, parent: Int, depth: Int, start: Int, lineStart: Int) {
        self.kind = kind
        self.parent = parent
        self.depth = depth
        self.start = start
        end = start
        self.lineStart = lineStart
    }

    var acceptsLines: Bool {
        switch kind {
        case .paragraph, .heading, .codeBlock, .htmlBlock, .mathBlock: true
        default: false
        }
    }

    func canContain(_ child: Kind) -> Bool {
        switch kind {
        case .document, .blockQuote, .item, .details: child != .item
        case .list: child == .item
        default: false
        }
    }
}

/// State describing a sole open top-level fenced code block whose opening fence line is complete,
/// enabling `MarkdownStream` to append chunks in O(chunk) time without re-parsing from `checkpoint`.
struct OpenFencedCodeState: Sendable {
    var blockStart: Int
    var blockEnd: Int
    var fenceChar: UInt8
    var fenceLength: Int
    var fenceOffset: Int
    var currentLineStart: Int
    var tentativeUTF8Count: Int
    var endsWithCR: Bool
}

struct BlockTree {
    var nodes: [BlockNode]
    var definitions: [ReferenceDefinition]
    /// The line start of the top-level block still open after the last complete line, or the end of
    /// the complete lines when none is open.
    var checkpoint: Int
    /// Non-nil when the document ends in an open top-level fenced code block whose opening line is complete.
    var openFencedCode: OpenFencedCodeState?
}

struct BlockParser {
    let src: Bytes
    let tables: Bool
    let taskLists: Bool
    let math: Bool
    let details: Bool

    var nodes: [BlockNode]
    var current = 0
    var definitions: [ReferenceDefinition] = []

    // Line state; offsets are relative to `lineStart`.
    var lineStart = 0
    var lineLength = 0
    var offset = 0
    var column = 0
    var firstNonspace = 0
    var firstNonspaceColumn = 0
    var indent = 0
    var blank = false
    var partiallyConsumedTab = false
    var thematicBreakKillPos = 0
    var lineIsBlank = false

    init(source: Bytes, base: Int, options: MarkdownOptions.Extensions) {
        src = source
        tables = options.contains(.tables)
        taskLists = options.contains(.taskLists)
        math = options.contains(.math)
        details = options.contains(.htmlElements)
        nodes = [BlockNode(kind: .document, parent: -1, depth: 0, start: base, lineStart: base)]
    }

    /// Parses `src[range]`. `completeEnd` marks where the incomplete last line starts (for a
    /// stream); the returned checkpoint is computed there.
    static func parse(_ source: Bytes, range: Range<Int>, completeEnd: Int, options: MarkdownOptions.Extensions)
        -> BlockTree {
        var parser = BlockParser(source: source, base: range.lowerBound, options: options)
        var pos = range.lowerBound
        let end = range.upperBound
        var checkpoint: Int?
        var lastLinePos = pos
        var lastLineEOL = pos
        var lastLineContentStart = 0
        while pos < end {
            let eol = Scan.lineEnd(source, from: pos, end: end)
            let next = Scan.nextLineStart(source, eol: eol, end: end)
            if checkpoint == nil, pos >= completeEnd {
                checkpoint = parser.openLastChild(0).map { parser.nodes[$0].lineStart } ?? pos
            }
            if let last = parser.openLastChild(0), parser.nodes[last].kind == .codeBlock, parser.nodes[last].isFenced {
                lastLineContentStart = parser.nodes[last].content.count
            } else {
                lastLineContentStart = 0
            }
            (lastLinePos, lastLineEOL) = (pos, eol)
            parser.processLine(start: pos, length: eol - pos)
            pos = next
        }
        let openFencedCode = parser.openFencedCodeState(
            end: end,
            completeEnd: completeEnd,
            lastLinePos: lastLinePos,
            lastLineEOL: lastLineEOL,
            lastLineContentStart: lastLineContentStart
        )
        let resolvedCheckpoint = checkpoint ?? parser.openLastChild(0).map { parser.nodes[$0].lineStart } ?? pos
        parser.finishDocument()
        return BlockTree(
            nodes: parser.nodes,
            definitions: parser.definitions,
            checkpoint: resolvedCheckpoint,
            openFencedCode: openFencedCode
        )
    }

    func openFencedCodeState(
        end: Int,
        completeEnd: Int,
        lastLinePos: Int,
        lastLineEOL: Int,
        lastLineContentStart: Int
    ) -> OpenFencedCodeState? {
        guard let last = openLastChild(0) else { return nil }
        let node = nodes[last]
        guard node.kind == .codeBlock, node.isFenced, completeEnd > node.lineStart else { return nil }
        let lineComplete = lastLineEOL < end
        let tail = node.content[lastLineContentStart...]
        return OpenFencedCodeState(
            blockStart: node.start,
            blockEnd: node.end,
            fenceChar: node.fenceChar,
            fenceLength: node.fenceLength,
            fenceOffset: node.fenceOffset,
            currentLineStart: lineComplete ? end : lastLinePos,
            tentativeUTF8Count: lineComplete ? 0 :
                (tail.contains(0) ? String(markdownBytes: tail).utf8.count : tail.count),
            endsWithCR: lineComplete && lastLineEOL == end - 1 && src[lastLineEOL] == .carriageReturn
        )
    }

    // MARK: Line state

    @inline(__always) func peek(_ i: Int) -> UInt8 {
        i < lineLength ? src[lineStart + i] : .newline
    }

    @inline(__always) mutating func advanceToLineEnd() {
        advanceOffset(lineLength - offset, columns: false)
    }

    @inline(__always) mutating func advanceToFirstNonspace() {
        advanceOffset(firstNonspace - offset, columns: false)
    }

    mutating func stripFenceIndent(_ count: Int) {
        var remaining = count
        while remaining > 0, peek(offset).isSpaceOrTab {
            advanceOffset(1, columns: true)
            remaining -= 1
        }
    }

    mutating func findFirstNonspace() {
        var charsToTab = 4 - (column % 4)
        if firstNonspace <= offset {
            firstNonspace = offset
            firstNonspaceColumn = column
            while firstNonspace < lineLength {
                let c = src[lineStart + firstNonspace]
                if c == .space {
                    firstNonspace += 1
                    firstNonspaceColumn += 1
                    charsToTab = charsToTab == 1 ? 4 : charsToTab - 1
                } else if c == .tab {
                    firstNonspace += 1
                    firstNonspaceColumn += charsToTab
                    charsToTab = 4
                } else {
                    break
                }
            }
        }
        indent = firstNonspaceColumn - column
        blank = firstNonspace >= lineLength
    }

    mutating func advanceOffset(_ count: Int, columns: Bool) {
        var remaining = count
        while remaining > 0, offset < lineLength {
            if src[lineStart + offset] == .tab {
                let charsToTab = 4 - (column % 4)
                let step = columns ? min(remaining, charsToTab) : charsToTab
                partiallyConsumedTab = columns && charsToTab > remaining
                column += step
                offset += partiallyConsumedTab ? 0 : 1
                remaining -= columns ? step : 1
            } else {
                partiallyConsumedTab = false
                offset += 1
                column += 1
                remaining -= 1
            }
        }
    }

    // MARK: Tree

    mutating func addChild(_ parent: Int, _ kind: BlockNode.Kind, start: Int) -> Int {
        var parent = parent
        while !nodes[parent].canContain(kind) {
            parent = finalize(parent)
        }
        let index = nodes.count
        nodes.append(BlockNode(
            kind: kind,
            parent: parent,
            depth: nodes[parent].depth + 1,
            start: lineStart + start,
            lineStart: lineStart
        ))
        nodes[parent].children.append(index)
        return index
    }

    /// The last child of `index` if it is still open.
    func openLastChild(_ index: Int) -> Int? {
        guard let last = nodes[index].children.last, nodes[last].isOpen else { return nil }
        return last
    }

    /// Records that `index` and its ancestors extend to the end of the current line.
    mutating func touch(_ index: Int) {
        let end = lineStart + lineLength
        var i = index
        while i > 0 {
            if nodes[i].end < end {
                nodes[i].end = end
            }
            i = nodes[i].parent
        }
    }

    mutating func addLine(_ index: Int) {
        if partiallyConsumedTab {
            offset += 1
            nodes[index].content.append(contentsOf: repeatElement(.space, count: 4 - (column % 4)))
        }
        if offset < lineLength {
            nodes[index].content
                .append(contentsOf: UnsafeBufferPointer(rebasing: src[(lineStart + offset)..<(lineStart + lineLength)]))
        }
        nodes[index].content.append(.newline)
    }

    mutating func addParagraphLine(_ index: Int) {
        nodes[index].lineOffsets.append(nodes[index].content.count)
        nodes[index].lineSourceStarts.append(lineStart + min(offset, lineLength))
        addLine(index)
    }

    // MARK: Lines

    mutating func processLine(start: Int, length: Int) {
        (lineStart, lineLength, offset, column) = (start, length, 0, 0)
        (firstNonspace, firstNonspaceColumn, indent, thematicBreakKillPos) = (0, 0, 0, 0)
        (blank, partiallyConsumedTab) = (false, false)
        lineIsBlank = Scan.skipSpaces(src, start, start + length) == start + length

        var allMatched = false
        guard let lastMatched = checkOpenBlocks(&allMatched) else { return }
        var container = lastMatched
        openNewBlocks(&container, allMatched: allMatched)
        addTextToContainer(container, lastMatched: lastMatched)
    }

    mutating func checkOpenBlocks(_ allMatched: inout Bool) -> Int? {
        allMatched = false
        var container = 0
        var matchedAll = true
        while let child = openLastChild(container) {
            container = child
            findFirstNonspace()
            var matched = true
            switch nodes[container].kind {
            case .blockQuote:
                if indent <= 3, peek(firstNonspace) == UInt8(ascii: ">") {
                    advanceOffset(indent + 1, columns: true)
                    if peek(offset).isSpaceOrTab {
                        advanceOffset(1, columns: true)
                    }
                } else {
                    matched = false
                }
            case .item:
                let width = nodes[container].list.markerOffset + nodes[container].list.padding
                if indent >= width {
                    advanceOffset(width, columns: true)
                } else if blank, !nodes[container].children.isEmpty {
                    advanceToFirstNonspace()
                } else {
                    matched = false
                }
            case .codeBlock:
                if nodes[container].isFenced {
                    let fenceChar = nodes[container].fenceChar
                    let length = (indent <= 3 && peek(firstNonspace) == fenceChar)
                        ? Scan.closeCodeFence(src, lineStart + firstNonspace, lineStart + lineLength, char: fenceChar)
                        : 0
                    if length >= nodes[container].fenceLength {
                        touch(container)
                        current = finalize(container)
                        return nil
                    }
                    stripFenceIndent(nodes[container].fenceOffset)
                } else if indent >= 4 {
                    advanceOffset(4, columns: true)
                } else if blank {
                    advanceToFirstNonspace()
                } else {
                    matched = false
                }
            case .mathBlock:
                let closing = closesMathBlock(container)
                stripFenceIndent(nodes[container].fenceOffset)
                if closing {
                    appendMathClosingLine(container)
                    touch(container)
                    current = finalize(container)
                    return nil
                }
            case .heading:
                matched = false
            case .htmlBlock:
                matched = !(nodes[container].htmlType >= 6 && blank)
            case .paragraph:
                matched = !blank
            case .table:
                matched = !blank && !TableRow.cells(src, lineStart + firstNonspace, lineStart + lineLength).isEmpty
            case .details:
                if closesDetails(container) {
                    touch(container)
                    while current != container, current != 0, isDescendant(current, of: container) {
                        current = finalize(current)
                    }
                    current = finalize(container)
                    return nil
                }
            default:
                break
            }
            if !matched {
                matchedAll = false
                container = nodes[container].parent
                break
            }
        }
        allMatched = matchedAll
        return container
    }

    func isDescendant(_ node: Int, of ancestor: Int) -> Bool {
        var i = node
        while i > 0 {
            if i == ancestor {
                return true
            }
            i = nodes[i].parent
        }
        return false
    }

    mutating func openNewBlocks(_ container: inout Int, allMatched: Bool) {
        var maybeLazy = nodes[current].kind == .paragraph
        var containerKind = nodes[container].kind
        while containerKind != .codeBlock, containerKind != .htmlBlock, containerKind != .mathBlock {
            findFirstNonspace()
            let lineEnd = lineStart + lineLength
            let fns = lineStart + firstNonspace
            let canNest = nodes[container].depth < maxBlockNesting

            if indent >= 4 {
                guard !maybeLazy, !blank else { break }
                advanceOffset(4, columns: true)
                container = addChild(container, .codeBlock, start: firstNonspace)
                nodes[container].isFenced = false
            } else if containerKind == .details, nodes[container].summaryAllowed, nodes[container].children.isEmpty,
                      !blank, let summary = summaryLine(fns, lineEnd) {
                nodes[container].summary = summary
                nodes[container].summaryAllowed = false
                advanceToLineEnd()
                break
            } else if canNest, peek(firstNonspace) == UInt8(ascii: ">") {
                let quoteStart = firstNonspace
                advanceOffset(firstNonspace + 1 - offset, columns: false)
                if peek(offset).isSpaceOrTab {
                    advanceOffset(1, columns: true)
                }
                container = addChild(container, .blockQuote, start: quoteStart)
            } else if let (level, markerEnd) = Scan.atxHeadingStart(src, fns, lineEnd) {
                let headingStart = firstNonspace
                advanceOffset(markerEnd - lineStart - offset, columns: false)
                container = addChild(container, .heading, start: headingStart)
                nodes[container].level = level
                nodes[container].isSetext = false
            } else if let (char, length) = Scan.openCodeFence(src, fns, lineEnd) {
                container = addChild(container, .codeBlock, start: firstNonspace)
                nodes[container].isFenced = true
                nodes[container].fenceChar = char
                nodes[container].fenceLength = length
                nodes[container].fenceOffset = firstNonspace - offset
                advanceOffset(firstNonspace + length - offset, columns: false)
                nodes[container].info = Entities.unescape(src, Scan.trimWhitespace(src, (lineStart + offset)..<lineEnd))
            } else if math, let closer = mathFenceOpener(fns, lineEnd) {
                container = addChild(container, .mathBlock, start: firstNonspace)
                nodes[container].fenceChar = closer
                nodes[container].fenceOffset = firstNonspace - offset
                advanceToLineEnd()
            } else if details, canNest, let (isOpen, summary) = detailsOpener(fns, lineEnd) {
                container = addChild(container, .details, start: firstNonspace)
                nodes[container].detailsIsOpen = isOpen
                if let summary {
                    nodes[container].summary = summary
                    nodes[container].summaryAllowed = false
                }
                advanceToLineEnd()
                touch(container)
                break
            } else if case let type = Scan.htmlBlockStart(src, fns, lineEnd, canBeType7: containerKind != .paragraph),
                      type != 0 {
                container = addChild(container, .htmlBlock, start: firstNonspace)
                nodes[container].htmlType = type
            } else if containerKind == .paragraph,
                      case let level = Scan.setextHeadingLine(src, fns, lineEnd), level != 0 {
                if resolveReferenceDefinitions(container) {
                    nodes[container].kind = .heading
                    nodes[container].level = level
                    nodes[container].isSetext = true
                    advanceToLineEnd()
                }
            } else if !(containerKind == .paragraph && !allMatched), thematicBreakKillPos <= firstNonspace,
                      scanThematicBreak(firstNonspace) {
                container = addChild(container, .thematicBreak, start: firstNonspace)
                advanceToLineEnd()
            } else if canNest,
                      var marker = parseListMarker(firstNonspace, interruptsParagraph: containerKind == .paragraph) {
                let markerStart = firstNonspace
                advanceOffset(firstNonspace + marker.length - offset, columns: false)
                let (savedTab, savedOffset, savedColumn) = (partiallyConsumedTab, offset, column)
                while column - savedColumn <= 5, peek(offset).isSpaceOrTab {
                    advanceOffset(1, columns: true)
                }
                let spaces = column - savedColumn
                if spaces >= 5 || spaces < 1 || peek(offset).isLineEnd {
                    marker.padding = marker.length + 1
                    (partiallyConsumedTab, offset, column) = (savedTab, savedOffset, savedColumn)
                    if spaces > 0 {
                        advanceOffset(1, columns: true)
                    }
                } else {
                    marker.padding = marker.length + spaces
                }
                marker.markerOffset = indent
                if containerKind != .list || !nodes[container].list.matches(marker) {
                    container = addChild(container, .list, start: markerStart)
                    nodes[container].list = marker
                }
                container = addChild(container, .item, start: markerStart)
                nodes[container].list = marker
                if taskLists {
                    detectTask(container)
                }
            } else if tables, containerKind == .paragraph, openTable(container) {
                break
            } else if tables, containerKind == .table, !blank, openTableRow(container) {
                break
            } else {
                break
            }

            if nodes[container].acceptsLines {
                break
            }
            containerKind = nodes[container].kind
            maybeLazy = false
        }
    }

    mutating func addTextToContainer(_ startContainer: Int, lastMatched: Int) {
        var container = startContainer
        findFirstNonspace()

        if blank, let last = nodes[container].children.last {
            nodes[last].lastLineBlank = true
        }

        let kind = nodes[container].kind
        let tracksBlank = switch kind {
        case .blockQuote, .heading, .thematicBreak, .mathBlock, .details, .table: false
        case .codeBlock: !nodes[container].isFenced
        case .item: !(nodes[container].children.isEmpty && nodes[container].lineStart == lineStart)
        default: true
        }
        nodes[container].lastLineBlank = blank && tracksBlank
        var p = nodes[container].parent
        while p >= 0 {
            nodes[p].lastLineBlank = false
            p = nodes[p].parent
        }

        if current != lastMatched, container == lastMatched, !blank, nodes[current].kind == .paragraph {
            addParagraphLine(current)
            touch(current)
            return
        }
        while current != lastMatched {
            current = finalize(current)
        }
        switch nodes[container].kind {
        case .codeBlock where nodes[container].isFenced, .mathBlock:
            if nodes[container].lineStart != lineStart {
                addLine(container)
            }
            touch(container)
        case .codeBlock:
            addLine(container)
            if !blank {
                touch(container)
                nodes[container].lastNonBlankEnd = nodes[container].content.count
            }
        case .htmlBlock:
            addLine(container)
            touch(container)
            let type = nodes[container].htmlType
            if (1...5).contains(type),
               Scan.htmlBlockEnd(src, lineStart + firstNonspace, lineStart + lineLength, type: type) {
                container = finalize(container)
            }
        default:
            if blank {
                if !lineIsBlank {
                    touch(container)
                }
            } else {
                if !nodes[container].acceptsLines {
                    container = addChild(container, .paragraph, start: firstNonspace)
                }
                advanceToFirstNonspace()
                if nodes[container].kind == .heading, !nodes[container].isSetext {
                    let full = lineLength
                    lineLength = atxContentEnd()
                    addLine(container)
                    lineLength = full
                } else if nodes[container].kind == .paragraph {
                    addParagraphLine(container)
                } else {
                    addLine(container)
                }
                touch(container)
            }
        }
        current = container
    }

    /// The end of an ATX heading's text: trailing spaces and the closing `#` sequence dropped.
    func atxContentEnd() -> Int {
        var n = Scan.trimRightSpaces(src, lineStart + offset, lineStart + lineLength) - lineStart
        var m = n
        while m > offset, src[lineStart + m - 1] == UInt8(ascii: "#") {
            m -= 1
        }
        if m < n {
            if m == offset {
                n = m
            } else if src[lineStart + m - 1].isSpaceOrTab {
                n = Scan.trimRightSpaces(src, lineStart + offset, lineStart + m) - lineStart
            }
        }
        return max(n, offset)
    }

    // MARK: Finalize

    @discardableResult mutating func finalize(_ index: Int) -> Int {
        let parent = nodes[index].parent
        nodes[index].isOpen = false
        switch nodes[index].kind {
        case .paragraph:
            if !resolveReferenceDefinitions(index), let position = nodes[parent].children.lastIndex(of: index) {
                nodes[parent].children.remove(at: position)
            }
        case .codeBlock where !nodes[index].isFenced:
            nodes[index].content.removeSubrange(nodes[index].lastNonBlankEnd...)
        case .list:
            let items = nodes[index].children
            nodes[index].isTight = !items.enumerated().contains { k, item in
                let hasNext = k + 1 < items.count
                if nodes[item].lastLineBlank, hasNext {
                    return true
                }
                let subs = nodes[item].children
                return subs.enumerated().contains { j, sub in
                    (hasNext || j + 1 < subs.count) && endsWithBlankLine(sub)
                }
            }
        default:
            break
        }
        return parent
    }

    func endsWithBlankLine(_ index: Int) -> Bool {
        var i = index
        while true {
            if nodes[i].lastLineBlank {
                return true
            }
            let kind = nodes[i].kind
            guard kind == .list || kind == .item, let last = nodes[i].children.last else { return false }
            i = last
        }
    }

    mutating func finishDocument() {
        lineLength = 0
        while current != 0 {
            current = finalize(current)
        }
        finalize(0)
    }

    // MARK: Reference definitions

    /// Strips link reference definitions at the start of a paragraph; returns whether text remains.
    mutating func resolveReferenceDefinitions(_ index: Int) -> Bool {
        let content = nodes[index].content
        guard content.first == UInt8(ascii: "[") else {
            return content.contains { !$0.isASCIIWhitespace }
        }
        var topLevel = index
        while nodes[topLevel].parent > 0 {
            topLevel = nodes[topLevel].parent
        }
        let topLevelLineStart = nodes[topLevel].lineStart
        var found: [ReferenceDefinition] = []
        let consumed = content.withBytes { b -> Int in
            var pos = 0
            while pos < b.count, b[pos] == UInt8(ascii: "["),
                  let (definition, length) = parseReferenceDefinition(b, pos) {
                if var definition {
                    definition.topLevelLineStart = topLevelLineStart
                    found.append(definition)
                }
                pos += length
            }
            return pos
        }
        guard consumed > 0 else { return content.contains { !$0.isASCIIWhitespace } }
        definitions.append(contentsOf: found)
        let lineIndex = nodes[index].lineOffsets.firstIndex { $0 >= consumed } ?? nodes[index].lineOffsets.count
        nodes[index].content.removeSubrange(0..<consumed)
        nodes[index].lineOffsets = nodes[index].lineOffsets.dropFirst(lineIndex).map { $0 - consumed }
        if let first = nodes[index].lineSourceStarts.dropFirst(lineIndex).first {
            nodes[index].start = first
        }
        nodes[index].lineSourceStarts.removeSubrange(0..<lineIndex)
        return nodes[index].content.contains { !$0.isASCIIWhitespace }
    }

    /// Parses one definition at `start` (a `[`). Returns the definition (`nil` when its label is blank
    /// after normalization) and its length through the line ending.
    func parseReferenceDefinition(_ b: Bytes, _ start: Int) -> (ReferenceDefinition?, Int)? {
        let end = b.count
        guard let (labelRange, afterLabel) = Scan.linkLabel(b, start, end),
              labelRange.contains(where: { !b[$0].isASCIIWhitespace }),
              afterLabel < end, b[afterLabel] == UInt8(ascii: ":") else { return nil }
        var pos = skipSpacesAndOneNewline(b, afterLabel + 1, end)
        guard let (destinationRange, beforeTitle) = Scan.linkDestination(b, pos, end) else { return nil }
        pos = skipSpacesAndOneNewline(b, beforeTitle, end)
        var titleRange: Range<Int>?
        if pos != beforeTitle, let afterTitle = Scan.linkTitle(b, pos, end) {
            titleRange = pos + 1..<afterTitle - 1
            pos = afterTitle
        } else {
            pos = beforeTitle
        }
        var lineEnd = Scan.skipSpaces(b, pos, end)
        if lineEnd < end, b[lineEnd] != .newline {
            guard titleRange != nil else { return nil }
            titleRange = nil
            lineEnd = Scan.skipSpaces(b, beforeTitle, end)
            guard lineEnd >= end || b[lineEnd] == .newline else { return nil }
        }
        if lineEnd < end {
            lineEnd += 1
        }
        guard let label = normalizeLabel(b, labelRange) else { return (nil, lineEnd - start) }
        return (
            ReferenceDefinition(
                label: label,
                destination: String(markdownBytes: Entities.unescape(b, destinationRange)),
                title: titleRange.map { String(markdownBytes: Entities.unescape(b, $0)) },
                topLevelLineStart: 0
            ),
            lineEnd - start
        )
    }

    func skipSpacesAndOneNewline(_ b: Bytes, _ i: Int, _ end: Int) -> Int {
        let p = Scan.skipSpaces(b, i, end)
        return (p < end && b[p] == .newline) ? Scan.skipSpaces(b, p + 1, end) : p
    }

    // MARK: Block starts

    mutating func scanThematicBreak(_ start: Int) -> Bool {
        let c = peek(start)
        guard c == UInt8(ascii: "*") || c == UInt8(ascii: "-") || c == UInt8(ascii: "_") else {
            thematicBreakKillPos = start
            return false
        }
        var count = 1
        var i = start + 1
        while i < lineLength {
            let d = src[lineStart + i]
            if d == c {
                count += 1
            } else if !d.isSpaceOrTab {
                break
            }
            i += 1
        }
        if count >= 3, i >= lineLength {
            return true
        }
        thematicBreakKillPos = i
        return false
    }

    func parseListMarker(_ pos: Int, interruptsParagraph: Bool) -> ListMarker? {
        var p = pos
        let c = peek(p)
        let marker: ListMarker
        if c == UInt8(ascii: "*") || c == UInt8(ascii: "-") || c == UInt8(ascii: "+") {
            p += 1
            marker = ListMarker(length: 1, isOrdered: false, bulletChar: c, delimiter: 0, start: 0)
        } else {
            guard c.isASCIIDigit else { return nil }
            var start = 0
            var digits = 0
            repeat {
                start = start * 10 + Int(peek(p) - 0x30)
                p += 1
                digits += 1
            } while digits < 9 && peek(p).isASCIIDigit
            guard !interruptsParagraph || start == 1 else {
                return nil
            }
            let d = peek(p)
            guard d == UInt8(ascii: ".") || d == UInt8(ascii: ")") else { return nil }
            p += 1
            marker = ListMarker(length: p - pos, isOrdered: true, bulletChar: 0, delimiter: d, start: start)
        }
        guard peek(p).isASCIIWhitespace,
              !interruptsParagraph || Scan
              .skipSpaces(src, lineStart + p, lineStart + lineLength) < lineStart + lineLength else { return nil }
        return marker
    }

    /// `[ ]`, `[x]` or `[X]` followed by whitespace at the start of a new list item's content.
    mutating func detectTask(_ item: Int) {
        let p = partiallyConsumedTab ? -1 : offset
        guard p >= 0, peek(p) == UInt8(ascii: "["), peek(p + 2) == UInt8(ascii: "]") else { return }
        let mark = peek(p + 1)
        guard mark == .space || (mark | 0x20) == UInt8(ascii: "x"),
              p + 3 >= lineLength || peek(p + 3).isSpaceOrTab else { return }
        nodes[item].task = mark == .space ? .unchecked : .checked
        advanceOffset(3, columns: false)
    }

    // MARK: Math blocks

    /// A line holding only `$$` or `\[` opens a math block; returns the closing delimiter's first byte.
    func mathFenceOpener(_ i: Int, _ end: Int) -> UInt8? {
        guard i + 2 <= end, Scan.skipSpaces(src, i + 2, end) == end else { return nil }
        switch (src[i], src[i + 1]) {
        case (UInt8(ascii: "$"), UInt8(ascii: "$")): return UInt8(ascii: "$")
        case (UInt8(ascii: "\\"), UInt8(ascii: "[")): return UInt8(ascii: "]")
        default: return nil
        }
    }

    /// Whether the current line ends with the math block's closing delimiter.
    func closesMathBlock(_ index: Int) -> Bool {
        let n = Scan.trimRightSpaces(src, lineStart + offset, lineStart + lineLength) - lineStart
        guard n - offset >= 2 else { return false }
        let pair = (src[lineStart + n - 2], src[lineStart + n - 1])
        let expected = nodes[index].fenceChar == UInt8(ascii: "$")
            ? (UInt8(ascii: "$"), UInt8(ascii: "$")) : (UInt8(ascii: "\\"), UInt8(ascii: "]"))
        guard pair == expected else { return false }
        var p = n - 2
        while p > offset, src[lineStart + p - 1] == UInt8(ascii: "\\") {
            p -= 1
        }
        return (n - 2 - p) % 2 == 0
    }

    /// Adds the text of a closing line before its delimiter.
    mutating func appendMathClosingLine(_ index: Int) {
        let saved = lineLength
        lineLength = Scan.trimRightSpaces(src, lineStart + offset, lineStart + lineLength) - lineStart - 2
        if offset < lineLength || partiallyConsumedTab {
            addLine(index)
        }
        lineLength = saved
    }

    // MARK: Details

    /// `<details>` or `<details open>`, optionally followed by `<summary>…</summary>`, alone on the line.
    func detailsOpener(_ i: Int, _ end: Int) -> (isOpen: Bool, summary: [UInt8]?)? {
        guard Scan.hasPrefix(src, i, end, "<details"),
              i + 8 < end, src[i + 8] == UInt8(ascii: ">") || src[i + 8].isSpaceOrTab,
              let (tagEnd, isOpen) = Scan.openTag(src, i + 1, end) else { return nil }
        let p = Scan.skipSpaces(src, tagEnd, end)
        if p == end {
            return (isOpen, nil)
        }
        return summaryLine(p, end).map { (isOpen, $0) }
    }

    /// `<summary>…</summary>` alone on the rest of the line: returns the text between the tags.
    func summaryLine(_ i: Int, _ end: Int) -> [UInt8]? {
        guard Scan.hasPrefix(src, i, end, "<summary"),
              let tagEnd = Scan.openTag(src, i + 1, end)?.end, tagEnd - i >= 9,
              src[i + 8] == UInt8(ascii: ">") || src[i + 8].isASCIIWhitespace else { return nil }
        let n = Scan.trimRightSpaces(src, tagEnd, end)
        guard n - tagEnd >= 10, Scan.hasPrefix(src, n - 10, n, "</summary>") else { return nil }
        return Array(UnsafeBufferPointer(rebasing: src[tagEnd..<(n - 10)]))
    }

    /// Whether the line is `</details>` and closes `index`: no deeper details block is open, and the
    /// innermost open block does not take the line as literal text.
    func closesDetails(_ index: Int) -> Bool {
        guard indent <= 3 else { return false }
        let n = Scan.trimRightSpaces(src, lineStart + firstNonspace, lineStart + lineLength) - lineStart
        guard n - firstNonspace == 10,
              Scan.hasPrefix(src, lineStart + firstNonspace, lineStart + n, "</details>") else { return false }
        var i = index
        while let child = openLastChild(i) {
            i = child
            switch nodes[i].kind {
            case .details, .mathBlock: return false
            case .codeBlock where nodes[i].isFenced: return false
            case .htmlBlock where nodes[i].htmlType <= 5: return false
            default: continue
            }
        }
        return true
    }

    // MARK: Tables

    /// Turns the last line of the paragraph `container` into a table header when the current line is
    /// a matching delimiter row.
    mutating func openTable(_ container: Int) -> Bool {
        guard !nodes[container].tableVisited,
              let alignments = TableRow.delimiterRow(src, lineStart + firstNonspace, lineStart + lineLength),
              let lastLineOffset = nodes[container].lineOffsets.last else { return false }
        let node = nodes[container]
        let header: [[UInt8]] = node.content.withBytes { b in
            let end = (b.count > lastLineOffset && b[b.count - 1] == .newline) ? b.count - 1 : b.count
            return TableRow.cells(b, lastLineOffset, end)
        }
        guard header.count == alignments.count else {
            nodes[container].tableVisited = true
            return false
        }
        let headerSourceStart = node.lineSourceStarts.last ?? lineStart
        let parent = node.parent
        if node.lineOffsets.count > 1 {
            var before = BlockNode(
                kind: .paragraph, parent: parent, depth: node.depth, start: node.start, lineStart: node.lineStart
            )
            before.content = Array(node.content[..<lastLineOffset])
            before.lineOffsets = Array(node.lineOffsets.dropLast())
            before.lineSourceStarts = Array(node.lineSourceStarts.dropLast())
            var end = headerSourceStart
            while end > node.start, src[end - 1].isASCIIWhitespace {
                end -= 1
            }
            before.end = end
            let beforeIndex = nodes.count
            nodes.append(before)
            let position = nodes[parent].children.lastIndex(of: container) ?? nodes[parent].children.count
            nodes[parent].children.insert(beforeIndex, at: position)
            finalize(beforeIndex)
        }
        var headerStart = headerSourceStart
        while headerStart > 0, !src[headerStart - 1].isLineEnd {
            headerStart -= 1
        }
        nodes[container].kind = .table
        (nodes[container].start, nodes[container].end, nodes[container].lineStart) =
            (headerSourceStart, headerSourceStart, headerStart)
        (nodes[container].content, nodes[container].lineOffsets, nodes[container].lineSourceStarts) = ([], [], [])
        (nodes[container].alignments, nodes[container].headerCells) = (alignments, header)
        advanceToLineEnd()
        return true
    }

    mutating func openTableRow(_ table: Int) -> Bool {
        var cells = TableRow.cells(src, lineStart + firstNonspace, lineStart + lineLength)
        guard !cells.isEmpty else { return false }
        let columns = nodes[table].headerCells.count
        if cells.count < columns {
            let missing = columns - cells.count
            guard nodes[table].paddedCells + missing <= 0x80000 else { return false }
            nodes[table].paddedCells += missing
            cells.append(contentsOf: repeatElement([], count: missing))
        } else if cells.count > columns {
            cells.removeSubrange(columns...)
        }
        nodes[table].rows.append(cells)
        advanceToLineEnd()
        return true
    }
}
