import Foundation
import KimeDisplay
import KimeMarkdown
import KimeMarkdownUI
import KimeNodes
import SwiftUI
import Synchronization

/// Renders static or incrementally streaming Markdown inside SwiftUI using Kime's `MarkdownNode`.
///
/// When `isStreaming` is `true` and `markdown` grows by appending text, `KimeMarkdownView` slices
/// the appended UTF-8 suffix in O(1) and calls `MarkdownNode.append(markdown:)` so only changed
/// blocks are re-parsed, re-measured, and redrawn off the main thread. Links open through SwiftUI's
/// `openURL` environment action by default unless overridden with `.onLinkTap`.
public struct KimeMarkdownView: View {
    @Environment(\.openURL) private var openURL

    private let content: KimeMarkdownContent
    private var style: MarkdownStyle
    private var sizingPolicy: KimeSizing = .fillWidth
    private var hidesPlaceholdersEnabled = false
    private var baseURLValue: URL?
    private var highlighterOverride: (any CodeHighlighter)??
    private var mathRendererValue: (any MarkdownMathRenderer)?
    private var imagePolicyValue: MarkdownImagePolicy = .https
    private var imageLoaderValue: (any ImageLoader)?
    private var imageCacheValue: (any ImageCache)?
    private var imageRequestModifierValue: (@Sendable (inout ImageRequest) -> Void)?
    private var blockNodeProviderValue: (@Sendable (MarkdownBlock) -> Node?)?
    private var linkTapOverride: (@MainActor @Sendable (URL) -> Void)??
    private var imageTapHandler: (@MainActor @Sendable (MarkdownImage, URL?) -> Void)?
    private var copyCodeHandler: (@MainActor @Sendable (String, String?) -> Void)?
    private var taskToggleHandler: (@MainActor @Sendable (MarkdownBlockID, Bool) -> Void)?

    /// Creates a SwiftUI Markdown view from a Markdown string (static or streaming).
    public init(
        _ markdown: String,
        options: MarkdownOptions = .default,
        style: MarkdownStyle = .default,
        isStreaming: Bool = false
    ) {
        content = .text(markdown: markdown, options: options, isStreaming: isStreaming)
        self.style = style
    }

    /// Consume one sequence per identity. Change `id` to replace the stream.
    /// The previous task is cancelled on replacement or removal. Keep the producer stable across body updates.
    public init<Chunks: AsyncSequence & Sendable>(
        stream: Chunks,
        id: AnyHashable = 0,
        options: MarkdownOptions = .default,
        style: MarkdownStyle = .default,
        batchSize: Int = 1,
        onFailure: (@MainActor @Sendable (any Error) -> Void)? = nil
    ) where Chunks.Element == String {
        content = .stream(id, options) { node, generation in
            do {
                try await node.consume(stream, batchSize: batchSize, generation: generation)
            } catch is CancellationError {
                return
            } catch {
                if !Task.isCancelled { onFailure?(error) }
            }
        }
        self.style = style
    }

    /// Creates a SwiftUI Markdown view from a pre-parsed `MarkdownDocument`.
    public init(
        _ document: MarkdownDocument,
        style: MarkdownStyle = .default
    ) {
        content = .document(document)
        self.style = style
    }

    public var body: some View {
        KimeMarkdownRepresentable(
            content: content,
            style: style,
            sizing: sizingPolicy,
            hidesPlaceholders: hidesPlaceholdersEnabled,
            baseURL: baseURLValue,
            highlighterOverride: highlighterOverride,
            mathRenderer: mathRendererValue,
            imagePolicy: imagePolicyValue,
            imageLoader: imageLoaderValue,
            imageCache: imageCacheValue,
            imageRequestModifier: imageRequestModifierValue,
            blockNodeProvider: blockNodeProviderValue,
            linkTapOverride: linkTapOverride,
            openURL: openURL,
            onImageTap: imageTapHandler,
            onCopyCode: copyCodeHandler,
            onTaskToggle: taskToggleHandler
        )
    }

    /// Overrides the `MarkdownStyle` used for typography, colors, and spacing.
    public func markdownStyle(_ style: MarkdownStyle) -> Self {
        var copy = self
        copy.style = style
        return copy
    }

    /// Sets how SwiftUI proposals are mapped to `SizeRange` constraints. Defaults to `.fillWidth`.
    public func kimeSizing(_ sizing: KimeSizing) -> Self {
        var copy = self
        copy.sizingPolicy = sizing
        return copy
    }

    /// When enabled, blocks the first layout after entering a window until display completes.
    public func hidesPlaceholders(_ enabled: Bool = true) -> Self {
        var copy = self
        copy.hidesPlaceholdersEnabled = enabled
        return copy
    }

    /// Restricts inline and block images. Use `.disabled` for untrusted Markdown.
    public func imagePolicy(_ policy: MarkdownImagePolicy) -> Self {
        var copy = self
        copy.imagePolicyValue = policy
        return copy
    }

    /// Sets the base URL used to resolve relative links and image URLs.
    public func baseURL(_ url: URL?) -> Self {
        var copy = self
        copy.baseURLValue = url
        return copy
    }

    /// Sets a custom syntax highlighter for fenced code blocks, or `nil` to disable highlighting.
    public func highlighter(_ code: (any CodeHighlighter)?) -> Self {
        var copy = self
        copy.highlighterOverride = .some(code)
        return copy
    }

    /// Sets a custom math renderer for inline and block math expressions.
    public func mathRenderer(_ renderer: (any MarkdownMathRenderer)?) -> Self {
        var copy = self
        copy.mathRendererValue = renderer
        return copy
    }

    /// Sets the image loader used for Markdown image blocks.
    public func imageLoader(_ loader: any ImageLoader) -> Self {
        var copy = self
        copy.imageLoaderValue = loader
        return copy
    }

    /// Sets the image cache used for Markdown image blocks.
    public func imageCache(_ cache: (any ImageCache)?) -> Self {
        var copy = self
        copy.imageCacheValue = cache
        return copy
    }

    /// Customizes image requests before loading.
    public func imageRequestModifier(_ modifier: (@Sendable (inout ImageRequest) -> Void)?) -> Self {
        var copy = self
        copy.imageRequestModifierValue = modifier
        return copy
    }

    /// Supplies custom nodes for specific Markdown blocks.
    public func blockNodeProvider(_ provider: (@Sendable (MarkdownBlock) -> Node?)?) -> Self {
        var copy = self
        copy.blockNodeProviderValue = provider
        return copy
    }

    /// Handles taps on Markdown links (overrides the default `@Environment(\.openURL)` behavior; pass `nil` to
    /// disable).
    public func onLinkTap(_ action: (@MainActor @Sendable (URL) -> Void)?) -> Self {
        var copy = self
        copy.linkTapOverride = .some(action)
        return copy
    }

    /// Handles taps on Markdown images.
    public func onImageTap(_ action: (@MainActor @Sendable (MarkdownImage, URL?) -> Void)?) -> Self {
        var copy = self
        copy.imageTapHandler = action
        return copy
    }

    /// Handles taps on code-block copy buttons.
    public func onCopyCode(_ action: (@MainActor @Sendable (String, String?) -> Void)?) -> Self {
        var copy = self
        copy.copyCodeHandler = action
        return copy
    }

    /// Handles task-list checkbox toggles.
    public func onTaskToggle(_ action: (@MainActor @Sendable (MarkdownBlockID, Bool) -> Void)?) -> Self {
        var copy = self
        copy.taskToggleHandler = action
        return copy
    }
}

private enum KimeMarkdownContent {
    case stream(AnyHashable, MarkdownOptions, @MainActor (MarkdownNode, Int?) async -> Void)
    case text(markdown: String, options: MarkdownOptions, isStreaming: Bool)
    case document(MarkdownDocument)
}

/// Thread-safe holder for the latest `blockNodeProvider` closure without triggering full rebuilds.
private final class MarkdownBlockProviderBox: Sendable {
    typealias Provider = @Sendable (MarkdownBlock) -> Node?

    private let storage = Mutex<Provider?>(nil)

    func set(_ provider: Provider?) {
        storage.withLock { $0 = provider }
    }

    func callAsFunction(_ block: MarkdownBlock) -> Node? {
        storage.withLock { $0 }?(block)
    }
}

/// Thread-safe holder for the latest `imageRequestModifier` closure without clearing image failure caches.
private final class MarkdownImageRequestModifierBox: Sendable {
    typealias Modifier = @Sendable (inout ImageRequest) -> Void

    private let storage = Mutex<Modifier?>(nil)

    func set(_ modifier: Modifier?) {
        storage.withLock { $0 = modifier }
    }

    func callAsFunction(_ request: inout ImageRequest) {
        storage.withLock { $0 }?(&request)
    }
}

private struct ServiceIdentity: Equatable {
    let typeID: ObjectIdentifier
    let objectID: ObjectIdentifier?

    init?(_ service: Any?) {
        guard let service else { return nil }
        typeID = ObjectIdentifier(type(of: service))
        objectID = (service as AnyObject?).map(ObjectIdentifier.init)
    }
}

/// Bridges `KimeMarkdownView` to `KimeHostView<MarkdownNode>` with incremental stream diffing.
private struct KimeMarkdownRepresentable: UIViewRepresentable {
    @MainActor final class Coordinator {
        let blockProviderBox = MarkdownBlockProviderBox()
        let imageRequestModifierBox = MarkdownImageRequestModifierBox()
        var openURL: OpenURLAction?
        var linkTapOverride: (@MainActor @Sendable (URL) -> Void)??
        var onImageTap: (@MainActor @Sendable (MarkdownImage, URL?) -> Void)?
        var onCopyCode: (@MainActor @Sendable (String, String?) -> Void)?
        var onTaskToggle: (@MainActor @Sendable (MarkdownBlockID, Bool) -> Void)?

        var lastStyle: MarkdownStyle?
        var lastBaseURL: URL?
        var streamTask: Task<Void, Never>?
        var streamID: AnyHashable?
        var lastMarkdown: String?
        var lastOptions: MarkdownOptions?
        var lastDocument: MarkdownDocument?
        var wasStreaming = false
        var hasAppliedInitialContent = false

        var hasConfiguredHighlighter = false
        var lastHighlighter: ServiceIdentity?
        var lastMathRenderer: ServiceIdentity?
        var lastImageLoader: ServiceIdentity?
        var lastImageCache: ServiceIdentity?
        var hasConfiguredImageCache = false
        var hasAttachedBlockProvider = false
        var hasAttachedImageRequestModifier = false
        var hasAttachedLinkTap = false
        var hasAttachedImageTap = false
        var hasAttachedCopyCode = false
        var hasAttachedTaskToggle = false

        func applyEnvironment(from view: KimeMarkdownRepresentable, to node: MarkdownNode) {
            node.imagePolicy = view.imagePolicy
            if lastStyle != view.style {
                lastStyle = view.style
                if node.markdownStyle != view.style {
                    node.markdownStyle = view.style
                }
            }
            if lastBaseURL != view.baseURL {
                lastBaseURL = view.baseURL
                if node.baseURL != view.baseURL {
                    node.baseURL = view.baseURL
                }
            }
            syncHighlighter(view.highlighterOverride, to: node)
            syncMathRenderer(view.mathRenderer, to: node)
            syncImageLoader(view.imageLoader, to: node)
            syncImageCache(view.imageCache, to: node)

            imageRequestModifierBox.set(view.imageRequestModifier)
            let wantsRequestModifier = view.imageRequestModifier != nil
            if wantsRequestModifier != hasAttachedImageRequestModifier {
                hasAttachedImageRequestModifier = wantsRequestModifier
                if wantsRequestModifier {
                    let box = imageRequestModifierBox
                    node.imageRequestModifier = { request in
                        box(&request)
                    }
                } else {
                    node.imageRequestModifier = nil
                }
            }

            blockProviderBox.set(view.blockNodeProvider)
            let wantsCustomBlocks = view.blockNodeProvider != nil
            if wantsCustomBlocks != hasAttachedBlockProvider {
                hasAttachedBlockProvider = wantsCustomBlocks
                if wantsCustomBlocks {
                    let box = blockProviderBox
                    node.blockNodeProvider = { block in
                        box(block)
                    }
                } else {
                    node.blockNodeProvider = nil
                }
            }

            openURL = view.openURL
            linkTapOverride = view.linkTapOverride
            let wantsLinkTap: Bool = switch view.linkTapOverride {
            case .none:
                true
            case .some(let handler):
                handler != nil
            }
            if wantsLinkTap != hasAttachedLinkTap {
                hasAttachedLinkTap = wantsLinkTap
                if wantsLinkTap {
                    node.onLinkTap = { [weak self] url in
                        guard let self else { return }
                        switch linkTapOverride {
                        case .some(let handler):
                            handler?(url)
                        case .none:
                            guard let scheme = url.scheme?.lowercased(),
                                  ["http", "https", "mailto"].contains(scheme) else { return }
                            openURL?(url)
                        }
                    }
                } else {
                    node.onLinkTap = nil
                }
            }

            onImageTap = view.onImageTap
            let wantsImageTap = view.onImageTap != nil
            if wantsImageTap != hasAttachedImageTap {
                hasAttachedImageTap = wantsImageTap
                if wantsImageTap {
                    node.onImageTap = { [weak self] image, url in
                        self?.onImageTap?(image, url)
                    }
                } else {
                    node.onImageTap = nil
                }
            }

            onCopyCode = view.onCopyCode
            let wantsCopyCode = view.onCopyCode != nil
            if wantsCopyCode != hasAttachedCopyCode {
                hasAttachedCopyCode = wantsCopyCode
                if wantsCopyCode {
                    node.onCopyCode = { [weak self] code, language in
                        self?.onCopyCode?(code, language)
                    }
                } else {
                    node.onCopyCode = nil
                }
            }

            onTaskToggle = view.onTaskToggle
            let wantsTaskToggle = view.onTaskToggle != nil
            if wantsTaskToggle != hasAttachedTaskToggle {
                hasAttachedTaskToggle = wantsTaskToggle
                if wantsTaskToggle {
                    node.onTaskToggle = { [weak self] blockID, isChecked in
                        self?.onTaskToggle?(blockID, isChecked)
                    }
                } else {
                    node.onTaskToggle = nil
                }
            }
        }

        func apply(content: KimeMarkdownContent, to node: MarkdownNode) {
            if case .stream(let id, let options, let consume) = content {
                guard streamID != id || options != lastOptions else { return }
                streamTask?.cancel()
                streamID = id
                lastOptions = options
                node.options = options
                lastMarkdown = nil
                lastDocument = nil
                hasAppliedInitialContent = false
                wasStreaming = false
                let generation = node.beginStream()
                streamTask = Task { await consume(node, generation) }
                return
            }
            streamTask?.cancel()
            streamTask = nil
            streamID = nil
            switch content {
            case .stream: return

            case .text(let markdown, let options, let isStreaming):
                if lastOptions != options {
                    node.options = options
                }

                if !hasAppliedInitialContent || lastOptions != options || lastDocument != nil {
                    lastDocument = nil
                    lastOptions = options
                    hasAppliedInitialContent = true
                    if isStreaming {
                        node.set(markdown: "")
                        if !markdown.isEmpty {
                            node.append(markdown: markdown)
                        }
                    } else {
                        node.set(markdown: markdown)
                    }
                    lastMarkdown = markdown
                    wasStreaming = isStreaming
                    return
                }

                if let previous = lastMarkdown {
                    if markdown == previous {
                        if wasStreaming, !isStreaming {
                            node.finishStreaming()
                            wasStreaming = false
                        }
                        return
                    }

                    if isStreaming, let delta = streamingSuffix(of: markdown, after: previous) {
                        if !delta.isEmpty {
                            node.append(markdown: delta)
                        }
                        lastMarkdown = markdown
                        wasStreaming = true
                        return
                    }

                    if wasStreaming, !isStreaming, let delta = streamingSuffix(of: markdown, after: previous) {
                        if !delta.isEmpty {
                            node.append(markdown: delta)
                        }
                        node.finishStreaming()
                        lastMarkdown = markdown
                        wasStreaming = false
                        return
                    }
                }

                if isStreaming {
                    node.set(markdown: "")
                    if !markdown.isEmpty {
                        node.append(markdown: markdown)
                    }
                } else {
                    node.set(markdown: markdown)
                }
                lastMarkdown = markdown
                wasStreaming = isStreaming

            case .document(let document):
                lastMarkdown = nil
                lastOptions = nil
                wasStreaming = false
                if !hasAppliedInitialContent || lastDocument != document {
                    hasAppliedInitialContent = true
                    lastDocument = document
                    node.document = document
                }
            }
        }

        private func syncHighlighter(_ override: (any CodeHighlighter)??, to node: MarkdownNode) {
            guard let override else { return }
            let next = ServiceIdentity(override)
            guard !hasConfiguredHighlighter || next != lastHighlighter else { return }
            hasConfiguredHighlighter = true
            lastHighlighter = next
            node.highlighter = override
        }

        private func syncMathRenderer(_ renderer: (any MarkdownMathRenderer)?, to node: MarkdownNode) {
            let next = ServiceIdentity(renderer)
            guard next != lastMathRenderer else { return }
            lastMathRenderer = next
            node.mathRenderer = renderer
        }

        private func syncImageLoader(_ loader: (any ImageLoader)?, to node: MarkdownNode) {
            guard let loader else { return }
            let next = ServiceIdentity(loader)
            guard next != lastImageLoader else { return }
            lastImageLoader = next
            node.imageLoader = loader
        }

        private func syncImageCache(_ cache: (any ImageCache)?, to node: MarkdownNode) {
            let next = ServiceIdentity(cache)
            guard hasConfiguredImageCache ? (next != lastImageCache) : (cache != nil) else { return }
            hasConfiguredImageCache = true
            lastImageCache = next
            node.imageCache = cache
        }

        private func streamingSuffix(of markdown: String, after previous: String) -> String? {
            let previousUTF8 = previous.utf8
            let markdownUTF8 = markdown.utf8
            guard markdownUTF8.count >= previousUTF8.count,
                  markdownUTF8.starts(with: previousUTF8) else { return nil }
            let splitIndex = markdownUTF8.index(markdownUTF8.startIndex, offsetBy: previousUTF8.count)
            return String(markdown[splitIndex...])
        }
    }

    let content: KimeMarkdownContent
    let style: MarkdownStyle
    let sizing: KimeSizing
    let hidesPlaceholders: Bool
    let baseURL: URL?
    let highlighterOverride: (any CodeHighlighter)??
    let mathRenderer: (any MarkdownMathRenderer)?
    let imagePolicy: MarkdownImagePolicy
    let imageLoader: (any ImageLoader)?
    let imageCache: (any ImageCache)?
    let imageRequestModifier: (@Sendable (inout ImageRequest) -> Void)?
    let blockNodeProvider: (@Sendable (MarkdownBlock) -> Node?)?
    let linkTapOverride: (@MainActor @Sendable (URL) -> Void)??
    let openURL: OpenURLAction
    let onImageTap: (@MainActor @Sendable (MarkdownImage, URL?) -> Void)?
    let onCopyCode: (@MainActor @Sendable (String, String?) -> Void)?
    let onTaskToggle: (@MainActor @Sendable (MarkdownBlockID, Bool) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> KimeHostView<MarkdownNode> {
        let node = MarkdownNode(style: style)
        context.coordinator.lastStyle = style
        let hostView = KimeHostView(node: node, sizing: sizing)
        hostView.hidesPlaceholders = hidesPlaceholders
        context.coordinator.applyEnvironment(from: self, to: node)
        context.coordinator.apply(content: content, to: node)
        return hostView
    }

    func updateUIView(_ uiView: KimeHostView<MarkdownNode>, context: Context) {
        uiView.update(sizing: sizing)
        if uiView.hidesPlaceholders != hidesPlaceholders {
            uiView.hidesPlaceholders = hidesPlaceholders
        }
        uiView.performSwiftUIUpdate {
            context.coordinator.applyEnvironment(from: self, to: uiView.hostedNode)
            context.coordinator.apply(content: content, to: uiView.hostedNode)
        }
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: KimeHostView<MarkdownNode>,
        context: Context
    ) -> CGSize? {
        uiView.measure(proposal: proposal)
    }

    static func dismantleUIView(_ uiView: KimeHostView<MarkdownNode>, coordinator: Coordinator) {
        coordinator.streamTask?.cancel()
        uiView.detachNode()
    }
}
