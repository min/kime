import AsyncDisplayKit
import AVFoundation
import MapKit
import UIKit

// Extended Texture benchmark cells: mirrors KimeBench/KimeExtendedCells.swift identically.

// MARK: - Deterministic local async image pipeline

final class TextureBenchImagePipeline: NSObject, ASImageCacheProtocol, ASImageDownloaderProtocol {
    private let cache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.countLimit = 40
        return c
    }()

    func synchronouslyFetchedCachedImage(with URL: URL) -> (any ASImageContainerProtocol)? {
        cache.object(forKey: URL as NSURL)
    }

    func cachedImage(with URL: URL, callbackQueue: DispatchQueue, completion: @escaping ASImageCacherCompletion) {
        let image = cache.object(forKey: URL as NSURL)
        callbackQueue.async {
            completion(image, .synchronous)
        }
    }

    func downloadImage(
        with URL: URL,
        shouldRetry: Bool,
        callbackQueue: DispatchQueue,
        downloadProgress: ASImageDownloaderProgress?,
        completion: @escaping ASImageDownloaderCompletion
    ) -> Any? {
        let cache = cache
        var item: DispatchWorkItem!
        item = DispatchWorkItem {
            if item.isCancelled {
                return
            }
            let image = BenchImageStore.decodeImage(for: URL)
            if item.isCancelled {
                return
            }
            if let image {
                cache.setObject(image, forKey: URL as NSURL)
            }
            callbackQueue.async {
                completion(image, nil, item, nil)
            }
        }
        BenchImageStore.decodeQueue.async(execute: item)
        return item
    }

    func cancelImageDownload(forIdentifier downloadIdentifier: Any) {
        (downloadIdentifier as? DispatchWorkItem)?.cancel()
    }
}

// MARK: - Complex deep-layout card cell (~22 leaf nodes, 14+ layout specs)

final class TextureComplexCardCell: ASCellNode {
    private let hasPhoto: Bool
    private let hasQuote: Bool

    let avatar = ASImageNode()
    let statusBadge = ASDisplayNode()
    let displayName = ASTextNode2()
    let verifiedBadge = ASDisplayNode()
    let handle = ASTextNode2()
    let time = ASTextNode2()
    let subtitle = ASTextNode2()
    let moreButton = ASButtonNode()
    let body = ASTextNode2()
    let photo = ASImageNode()
    let photoTag = ASTextNode2()
    let photoTagBg = ASDisplayNode()
    let quoteBg = ASDisplayNode()
    let quoteAvatar = ASImageNode()
    let quoteAuthor = ASTextNode2()
    let quoteTime = ASTextNode2()
    let quoteBody = ASTextNode2()
    let divider = ASDisplayNode()
    let likeButton = ASButtonNode()
    let commentButton = ASButtonNode()
    let repostButton = ASButtonNode()
    let shareButton = ASButtonNode()

    init(item: ComplexItem) {
        hasPhoto = item.hasPhoto
        hasQuote = item.hasQuote
        super.init()
        automaticallyManagesSubnodes = true

        avatar.image = item.avatar
        avatar.imageModificationBlock = ASImageNodeRoundBorderModificationBlock(1, .separator)
        avatar.style.preferredSize = BenchConfig.avatarSize

        statusBadge.backgroundColor = .systemGreen
        statusBadge.cornerRadius = 6
        statusBadge.style.preferredSize = CGSize(width: 12, height: 12)

        displayName.attributedText = item.name
        displayName.maximumNumberOfLines = 1
        displayName.style.flexShrink = 1

        verifiedBadge.backgroundColor = .systemBlue
        verifiedBadge.cornerRadius = 6
        verifiedBadge.style.preferredSize = CGSize(width: 12, height: 12)

        handle.attributedText = item.handle
        handle.maximumNumberOfLines = 1
        handle.style.flexShrink = 1

        time.attributedText = item.time
        time.maximumNumberOfLines = 1

        subtitle.attributedText = item.subtitle
        subtitle.maximumNumberOfLines = 1

        moreButton.setImage(BenchExtendedData.iconMore, for: .normal)
        moreButton.style.preferredSize = CGSize(width: 24, height: 24)

        body.attributedText = item.body
        body.maximumNumberOfLines = UInt(BenchConfig.bodyMaximumLines)

        if item.hasPhoto {
            photo.image = item.photo
            photo.cornerRadius = 10
            photo.clipsToBounds = true

            photoTag.attributedText = item.photoTag
            photoTag.maximumNumberOfLines = 1

            photoTagBg.backgroundColor = UIColor.black.withAlphaComponent(0.65)
            photoTagBg.cornerRadius = 6
        }

        if item.hasQuote {
            quoteBg.backgroundColor = .secondarySystemBackground
            quoteBg.cornerRadius = 10

            quoteAvatar.image = item.quoteAvatar
            quoteAvatar.style.preferredSize = CGSize(width: 20, height: 20)

            quoteAuthor.attributedText = item.quoteAuthor
            quoteAuthor.maximumNumberOfLines = 1
            quoteAuthor.style.flexShrink = 1

            quoteTime.attributedText = item.quoteTime
            quoteTime.maximumNumberOfLines = 1

            quoteBody.attributedText = item.quoteBody
            quoteBody.maximumNumberOfLines = 3
        }

        divider.backgroundColor = .separator
        divider.style.height = ASDimensionMake(0.5)

        Self.configureAction(likeButton, icon: BenchExtendedData.iconLike, title: item.likeTitle)
        Self.configureAction(commentButton, icon: BenchExtendedData.iconComment, title: item.commentTitle)
        Self.configureAction(repostButton, icon: BenchExtendedData.iconRepost, title: item.repostTitle)
        Self.configureAction(shareButton, icon: BenchExtendedData.iconShare, title: item.shareTitle)
    }

    private static func configureAction(_ button: ASButtonNode, icon: UIImage, title: NSAttributedString) {
        button.setImage(icon, for: .normal)
        button.setAttributedTitle(title, for: .normal)
        button.contentSpacing = 4
        button.style.height = ASDimensionMake(28)
    }

    override func layoutSpecThatFits(_ constrainedSize: ASSizeRange) -> ASLayoutSpec {
        let avatarCorner = ASCornerLayoutSpec(child: avatar, corner: statusBadge, location: .bottomRight)
        avatarCorner.offset = CGPoint(x: -3, y: -3)

        let nameRow = ASStackLayoutSpec(
            direction: .horizontal,
            spacing: 5,
            justifyContent: .start,
            alignItems: .center,
            children: [displayName, verifiedBadge, handle, time]
        )
        let authorCol = ASStackLayoutSpec(
            direction: .vertical,
            spacing: 2,
            justifyContent: .start,
            alignItems: .stretch,
            children: [nameRow, subtitle]
        )
        authorCol.style.flexGrow = 1
        authorCol.style.flexShrink = 1

        let header = ASStackLayoutSpec(
            direction: .horizontal,
            spacing: 10,
            justifyContent: .start,
            alignItems: .center,
            children: [avatarCorner, authorCol, moreButton]
        )

        var children: [ASLayoutElement] = [header, body]

        if hasPhoto {
            let tagInset = ASInsetLayoutSpec(
                insets: UIEdgeInsets(top: 3, left: 6, bottom: 3, right: 6),
                child: photoTag
            )
            let tagPill = ASBackgroundLayoutSpec(child: tagInset, background: photoTagBg)
            let tagRelative = ASRelativeLayoutSpec(
                horizontalPosition: .end,
                verticalPosition: .end,
                sizingOption: [],
                child: tagPill
            )
            let tagOverlay = ASInsetLayoutSpec(
                insets: UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8),
                child: tagRelative
            )
            let photoRatio = ASRatioLayoutSpec(ratio: 0.5625, child: photo)
            children.append(ASOverlayLayoutSpec(child: photoRatio, overlay: tagOverlay))
        }

        if hasQuote {
            let qHeader = ASStackLayoutSpec(
                direction: .horizontal,
                spacing: 6,
                justifyContent: .start,
                alignItems: .center,
                children: [quoteAvatar, quoteAuthor, quoteTime]
            )
            let qStack = ASStackLayoutSpec(
                direction: .vertical,
                spacing: 4,
                justifyContent: .start,
                alignItems: .stretch,
                children: [qHeader, quoteBody]
            )
            let qInset = ASInsetLayoutSpec(
                insets: UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10),
                child: qStack
            )
            children.append(ASBackgroundLayoutSpec(child: qInset, background: quoteBg))
        }

        let actions = ASStackLayoutSpec(
            direction: .horizontal,
            spacing: 8,
            justifyContent: .spaceBetween,
            alignItems: .center,
            children: [
                likeButton,
                commentButton,
                repostButton,
                shareButton,
            ]
        )
        children.append(divider)
        children.append(actions)

        let card = ASStackLayoutSpec(
            direction: .vertical,
            spacing: 8,
            justifyContent: .start,
            alignItems: .stretch,
            children: children
        )
        let inset = BenchConfig.cellInset
        return ASInsetLayoutSpec(
            insets: UIEdgeInsets(top: inset, left: inset, bottom: inset, right: inset),
            child: card
        )
    }
}

// MARK: - Network image feed cell

final class TextureNetworkFeedCell: ASCellNode {
    let avatar: ASNetworkImageNode
    let name = ASTextNode2()
    let time = ASTextNode2()
    let body = ASTextNode2()
    let photo: ASNetworkImageNode

    init(item: NetworkFeedItem, pipeline: TextureBenchImagePipeline) {
        avatar = ASNetworkImageNode(cache: pipeline, downloader: pipeline)
        photo = ASNetworkImageNode(cache: pipeline, downloader: pipeline)
        super.init()
        automaticallyManagesSubnodes = true

        avatar.url = item.avatarURL
        avatar.style.preferredSize = BenchConfig.avatarSize

        name.attributedText = item.name
        name.maximumNumberOfLines = 1
        name.style.flexShrink = 1

        time.attributedText = item.time
        time.maximumNumberOfLines = 1

        body.attributedText = item.body
        body.maximumNumberOfLines = UInt(BenchConfig.bodyMaximumLines)

        photo.url = item.photoURL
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
                header, body, ASRatioLayoutSpec(
                    ratio: BenchConfig.photoRatio,
                    child: photo
                ),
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

// MARK: - Video feed cell

final class TextureVideoFeedCell: ASCellNode {
    let name = ASTextNode2()
    let time = ASTextNode2()
    let video: ASVideoNode
    let caption = ASTextNode2()

    init(item: VideoFeedItem, pipeline: TextureBenchImagePipeline) {
        video = ASVideoNode(cache: pipeline, downloader: pipeline)
        super.init()
        automaticallyManagesSubnodes = true

        name.attributedText = item.name
        name.maximumNumberOfLines = 1
        name.style.flexShrink = 1

        time.attributedText = item.time
        time.maximumNumberOfLines = 1

        video.shouldAutoplay = true
        video.shouldAutorepeat = true
        video.muted = true
        video.gravity = AVLayerVideoGravity.resizeAspectFill.rawValue
        video.url = item.posterURL
        video.assetURL = item.videoURL

        caption.attributedText = item.caption
        caption.maximumNumberOfLines = 3
    }

    override func layoutSpecThatFits(_ constrainedSize: ASSizeRange) -> ASLayoutSpec {
        let header = ASStackLayoutSpec(
            direction: .horizontal,
            spacing: 8,
            justifyContent: .spaceBetween,
            alignItems: .center,
            children: [name, time]
        )
        let stack = ASStackLayoutSpec(
            direction: .vertical,
            spacing: 6,
            justifyContent: .start,
            alignItems: .stretch,
            children: [
                header, ASRatioLayoutSpec(ratio: 0.5625, child: video), caption,
            ]
        )
        let inset = BenchConfig.cellInset
        return ASInsetLayoutSpec(
            insets: UIEdgeInsets(top: inset, left: inset, bottom: inset, right: inset),
            child: stack
        )
    }
}

// MARK: - Map feed cell

final class TextureMapFeedCell: ASCellNode {
    let title = ASTextNode2()
    let subtitle = ASTextNode2()
    let map = ASMapNode()
    let caption = ASTextNode2()

    init(item: MapFeedItem) {
        super.init()
        automaticallyManagesSubnodes = true

        title.attributedText = item.title
        title.maximumNumberOfLines = 1
        title.style.flexShrink = 1

        subtitle.attributedText = item.subtitle
        subtitle.maximumNumberOfLines = 1

        map.region = item.region
        map.isLiveMap = false

        caption.attributedText = item.caption
        caption.maximumNumberOfLines = 2
    }

    override func layoutSpecThatFits(_ constrainedSize: ASSizeRange) -> ASLayoutSpec {
        let header = ASStackLayoutSpec(
            direction: .horizontal,
            spacing: 8,
            justifyContent: .spaceBetween,
            alignItems: .center,
            children: [title, subtitle]
        )
        let stack = ASStackLayoutSpec(
            direction: .vertical,
            spacing: 6,
            justifyContent: .start,
            alignItems: .stretch,
            children: [
                header, ASRatioLayoutSpec(ratio: 0.5625, child: map), caption,
            ]
        )
        let inset = BenchConfig.cellInset
        return ASInsetLayoutSpec(
            insets: UIEdgeInsets(top: inset, left: inset, bottom: inset, right: inset),
            child: stack
        )
    }
}

// MARK: - Generic list source for extended cells

@MainActor final class TextureBlockListSource: NSObject, ASCollectionDataSource, ASCollectionDelegate {
    let count: Int
    private let block: (Int) -> ASCellNodeBlock

    init(count: Int, block: @escaping (Int) -> ASCellNodeBlock) {
        self.count = count
        self.block = block
    }

    func collectionNode(_ collectionNode: ASCollectionNode, numberOfItemsInSection section: Int) -> Int {
        count
    }

    func collectionNode(
        _ collectionNode: ASCollectionNode,
        nodeBlockForItemAt indexPath: IndexPath
    ) -> ASCellNodeBlock {
        block(indexPath.item)
    }

    func collectionNode(
        _ collectionNode: ASCollectionNode,
        constrainedSizeForItemAt indexPath: IndexPath
    ) -> ASSizeRange {
        ASSizeRange(min: Bench.cellSizeRange.min, max: Bench.cellSizeRange.max)
    }
}
