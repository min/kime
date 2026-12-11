extension MarkdownStream {
    /// The end of the last complete line at or after `checkpoint`: a `\r` at the very end might still be
    /// followed by `\n`, so it does not complete its line yet.
    func completeLinesEnd() -> Int {
        var i = bytes.count - 1
        while i >= checkpoint {
            let c = bytes[i]
            if c == .newline || (c == .carriageReturn && i + 1 < bytes.count) {
                return i + 1
            }
            i -= 1
        }
        return checkpoint
    }

    /// The definitions in effect: the final ones, then the open ones for labels not defined yet.
    static func effectiveDefinitions(
        _ closed: [String: LinkTarget],
        _ open: [ReferenceDefinition]
    ) -> [String: LinkTarget] {
        guard !open.isEmpty, open.contains(where: { closed[$0.label] == nil }) else { return closed }
        var result = closed
        for definition in open where result[definition.label] == nil {
            result[definition.label] = definition.target
        }
        return result
    }

    /// O(chunk) fast path when the sole open top-level block is an open fenced code block whose opening
    /// line is already complete and the appended chunk introduces no closing fence line.
    mutating func tryAppendToOpenFencedCode(from oldCount: Int) -> Bool {
        guard var state = openFencedCode, closedCount + 1 == document.blocks.count else { return false }
        let totalCount = bytes.count
        var scanPos = state.currentLineStart
        var consumedCRPair = false
        if state.endsWithCR {
            if bytes[oldCount] == .newline {
                scanPos = oldCount + 1
                consumedCRPair = true
            }
            state.endsWithCR = false
        }
        let hasClosingFence: Bool = bytes.withBytes { b in
            var p = scanPos
            while p < totalCount {
                let eol = Scan.lineEnd(b, from: p, end: totalCount)
                let fenceStart = Scan.countByte(b, p, min(eol, p + 4), .space)
                if fenceStart - p <= 3, fenceStart < eol, b[fenceStart] == state.fenceChar,
                   Scan.closeCodeFence(b, fenceStart, eol, char: state.fenceChar) >= state.fenceLength {
                    return true
                }
                p = Scan.nextLineStart(b, eol: eol, end: totalCount)
            }
            return false
        }
        guard !hasClosingFence, case .codeBlock(var codeBlock) = document.blocks[closedCount].content else {
            return false
        }
        let oldBlockEnd = state.blockEnd
        var contentChanged = false
        // Temporarily swap out the payload so `codeBlock.code` remains uniquely referenced (no CoW copy).
        document.blocks[closedCount].content = .thematicBreak

        bytes.withBytes { b in
            func advanceCompletedLine(eol: Int) -> Int {
                let next = Scan.nextLineStart(b, eol: eol, end: totalCount)
                if next == totalCount, eol == totalCount - 1, b[eol] == .carriageReturn {
                    state.endsWithCR = true
                }
                state.currentLineStart = next
                return next
            }

            var p = scanPos
            if p < oldCount {
                let eol = Scan.lineEnd(b, from: p, end: totalCount)
                if eol == oldCount {
                    state.tentativeUTF8Count = 0
                    p = advanceCompletedLine(eol: eol)
                } else if state.tentativeUTF8Count > 0 {
                    let cut = codeBlock.code.utf8.index(codeBlock.code.endIndex, offsetBy: -state.tentativeUTF8Count)
                    codeBlock.code.removeSubrange(cut...)
                    state.tentativeUTF8Count = 0
                }
            } else if consumedCRPair {
                state.currentLineStart = p
            }

            while p < totalCount {
                let eol = Scan.lineEnd(b, from: p, end: totalCount)
                let added = Self.appendFencedCodeLine(
                    b, lineStart: p, lineEnd: eol, fenceOffset: state.fenceOffset, into: &codeBlock.code
                )
                contentChanged = true
                if eol > state.blockEnd {
                    state.blockEnd = eol
                }
                if eol < totalCount {
                    p = advanceCompletedLine(eol: eol)
                } else {
                    (state.currentLineStart, state.tentativeUTF8Count, p) = (p, added, totalCount)
                }
            }
        }

        document.blocks[closedCount].content = .codeBlock(codeBlock)
        document.blocks[closedCount].sourceRange = state.blockStart..<max(state.blockStart, state.blockEnd)
        openFencedCode = state
        lastParsedByteCount = totalCount - oldCount
        removedBlockIDs = []
        changedBlockIndexes = (contentChanged || state.blockEnd != oldBlockEnd) ? [closedCount] : []
        return true
    }

    static func appendFencedCodeLine(
        _ b: Bytes,
        lineStart: Int,
        lineEnd: Int,
        fenceOffset: Int,
        into code: inout String
    ) -> Int {
        let before = code.utf8.count
        var (off, col, remaining, partialTab) = (lineStart, 0, fenceOffset, false)
        while remaining > 0, off < lineEnd {
            let c = b[off]
            if c == .space {
                (off, col, remaining) = (off + 1, col + 1, remaining - 1)
            } else if c == .tab {
                let charsToTab = 4 - (col % 4)
                if charsToTab > remaining {
                    (partialTab, col, remaining) = (true, col + remaining, 0)
                } else {
                    (off, col, remaining) = (off + 1, col + charsToTab, remaining - charsToTab)
                }
            } else {
                break
            }
        }
        if partialTab {
            off += 1
            for _ in 0..<(4 - (col % 4)) {
                code.append(" ")
            }
        }
        if off < lineEnd {
            code.append(String(markdownBytes: UnsafeBufferPointer(rebasing: b[off..<lineEnd])))
        }
        code.append("\n")
        return code.utf8.count - before
    }

    /// The first open definition of each label the final part does not define.
    static func firstOpenDefinitions(
        _ closed: [String: LinkTarget],
        _ open: [ReferenceDefinition]
    ) -> [String: LinkTarget] {
        var result: [String: LinkTarget] = [:]
        for definition in open where closed[definition.label] == nil && result[definition.label] == nil {
            result[definition.label] = definition.target
        }
        return result
    }

    func parseTopLevel(
        range: Range<Int>,
        completeEnd: Int,
        definitions fixedDefinitions: [String: LinkTarget]?,
        ids: BlockIDAllocator
    ) -> (BlockTree, [TopLevelBlock], UInt64) {
        let extensions = options.extensions
        let closedDefinitions = closedDefinitions
        return bytes.withBytes { b in
            let tree = BlockParser.parse(b, range: range, completeEnd: completeEnd, options: extensions)
            let definitions = fixedDefinitions ?? Self.effectiveDefinitions(closedDefinitions, tree.definitions)
            var builder = DocumentBuilder(
                src: b,
                tree: tree,
                options: extensions,
                resolver: ReferenceResolver(definitions: definitions, recordsLookups: true),
                ids: ids
            )
            return (tree, builder.build(), builder.ids.next)
        }
    }

    mutating func update() {
        let previousOpen = Array(document.blocks[closedCount...])
        var ids = BlockIDAllocator(next: nextID)
        ids.remember(previousOpen)
        let start = checkpoint
        let (tree, top, next) = parseTopLevel(
            range: start..<bytes.count, completeEnd: completeLinesEnd(), definitions: nil, ids: ids
        )
        nextID = next
        lastParsedByteCount = bytes.count - start

        // Late definitions: re-parse the final blocks that looked up a label whose meaning changed.
        var changed: Set<Int> = []
        if !openDefinitions.isEmpty || !tree.definitions.isEmpty {
            let before = Self.firstOpenDefinitions(closedDefinitions, openDefinitions)
            let after = Self.firstOpenDefinitions(closedDefinitions, tree.definitions)
            var stale: Set<Int> = []
            for label in Set(before.keys).union(after.keys) where before[label] != after[label] {
                stale.formUnion(closedLookups[label] ?? [])
            }
            if !stale.isEmpty {
                let definitions = Self.effectiveDefinitions(closedDefinitions, tree.definitions)
                if !reparseClosedBlocks(stale.sorted(), definitions: definitions, changed: &changed) {
                    rebuildFromScratch()
                    return
                }
            }
        }

        // Blocks that start before the new checkpoint are final from now on.
        let newCheckpoint = tree.checkpoint
        var closing = 0
        while closing < top.count, top[closing].lineStart < newCheckpoint {
            let sliceEnd = closing + 1 < top.count ? top[closing + 1].lineStart : newCheckpoint
            closedSlices.append(top[closing].lineStart..<sliceEnd)
            for label in top[closing].lookups {
                closedLookups[label, default: []].insert(closedCount + closing)
            }
            closing += 1
        }
        var stillOpen: [ReferenceDefinition] = []
        for definition in tree.definitions {
            if definition.topLevelLineStart < newCheckpoint {
                if closedDefinitions[definition.label] ==
                    nil {
                    closedDefinitions[definition.label] = definition.target
                }
            } else {
                stillOpen.append(definition)
            }
        }
        openDefinitions = stillOpen

        // Report what changed among the open blocks.
        let previousByID = Dictionary(uniqueKeysWithValues: previousOpen.map { ($0.id, $0) })
        var kept: Set<MarkdownBlockID> = []
        for (offset, entry) in top.enumerated() {
            kept.insert(entry.block.id)
            if previousByID[entry.block.id] != entry.block {
                changed.insert(closedCount + offset)
            }
        }
        removedBlockIDs = previousOpen.map(\.id).filter { !kept.contains($0) }
        document.blocks.replaceSubrange(closedCount..., with: top.map(\.block))
        changedBlockIndexes = changed.sorted()
        closedCount += closing
        checkpoint = newCheckpoint
        if let fenced = tree.openFencedCode, openDefinitions.isEmpty, closedCount + 1 == document.blocks.count,
           case .codeBlock(let codeBlock) = document.blocks[closedCount].content, codeBlock.isFenced {
            openFencedCode = fenced
        } else {
            openFencedCode = nil
        }
    }

    /// Re-parses final blocks with new definitions. Returns false when a block's lines no longer parse
    /// as exactly one block (which should not happen), so the caller can start over.
    mutating func reparseClosedBlocks(
        _ indexes: [Int],
        definitions: [String: LinkTarget],
        changed: inout Set<Int>
    ) -> Bool {
        for index in indexes {
            let slice = closedSlices[index]
            let old = document.blocks[index]
            var ids = BlockIDAllocator(next: nextID)
            ids.remember(CollectionOfOne(old))
            let (_, top, next) = parseTopLevel(
                range: slice, completeEnd: slice.upperBound, definitions: definitions, ids: ids
            )
            guard top.count == 1, let entry = top.first else { return false }
            nextID = next
            lastParsedByteCount += slice.count
            for label in entry.lookups {
                closedLookups[label, default: []].insert(index)
            }
            if entry.block != old {
                document.blocks[index] = entry.block
                changed.insert(index)
            }
        }
        return true
    }

    /// Parses the whole source again, keeping identifiers where the identity rule allows.
    mutating func rebuildFromScratch() {
        var fresh = MarkdownStream(options: options)
        (fresh.nextID, fresh.bytes, fresh.document) = (nextID, bytes, document)
        fresh.update()
        fresh.changedBlockIndexes = Array(fresh.document.blocks.indices)
        self = fresh
    }
}
