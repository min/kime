import Kime
import UIKit

/// A chat message cell of the chat streaming scenario, the pattern of `Docs/Markdown/DocumentView.md`
/// ("Markdown in your own list cells"): a `MarkdownNode` with padding, resizing without animation.
final class MarkdownChatCellNode: CellNode {
    nonisolated let markdownNode: MarkdownNode

    /// A finished message, parsed when the list creates the cell (off the main thread).
    nonisolated init(markdown: String, environment: MarkdownEnvironment) {
        markdownNode = MarkdownNode(document: MarkdownParser().parse(markdown), environment: environment)
        super.init()
        configure()
    }

    /// The reply being streamed: the scenario owns `node` and appends to it.
    nonisolated init(streaming node: MarkdownNode) {
        markdownNode = node
        super.init()
        configure()
    }

    nonisolated private func configure() {
        managesSubnodes = true
        animatesSizeChanges = false
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        InsetLayout(insets: LayoutInsets(top: 8, left: 16, bottom: 8, right: 16), child: markdownNode)
    }
}
