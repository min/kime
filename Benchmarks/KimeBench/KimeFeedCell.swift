import Kime
import UIKit

// The benchmark feed cell for Kime. TextureBench/TextureFeedCell.swift is the same tree in Texture:
//
//   Inset(12) {
//     Row(spacing 10, align start) {
//       avatar (ImageNode, 44x44)
//       Column(spacing 4, flexGrow 1, flexShrink 1) {
//         Row(spacing 8, justify spaceBetween, align center) { name (1 line, flexShrink 1), time (1 line) }
//         body (TextNode, up to 6 lines)
//         Ratio(0.5) { photo (ImageNode) }
//       }
//     }
//   }

final class KimeFeedCell: CellNode {
    nonisolated let avatar = ImageNode()
    nonisolated let name = TextNode()
    nonisolated let time = TextNode()
    nonisolated let body = TextNode()
    nonisolated let photo = ImageNode()

    nonisolated init(item: FeedItem) {
        super.init()
        managesSubnodes = true

        avatar.image = item.avatar
        avatar.style.preferredSize = BenchConfig.avatarSize

        name.attributedText = AttributedText(attributedString: item.name)
        name.lineLimit = 1
        name.style.flexShrink = 1

        time.attributedText = AttributedText(attributedString: item.time)
        time.lineLimit = 1

        body.attributedText = AttributedText(attributedString: item.body)
        body.lineLimit = BenchConfig.bodyMaximumLines

        photo.image = item.photo
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let header = StackLayout(
            direction: .horizontal,
            spacing: 8,
            justifyContent: .spaceBetween,
            alignItems: .center,
            children: [name, time]
        )
        let content = StackLayout(direction: .vertical, spacing: 4, children: [
            header, body, RatioLayout(ratio: BenchConfig.photoRatio, child: photo),
        ])
        content.style.flexGrow = 1
        content.style.flexShrink = 1
        let row = StackLayout(direction: .horizontal, spacing: 10, alignItems: .start, children: [avatar, content])
        return InsetLayout(insets: LayoutInsets(all: BenchConfig.cellInset), child: row)
    }
}

/// Data source for the list scenarios.
@MainActor final class KimeListSource: CollectionDataSource {
    let items: [FeedItem]
    var count: Int

    init(items: [FeedItem], count: Int) {
        self.items = items
        self.count = count
    }

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        count
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        let item = items[indexPath.item]
        return { KimeFeedCell(item: item) }
    }
}
