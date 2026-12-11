import Kime
import UIKit

/// A gallery entry that can be constructed in a table node's cell block.
final class OverviewCellNode: CellNode {
    nonisolated private let titleNode = TextNode()
    nonisolated private let descriptionNode = TextNode()

    nonisolated init(title: String, detail: String?) {
        super.init()
        managesSubnodes = true

        titleNode.attributedText = .bold(title, fontSize: 16, color: .label)
        descriptionNode.attributedText = .bold(detail, fontSize: 12, color: .secondaryLabel)
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let stack = StackLayout.vertical()
        stack.alignItems = .start
        stack.spacing = 5
        stack.children = [titleNode, descriptionNode]

        return InsetLayout(insets: LayoutInsets(top: 10, left: 16, bottom: 10, right: 10), child: stack)
    }
}
