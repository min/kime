import Kime
import UIKit

/// The chat streaming scenario's list: earlier messages, then the cell of the reply being streamed.
@MainActor final class MarkdownChatSource: CollectionDataSource {
    let history: [String]
    let environment: MarkdownEnvironment
    let replyNode: MarkdownNode

    init(history: [String], environment: MarkdownEnvironment, replyNode: MarkdownNode) {
        self.history = history
        self.environment = environment
        self.replyNode = replyNode
    }

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        history.count + 1
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        if indexPath.item == history.count {
            let replyNode = replyNode
            return { MarkdownChatCellNode(streaming: replyNode) }
        }
        let markdown = history[indexPath.item]
        let environment = environment
        return { MarkdownChatCellNode(markdown: markdown, environment: environment) }
    }
}
