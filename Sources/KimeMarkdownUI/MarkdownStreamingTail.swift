import KimeMarkdown

/// Task-local flag marking synchronous streaming updates (`append(markdown:)`).
enum MarkdownStreamingUpdate {
    @TaskLocal static var isActive = false

    @discardableResult nonisolated static func perform<T>(_ body: () throws -> T) rethrows -> T {
        try $isActive.withValue(true, operation: body)
    }
}

/// Holds back incomplete trailing constructs while a Markdown reply is streaming.
enum MarkdownStreamingTail {
    nonisolated static func shown(_ document: MarkdownDocument) -> MarkdownDocument {
        shownResult(document).document
    }

    nonisolated static func shownResult(_ document: MarkdownDocument) -> (document: MarkdownDocument, didTrim: Bool) {
        var blocks = document.blocks
        guard trimTail(&blocks) else { return (document, false) }
        return (MarkdownDocument(blocks: blocks), true)
    }

    @discardableResult nonisolated private static func trimTail(_ blocks: inout [MarkdownBlock]) -> Bool {
        guard var block = blocks.last else { return false }
        switch block.content {
        case .paragraph(let inlines) where isTableRowInProgress(inlines):
            blocks.removeLast()
            return true
        case .heading(_, let content) where isEmpty(content):
            blocks.removeLast()
            return true
        case .list(var list):
            let trimmed = trimTail(&list.items)
            if list.items.isEmpty {
                blocks.removeLast(); return true
            }
            guard trimmed else { return false }
            block.content = .list(list)
        case .blockQuote(var children):
            let trimmed = trimTail(&children)
            if children.isEmpty {
                blocks.removeLast(); return true
            }
            guard trimmed else { return false }
            block.content = .blockQuote(children)
        case .details(var details):
            guard trimTail(&details.blocks) else { return false }
            block.content = .details(details)
        case .table(var table):
            guard let last = table.rows.last, last.allSatisfy({ isEmpty($0.content) }) else { return false }
            table.rows.removeLast()
            block.content = .table(table)
        default:
            return false
        }
        blocks[blocks.count - 1] = block
        return true
    }

    @discardableResult nonisolated private static func trimTail(_ items: inout [MarkdownListItem]) -> Bool {
        guard var item = items.last else { return false }
        var children = item.blocks
        let trimmed = trimTail(&children)
        if children.isEmpty || isTaskBoxInProgress(children) {
            items.removeLast()
            return true
        }
        guard trimmed else { return false }
        item.blocks = children
        items[items.count - 1] = item
        return true
    }

    nonisolated static func isEmpty(_ inlines: [MarkdownInline]) -> Bool {
        inlines.allSatisfy { inline in
            switch inline {
            case .text(let text): text.allSatisfy(\.isWhitespace)
            case .softBreak, .lineBreak: true
            default: false
            }
        }
    }

    nonisolated static func lines(_ inlines: [MarkdownInline]) -> [String] {
        var lines = [""]
        for inline in inlines {
            switch inline {
            case .text(let text): lines[lines.count - 1] += text
            case .softBreak, .lineBreak: lines.append("")
            default: lines[lines.count - 1] += "x"
            }
        }
        return lines
    }

    nonisolated static func isTableRowInProgress(_ inlines: [MarkdownInline]) -> Bool {
        let lines = lines(inlines).map { $0.trimmingPrefix(while: { $0 == " " || $0 == "\t" }) }
        guard let first = lines.first, first.hasPrefix("|"), lines.count <= 2 else { return false }
        return lines.count == 1 || lines[1].allSatisfy { "|-: \t".contains($0) }
    }

    nonisolated static func isTaskBoxInProgress(_ blocks: [MarkdownBlock]) -> Bool {
        guard blocks.count == 1, case .paragraph(let inlines) = blocks[0].content else { return false }
        return ["[", "[ ", "[x", "[X", "[ ]", "[x]", "[X]"].contains(lines(inlines).joined())
    }
}
