import Foundation
import KimeCore
import KimeDisplay
import KimeLayout
import KimeMarkdown
import KimeNodes
import Synchronization
import UIKit

/// Shared style, handlers, resource caches, and per-document state for a Markdown document's blocks.
public final class MarkdownEnvironment: Sendable {
    public struct Traits: Sendable, Hashable {
        public var contentSizeCategory: TraitCollection.ContentSizeCategory
        public var userInterfaceStyle: TraitCollection.UserInterfaceStyle
        public var layoutDirection: TraitCollection.LayoutDirection
        public var displayScale: CGFloat

        public init(
            contentSizeCategory: TraitCollection.ContentSizeCategory = .unspecified,
            userInterfaceStyle: TraitCollection.UserInterfaceStyle = .unspecified,
            layoutDirection: TraitCollection.LayoutDirection = .unspecified,
            displayScale: CGFloat = 0
        ) {
            self.contentSizeCategory = contentSizeCategory
            self.userInterfaceStyle = userInterfaceStyle
            self.layoutDirection = layoutDirection
            self.displayScale = displayScale
        }

        public init(traitCollection: TraitCollection) {
            self.init(
                contentSizeCategory: traitCollection.preferredContentSizeCategory,
                userInterfaceStyle: traitCollection.userInterfaceStyle,
                layoutDirection: traitCollection.layoutDirection,
                displayScale: traitCollection.displayScale
            )
        }
    }

    enum Lookup<Value: Sendable>: Sendable { case ready(Value), failed, missing }

    struct Configuration: Sendable {
        var style: MarkdownStyle
        var traits = Traits()
        var highlighter: (any CodeHighlighter)?
        var mathRenderer: (any MarkdownMathRenderer)?
        var baseURL: URL?
        var imagePolicy: MarkdownImagePolicy
        var imageLoader: any ImageLoader
        var imageCache: (any ImageCache)?
        var imageRequestModifier: (@Sendable (inout ImageRequest) -> Void)?
        var onLinkTap: (@MainActor @Sendable (URL) -> Void)?
        var onImageTap: (@MainActor @Sendable (MarkdownImage, URL?) -> Void)?
        var onTaskToggle: (@MainActor @Sendable (MarkdownBlockID, Bool) -> Void)?
        var onCopyCode: (@MainActor @Sendable (String, String?) -> Void)?
        var blockNodeProvider: (@Sendable (MarkdownBlock) -> Node?)?
        var resolved: ResolvedMarkdownStyle?
    }

    struct SharedState: Sendable {
        struct Waiter: Sendable {
            var owner: ObjectIdentifier?
            var onLoad: @Sendable () -> Void
        }

        var openDetails: [MarkdownBlockID: Bool] = [:]
        var imageSizes: [URL: CGSize] = [:]
        var inlineImages: [URL: UIImage] = [:]
        var inlineImageFailures: Set<URL> = []
        var inlineImageWaiters: [URL: [Waiter]] = [:]
        var mathImages: [MathKey: MarkdownMathImage] = [:]
        var mathFailures: Set<MathKey> = []
        var mathWaiters: [MathKey: [Waiter]] = [:]
        var nextTaskID = 0
        var tasks: [Int: Task<Void, Never>] = [:]
        var completedTasks: Set<Int> = []
    }

    struct MathKey: Sendable, Hashable {
        var latex: String
        var isDisplay: Bool
        var fontSize: CGFloat
        var color: UIColor
        var scale: CGFloat
    }

    let configuration: Mutex<Configuration>
    let shared = Mutex(SharedState())
    let copiesToPasteboard = Atomic<Bool>(true)

    public init(
        style: MarkdownStyle = .default,
        highlighter: (any CodeHighlighter)? = BuiltInCodeHighlighter(),
        mathRenderer: (any MarkdownMathRenderer)? = nil,
        baseURL: URL? = nil,
        imagePolicy: MarkdownImagePolicy = .https,
        imageLoader: (any ImageLoader)? = nil,
        imageCache: (any ImageCache)? = nil
    ) {
        configuration = Mutex(Configuration(
            style: style,
            highlighter: highlighter,
            mathRenderer: mathRenderer,
            baseURL: baseURL,
            imagePolicy: imagePolicy,
            imageLoader: imageLoader ?? ImageLoading.loader,
            imageCache: imageLoader == nil && imageCache == nil ? ImageLoading.cache : imageCache
        ))
    }

    // MARK: Configuration

    private func read<V: Sendable>(_ keyPath: KeyPath<Configuration, V>) -> V {
        configuration.withLock { $0[keyPath: keyPath] }
    }

    private func write<V: Sendable>(
        _ keyPath: WritableKeyPath<Configuration, V>,
        _ value: V,
        clearsImageFailures: Bool = false
    ) {
        configuration.withLock { $0[keyPath: keyPath] = value }
        guard clearsImageFailures else { return }
        shared.withLock { $0.inlineImageFailures.removeAll() }
    }

    // swiftformat:sort:begin
    public var baseURL: URL? {
        get { read(\.baseURL) }
        set { write(\.baseURL, newValue) }
    }

    public var blockNodeProvider: (@Sendable (MarkdownBlock) -> Node?)? {
        get { read(\.blockNodeProvider) }
        set { write(\.blockNodeProvider, newValue) }
    }

    public var highlighter: (any CodeHighlighter)? {
        get { read(\.highlighter) }
        set { write(\.highlighter, newValue) }
    }

    public var imageCache: (any ImageCache)? {
        get { read(\.imageCache) }
        set { write(\.imageCache, newValue, clearsImageFailures: true) }
    }

    public var imageLoader: any ImageLoader {
        get { read(\.imageLoader) }
        set { write(\.imageLoader, newValue, clearsImageFailures: true) }
    }

    public var imagePolicy: MarkdownImagePolicy {
        get { read(\.imagePolicy) }
        set { write(\.imagePolicy, newValue) }
    }

    public var imageRequestModifier: (@Sendable (inout ImageRequest) -> Void)? {
        get { read(\.imageRequestModifier) }
        set { write(\.imageRequestModifier, newValue, clearsImageFailures: true) }
    }

    public var mathRenderer: (any MarkdownMathRenderer)? {
        get { read(\.mathRenderer) }
        set { write(\.mathRenderer, newValue) }
    }

    public var onCopyCode: (@MainActor @Sendable (String, String?) -> Void)? {
        get { read(\.onCopyCode) }
        set { write(\.onCopyCode, newValue) }
    }

    public var onImageTap: (@MainActor @Sendable (MarkdownImage, URL?) -> Void)? {
        get { read(\.onImageTap) }
        set { write(\.onImageTap, newValue) }
    }

    public var onLinkTap: (@MainActor @Sendable (URL) -> Void)? {
        get { read(\.onLinkTap) }
        set { write(\.onLinkTap, newValue) }
    }

    public var onTaskToggle: (@MainActor @Sendable (MarkdownBlockID, Bool) -> Void)? {
        get { read(\.onTaskToggle) }
        set { write(\.onTaskToggle, newValue) }
    }

    public var style: MarkdownStyle {
        get { read(\.style) }
        set {
            configuration.withLock {
                guard $0.style != newValue else { return }
                $0.style = newValue
                $0.resolved = nil
            }
        }
    }

    public var traits: Traits {
        get { read(\.traits) }
        set {
            configuration.withLock {
                guard $0.traits != newValue else { return }
                if $0.traits.contentSizeCategory != newValue.contentSizeCategory {
                    $0.resolved = nil
                }
                $0.traits = newValue
            }
        }
    }

    // swiftformat:sort:end

    func update(traits: Traits) -> Bool {
        let old = self.traits
        self.traits = traits
        return old.contentSizeCategory != traits.contentSizeCategory
            || old.userInterfaceStyle != traits.userInterfaceStyle
            || old.layoutDirection != traits.layoutDirection
    }

    var resolvedStyle: ResolvedMarkdownStyle {
        if let resolved = configuration.withLock({ $0.resolved }) {
            return resolved
        }
        let (style, traits) = configuration.withLock { ($0.style, $0.traits) }
        let resolved = ResolvedMarkdownStyle(style: style, traits: traits)
        configuration.withLock {
            guard $0.style == style, $0.traits.contentSizeCategory == traits.contentSizeCategory else { return }
            $0.resolved = resolved
        }
        return resolved
    }

    var isRightToLeft: Bool {
        switch traits.layoutDirection {
        case .rightToLeft: true
        case .leftToRight: false
        default: Self.applicationIsRightToLeft
        }
    }

    private static let applicationIsRightToLeft =
        Locale.Language(identifier: Bundle.main.preferredLocalizations.first ?? "en").characterDirection == .rightToLeft

    var displayScale: CGFloat {
        let scale = traits.displayScale
        return scale > 0 ? scale : ScreenScale.current
    }

    // MARK: Links & details

    func imageURL(destination: String) -> URL? {
        guard let resolved = url(destination: destination), imagePolicy.allows(url: resolved) else { return nil }
        return resolved
    }

    public func url(destination: String) -> URL? {
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let base = baseURL
        if let url = URL(string: trimmed, relativeTo: base) {
            return url.absoluteURL
        }
        let allowed = CharacterSet.urlFragmentAllowed.union(.urlPathAllowed).union(CharacterSet(charactersIn: "#?"))
        return trimmed.addingPercentEncoding(withAllowedCharacters: allowed)
            .flatMap { URL(string: $0, relativeTo: base)?.absoluteURL }
    }

    @MainActor func activate(url: URL) {
        if let handler = onLinkTap {
            handler(url)
        } else {
            Self.openURL(url)
        }
    }

    @MainActor @discardableResult public static func openURL(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), ["http", "https", "mailto"].contains(scheme) else { return false }
        UIApplication.shared.open(url)
        return true
    }

    public func isDetailsOpen(id: MarkdownBlockID) -> Bool? {
        shared.withLock { $0.openDetails[id] }
    }

    public func set(detailsOpen: Bool, id: MarkdownBlockID) {
        shared.withLock { $0.openDetails[id] = detailsOpen }
    }

    // MARK: Resources

    func math(key: MathKey) -> Lookup<MarkdownMathImage> {
        shared.withLock { state in
            if let image = state.mathImages[key] {
                return .ready(image)
            }
            return state.mathFailures.contains(key) ? .failed : .missing
        }
    }

    func inlineImage(url: URL) -> UIImage? {
        shared.withLock { $0.inlineImages[url] }
    }

    func imageSize(url: URL) -> CGSize? {
        shared.withLock { $0.imageSizes[url] }
    }

    func set(imageSize: CGSize, url: URL) {
        shared.withLock { $0.imageSizes[url] = imageSize }
    }

    func loadResources(_ text: MarkdownText, owner: ObjectIdentifier, onLoad: @escaping @Sendable () -> Void) {
        if !text.pendingMath.isEmpty {
            loadMath(keys: text.pendingMath, owner: owner, onLoad: onLoad)
        }
        for url in text.pendingImages {
            loadInlineImage(url: url, owner: owner, onLoad: onLoad)
        }
    }

    func loadMath(keys: [MathKey], owner: ObjectIdentifier? = nil, onLoad: @escaping @Sendable () -> Void) {
        guard let renderer = mathRenderer else { return }
        let waiter = SharedState.Waiter(owner: owner, onLoad: onLoad)
        for key in keys {
            loadResource(key, waiter: waiter, paths: (\.mathImages, \.mathFailures, \.mathWaiters)) {
                await renderer.image(
                    latex: key.latex, isDisplay: key.isDisplay, fontSize: key.fontSize, color: key.color,
                    scale: key.scale
                )
            }
        }
    }

    func loadInlineImage(url: URL, owner: ObjectIdentifier? = nil, onLoad: @escaping @Sendable () -> Void) {
        guard imagePolicy.allows(url: url) else { return }
        let (loader, cache, modifier) = configuration
            .withLock { ($0.imageLoader, $0.imageCache, $0.imageRequestModifier) }
        var request = ImageRequest(url: url, scale: displayScale, contentMode: .fit, priority: .visible)
        modifier?(&request)
        let finalRequest = request
        loadResource(
            url, waiter: SharedState.Waiter(owner: owner, onLoad: onLoad),
            paths: (\.inlineImages, \.inlineImageFailures, \.inlineImageWaiters)
        ) {
            if let cached = await cache?.cachedImage(request: finalRequest) {
                return cached.image
            }
            guard let response = try? await loader.loadImage(
                request: finalRequest, context: ImageLoadContext(request: finalRequest)
            ) else { return nil }
            if finalRequest.allowsCaching {
                cache?.store(response: response, request: finalRequest)
            }
            return response.image
        }
    }

    private func loadResource<K: Hashable & Sendable, V: Sendable>(
        _ key: K,
        waiter: SharedState.Waiter,
        paths: (
            values: WritableKeyPath<SharedState, [K: V]> & Sendable,
            failures: WritableKeyPath<SharedState, Set<K>> & Sendable,
            waiters: WritableKeyPath<SharedState, [K: [SharedState.Waiter]]> & Sendable
        ),
        fetch: @escaping @Sendable () async -> V?
    ) {
        let shouldStart = shared.withLock { state -> Bool in
            guard state[keyPath: paths.values][key] == nil, !state[keyPath: paths.failures].contains(key) else {
                return false
            }
            if var list = state[keyPath: paths.waiters][key] {
                if let owner = waiter.owner, let idx = list.firstIndex(where: { $0.owner == owner }) {
                    list[idx] = waiter
                } else {
                    list.append(waiter)
                }
                state[keyPath: paths.waiters][key] = list
                return false
            }
            state[keyPath: paths.waiters][key] = [waiter]
            return true
        }
        guard shouldStart else { return }
        run { [weak self] in
            let value = await fetch()
            guard let self else { return }
            let pending = shared.withLock { state -> [SharedState.Waiter] in
                if let value {
                    state[keyPath: paths.values][key] = value
                } else {
                    state[keyPath: paths.failures].insert(key)
                }
                return state[keyPath: paths.waiters].removeValue(forKey: key) ?? []
            }
            guard value != nil else { return }
            for waiter in pending {
                waiter.onLoad()
            }
        }
    }

    // MARK: Background work

    func run(_ operation: @escaping @Sendable () async -> Void) {
        let id = shared.withLock { state -> Int in
            state.nextTaskID += 1
            return state.nextTaskID
        }
        let task = Task.detached(priority: .userInitiated) { [weak self] in
            await operation()
            self?.shared.withLock {
                guard $0.tasks.removeValue(forKey: id) == nil else { return }
                $0.completedTasks.insert(id)
            }
        }
        shared.withLock {
            guard $0.completedTasks.remove(id) == nil else { return }
            $0.tasks[id] = task
        }
    }

    public func waitForPendingWork() async {
        while true {
            let tasks = shared.withLock { $0.tasks }
            guard !tasks.isEmpty else { return }
            for task in tasks.values {
                await task.value
            }
        }
    }
}
