import Kime
import UIKit

// The feed cell of KimeFeedCell.swift written with Kime's declarative layer: convenience
// initialisers for the subnodes and the layout builder for the tree. It must produce the same spec
// tree and the same layout as the hand-written cell (testSanityChecksums asserts equal heights);
// the "…Builder" scenarios measure what the declarative form costs.

final class KimeFeedCellBuilder: CellNode, HasLayoutBody {
    nonisolated let avatar: ImageNode
    nonisolated let name: TextNode
    nonisolated let time: TextNode
    nonisolated let bodyText: TextNode
    nonisolated let photo: ImageNode

    nonisolated init(item: FeedItem) {
        avatar = ImageNode(image: item.avatar)
        name = TextNode(attributedText: AttributedText(attributedString: item.name), lineLimit: 1)
        time = TextNode(attributedText: AttributedText(attributedString: item.time), lineLimit: 1)
        bodyText = TextNode(
            attributedText: AttributedText(attributedString: item.body),
            lineLimit: BenchConfig.bodyMaximumLines
        )
        photo = ImageNode(image: item.photo)
        super.init()
        managesSubnodes = true
    }

    nonisolated var body: LayoutBody {
        Row(alignment: .top, spacing: 10) {
            avatar.frame(size: BenchConfig.avatarSize)
            Column(alignment: .stretch, spacing: 4) {
                Row(spacing: 8, justify: .spaceBetween) { name.flex(shrink: 1); time }
                bodyText
                photo.ratio(heightOverWidth: BenchConfig.photoRatio)
            }
            .flex(grow: 1)
            .flex(shrink: 1)
        }
        .padding(length: BenchConfig.cellInset)
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        bodyContainer
    }
}
