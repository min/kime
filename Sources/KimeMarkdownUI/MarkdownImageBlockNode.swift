import KimeDisplay
import KimeLayout
import KimeMarkdown
import KimeNodes
import Synchronization
import UIKit

/// Standalone block image (optionally wrapped in a link).
final class MarkdownImageBlockNode: MarkdownBlockNode {
    private struct State: Sendable {
        var url: URL?
        var image: MarkdownImage?
        var link: URL?
        var lastKnownImageSize: CGSize?
    }

    nonisolated let imageNode: AsyncImageNode
    nonisolated private let state = Mutex(State())

    nonisolated init(block: MarkdownBlock, environment: MarkdownEnvironment, context: MarkdownBlockContext) {
        imageNode = AsyncImageNode(cache: environment.imageCache, loader: environment.imageLoader)
        super.init(block: block, kind: .image, environment: environment, context: context)
        imageNode.contentMode = .scaleAspectFit
        imageNode.needsDisplayOnBoundsChange = true
        imageNode.forceUpscaling = true
        imageNode.clipsToBounds = true
        imageNode.isAccessibilityElement = true
        imageNode.requestModifier = { environment.imageRequestModifier?(&$0) }
        imageNode.onImageLoad = { [weak self] image, info in
            self?.imageDidLoad(size: image.size, requestURL: info.request.url)
        }
        imageNode.onAnimatedImageLoad = { [weak self] animatedImage, info in
            self?.imageDidLoad(size: animatedImage.coverImage?.size ?? .zero, requestURL: info.request.url)
        }
        imageNode.onTap { [weak self] _ in self?.tapped() }
    }

    nonisolated override func apply(block: MarkdownBlock, previous: MarkdownBlock?, context: MarkdownBlockContext) {
        guard case .paragraph(let inlines) = block.content,
              let (image, link) = MarkdownBlockKind.blockImage(in: inlines) else { return }
        let style = environment.style.image
        let url = environment.imageURL(destination: image.source)
        let linkURL = link.flatMap { environment.url(destination: $0.destination) }
        let cachedSize = url.flatMap { environment.imageSize(url: $0) }
        let oldURL = state.withLock { state -> URL? in
            let old = state.url
            state = State(
                url: url,
                image: image,
                link: linkURL,
                lastKnownImageSize: old != url ? cachedSize : state.lastKnownImageSize
            )
            return old
        }
        imageNode.cornerRadius = style.cornerRadius
        if url != oldURL || imageNode.url == nil {
            if url != nil, cachedSize == nil {
                imageNode.backgroundColor = style.placeholderColor
            }
            imageNode.url = url
        }
        let description = image.alternative.plainText
        let label = description.isEmpty ? (image.title ?? "Image") : description
        let extraTrait: UIAccessibilityTraits = linkURL != nil ? .link : (environment.onImageTap != nil ? .button : [])
        let rawTraits = UIAccessibilityTraits.image.union(extraTrait).rawValue
        imageNode.performOnMainIfLoaded { [weak imageNode] in
            imageNode?.accessibilityLabel = label
            imageNode?.accessibilityTraits = UIAccessibilityTraits(rawValue: rawTraits)
        }
    }

    nonisolated override var needsOwnView: Bool {
        true
    }

    @MainActor private func imageDidLoad(size: CGSize, requestURL: URL) {
        imageNode.backgroundColor = nil
        guard size.width > 0, size.height > 0 else { return }
        let (stateURL, changed) = state.withLock { state -> (URL?, Bool) in
            let changed = state.lastKnownImageSize != size
            state.lastKnownImageSize = size
            return (state.url, changed)
        }
        if let stateURL {
            environment.set(imageSize: size, url: stateURL)
        }
        if requestURL != stateURL {
            environment.set(imageSize: size, url: requestURL)
        }
        guard changed else { return }
        blockLayoutDidChange()
    }

    @MainActor private func tapped() {
        let (image, url, link) = state.withLock { ($0.image, $0.url, $0.link) }
        if let link {
            environment.activate(url: link)
        } else if let image {
            environment.onImageTap?(image, url)
        }
    }

    nonisolated func displaySize(availableWidth width: CGFloat) -> CGSize {
        let (url, lastKnown) = state.withLock { ($0.url, $0.lastKnownImageSize) }
        let style = environment.style.image
        guard width.isFinite else { return CGSize(width: 0, height: style.placeholderHeight) }
        guard let size = lastKnown ?? url.flatMap({ environment.imageSize(url: $0) }), size.width > 0 else {
            return CGSize(width: width, height: style.placeholderHeight)
        }
        let shownWidth = style.scalesUpToFillWidth ? width : min(width, size.width)
        return CGSize(width: shownWidth, height: (shownWidth * size.height / size.width).rounded())
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        MarkdownFixedSizeLayout(child: imageNode, size: displaySize(availableWidth: sizeRange.max.width))
    }
}

private final class MarkdownFixedSizeLayout: MarkdownLayout {
    let core = LayoutContainerCore()
    let childSize: CGSize

    init(child: any LayoutElement, size: CGSize) {
        childSize = size
        children = [child]
    }

    func computeLayout(sizeRange: SizeRange, size: ElementSize, parentSize: CGSize) -> ComputedLayout {
        guard let child = children.first else { return ComputedLayout(
            element: self,
            size: sizeRange.clamp(size: childSize)
        ) }
        var sublayout = child.measure(sizeRange: SizeRange(min: childSize, max: childSize), parentSize: childSize)
        sublayout.position = .zero
        let clamped = sizeRange.clamp(size: CGSize(
            width: max(sublayout.size.width, sizeRange.min.width),
            height: sublayout.size.height
        ))
        return ComputedLayout(element: self, size: clamped, sublayouts: [sublayout])
    }
}

/// Display math block: centred typeset formula (horizontally scrollable) or LaTeX source fallback.
final class MarkdownMathBlockNode: MarkdownBlockNode {
    nonisolated let imageNode = ImageNode()
    nonisolated let sourceNode: MarkdownTextNode
    nonisolated let scrollNode: MarkdownHorizontalScrollNode
    nonisolated let content = Node()
    nonisolated private let showsImage = Mutex(false)

    nonisolated init(block: MarkdownBlock, environment: MarkdownEnvironment, context: MarkdownBlockContext) {
        sourceNode = MarkdownTextNode(environment: environment)
        scrollNode = MarkdownHorizontalScrollNode(content: content)
        super.init(block: block, kind: .math, environment: environment, context: context)
        content.managesSubnodes = true
        imageNode.isLayerBacked = true
        sourceNode.isLayerBacked = true
        imageNode.isAccessibilityElement = true
        imageNode.accessibilityTraits = .image
        content.layoutProvider = { [weak self] _, _ in
            let child: Node = self.map { $0.showsImage.withLock { $0 } ? $0.imageNode : $0.sourceNode } ?? Node()
            return InsetLayout(insets: .zero, child: child)
        }
    }

    nonisolated override func apply(block: MarkdownBlock, previous: MarkdownBlock?, context: MarkdownBlockContext) {
        guard case .mathBlock(let latex) = block.content else { return }
        let resolved = environment.resolvedStyle
        let style = resolved.style
        let source = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        var builder = MarkdownTextBuilder(environment: environment, resolved: resolved)
        var image: MarkdownMathImage?
        if environment.mathRenderer != nil {
            let color = builder.resolvedMathColor(format: InlineFormat(
                baseFont: resolved.body,
                color: style.body.color
            ))
            let key = MarkdownEnvironment.MathKey(
                latex: source, isDisplay: true,
                fontSize: (resolved.body.pointSize * style.math.displayScale).rounded(toPlaces: 2),
                color: color, scale: environment.displayScale
            )
            switch environment.math(key: key) {
            case .ready(let math): image = math
            case .missing:
                environment
                    .loadMath(keys: [key], owner: ObjectIdentifier(self)) { [weak self] in self?.resourceDidLoad() }
            case .failed: break
            }
        }
        if let image {
            imageNode.image = image.image
            if imageNode.style.preferredSize != image.image.size {
                imageNode.style.preferredSize = image.image.size
                imageNode.invalidateLayout()
            }
            imageNode.performOnMainIfLoaded { [weak imageNode] in imageNode?.accessibilityLabel = source }
        }
        builder.append(text: source, format: InlineFormat(baseFont: resolved.mathSource, color: style.math.sourceColor))
        sourceNode.set(text: builder.finish(paragraph: ParagraphOptions(alignment: .left)))
        showsImage.withLock { $0 = image != nil }
        content.invalidateLayout()
    }

    nonisolated override var containerNodes: [Node] {
        [scrollNode, content]
    }

    nonisolated override var needsOwnView: Bool {
        true
    }

    nonisolated override var backedChildren: [Node] {
        [scrollNode]
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        CenterLayout(centeringOptions: .x, sizingOptions: .minimumY, child: scrollNode)
    }

    nonisolated override var textSegments: [MarkdownTextSegment] {
        showsImage.withLock { $0 } ? [] : [MarkdownTextSegment(node: sourceNode, role: .content, separator: .none)]
    }
}
