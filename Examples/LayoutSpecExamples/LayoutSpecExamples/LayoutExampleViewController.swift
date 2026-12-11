import Kime
import UIKit

/// Shows one example node, centred in a plain root node.
final class LayoutExampleViewController: NodeViewController<Node> {
    let customNode: LayoutExampleNode

    init(layoutExampleType: LayoutExampleNode.Type) {
        let customNode = layoutExampleType.init()
        self.customNode = customNode

        super.init(node: Node())
        title = layoutExampleType.title
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.subtitle = customNode.syntax.title

        node.add(subnode: customNode)
        let needsOnlyYCentering = layoutExampleType == HeaderWithRightAndLeftItems.self
            || layoutExampleType == FlexibleSeparatorSurroundingContent.self

        node.backgroundColor = needsOnlyYCentering ? .secondarySystemBackground : .systemBackground

        node.layoutProvider = { _, _ in
            CenterLayout(
                centeringOptions: needsOnlyYCentering ? .y : .xy,
                sizingOptions: .minimumXY,
                child: customNode
            )
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
