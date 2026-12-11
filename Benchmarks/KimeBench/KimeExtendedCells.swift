import AVFoundation
import Kime
import MapKit
import Synchronization
import UIKit

// Extended Kime benchmark cells: complex deep layout, AsyncImageNode, VideoNode, and MapNode.
// TextureBench/TextureExtendedCells.swift mirrors every tree and pipeline identically.

// MARK: - Deterministic local async image pipeline

final class KimeBenchImagePipeline: ImageCache, ImageLoader, @unchecked Sendable {
    private let cache: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.countLimit = 40
        return c
    }()

    func memoryCachedImage(request: ImageRequest) -> ImageResponse? {
        guard let image = cache.object(forKey: request.url as NSURL) else { return nil }
        return ImageResponse(image: image, source: .memoryCache)
    }

    func cachedImage(request: ImageRequest) async -> ImageResponse? {
        memoryCachedImage(request: request)
    }

    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse {
        let url = request.url
        let cache = cache
        let itemBox = Mutex<DispatchWorkItem?>(nil)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let workItem = DispatchWorkItem {
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    guard let image = BenchImageStore.decodeImage(for: url) else {
                        continuation.resume(throwing: ImageLoadingError.undecodableData)
                        return
                    }
                    cache.setObject(image, forKey: url as NSURL)
                    continuation.resume(returning: ImageResponse(image: image, source: .network))
                }
                itemBox.withLock { $0 = workItem }
                if Task.isCancelled {
                    workItem.cancel()
                    continuation.resume(throwing: CancellationError())
                    return
                }
                BenchImageStore.decodeQueue.async(execute: workItem)
            }
        } onCancel: {
            itemBox.withLock { $0 }?.cancel()
        }
    }
}

// MARK: - Complex deep-layout card cell (~22 leaf nodes, 14+ layout specs)

final class KimeComplexCardCell: CellNode {
    private let hasPhoto: Bool
    private let hasQuote: Bool

    nonisolated let avatar = ImageNode()
    nonisolated let statusBadge = Node()
    nonisolated let displayName = TextNode()
    nonisolated let verifiedBadge = Node()
    nonisolated let handle = TextNode()
    nonisolated let time = TextNode()
    nonisolated let subtitle = TextNode()
    nonisolated let moreButton = ButtonNode()
    nonisolated let body = TextNode()
    nonisolated let photo = ImageNode()
    nonisolated let photoTag = TextNode()
    nonisolated let photoTagBg = Node()
    nonisolated let quoteBg = Node()
    nonisolated let quoteAvatar = ImageNode()
    nonisolated let quoteAuthor = TextNode()
    nonisolated let quoteTime = TextNode()
    nonisolated let quoteBody = TextNode()
    nonisolated let divider = Node()
    nonisolated let likeButton = ButtonNode()
    nonisolated let commentButton = ButtonNode()
    nonisolated let repostButton = ButtonNode()
    nonisolated let shareButton = ButtonNode()

    nonisolated init(item: ComplexItem) {
        hasPhoto = item.hasPhoto
        hasQuote = item.hasQuote
        super.init()
        managesSubnodes = true

        avatar.image = item.avatar
        avatar.imageModification = .roundBorder(borderWidth: 1, borderColor: .separator)
        avatar.style.preferredSize = BenchConfig.avatarSize

        statusBadge.backgroundColor = .systemGreen
        statusBadge.cornerRadius = 6
        statusBadge.style.preferredSize = CGSize(width: 12, height: 12)

        displayName.attributedText = AttributedText(attributedString: item.name)
        displayName.lineLimit = 1
        displayName.style.flexShrink = 1

        verifiedBadge.backgroundColor = .systemBlue
        verifiedBadge.cornerRadius = 6
        verifiedBadge.style.preferredSize = CGSize(width: 12, height: 12)

        handle.attributedText = AttributedText(attributedString: item.handle)
        handle.lineLimit = 1
        handle.style.flexShrink = 1

        time.attributedText = AttributedText(attributedString: item.time)
        time.lineLimit = 1

        subtitle.attributedText = AttributedText(attributedString: item.subtitle)
        subtitle.lineLimit = 1

        moreButton.set(image: BenchExtendedData.iconMore, state: .normal)
        moreButton.style.preferredSize = CGSize(width: 24, height: 24)

        body.attributedText = AttributedText(attributedString: item.body)
        body.lineLimit = BenchConfig.bodyMaximumLines

        if item.hasPhoto {
            photo.image = item.photo
            photo.cornerRadius = 10
            photo.clipsToBounds = true

            photoTag.attributedText = AttributedText(attributedString: item.photoTag)
            photoTag.lineLimit = 1

            photoTagBg.backgroundColor = UIColor.black.withAlphaComponent(0.65)
            photoTagBg.cornerRadius = 6
        }

        if item.hasQuote {
            quoteBg.backgroundColor = .secondarySystemBackground
            quoteBg.cornerRadius = 10

            quoteAvatar.image = item.quoteAvatar
            quoteAvatar.style.preferredSize = CGSize(width: 20, height: 20)

            quoteAuthor.attributedText = AttributedText(attributedString: item.quoteAuthor)
            quoteAuthor.lineLimit = 1
            quoteAuthor.style.flexShrink = 1

            quoteTime.attributedText = AttributedText(attributedString: item.quoteTime)
            quoteTime.lineLimit = 1

            quoteBody.attributedText = AttributedText(attributedString: item.quoteBody)
            quoteBody.lineLimit = 3
        }

        divider.backgroundColor = .separator
        divider.style.height = Dimension(points: 0.5)

        Self.configureAction(likeButton, icon: BenchExtendedData.iconLike, title: item.likeTitle)
        Self.configureAction(commentButton, icon: BenchExtendedData.iconComment, title: item.commentTitle)
        Self.configureAction(repostButton, icon: BenchExtendedData.iconRepost, title: item.repostTitle)
        Self.configureAction(shareButton, icon: BenchExtendedData.iconShare, title: item.shareTitle)
    }

    private nonisolated static func configureAction(_ button: ButtonNode, icon: UIImage, title: NSAttributedString) {
        button.set(image: icon, state: .normal)
        button.set(attributedTitle: AttributedText(attributedString: title), state: .normal)
        button.contentSpacing = 4
        button.style.height = Dimension(points: 28)
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let avatarCorner = CornerLayout(child: avatar, corner: statusBadge, location: .bottomRight)
        avatarCorner.offset = CGPoint(x: -3, y: -3)

        let nameRow = StackLayout(
            direction: .horizontal,
            spacing: 5,
            justifyContent: .start,
            alignItems: .center,
            children: [displayName, verifiedBadge, handle, time]
        )
        let authorCol = StackLayout(direction: .vertical, spacing: 2, children: [nameRow, subtitle])
        authorCol.style.flexGrow = 1
        authorCol.style.flexShrink = 1

        let header = StackLayout(
            direction: .horizontal,
            spacing: 10,
            justifyContent: .start,
            alignItems: .center,
            children: [avatarCorner, authorCol, moreButton]
        )

        var children: [any LayoutElement] = [header, body]

        if hasPhoto {
            let tagInset = InsetLayout(insets: LayoutInsets(top: 3, left: 6, bottom: 3, right: 6), child: photoTag)
            let tagPill = BackgroundLayout(child: tagInset, background: photoTagBg)
            let tagRelative = RelativeLayout(
                horizontalPosition: .end,
                verticalPosition: .end,
                sizingOption: [],
                child: tagPill
            )
            let tagOverlay = InsetLayout(insets: LayoutInsets(all: 8), child: tagRelative)
            let photoRatio = RatioLayout(ratio: 0.5625, child: photo)
            children.append(OverlayLayout(child: photoRatio, overlay: tagOverlay))
        }

        if hasQuote {
            let qHeader = StackLayout(
                direction: .horizontal,
                spacing: 6,
                justifyContent: .start,
                alignItems: .center,
                children: [quoteAvatar, quoteAuthor, quoteTime]
            )
            let qStack = StackLayout(direction: .vertical, spacing: 4, children: [qHeader, quoteBody])
            let qInset = InsetLayout(insets: LayoutInsets(all: 10), child: qStack)
            children.append(BackgroundLayout(child: qInset, background: quoteBg))
        }

        let actions = StackLayout(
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

        let card = StackLayout(direction: .vertical, spacing: 8, children: children)
        return InsetLayout(insets: LayoutInsets(all: BenchConfig.cellInset), child: card)
    }
}

// MARK: - Network image feed cell

final class KimeNetworkFeedCell: CellNode {
    nonisolated let avatar: AsyncImageNode
    nonisolated let name = TextNode()
    nonisolated let time = TextNode()
    nonisolated let body = TextNode()
    nonisolated let photo: AsyncImageNode

    nonisolated init(item: NetworkFeedItem, pipeline: KimeBenchImagePipeline) {
        avatar = AsyncImageNode(cache: pipeline, loader: pipeline)
        photo = AsyncImageNode(cache: pipeline, loader: pipeline)
        super.init()
        managesSubnodes = true

        avatar.url = item.avatarURL
        avatar.style.preferredSize = BenchConfig.avatarSize

        name.attributedText = AttributedText(attributedString: item.name)
        name.lineLimit = 1
        name.style.flexShrink = 1

        time.attributedText = AttributedText(attributedString: item.time)
        time.lineLimit = 1

        body.attributedText = AttributedText(attributedString: item.body)
        body.lineLimit = BenchConfig.bodyMaximumLines

        photo.url = item.photoURL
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

// MARK: - Video feed cell

final class KimeVideoFeedCell: CellNode {
    nonisolated let name = TextNode()
    nonisolated let time = TextNode()
    nonisolated let video: VideoNode
    nonisolated let caption = TextNode()

    nonisolated init(item: VideoFeedItem, pipeline: KimeBenchImagePipeline) {
        video = VideoNode(cache: pipeline, loader: pipeline)
        super.init()
        managesSubnodes = true

        name.attributedText = AttributedText(attributedString: item.name)
        name.lineLimit = 1
        name.style.flexShrink = 1

        time.attributedText = AttributedText(attributedString: item.time)
        time.lineLimit = 1

        video.autoplays = true
        video.loops = true
        video.isMuted = true
        video.gravity = .resizeAspectFill
        video.url = item.posterURL
        video.assetURL = item.videoURL

        caption.attributedText = AttributedText(attributedString: item.caption)
        caption.lineLimit = 3
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let header = StackLayout(
            direction: .horizontal,
            spacing: 8,
            justifyContent: .spaceBetween,
            alignItems: .center,
            children: [name, time]
        )
        let stack = StackLayout(direction: .vertical, spacing: 6, children: [
            header, RatioLayout(ratio: 0.5625, child: video), caption,
        ])
        return InsetLayout(insets: LayoutInsets(all: BenchConfig.cellInset), child: stack)
    }
}

// MARK: - Map feed cell

final class KimeMapFeedCell: CellNode {
    nonisolated let title = TextNode()
    nonisolated let subtitle = TextNode()
    nonisolated let map = MapNode()
    nonisolated let caption = TextNode()

    nonisolated init(item: MapFeedItem) {
        super.init()
        managesSubnodes = true

        title.attributedText = AttributedText(attributedString: item.title)
        title.lineLimit = 1
        title.style.flexShrink = 1

        subtitle.attributedText = AttributedText(attributedString: item.subtitle)
        subtitle.lineLimit = 1

        map.region = item.region
        map.isLiveMap = false

        caption.attributedText = AttributedText(attributedString: item.caption)
        caption.lineLimit = 2
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        let header = StackLayout(
            direction: .horizontal,
            spacing: 8,
            justifyContent: .spaceBetween,
            alignItems: .center,
            children: [title, subtitle]
        )
        let stack = StackLayout(direction: .vertical, spacing: 6, children: [
            header, RatioLayout(ratio: 0.5625, child: map), caption,
        ])
        return InsetLayout(insets: LayoutInsets(all: BenchConfig.cellInset), child: stack)
    }
}

// MARK: - Generic list source for extended cells

@MainActor final class KimeBlockListSource: CollectionDataSource {
    let count: Int
    private let factory: (Int) -> CellFactory

    init(count: Int, block: @escaping (Int) -> CellFactory) {
        self.count = count
        factory = block
    }

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        count
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        factory(indexPath.item)
    }
}
