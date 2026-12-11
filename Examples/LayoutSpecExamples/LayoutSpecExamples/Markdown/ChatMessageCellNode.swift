import Kime
import UIKit

/// A chat row: the user's messages in a bubble on the trailing side, the assistant's at full width.
/// Created off the main actor by the cell factory.
final class ChatMessageCellNode: CellNode {
    nonisolated let markdownNode: MarkdownNode
    nonisolated private let isFromUser: Bool
    nonisolated private let bubble = Node()

    /// A finished message, parsed here (off the main thread) with the shared environment.
    nonisolated init(message: ChatMessage, environment: MarkdownEnvironment) {
        markdownNode = MarkdownNode(document: MarkdownDocument(parsing: message.markdown), environment: environment)
        isFromUser = message.isFromUser
        super.init()
        configure()
    }

    /// The reply being generated: the view controller owns `node` and appends to it; the cell grows.
    nonisolated init(streaming node: MarkdownNode) {
        markdownNode = node
        isFromUser = false
        super.init()
        configure()
    }

    nonisolated private func configure() {
        managesSubnodes = true
        selectionStyle = .none
        bubble.backgroundColor = .secondarySystemBackground
        bubble.cornerRadius = 18
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        guard isFromUser else {
            return InsetLayout(insets: LayoutInsets(top: 8, left: 16, bottom: 16, right: 16), child: markdownNode)
        }
        let content = InsetLayout(insets: LayoutInsets(top: 10, left: 14, bottom: 10, right: 14), child: markdownNode)
        let background = BackgroundLayout(child: content, background: bubble)
        return InsetLayout(insets: LayoutInsets(top: 8, left: 64, bottom: 8, right: 16), child: background)
    }
}
