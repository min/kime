import KimeDisplay
import KimeMarkdown
import KimeNodes
import KimeText
import Synchronization
import UIKit

@MainActor protocol MarkdownSelectionHost: AnyObject {
    var selectionController: MarkdownSelectionController { get }
    func selectionBlocks() -> [MarkdownSelectionBlock]
    func selectionGeometry(of node: Node) -> MarkdownSelectionGeometry?
}

struct MarkdownSelectionGeometry: Equatable {
    var frame: CGRect
    var visibleRect: CGRect

    func toHost(_ rect: CGRect) -> CGRect {
        rect.offsetBy(dx: frame.minX, dy: frame.minY)
    }

    @MainActor static func of(_ node: Node, in root: Node) -> MarkdownSelectionGeometry? {
        guard root.isLoaded, node.isLoaded else { return nil }
        let rootLayer = root.layer
        var clip = CGRect.infinite
        var ancestor = node.supernode
        var reachesRoot = node === root
        while let current = ancestor, !reachesRoot {
            if current === root {
                reachesRoot = true; break
            }
            guard current.isLoaded else { return nil }
            if current.clipsToBounds || current is ScrollNode {
                let layer = current.layer
                clip = clip.intersection(layer.convert(layer.bounds, to: rootLayer))
            }
            ancestor = current.supernode
        }
        guard reachesRoot else { return nil }
        let layer = node.layer
        guard node === root || layer.superlayer != nil else { return nil }
        let frame = layer.convert(layer.bounds, to: rootLayer)
        return MarkdownSelectionGeometry(frame: frame, visibleRect: frame.intersection(clip))
    }
}

/// Document-wide text selection over a `MarkdownSelectionHost`.
@MainActor final class MarkdownSelectionController {
    struct SelectionRect: Equatable {
        var rect: CGRect
        var containsStart = false
        var containsEnd = false
    }

    weak var host: (any MarkdownSelectionHost)?
    var onSelectionChange: ((_ isUserInitiated: Bool) -> Void)?
    var onGeometryChange: (() -> Void)?

    private(set) var selectedRange: NSRange?
    private var builtIndex: MarkdownSelectionIndex?
    private var layouts: [MarkdownSelectionIndex.Entry.Identity: TextLayout] = [:]
    private var blockFrames: [(block: Int, frame: CGRect)]?
    nonisolated private let activeFlag = Atomic<Bool>(false)

    nonisolated var isActive: Bool {
        activeFlag.load(ordering: .relaxed)
    }

    var hasIndex: Bool {
        builtIndex != nil
    }

    nonisolated init() {}

    var index: MarkdownSelectionIndex {
        if let builtIndex {
            return builtIndex
        }
        let built = MarkdownSelectionIndex(blocks: host?.selectionBlocks() ?? [])
        builtIndex = built
        activeFlag.store(true, ordering: .relaxed)
        return built
    }

    func select(_ range: NSRange?, isUserInitiated: Bool = false) {
        let newRange = range.map(index.clamped).flatMap { $0.length > 0 ? $0 : nil }
        guard newRange != selectedRange else { return }
        selectedRange = newRange
        onSelectionChange?(isUserInitiated)
    }

    func selectAll() {
        select(NSRange(location: 0, length: index.length))
    }

    var selectedText: String? {
        guard let selectedRange, selectedRange.length > 0 else { return nil }
        return index.copyText(in: selectedRange)
    }

    func selectedMarkdown(source: String?) -> String? {
        guard let selectedRange, selectedRange.length > 0 else { return nil }
        let index = index
        let lower = selectedRange.location
        let upper = NSMaxRange(selectedRange)
        let sourceBytes = source.map { Array($0.utf8) }
        let spansNodes = index.entries(overlapping: selectedRange).count > 1 || (lower == 0 && upper == index.length)
        var parts: [String] = []
        for (blockIndex, block) in index.blocks.enumerated() {
            let wholly: Bool
            var partial: NSRange?
            if let range = index.range(ofBlock: blockIndex) {
                let intersection = NSIntersectionRange(range, selectedRange)
                if range.length == 0 {
                    guard lower < range.location, range.location < upper else { continue }
                    wholly = true
                } else {
                    guard intersection.length > 0 else { continue }
                    wholly = intersection == range
                    partial = intersection
                }
            } else {
                let anchor = block.anchor
                let inside = anchor >= index.length ? (spansNodes && upper == index.length)
                    : anchor == 0 ? (spansNodes && lower == 0)
                    : (lower < anchor && anchor < upper)
                guard inside else { continue }
                wholly = true
            }
            if wholly, let bytes = sourceBytes, let sourceRange = block.block.sourceRange,
               sourceRange.lowerBound >= 0, sourceRange.upperBound <= bytes.count,
               let text = String(bytes: bytes[sourceRange], encoding: .utf8) {
                parts.append(text.trimmingTrailingNewlines())
            } else if let partial {
                parts.append(index.copyText(in: partial))
            } else if let text = MarkdownSelectionIndex.copyOnlyText(of: block.block) {
                parts.append(text)
            }
        }
        return parts.joined(separator: "\n\n")
    }

    func contentDidChange() {
        layouts.removeAll()
        blockFrames = nil
        guard let old = builtIndex else { return }
        guard let range = selectedRange else {
            builtIndex = nil
            activeFlag.store(false, ordering: .relaxed)
            return
        }
        let new = MarkdownSelectionIndex(blocks: host?.selectionBlocks() ?? [])
        builtIndex = new
        let mapped = Self.remap(range, from: old, to: new)
        if mapped != range {
            selectedRange = mapped
            onSelectionChange?(false)
        } else {
            onGeometryChange?()
        }
    }

    func geometryDidChange() {
        layouts.removeAll()
        blockFrames = nil
        if selectedRange != nil {
            onGeometryChange?()
        }
    }

    static func remap(_ range: NSRange, from old: MarkdownSelectionIndex, to new: MarkdownSelectionIndex) -> NSRange? {
        guard let start = remap(range.location, from: old, to: new),
              let end = remap(NSMaxRange(range), from: old, to: new),
              start < end else { return nil }
        return NSRange(location: start, length: end - start)
    }

    static func remap(_ offset: Int, from old: MarkdownSelectionIndex, to new: MarkdownSelectionIndex) -> Int? {
        guard let (entryIndex, local) = old.location(of: offset) else { return nil }
        let oldEntry = old.entries[entryIndex]
        let newIndex = new.entries.indices.contains(entryIndex) && new.entries[entryIndex].identity == oldEntry.identity
            ? entryIndex : new.entryIndex(of: oldEntry.identity)
        guard let newIndex else { return nil }
        let newEntry = new.entries[newIndex]
        return newEntry.start + min(local, newEntry.length)
    }

    func geometry(ofEntry entry: MarkdownSelectionIndex.Entry) -> MarkdownSelectionGeometry? {
        guard let host else { return nil }
        switch entry.target {
        case .node(let node):
            return host.selectionGeometry(of: node)
        case .canvas(let segment):
            guard let ownerGeometry = host.selectionGeometry(of: segment.owner) else { return nil }
            let frame = segment.frame.offsetBy(dx: ownerGeometry.frame.minX, dy: ownerGeometry.frame.minY)
            return MarkdownSelectionGeometry(
                frame: frame,
                visibleRect: ownerGeometry.visibleRect.intersection(frame)
            )
        }
    }

    func placement(ofEntry entryIndex: Int) -> (geometry: MarkdownSelectionGeometry, layout: TextLayout)? {
        let index = index
        guard index.entries.indices.contains(entryIndex) else { return nil }
        let entry = index.entries[entryIndex]
        guard let geometry = geometry(ofEntry: entry) else { return nil }
        let key = entry.identity
        if let layout = layouts[key] {
            return (geometry, layout)
        }
        let layout: TextLayout? = switch entry.target {
        case .node(let node):
            node.displayedTextLayout()
        case .canvas(let segment):
            segment.layout ?? TextLayoutCache.shared.layout(
                container: TextContainer(size: segment.frame.size),
                text: segment.text
            )
        }
        guard let layout else { return nil }
        layouts[key] = layout
        return (geometry, layout)
    }

    func closestOffset(to point: CGPoint, within range: NSRange? = nil) -> Int? {
        let index = index
        guard !index.entries.isEmpty else { return nil }
        let allowed = range.map { index.entries(overlapping: index.clamped($0)) } ?? index.entries.indices
        guard let entryIndex = closestEntry(to: point, allowed: allowed) else { return range?.location }
        let entry = index.entries[entryIndex]
        var offset = entry.start
        if let (geometry, layout) = placement(ofEntry: entryIndex) {
            let local = CGPoint(x: point.x - geometry.frame.minX, y: point.y - geometry.frame.minY)
            offset = entry.start + min(max(layout.closestPosition(point: local)?.offset ?? 0, 0), entry.length)
        }
        return range.map { min(max(offset, $0.location), NSMaxRange($0)) } ?? offset
    }

    private func closestEntry(to point: CGPoint, allowed: Range<Int>) -> Int? {
        let index = index
        guard !allowed.isEmpty else { return nil }
        var candidates = candidateBlocks(near: point.y).flatMap { index.blocks[$0].entries }
            .filter { allowed.contains($0) }
        if candidates.isEmpty {
            candidates = Array(allowed)
        }
        var best: (entry: Int, dy: CGFloat, dx: CGFloat)?
        for entryIndex in candidates {
            guard let frame = geometry(ofEntry: index.entries[entryIndex])?.frame else { continue }
            let dy = point.y < frame.minY ? frame.minY - point.y : max(point.y - frame.maxY, 0)
            let dx = point.x < frame.minX ? frame.minX - point.x : max(point.x - frame.maxX, 0)
            guard best.map({ dy < $0.dy || (dy == $0.dy && dx < $0.dx) }) ?? true else { continue }
            best = (entryIndex, dy, dx)
        }
        return best?.entry
    }

    private func candidateBlocks(near y: CGFloat) -> [Int] {
        let frames = currentBlockFrames()
        guard !frames.isEmpty else { return [] }
        let low = frames.partitionPoint { $0.frame.maxY >= y }
        var result: [Int] = []
        if low < frames.count {
            result.append(frames[low].block)
            var next = low + 1
            while next < frames.count, frames[next].frame.minY <= y {
                result.append(frames[next].block)
                next += 1
            }
        }
        if low > 0, low == frames.count || frames[low].frame.minY > y {
            result.append(frames[low - 1].block)
        }
        return result
    }

    private func currentBlockFrames() -> [(block: Int, frame: CGRect)] {
        if let blockFrames {
            return blockFrames
        }
        var frames = index.blocks.enumerated().compactMap { blockIndex, block -> (Int, CGRect)? in
            guard !block.entries.isEmpty, let node = block.node,
                  let geometry = host?.selectionGeometry(of: node) else { return nil }
            return (blockIndex, geometry.frame)
        }
        if zip(frames, frames.dropFirst()).contains(where: { $0.1.minY > $1.1.minY }) {
            frames.sort { $0.1.minY < $1.1.minY }
        }
        blockFrames = frames
        return frames
    }

    func caretRect(at offset: Int) -> CGRect? {
        let index = index
        guard let (entryIndex, local) = index.location(of: offset),
              let (geometry, layout) = placement(ofEntry: entryIndex) else { return nil }
        let affinity: TextAffinity = local == index.entries[entryIndex].length && local > 0 ? .backward : .forward
        let other: TextAffinity = affinity == .forward ? .backward : .forward
        var rect = geometry.toHost(
            layout.caretRect(position: TextPosition(offset: local, affinity: affinity))
                ?? layout.caretRect(position: TextPosition(offset: local, affinity: other))
                ?? CGRect(x: 0, y: 0, width: 0, height: geometry.frame.height)
        )
        let visible = geometry.visibleRect
        if !visible.isNull, !visible.isEmpty {
            rect.origin.x = min(max(rect.minX, visible.minX), visible.maxX)
        }
        return rect
    }

    func selectionRects(for range: NSRange) -> [SelectionRect] {
        let index = index
        let range = index.clamped(range)
        guard range.length > 0 else { return [] }
        var rects: [SelectionRect] = []
        for entryIndex in index.entries(overlapping: range) {
            let entry = index.entries[entryIndex]
            let lower = max(range.location, entry.start) - entry.start
            let upper = min(NSMaxRange(range), entry.end) - entry.start
            guard upper > lower, let (geometry, layout) = placement(ofEntry: entryIndex) else { continue }
            let clampedLower = min(lower, layout.text.length)
            let local = NSRange(location: clampedLower, length: min(upper, layout.text.length) - clampedLower)
            guard local.length > 0 else { continue }
            rects.append(contentsOf: layout.selectionRectsWithoutStartAndEnd(range: TextRange(range: local))
                .map { geometry.toHost($0.rect).intersection(geometry.visibleRect) }
                .filter { !$0.isNull && $0.width > 0 && $0.height > 0 }
                .map { SelectionRect(rect: $0) })
        }
        if let start = caretRect(at: range.location) {
            rects.append(SelectionRect(rect: start, containsStart: true))
        }
        if let end = caretRect(at: NSMaxRange(range)) {
            rects.append(SelectionRect(rect: end, containsEnd: true))
        }
        return rects
    }

    func firstRect(for range: NSRange) -> CGRect? {
        let index = index
        let range = index.clamped(range)
        guard let (entryIndex, local) = index.location(of: range.location),
              let (geometry, layout) = placement(ofEntry: entryIndex) else { return nil }
        let entry = index.entries[entryIndex]
        let upper = min(NSMaxRange(range), entry.end) - entry.start
        let localRange = TextRange(range: NSRange(location: local, length: max(upper - local, 0)))
        guard let rect = layout.firstRect(range: localRange) else { return caretRect(at: range.location) }
        return geometry.toHost(rect)
    }

    func offset(from offset: Int, lines: Int) -> Int? {
        guard lines != 0 else { return offset }
        guard let caret = caretRect(at: offset) else { return nil }
        let step = max(caret.height, 1)
        let y = lines < 0
            ? caret.minY - step * CGFloat(-lines) + step / 2
            : caret.maxY + step * CGFloat(lines - 1) + step / 2
        let target = closestOffset(to: CGPoint(x: caret.midX, y: y)) ?? offset
        guard !(lines < 0 && target >= offset) else { return 0 }
        guard !(lines > 0 && target <= offset) else { return index.length }
        return target
    }
}
