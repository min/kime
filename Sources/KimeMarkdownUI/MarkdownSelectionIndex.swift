import Foundation
import KimeDisplay
import KimeMarkdown
import KimeNodes
import KimeText

struct MarkdownSelectionBlock: Sendable {
    let block: MarkdownBlock
    let node: Node?
    let segments: [MarkdownTextSegment]

    init(block: MarkdownBlock, node: Node?, segments: [MarkdownTextSegment]) {
        self.block = block
        self.node = node
        self.segments = segments
    }

    init(node: MarkdownBlockNode) {
        self.init(block: node.block, node: node, segments: node.textSegments)
    }
}

/// Selectable text of a Markdown document as one UTF-16 string in reading order.
struct MarkdownSelectionIndex: Sendable {
    struct Entry: Sendable {
        enum Identity: Hashable, Sendable {
            case node(ObjectIdentifier)
            case canvas(ObjectIdentifier, Int)
        }

        let target: MarkdownTextSegment.Target
        let text: AttributedText
        let start: Int
        let length: Int
        var separator: MarkdownTextSeparator
        let blockIndex: Int
        var end: Int {
            start + length
        }

        var identity: Identity {
            switch target {
            case .node(let node): .node(ObjectIdentifier(node))
            case .canvas(let segment): .canvas(ObjectIdentifier(segment.owner), segment.slot)
            }
        }
    }

    struct CopyItem: Sendable {
        enum Placement: Sendable { case before, trailing }
        let anchor: Int
        let placement: Placement
        let isMarker: Bool
        let text: String
    }

    struct Block: Sendable {
        let block: MarkdownBlock
        let node: Node?
        let entries: Range<Int>
        var anchor: Int
    }

    static let empty = MarkdownSelectionIndex(blocks: [])

    let entries: [Entry]
    let blocks: [Block]
    let copyItems: [CopyItem]
    let length: Int

    init(blocks sources: [MarkdownSelectionBlock]) {
        var entries: [Entry] = []
        var blocks: [Block] = []
        var copyItems: [CopyItem] = []
        var offset = 0
        var pendingBlockTexts: [String] = []
        entries.reserveCapacity(sources.count)
        blocks.reserveCapacity(sources.count)
        for (blockIndex, source) in sources.enumerated() {
            let firstEntry = entries.count
            var blockAnchor: Int?
            var pendingMarkers: [String] = []
            for segment in source.segments {
                switch segment.role {
                case .codeHeader: continue
                case .listMarker:
                    let marker = Self.copiedText(segment.target.text, range: nil)
                    if !marker.isEmpty {
                        pendingMarkers.append(marker + Self.copiedSeparator(segment.separator))
                    }
                case .content:
                    let text = segment.target.text
                    if let last = entries.indices.last {
                        offset += 1
                        if entries[last].blockIndex != blockIndex {
                            entries[last].separator = .paragraph
                        }
                    }
                    copyItems.append(contentsOf: pendingBlockTexts.map {
                        CopyItem(anchor: offset, placement: .before, isMarker: false, text: $0 + "\n\n")
                    })
                    pendingBlockTexts.removeAll()
                    copyItems.append(contentsOf: pendingMarkers.map {
                        CopyItem(anchor: offset, placement: .before, isMarker: true, text: $0)
                    })
                    pendingMarkers.removeAll()
                    blockAnchor = blockAnchor ?? offset
                    entries.append(Entry(
                        target: segment.target, text: text, start: offset, length: text.length,
                        separator: segment.separator, blockIndex: blockIndex
                    ))
                    offset += text.length
                }
            }
            if entries.count == firstEntry, let text = Self.copyOnlyText(of: source.block), !text.isEmpty {
                pendingBlockTexts.append(text)
            }
            blocks.append(Block(
                block: source.block, node: source.node, entries: firstEntry..<entries.count, anchor: blockAnchor ?? -1
            ))
        }
        copyItems.append(contentsOf: pendingBlockTexts.map {
            CopyItem(anchor: offset, placement: .trailing, isMarker: false, text: "\n\n" + $0)
        })
        var nextAnchor = offset
        for index in blocks.indices.reversed() {
            if blocks[index].anchor < 0 {
                blocks[index].anchor = nextAnchor
            } else {
                nextAnchor = blocks[index].anchor
            }
        }
        self.entries = entries
        self.blocks = blocks
        self.copyItems = copyItems
        length = offset
    }

    func location(of offset: Int) -> (entry: Int, local: Int)? {
        guard !entries.isEmpty else { return nil }
        let clamped = min(max(offset, 0), length)
        let entryIndex = max(entries.partitionPoint { $0.start > clamped } - 1, 0)
        let entry = entries[entryIndex]
        return (entryIndex, min(max(clamped - entry.start, 0), entry.length))
    }

    func entryIndex(of identity: Entry.Identity) -> Int? {
        entries.firstIndex { $0.identity == identity }
    }

    func entries(overlapping range: NSRange) -> Range<Int> {
        guard let first = location(of: range.location), let last = location(of: NSMaxRange(range)) else { return 0..<0 }
        return first.entry..<(last.entry + 1)
    }

    func range(ofBlock blockIndex: Int) -> NSRange? {
        guard blocks.indices.contains(blockIndex),
              let first = blocks[blockIndex].entries.first,
              let last = blocks[blockIndex].entries.last else { return nil }
        return NSRange(location: entries[first].start, length: entries[last].end - entries[first].start)
    }

    func clamped(_ range: NSRange) -> NSRange {
        let lower = min(max(range.location, 0), length)
        let upper = min(max(NSMaxRange(range), lower), length)
        return NSRange(location: lower, length: upper - lower)
    }

    var string: String {
        text(in: NSRange(location: 0, length: length))
    }

    func text(in range: NSRange) -> String {
        render(range: range, forCopy: false)
    }

    func copyText(in range: NSRange) -> String {
        render(range: range, forCopy: true)
    }

    private func render(range rawRange: NSRange, forCopy: Bool) -> String {
        let range = clamped(rawRange)
        guard range.length > 0 else { return "" }
        let lower = range.location
        let upper = NSMaxRange(range)
        let overlapping = entries(overlapping: range)
        let spansNodes = forCopy && (overlapping.count > 1 || (lower == 0 && upper == length))
        var result = ""
        var itemIndex = spansNodes && !overlapping.isEmpty
            ? copyItems.partitionPoint { $0.anchor >= entries[overlapping.lowerBound].start }
            : copyItems.count
        for index in overlapping {
            let entry = entries[index]
            if spansNodes {
                while itemIndex < copyItems.count, copyItems[itemIndex].placement == .before,
                      copyItems[itemIndex].anchor <= entry.start {
                    let item = copyItems[itemIndex]
                    if item.anchor == entry.start, entry.start < upper,
                       item.isMarker ? lower <= entry.start : lower < entry.start || lower == 0 {
                        result += item.text
                    }
                    itemIndex += 1
                }
            }
            let localLower = max(lower, entry.start) - entry.start
            let localUpper = min(upper, entry.end) - entry.start
            if localUpper > localLower {
                let slice = NSRange(location: localLower, length: localUpper - localLower)
                result += forCopy
                    ? Self.copiedText(entry.text, range: slice)
                    : (entry.text.string as NSString).substring(with: slice)
            }
            if index < entries.count - 1, lower <= entry.end, upper > entry.end {
                result += forCopy ? Self.copiedSeparator(entry.separator) : (entry.separator == .tab ? "\t" : "\n")
            }
        }
        if spansNodes, upper == length {
            for item in copyItems where item.placement == .trailing {
                result += item.text
            }
        }
        return result
    }

    static func copiedText(_ text: AttributedText, range: NSRange?) -> String {
        MarkdownTextNode.cleanPlainText(text, range: range, lineSeparator: "\n")
    }

    static func copiedSeparator(_ separator: MarkdownTextSeparator) -> String {
        switch separator {
        case .none: ""
        case .newline: "\n"
        case .paragraph: "\n\n"
        case .tab: "\t"
        }
    }

    static func copyOnlyText(of block: MarkdownBlock) -> String? {
        switch block.content {
        case .mathBlock(let latex): "$$" + latex.trimmingCharacters(in: .whitespacesAndNewlines) + "$$"
        case .paragraph(let inlines): MarkdownBlockKind.blockImage(in: inlines)?.image.alternative.plainText
        default: nil
        }
    }
}

extension RandomAccessCollection where Index == Int {
    /// First index where `predicate` holds (or `endIndex`), assuming `predicate` is monotonic.
    nonisolated func partitionPoint(where predicate: (Element) -> Bool) -> Int {
        var low = startIndex
        var high = endIndex
        while low < high {
            let middle = low + (high - low) / 2
            if predicate(self[middle]) {
                high = middle
            } else {
                low = middle + 1
            }
        }
        return low
    }
}
