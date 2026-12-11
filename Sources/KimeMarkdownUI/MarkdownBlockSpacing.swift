import CoreGraphics
import KimeMarkdown

/// Vertical spacing rules shared by `MarkdownNode`, nested containers, and `MarkdownDocumentNode`.
enum MarkdownBlockSpacing {
    nonisolated static func spacingsBefore(
        count: Int,
        style: MarkdownStyle,
        blockSpacing: CGFloat,
        from startIndex: Int = 0,
        blockAt: (Int) -> MarkdownBlock,
        isCollapsed: (Int) -> Bool
    ) -> [CGFloat] {
        let start = max(0, min(startIndex, count))
        var spacings: [CGFloat] = []
        spacings.reserveCapacity(count - start)
        var previous: MarkdownBlock?
        for idx in stride(from: start - 1, through: 0, by: -1) where !isCollapsed(idx) {
            previous = blockAt(idx)
            break
        }
        for index in start..<count {
            guard !isCollapsed(index) else {
                spacings.append(0)
                continue
            }
            let block = blockAt(index)
            spacings
                .append(previous
                    .map { spacing(between: $0, and: block, style: style, blockSpacing: blockSpacing) } ?? 0)
            previous = block
        }
        return spacings
    }

    nonisolated static func spacing(
        between previous: MarkdownBlock,
        and block: MarkdownBlock,
        style: MarkdownStyle,
        blockSpacing: CGFloat
    ) -> CGFloat {
        if case .heading(let level, _) = block.content {
            return style.heading(level: level).spacingBefore
        }
        if case .heading(let level, _) = previous.content {
            return style.heading(level: level).spacingAfter
        }
        return blockSpacing
    }

    nonisolated static func isCollapsed(_ block: MarkdownBlock, style: MarkdownStyle) -> Bool {
        guard case .html(let html) = block.content else { return false }
        return !showsHTMLSource(html, style: style.html)
    }

    nonisolated static func showsHTMLSource(_ html: String, style: MarkdownStyle.HTMLStyle) -> Bool {
        let source = html.trimmingTrailingNewlines()
        return style.display == .source && !MarkdownTextBuilder.isComment(source) && !source.isEmpty
    }

    nonisolated static func trimmedHTMLSource(_ html: String) -> String {
        html.trimmingTrailingNewlines()
    }
}

extension String {
    nonisolated func trimmingTrailingNewlines() -> String {
        var result = self
        while result.hasSuffix("\n") {
            result.removeLast()
        }
        return result
    }
}
