import Foundation
import KimeCore
import KimeDisplay
import Synchronization
import UIKit

/// An image node that loads its image from a URL through an `ImageCache` and an `ImageLoader` when it enters
/// the preload range.
open class AsyncImageNode: ImageNode, AsyncImageLoadingNode {
    /// Lifecycle and loading events emitted by `AsyncImageNode` on the main actor.
    public enum Event: Sendable, Hashable {
        case didStartFetching
        case willLoadFromCache
        case didLoadFromCache
        case didFailToLoadFromCache
        case willLoadFromNetwork
        case willStartDisplayAsynchronously
        case didFinishDecoding
    }

    // MARK: - Stored state

    struct State: Sendable {
        var load = ImageLoadNodeState()
        var onImageLoad: (@MainActor @Sendable (UIImage, ImageLoadInfo) -> Void)?
        var onAnimatedImageLoad: (@MainActor @Sendable (any AnimatedImage, ImageLoadInfo) -> Void)?
        var onFailure: (@MainActor @Sendable (any Error) -> Void)?
        var onEvent: (@MainActor @Sendable (Event) -> Void)?
        var url: URL?
        var defaultImage: UIImage?
        var cacheSentinel = 0
        var currentRequest: ImageRequest?
        var currentImageQuality: CGFloat = 0
        var renderedImageQuality: CGFloat = 0
        var downloadProgress: CGFloat = 0
        var imageLoaded = false
        var imageWasSetExternally = false
        var cachesImage = true
        var isUpgradeLoad = false
        var loadContinuations: [UUID: CheckedContinuation<UIImage, any Error>] = [:]
        var cancelledLoadIDs: Set<UUID> = []
    }

    nonisolated let networkStorage = Mutex(State())
    nonisolated public let cache: (any ImageCache)?
    nonisolated public let loader: any ImageLoader

    // MARK: - Initialisation

    nonisolated public init(cache: (any ImageCache)?, loader: any ImageLoader) {
        self.cache = cache
        self.loader = loader
        super.init()
        shouldBypassEnsureDisplay = true
    }

    nonisolated public convenience override init() {
        self.init(cache: ImageLoading.cache, loader: ImageLoading.loader)
    }

    deinit {
        cancelActiveLoadOnDeinit()
    }

    nonisolated func withLoadState<R: Sendable>(_ body: (inout ImageLoadNodeState) -> R) -> R {
        networkStorage.withLock { body(&$0.load) }
    }

    // MARK: - Handlers

    nonisolated public var onImageLoad: (@MainActor @Sendable (UIImage, ImageLoadInfo) -> Void)? {
        get { networkStorage.withLock { $0.onImageLoad } }
        set { networkStorage.withLock { $0.onImageLoad = newValue } }
    }

    nonisolated public var onAnimatedImageLoad: (@MainActor @Sendable (any AnimatedImage, ImageLoadInfo) -> Void)? {
        get { networkStorage.withLock { $0.onAnimatedImageLoad } }
        set { networkStorage.withLock { $0.onAnimatedImageLoad = newValue } }
    }

    nonisolated public var onFailure: (@MainActor @Sendable (any Error) -> Void)? {
        get { networkStorage.withLock { $0.onFailure } }
        set { networkStorage.withLock { $0.onFailure = newValue } }
    }

    nonisolated public var onEvent: (@MainActor @Sendable (Event) -> Void)? {
        get { networkStorage.withLock { $0.onEvent } }
        set { networkStorage.withLock { $0.onEvent = newValue } }
    }

    // MARK: - Configuration

    nonisolated open override var image: UIImage? {
        get { super.image }
        set {
            let imageWasSetExternally = newValue != nil
            let shouldCancelAndClear = networkStorage.withLock { state -> Bool in
                let shouldCancel = imageWasSetExternally && imageWasSetExternally != state.imageWasSetExternally
                state.imageWasSetExternally = imageWasSetExternally
                if shouldCancel {
                    assert(
                        state.url == nil,
                        "Directly setting an image on an AsyncImageNode causes it to behave like an ImageNode instead of an AsyncImageNode. If this is what you want, set the URL to nil first."
                    )
                    state.url = nil
                }
                if imageWasSetExternally {
                    state.currentImageQuality = 1
                    state.downloadProgress = 1
                }
                return shouldCancel
            }
            if shouldCancelAndClear {
                cancelDownloadAndClearImage(withResumePossibility: false)
            }
            setImageInternal(newValue)
        }
    }

    nonisolated public var defaultImage: UIImage? {
        get { networkStorage.withLock { $0.defaultImage } }
        set { setDefaultImageInternal(newValue) }
    }

    nonisolated public var url: URL? {
        get { networkStorage.withLock { $0.url } }
        set { set(url: newValue, resetToDefault: true) }
    }

    nonisolated public func set(url: URL?, resetToDefault: Bool) {
        let changed = networkStorage.withLock { state -> Bool in
            guard state.url != url else { return false }
            assert(
                !state.imageWasSetExternally,
                "Setting a URL on an AsyncImageNode after setting an image changes its behavior from an ImageNode to an AsyncImageNode. If this is what you want, set the image to nil first."
            )
            state.imageWasSetExternally = false
            return true
        }
        guard changed else { return }

        cancelImageDownload(withResumePossibility: false)

        let defaultImage = networkStorage.withLock { state -> UIImage?? in
            state.downloadProgress = 0
            state.imageLoaded = false
            state.load.loadedRequest = nil
            state.url = url
            let hadURL = url == nil
            guard resetToDefault || hadURL else { return .none }
            state.currentImageQuality = hadURL ? 0 : 1
            return .some(state.defaultImage)
        }
        if case .some(let defaultImage) = defaultImage {
            setImageInternal(defaultImage)
            setAnimatedImageInternal(nil)
        }
        MainThread.perform { self.setNeedsPreload() }
    }

    nonisolated public var cachesImage: Bool {
        get { networkStorage.withLock { $0.cachesImage } }
        set { networkStorage.withLock { $0.cachesImage = newValue } }
    }

    nonisolated public var rendersProgressiveImages: Bool {
        get { withLoadState { $0.rendersProgressiveImages } }
        set { setRendersProgressiveImages(newValue) }
    }

    nonisolated public var requestModifier: (@Sendable (inout ImageRequest) -> Void)? {
        get { withLoadState { $0.requestModifier } }
        set { withLoadState { $0.requestModifier = newValue } }
    }

    nonisolated public var retryPolicy: ImageRetryPolicy {
        get { withLoadState { $0.retryPolicy } }
        set { withLoadState { $0.retryPolicy = newValue } }
    }

    nonisolated public var currentImageQuality: CGFloat {
        networkStorage.withLock { $0.currentImageQuality }
    }

    nonisolated public var renderedImageQuality: CGFloat {
        networkStorage.withLock { $0.renderedImageQuality }
    }

    nonisolated public var downloadProgress: CGFloat {
        networkStorage.withLock { $0.downloadProgress }
    }

    nonisolated public var currentRequest: ImageRequest? {
        networkStorage.withLock { $0.url }.map { makeRequest(for: $0) }
    }

    nonisolated public var loadedRequest: ImageRequest? {
        withLoadState { $0.loadedRequest }
    }

    // MARK: - Async API

    nonisolated public func loadImage(url: URL) async throws -> UIImage {
        set(url: url, resetToDefault: true)
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UIImage, any Error>) in
                enum Registration { case cancelled, loaded(UIImage), registered, urlChanged }
                let image = super.image
                let registration = networkStorage.withLock { state -> Registration in
                    if state.cancelledLoadIDs.remove(id) != nil {
                        return .cancelled
                    }
                    guard state.url == url else { return .urlChanged }
                    if state.imageLoaded, let image {
                        return .loaded(image)
                    }
                    state.loadContinuations[id] = continuation
                    return .registered
                }
                switch registration {
                case .cancelled, .urlChanged: continuation.resume(throwing: CancellationError())
                case .loaded(let image): continuation.resume(returning: image)
                case .registered: lazilyLoadImageIfNecessary()
                }
            }
        } onCancel: {
            let (continuation, shouldCancelLoad) = networkStorage.withLock { state -> (
                CheckedContinuation<UIImage, any Error>?,
                Bool
            ) in
                guard let continuation = state.loadContinuations.removeValue(forKey: id) else {
                    state.cancelledLoadIDs.insert(id)
                    return (nil, false)
                }
                return (continuation, state.loadContinuations.isEmpty && state.url == url)
            }
            continuation?.resume(throwing: CancellationError())
            if shouldCancelLoad, !interfaceState.contains(.preload) {
                cancelImageDownload(withResumePossibility: false)
            }
        }
    }

    // MARK: - Overrides

    nonisolated open override var placeholderShouldPersist: Bool {
        image == nil && animatedImage == nil && networkStorage.withLock { $0.url != nil }
    }

    @MainActor open override func displayWillStart(asynchronously: Bool) {
        super.displayWillStart(asynchronously: asynchronously)
        onEvent?(.willStartDisplayAsynchronously)

        if !asynchronously, let cache {
            let candidate = networkStorage.withLock { state -> (URL, Int)? in
                guard !state.imageLoaded, state.load.currentHandle == nil, let url = state.url else { return nil }
                return (url, state.cacheSentinel)
            }
            if let (url, sentinel) = candidate {
                let request = makeRequest(for: url)
                if let response = cache.memoryCachedImage(request: request), response.image != nil {
                    applySynchronousCacheHit(response, request: request, url: url, sentinel: sentinel)
                }
            }
        }
        if image == nil {
            updateLoadPriorityIfNeeded()
        }
    }

    @MainActor open override func didEnterVisible() {
        super.didEnterVisible()
        updateVisibilityForImageLoad()
    }

    @MainActor open override func didExitVisible() {
        super.didExitVisible()
        updateVisibilityForImageLoad()
    }

    @MainActor open override func didExitDisplay() {
        super.didExitDisplay()
        updateLoadPriorityIfNeeded()
    }

    @MainActor open override func didEnterPreload() {
        super.didEnterPreload()
        lazilyLoadImageIfNecessary()
    }

    @MainActor open override func didExitPreload() {
        super.didExitPreload()
        guard !networkStorage.withLock({ $0.imageWasSetExternally }) else { return }
        cancelDownloadAndClearImage(withResumePossibility: true)
    }

    @MainActor open override func displayDidFinish() {
        super.displayDidFinish()
        let hasContents = contents != nil
        let handler = networkStorage.withLock { state -> (@MainActor @Sendable (Event) -> Void)? in
            guard hasContents else { return nil }
            state.renderedImageQuality = state.currentImageQuality
            return state.onEvent
        }
        handler?(.didFinishDecoding)
    }

    @MainActor open override func layout() {
        super.layout()
        loadLargerImageIfNeeded(for: bounds.size)
    }

    // MARK: - Requests & internal

    nonisolated func makeRequest(for url: URL, size: CGSize? = nil) -> ImageRequest {
        let (cachesImage, modifier) = networkStorage.withLock { ($0.cachesImage, $0.load.requestModifier) }
        var request = baseRequest(for: url, size: size)
        request.allowsCaching = cachesImage
        modifier?(&request)
        return request
    }

    nonisolated override func applyCoverImage(_ coverImage: UIImage?) {
        setDefaultImageInternal(coverImage)
    }

    nonisolated func setDefaultImageInternal(_ defaultImage: UIImage?) {
        let imageToSet = networkStorage.withLock { state -> UIImage?? in
            guard state.defaultImage !== defaultImage else { return .none }
            state.defaultImage = defaultImage
            guard !state.imageLoaded else { return .none }
            state.currentImageQuality = state.url == nil ? 0 : 1
            return .some(defaultImage)
        }
        if case .some(let image) = imageToSet {
            setImageInternal(image)
        }
    }

    nonisolated func lazilyLoadImageIfNecessary() {
        guard let url = networkStorage.withLock({ state -> URL? in
            guard !state.imageLoaded, state.load.loadTask == nil, state.load.currentHandle == nil else { return nil }
            return state.url
        }) else { return }
        startLoad(makeRequest(for: url), for: url, isUpgrade: false)
    }

    nonisolated func loadLargerImageIfNeeded(for size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let candidate = networkStorage.withLock { state -> (URL, CGSize)? in
            guard state.imageLoaded, !state.imageWasSetExternally, state.load.loadTask == nil, let url = state.url,
                  let loadedPixels = state.load.loadedRequest?.targetPixelSize else { return nil }
            return (url, loadedPixels)
        }
        guard let (url, loadedPixels) = candidate else { return }
        let scale = contentsScale > 0 ? contentsScale : ScreenScale.current
        guard ImageRequest.bucket(pixels: size.width * scale) > loadedPixels.width
            || ImageRequest.bucket(pixels: size.height * scale) > loadedPixels.height else { return }
        let request = makeRequest(for: url, size: size)
        guard let pixels = request.targetPixelSize,
              pixels.width > loadedPixels.width || pixels.height > loadedPixels.height else { return }
        startLoad(request, for: url, isUpgrade: true)
    }

    nonisolated private func startLoad(_ request: ImageRequest, for url: URL, isUpgrade: Bool) {
        let weakNode = WeakReference(self)
        let cache = cache
        let loader = loader
        networkStorage.withLock { state in
            guard state.url == url, state.load.loadTask == nil, state.load.currentHandle == nil,
                  state.imageLoaded == isUpgrade else { return }
            state.cacheSentinel += 1
            state.isUpgradeLoad = isUpgrade
            state.currentRequest = request
            let sentinel = state.cacheSentinel
            state.load.loadTask = Task {
                await Self.performLoad(
                    weakNode,
                    request: request,
                    url: url,
                    sentinel: sentinel,
                    cache: cache,
                    loader: loader
                )
            }
        }
    }

    nonisolated func cancelImageDownload(withResumePossibility storeResume: Bool) {
        let (task, handle, continuations) = networkStorage.withLock { state in
            let task = state.load.loadTask
            let handle = state.load.currentHandle
            let continuations = Array(state.loadContinuations.values)
            state.load.loadTask = nil
            state.load.currentHandle = nil
            state.currentRequest = nil
            state.isUpgradeLoad = false
            state.loadContinuations = [:]
            if task != nil || handle != nil {
                state.cacheSentinel += 1
            }
            return (task, handle, continuations)
        }
        if let handle {
            handle.wantsPreviews = false
            handle.cancel(keepingResumeData: storeResume)
        }
        task?.cancel()
        for continuation in continuations {
            continuation.resume(throwing: CancellationError())
        }
    }

    nonisolated func cancelDownloadAndClearImage(withResumePossibility storeResume: Bool) {
        cancelImageDownload(withResumePossibility: storeResume)
        setAnimatedImageInternal(nil)
        let (defaultImage, url, loadedRequest) = networkStorage.withLock { state -> (UIImage?, URL?, ImageRequest?) in
            state.currentImageQuality = 0
            state.downloadProgress = 0
            state.imageLoaded = false
            defer { state.load.loadedRequest = nil }
            return (state.defaultImage, state.url, state.load.loadedRequest)
        }
        setImageInternal(defaultImage)
        if let cache, let url {
            cache.clearFetchedImage(request: loadedRequest ?? makeRequest(for: url))
        }
    }

    // MARK: - Loading

    nonisolated private func register(_ handle: ImageLoadHandle, sentinel: Int) -> Bool {
        let isCurrent = networkStorage.withLock { state -> Bool in
            guard state.cacheSentinel == sentinel else { return false }
            state.load.currentHandle = handle
            return true
        }
        guard isCurrent else { return false }
        updateVisibilityForImageLoad()
        return true
    }

    nonisolated private func handle(_ event: ImageLoadEvent, sentinel: Int) {
        switch event {
        case .progress(let progress):
            networkStorage.withLock { state in
                guard state.cacheSentinel == sentinel else { return }
                state.downloadProgress = progress
            }
        case .preview(let preview, let progress):
            let isCurrent = networkStorage.withLock { state -> Bool in
                guard state.cacheSentinel == sentinel, !state.isUpgradeLoad else { return false }
                state.downloadProgress = progress
                state.currentImageQuality = progress
                return true
            }
            if isCurrent {
                setImageInternal(preview)
            }
        }
    }

    nonisolated private func isCurrentLoad(_ sentinel: Int) -> Bool {
        networkStorage.withLock { $0.cacheSentinel == sentinel }
    }

    nonisolated private static func emitEvent(
        _ weakNode: WeakReference<AsyncImageNode>,
        _ event: Event
    ) async {
        await ImageLoadRunner.notifyHandler(
            weakNode,
            hasHandler: { $0.onEvent != nil },
            body: { node in node.onEvent?(event) }
        )
    }

    @MainActor private func applySynchronousCacheHit(
        _ response: ImageResponse,
        request: ImageRequest,
        url: URL,
        sentinel: Int
    ) {
        let applied = networkStorage.withLock { state -> (
            Task<Void, Never>?,
            [CheckedContinuation<UIImage, any Error>]
        )? in
            guard state.url == url, !state.imageLoaded, state.cacheSentinel == sentinel,
                  state.load.currentHandle == nil else { return nil }
            state.currentImageQuality = 1
            state.downloadProgress = 1
            state.imageLoaded = true
            state.load.loadedRequest = request
            let task = state.load.loadTask
            state.load.loadTask = nil
            state.currentRequest = nil
            state.cacheSentinel += 1
            let continuations = Array(state.loadContinuations.values)
            state.loadContinuations = [:]
            return (task, continuations)
        }
        guard let (task, continuations) = applied else { return }
        task?.cancel()
        apply(response.content)
        if let image = response.image {
            for continuation in continuations {
                continuation.resume(returning: image)
            }
        }
        let info = ImageLoadInfo(response: response, request: request, isSynchronousCacheHit: true)
        notifyLoaded(response.content, info: info)
    }

    nonisolated private func apply(_ content: ImageContent) {
        switch content {
        case .still(let image): setImageInternal(image)
        case .animated(let animatedImage): setAnimatedImageInternal(animatedImage)
        }
    }

    @MainActor private func notifyLoaded(_ content: ImageContent, info: ImageLoadInfo) {
        switch content {
        case .still(let image): onImageLoad?(image, info)
        case .animated(let animatedImage): onAnimatedImageLoad?(animatedImage, info)
        }
    }

    nonisolated private static func performLoad(
        _ weakNode: WeakReference<AsyncImageNode>,
        request: ImageRequest,
        url: URL,
        sentinel: Int,
        cache: (any ImageCache)?,
        loader: any ImageLoader
    ) async {
        await emitEvent(weakNode, .didStartFetching)

        if url.isFileURL, request.url.isFileURL {
            await loadFile(weakNode, request: request, url: url, sentinel: sentinel)
            return
        }

        if let cache {
            guard !Task.isCancelled, weakNode.object?.isCurrentLoad(sentinel) == true else { return }
            await emitEvent(weakNode, .willLoadFromCache)
            let response = await cache.cachedImage(request: request)
            guard !Task.isCancelled, weakNode.object?.isCurrentLoad(sentinel) == true else { return }
            if let response, response.image != nil {
                await emitEvent(weakNode, .didLoadFromCache)
                await completeLoad(
                    weakNode,
                    request: request,
                    sentinel: sentinel,
                    result: .success(response),
                    attempts: 1,
                    cache: nil
                )
                return
            }
            await emitEvent(weakNode, .didFailToLoadFromCache)
        }

        await emitEvent(weakNode, .willLoadFromNetwork)
        guard !Task.isCancelled, let retryPolicy = weakNode.object?.retryPolicy else { return }

        let result: Result<ImageResponse, any Error>
        var attempts = 0
        do {
            let (response, attemptCount) = try await ImageLoadRunner.run(
                request: request,
                loader: loader,
                retryPolicy: retryPolicy,
                onEvent: { weakNode.object?.handle($0, sentinel: sentinel) },
                register: { weakNode.object?.register($0, sentinel: sentinel) ?? false }
            )
            attempts = attemptCount
            result = .success(response)
        } catch let failure as ImageLoadRunner.Failure {
            attempts = failure.attempts
            result = .failure(failure.error)
        } catch {
            return
        }
        guard !Task.isCancelled else { return }
        await completeLoad(
            weakNode,
            request: request,
            sentinel: sentinel,
            result: result,
            attempts: attempts,
            cache: cache
        )
    }

    nonisolated private static func loadFile(
        _ weakNode: WeakReference<AsyncImageNode>,
        request: ImageRequest,
        url: URL,
        sentinel: Int
    ) async {
        guard let cachesImage = weakNode.object?.cachesImage else { return }
        var resolvedURL = url
        var image: UIImage?
        var animatedImage: (any AnimatedImage)?
        if cachesImage {
            image = UIImage(named: url.lastPathComponent)
        } else {
            image = UIImage(contentsOfFile: url.path)
            if image == nil, let filename = Bundle.main.path(forResource: url.lastPathComponent, ofType: nil) {
                image = UIImage(contentsOfFile: filename)
                if image != nil {
                    resolvedURL = URL(fileURLWithPath: filename)
                }
            }
            if let data = try? Data(contentsOf: resolvedURL), ImageIOAnimatedImage.isAnimated(data: data) {
                let maxPixelSize = image.flatMap { image in
                    request.decodingMaxPixelSize(imagePixelSize: CGSize(
                        width: image.size.width * image.scale,
                        height: image.size.height * image.scale
                    ))
                }
                animatedImage = ImageIOAnimatedImage(
                    data: data,
                    maxPixelSize: maxPixelSize,
                    scale: maxPixelSize == nil ? 1 : request.scale
                )
            }
        }
        guard !Task.isCancelled else { return }
        let content: ImageContent? = animatedImage.map { .animated(image: $0) } ?? image.map { .still(image: $0) }
        var fileRequest = request
        fileRequest.url = resolvedURL
        let result: Result<ImageResponse, any Error> = content
            .map { .success(ImageResponse(content: $0, source: .file)) }
            ?? .failure(ImageLoadingError.undecodableData)
        await completeLoad(
            weakNode,
            request: fileRequest,
            sentinel: sentinel,
            result: result,
            attempts: 1,
            cache: nil,
            notifiesFailure: false
        )
    }

    nonisolated private static func completeLoad(
        _ weakNode: WeakReference<AsyncImageNode>,
        request: ImageRequest,
        sentinel: Int,
        result: Result<ImageResponse, any Error>,
        attempts: Int,
        cache: (any ImageCache)?,
        notifiesFailure: Bool = true
    ) async {
        guard let node = weakNode.object else { return }
        let isInPreloadState = node.interfaceState.contains(.preload)
        let response = try? result.get()

        enum Outcome { case stale, dropped, apply([CheckedContinuation<UIImage, any Error>]) }
        let outcome = node.networkStorage.withLock { state -> Outcome in
            guard state.cacheSentinel == sentinel else { return .stale }
            let isUpgrade = state.isUpgradeLoad
            state.load.currentHandle = nil
            state.currentRequest = nil
            state.isUpgradeLoad = false
            state.cacheSentinel += 1
            state.load.loadTask = nil
            guard isInPreloadState || !state.loadContinuations.isEmpty else { return .dropped }
            if isUpgrade, response == nil {
                return .dropped
            }
            if response != nil {
                state.currentImageQuality = 1
                state.downloadProgress = 1
                state.imageLoaded = true
                state.load.loadedRequest = request
            }
            let continuations = Array(state.loadContinuations.values)
            state.loadContinuations = [:]
            return .apply(continuations)
        }
        guard case .apply(let continuations) = outcome else { return }

        if let response {
            node.apply(response.content)
            if request.allowsCaching, let cache {
                cache.store(response: response, request: request)
            }
        }

        let loadedImage = response?.image
        for continuation in continuations {
            if let loadedImage {
                continuation.resume(returning: loadedImage)
            } else {
                continuation.resume(throwing: result.failureError ?? ImageLoadingError.undecodableData)
            }
        }

        if let response {
            let info = ImageLoadInfo(response: response, request: request, attempts: attempts)
            await ImageLoadRunner.notifyHandler(
                weakNode,
                hasHandler: { node in
                    switch response.content {
                    case .still: node.onImageLoad != nil
                    case .animated: node.onAnimatedImageLoad != nil
                    }
                },
                body: { node in node.notifyLoaded(response.content, info: info) }
            )
        } else if notifiesFailure, let error = result.failureError {
            await ImageLoadRunner.notifyHandler(
                weakNode,
                hasHandler: { $0.onFailure != nil },
                body: { node in node.onFailure?(error) }
            )
        }
    }
}

extension Result {
    var failureError: Failure? {
        if case .failure(let error) = self {
            error
        } else {
            nil
        }
    }
}

// MARK: - Shared async image loading helpers

/// Lock-guarded load state shared by `AsyncImageNode` and `MultiplexImageNode`.
struct ImageLoadNodeState: Sendable {
    var currentHandle: ImageLoadHandle?
    var loadedRequest: ImageRequest?
    var rendersProgressiveImages = true
    var requestModifier: (@Sendable (inout ImageRequest) -> Void)?
    var retryPolicy = ImageRetryPolicy.none
    var loadTask: Task<Void, Never>?
}

/// Shared priority, preview, request-building, and deinit plumbing for async image nodes.
protocol AsyncImageLoadingNode: ImageNode {
    nonisolated func withLoadState<R: Sendable>(_ body: (inout ImageLoadNodeState) -> R) -> R
}

extension AsyncImageLoadingNode {
    nonisolated func cancelActiveLoadOnDeinit() {
        let (task, handle) = withLoadState { ($0.loadTask, $0.currentHandle) }
        handle?.cancel()
        task?.cancel()
    }

    nonisolated func setRendersProgressiveImages(_ newValue: Bool) {
        let changed = withLoadState { state -> Bool in
            guard state.rendersProgressiveImages != newValue else { return false }
            state.rendersProgressiveImages = newValue
            return true
        }
        if changed {
            updatePreviewWishIfNeeded()
        }
    }

    nonisolated func updateLoadPriorityIfNeeded() {
        let priority = ImageLoadRunner.loadPriority(for: interfaceState)
        withLoadState { $0.currentHandle }?.priority = priority
    }

    nonisolated func updatePreviewWishIfNeeded() {
        let isVisible = interfaceState.contains(.visible)
        let (handle, shouldRender) = withLoadState { ($0.currentHandle, $0.rendersProgressiveImages) }
        handle?.wantsPreviews = shouldRender && isVisible
    }

    nonisolated func updateVisibilityForImageLoad() {
        updateLoadPriorityIfNeeded()
        updatePreviewWishIfNeeded()
    }

    nonisolated func baseRequest(for url: URL, size: CGSize? = nil) -> ImageRequest {
        let scale = contentsScale > 0 ? contentsScale : ScreenScale.current
        var request = ImageRequest(url: url, scale: scale, priority: ImageLoadRunner.loadPriority(for: interfaceState))
        if let mode = ImageLoadRunner.requestContentMode(for: contentMode) {
            request.contentMode = mode
            request.targetSize = size ?? ImageLoadRunner.targetSize(of: self)
        }
        return request
    }
}

/// Runs a node's load attempts and holds request/handler helpers shared by async and multiplex nodes.
enum ImageLoadRunner {
    struct Failure: Error {
        let error: any Error
        let attempts: Int
    }

    static func run(
        request: ImageRequest,
        loader: any ImageLoader,
        retryPolicy: ImageRetryPolicy,
        onEvent: @escaping @Sendable (ImageLoadEvent) -> Void,
        register: (ImageLoadHandle) -> Bool
    ) async throws -> (ImageResponse, attempts: Int) {
        var attempt = 1
        while true {
            try Task.checkCancellation()
            let handle = loader.startLoading(request: request, onEvent: onEvent)
            guard register(handle) else {
                handle.cancel()
                throw CancellationError()
            }
            do {
                return try await (handle.response, attempt)
            } catch {
                if Task.isCancelled || error is CancellationError || handle.isCancelled {
                    throw CancellationError()
                }
                guard let delay = retryPolicy.delay(ImageLoadFailure(request: request, error: error, attempt: attempt)) else {
                    throw Failure(error: error, attempts: attempt)
                }
                if delay > .zero {
                    try await Task.sleep(for: delay)
                }
                attempt += 1
            }
        }
    }

    static func targetSize(of node: Node) -> CGSize? {
        let measured = node.measuredSize
        if measured.width > 0, measured.height > 0 {
            return measured
        }
        let bounds = node.threadSafeBounds.size
        if bounds.width > 0, bounds.height > 0 {
            return bounds
        }
        return nil
    }

    static func requestContentMode(for contentMode: UIView.ContentMode) -> ImageRequest.ContentMode? {
        switch contentMode {
        case .scaleAspectFill, .scaleToFill: .fill
        case .scaleAspectFit: .fit
        default: nil
        }
    }

    static func loadPriority(for interfaceState: InterfaceState) -> ImageLoadPriority {
        if interfaceState.contains(.visible) {
            return .visible
        }
        if interfaceState.contains(.display) {
            return .imminent
        }
        return .preload
    }

    static func notifyHandler<ImageLoadingNodeType: ImageNode>(
        _ weakNode: WeakReference<ImageLoadingNodeType>,
        hasHandler: (ImageLoadingNodeType) -> Bool,
        body: @escaping @MainActor @Sendable (ImageLoadingNodeType) -> Void
    ) async {
        guard let node = weakNode.object, hasHandler(node) else { return }
        await MainActor.run {
            guard let node = weakNode.object else { return }
            body(node)
        }
    }
}
