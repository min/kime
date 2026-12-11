import AsyncDisplayKit
import UIKit

// The benchmark feed cell for Texture: the same tree as KimeBench/KimeFeedCell.swift, with
// ASTextNode2 (the CoreText text node Kime's TextNode ports) and ASImageNode.

final class TextureFeedCell: ASCellNode {
    let avatar = ASImageNode()
    let name = ASTextNode2()
    let time = ASTextNode2()
    let body = ASTextNode2()
    let photo = ASImageNode()

    init(item: FeedItem) {
        super.init()
        automaticallyManagesSubnodes = true

        avatar.image = item.avatar
        avatar.style.preferredSize = BenchConfig.avatarSize

        name.attributedText = item.name
        name.maximumNumberOfLines = 1
        name.style.flexShrink = 1

        time.attributedText = item.time
        time.maximumNumberOfLines = 1

        body.attributedText = item.body
        body.maximumNumberOfLines = UInt(BenchConfig.bodyMaximumLines)

        photo.image = item.photo
    }

    override func layoutSpecThatFits(_ constrainedSize: ASSizeRange) -> ASLayoutSpec {
        let header = ASStackLayoutSpec(
            direction: .horizontal,
            spacing: 8,
            justifyContent: .spaceBetween,
            alignItems: .center,
            children: [name, time]
        )
        let content = ASStackLayoutSpec(
            direction: .vertical,
            spacing: 4,
            justifyContent: .start,
            alignItems: .stretch,
            children: [
                header, body, ASRatioLayoutSpec(ratio: BenchConfig.photoRatio, child: photo),
            ]
        )
        content.style.flexGrow = 1
        content.style.flexShrink = 1
        let row = ASStackLayoutSpec(
            direction: .horizontal,
            spacing: 10,
            justifyContent: .start,
            alignItems: .start,
            children: [avatar, content]
        )
        let inset = BenchConfig.cellInset
        return ASInsetLayoutSpec(insets: UIEdgeInsets(top: inset, left: inset, bottom: inset, right: inset), child: row)
    }
}

/// Data source and delegate for the list scenarios.
final class TextureListSource: NSObject, ASCollectionDataSource, ASCollectionDelegate {
    let items: [FeedItem]
    var count: Int

    init(items: [FeedItem], count: Int) {
        self.items = items
        self.count = count
    }

    func collectionNode(_ collectionNode: ASCollectionNode, numberOfItemsInSection section: Int) -> Int {
        count
    }

    func collectionNode(
        _ collectionNode: ASCollectionNode,
        nodeBlockForItemAt indexPath: IndexPath
    ) -> ASCellNodeBlock {
        let item = items[indexPath.item]
        return { TextureFeedCell(item: item) }
    }

    func collectionNode(
        _ collectionNode: ASCollectionNode,
        constrainedSizeForItemAt indexPath: IndexPath
    ) -> ASSizeRange {
        ASSizeRange(min: Bench.cellSizeRange.min, max: Bench.cellSizeRange.max)
    }
}
