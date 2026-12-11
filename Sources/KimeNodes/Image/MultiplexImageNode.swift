import Foundation
import KimeCore
import KimeDisplay
import Photos
import Synchronization
import UIKit

/// The multiplex image identifier a request was made for. Not part of the cache key.
public enum MultiplexImageIdentifierOption: ImageRequestOption {
    public typealias Value = ImageIdentifier
    public static var affectsCacheKey: Bool {
        false
    }
}

/// A hashable, sendable image identifier wrapping any `Hashable & Sendable` value.
public struct ImageIdentifier: Hashable, Sendable, CustomStringConvertible {
    public let base: any Hashable & Sendable

    public init(base: some Hashable & Sendable) {
        self.base = base
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        AnyHashable(lhs.base) == AnyHashable(rhs.base)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(AnyHashable(base))
    }

    public var description: String {
        String(describing: base)
    }
}

/// Errors reported by a multiplex image node.
public enum MultiplexImageNodeError: Error, Sendable, Hashable {
    case noSourceForImage
    case bestImageIdentifierChanged
    case photosImageManagerFailedWithoutError
    case phAssetIsUnavailable
}

/// A source returned for an `ImageIdentifier` by `MultiplexImageNode.sourceProvider`.
public enum MultiplexImageSource: Sendable {
    case image(image: UIImage)
    case url(url: URL)
    case photosAsset(asset: PHAsset)
}

/// An image node that loads several representations of an image, best first, and shows the best one available.
open class MultiplexImageNode: ImageNode, AsyncImageLoadingNode {
    /// Lifecycle and download events emitted by `MultiplexImageNode` on the main actor.
    public enum Event: Sendable {
        case didStartDownload(identifier: ImageIdentifier)
        case didUpdateDownloadProgress(progress: Double, identifier: ImageIdentifier)
        case didFinishDownload(identifier: ImageIdentifier, error: (any Error)?)
        case didUpdateImage(
            image: UIImage?,
            identifier: ImageIdentifier?,
            previousImage: UIImage?,
            previousIdentifier: ImageIdentifier?
        )
        case didDisplayUpdatedImage(image: UIImage?, identifier: ImageIdentifier?)
        case didFinishDisplay
    }

    // MARK: - Stored state

    struct State: Sendable {
        var load = ImageLoadNodeState()
        var sourceProvider: (@MainActor @Sendable (ImageIdentifier) -> MultiplexImageSource?)?
        var photosAssetProvider: (@MainActor @Sendable (String) -> PHAsset?)?
        var onEvent: (@MainActor @Sendable (Event) -> Void)?
        var downloadsIntermediateImages = false
        var imageIdentifiers: [ImageIdentifier] = []
        var loadedImageIdentifier: ImageIdentifier?
        var loadingImageIdentifier: ImageIdentifier?
        var displayedImageIdentifier: ImageIdentifier?
        var imageManager: PHImageManager?
        var loadGeneration = 0
    }

    nonisolated let multiplexStorage = Mutex(State())
    nonisolated public let cache: (any ImageCache)?
    nonisolated public let loader: (any ImageLoader)?

    // MARK: - Initialisation

    nonisolated public init(cache: (any ImageCache)?, loader: (any ImageLoader)?) {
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
        multiplexStorage.withLock { body(&$0.load) }
    }

    // MARK: - Configuration

    /// Supplies an immediate image, URL, or Photos asset for each identifier, on main.
    nonisolated public var sourceProvider: (@MainActor @Sendable (ImageIdentifier) -> MultiplexImageSource?)? {
        get { multiplexStorage.withLock { $0.sourceProvider } }
        set { multiplexStorage.withLock { $0.sourceProvider = newValue } }
    }

    /// Optional lookup for `PHAsset`s referenced by `ph://` URLs, on main.
    nonisolated public var photosAssetProvider: (@MainActor @Sendable (String) -> PHAsset?)? {
        get { multiplexStorage.withLock { $0.photosAssetProvider } }
        set { multiplexStorage.withLock { $0.photosAssetProvider = newValue } }
    }

    /// Receives download and display events on main.
    nonisolated public var onEvent: (@MainActor @Sendable (Event) -> Void)? {
        get { multiplexStorage.withLock { $0.onEvent } }
        set { multiplexStorage.withLock { $0.onEvent = newValue } }
    }

    nonisolated public var downloadsIntermediateImages: Bool {
        get { multiplexStorage.withLock { $0.downloadsIntermediateImages } }
        set { multiplexStorage.withLock { $0.downloadsIntermediateImages = newValue } }
    }

    nonisolated public var imageIdentifiers: [ImageIdentifier] {
        get { multiplexStorage.withLock { $0.imageIdentifiers } }
        set {
            let (changed, bestChanged) = multiplexStorage.withLock { state -> (Bool, Bool) in
                guard state.imageIdentifiers != newValue else { return (false, false) }
                let bestChanged = state.imageIdentifiers.first != newValue.first
                state.imageIdentifiers = newValue
                return (true, bestChanged)
            }
            guard changed else { return }
            if bestChanged {
                cancelLoading()
            }
            MainThread.perform { self.setNeedsPreload() }
        }
    }

    nonisolated public func reloadImageIdentifierSources() {
        multiplexStorage.withLock { $0.loadedImageIdentifier = nil }
        cancelLoading()
        _ = startLoadTask()
    }

    nonisolated public var loadedImageIdentifier: ImageIdentifier? {
        multiplexStorage.withLock { $0.loadedImageIdentifier }
    }

    nonisolated public var displayedImageIdentifier: ImageIdentifier? {
        multiplexStorage.withLock { $0.displayedImageIdentifier }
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

    nonisolated public var imageManager: PHImageManager? {
        get { multiplexStorage.withLock { $0.imageManager } }
        set { multiplexStorage.withLock { $0.imageManager = newValue } }
    }

    // MARK: - Async API

    nonisolated public func loadImages() async throws -> ImageIdentifier? {
        cancelLoading()
        let task = startLoadTask()
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        try Task.checkCancellation()
        return loadedImageIdentifier
    }

    // MARK: - Overrides

    nonisolated open override var image: UIImage? {
        get { super.image }
        set {
            assertionFailure(
                "Setting the image directly on a MultiplexImageNode is unsafe. It will be cleared in didExitPreload and will have no way to restore in didEnterPreload"
            )
            setImageInternal(newValue)
        }
    }

    @MainActor open override func didEnterPreload() {
        super.didEnterPreload()
        loadImageIdentifiers()
    }

    @MainActor open override func didExitPreload() {
        super.didExitPreload()
        cancelLoading()

        let loadedRequest = multiplexStorage.withLock { state -> ImageRequest? in
            let request = state.load.loadedRequest
            state.loadedImageIdentifier = nil
            state.load.loadedRequest = nil
            return request
        }
        if let cache, let loadedRequest {
            cache.clearFetchedImage(request: loadedRequest)
        }
        setImageInternal(nil)
    }

    @MainActor open override func displayDidFinish() {
        super.displayDidFinish()
        guard let displayedImage = image else { return }
        let (displayed, loaded) = multiplexStorage.withLock { ($0.displayedImageIdentifier, $0.loadedImageIdentifier) }
        if displayed != loaded {
            setDisplayedImageIdentifier(loaded, image: displayedImage)
        }
        onEvent?(.didFinishDisplay)
    }

    @MainActor open override func displayWillStart(asynchronously: Bool) {
        super.displayWillStart(asynchronously: asynchronously)
        loadImageIdentifiers()
        updateLoadPriorityIfNeeded()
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

    @MainActor open override func clearContents() {
        super.clearContents()
        setDisplayedImageIdentifier(nil, image: nil)
    }

    nonisolated open override var placeholderShouldPersist: Bool {
        image == nil && animatedImage == nil && multiplexStorage.withLock { !$0.imageIdentifiers.isEmpty }
    }

    // MARK: - Internal

    nonisolated func nextImageIdentifierToDownload() -> ImageIdentifier? {
        multiplexStorage.withLock { state in
            guard let best = state.imageIdentifiers.first, state.loadedImageIdentifier != best else { return nil }
            guard state.downloadsIntermediateImages else { return best }
            guard let loadedIndex = state.imageIdentifiers.firstIndex(where: { $0 == state.loadedImageIdentifier }) else {
                return state.imageIdentifiers.last
            }
            return loadedIndex > 0 ? state.imageIdentifiers[loadedIndex - 1] : nil
        }
    }

    nonisolated static func loadImage(
        _ weakNode: WeakReference<MultiplexImageNode>,
        for imageIdentifier: ImageIdentifier
    ) async throws -> LoadOutcome {
        let source = await MainActor.run { () -> MultiplexImageSource? in
            guard let node = weakNode.object, let sourceProvider = node.sourceProvider else { return nil }
            return sourceProvider(imageIdentifier)
        }
        try Task.checkCancellation()
        guard let source else { return .failed(MultiplexImageNodeError.noSourceForImage, downloaded: false) }

        let url: URL
        switch source {
        case .image(let image):
            return .loaded(image, downloaded: false, request: nil)
        case .photosAsset(let asset):
            do {
                let image = try await loadPhotosAsset(
                    weakNode,
                    asset: asset,
                    request: PhotosImageRequest(assetIdentifier: asset.localIdentifier)
                )
                return .loaded(image, downloaded: false, request: nil)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return .failed(error, downloaded: false)
            }
        case .url(let resolvedURL):
            url = resolvedURL
        }

        if let request = PhotosImageRequest(url: url) {
            do {
                return try await .loaded(loadPhotosImage(weakNode, request), downloaded: false, request: nil)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                return .failed(error, downloaded: false)
            }
        }

        guard let (cache, loader, imageRequest) = weakNode.object.map({ node in
            (node.cache, node.loader, node.makeRequest(for: url, identifier: imageIdentifier))
        }) else { throw CancellationError() }
        if let cache, let cachedImage = await cache.cachedImage(request: imageRequest)?.image {
            try Task.checkCancellation()
            return .loaded(cachedImage, downloaded: false, request: imageRequest)
        }
        try Task.checkCancellation()

        guard let nextImageIdentifier = weakNode.object.map({ $0.nextImageIdentifierToDownload() }) else {
            throw CancellationError()
        }
        guard nextImageIdentifier == imageIdentifier else {
            return .failed(MultiplexImageNodeError.bestImageIdentifierChanged, downloaded: false)
        }
        guard let loader else { return .failed(MultiplexImageNodeError.noSourceForImage, downloaded: false) }
        return try await download(weakNode, imageRequest, for: imageIdentifier, with: loader, cache: cache)
    }

    nonisolated static func loadPhotosImage(
        _ weakNode: WeakReference<MultiplexImageNode>,
        _ request: PhotosImageRequest
    ) async throws -> UIImage? {
        let assetFromProvider = await MainActor.run { () -> PHAsset? in
            weakNode.object?.photosAssetProvider?(request.assetIdentifier)
        }
        try Task.checkCancellation()
        // Photos deadlocks under concurrent metadata requests (rdar://22984886), so serialize fetches.
        let asset = assetFromProvider ?? Self.photosFetchLock.withLock { _ in
            autoreleasepool {
                PHAsset.fetchAssets(withLocalIdentifiers: [request.assetIdentifier], options: nil).firstObject
            }
        }
        guard let asset else { throw MultiplexImageNodeError.phAssetIsUnavailable }
        return try await loadPhotosAsset(weakNode, asset: asset, request: request)
    }

    nonisolated private static func loadPhotosAsset(
        _ weakNode: WeakReference<MultiplexImageNode>,
        asset: PHAsset,
        request: PhotosImageRequest
    ) async throws -> UIImage? {
        let options = request.options.makePHImageRequestOptions()
        if options.deliveryMode == .opportunistic {
            options.deliveryMode = .highQualityFormat
        }

        guard let configuredImageManager = weakNode.object.map(\.imageManager) else { throw CancellationError() }
        let imageManager = configuredImageManager ?? PHImageManager.default()
        let resumed = Mutex(false)
        let requestIDBox = Mutex<PHImageRequestID?>(nil)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UIImage?, any Error>) in
                let requestID = imageManager.requestImage(
                    for: asset,
                    targetSize: request.targetSize,
                    contentMode: request.contentMode,
                    options: options
                ) { image, info in
                    if (info?[PHImageResultIsDegradedKey] as? Bool) == true, image != nil {
                        return
                    }
                    guard resumed.withLock({ resumed in defer { resumed = true }; return !resumed }) else { return }
                    if (info?[PHImageCancelledKey] as? Bool) == true {
                        continuation.resume(throwing: CancellationError())
                    } else if let error = info?[PHImageErrorKey] as? any Error {
                        continuation.resume(throwing: error)
                    } else if let image {
                        continuation.resume(returning: image)
                    } else {
                        continuation.resume(throwing: MultiplexImageNodeError.photosImageManagerFailedWithoutError)
                    }
                }
                requestIDBox.withLock { $0 = requestID }
                if Task.isCancelled {
                    imageManager.cancelImageRequest(requestID)
                }
            }
        } onCancel: {
            if let requestID = requestIDBox.withLock({ $0 }) {
                imageManager.cancelImageRequest(requestID)
            }
        }
    }

    nonisolated func cancelLoading() {
        let (task, handle) = multiplexStorage.withLock { state -> (Task<Void, Never>?, ImageLoadHandle?) in
            let task = state.load.loadTask
            let handle = state.load.currentHandle
            state.load.loadTask = nil
            state.load.currentHandle = nil
            state.loadingImageIdentifier = nil
            state.loadGeneration += 1
            return (task, handle)
        }
        handle?.wantsPreviews = false
        handle?.cancel()
        task?.cancel()
    }

    nonisolated func finishedLoading(
        image: UIImage?,
        identifier: ImageIdentifier?,
        request: ImageRequest? = nil,
        error: (any Error)?
    ) async {
        if let error, (error as? MultiplexImageNodeError) != .bestImageIdentifierChanged {
            return
        }
        let previousImage = super.image
        let update = multiplexStorage.withLock { state -> ImageIdentifier?? in
            guard image != nil || state.imageIdentifiers.isEmpty else { return .none }
            let previousIdentifier = state.loadedImageIdentifier
            state.loadedImageIdentifier = identifier
            state.load.loadedRequest = request
            return .some(previousIdentifier)
        }
        guard case .some(let previousIdentifier) = update else { return }
        setImageInternal(image)

        await Self.emitEvent(
            WeakReference(self),
            .didUpdateImage(
                image: image,
                identifier: identifier,
                previousImage: previousImage,
                previousIdentifier: previousIdentifier
            )
        )
    }

    // MARK: - Loading machinery

    enum LoadOutcome: Sendable {
        case loaded(UIImage?, downloaded: Bool, request: ImageRequest?)
        case failed(any Error, downloaded: Bool)
    }

    nonisolated private static let photosFetchLock = Mutex(())

    nonisolated private func loadImageIdentifiers() {
        if withLoadState({ $0.loadTask == nil }) {
            _ = startLoadTask()
        }
    }

    nonisolated private func startLoadTask() -> Task<Void, Never> {
        let weakNode = WeakReference(self)
        let (task, previous) = multiplexStorage.withLock { state -> (Task<Void, Never>, Task<Void, Never>?) in
            let previous = state.load.loadTask
            state.loadGeneration += 1
            let generation = state.loadGeneration
            let task = Task {
                await Self.performLoad(weakNode)
                weakNode.object?.multiplexStorage.withLock { state in
                    if state.loadGeneration == generation {
                        state.load.loadTask = nil
                    }
                }
            }
            state.load.loadTask = task
            return (task, previous)
        }
        previous?.cancel()
        return task
    }

    nonisolated private static func performLoad(_ weakNode: WeakReference<MultiplexImageNode>) async {
        let best = await MainActor.run { () -> (UIImage, ImageIdentifier)? in
            weakNode.object?.bestImmediatelyAvailableImageFromSourceProvider()
        }
        guard !Task.isCancelled else { return }
        await weakNode.object?.finishedLoading(image: best?.0, identifier: best?.1, error: nil)

        while !Task.isCancelled {
            guard let next = weakNode.object?.beginLoadingNextImageIdentifier() else { return }
            let outcome: LoadOutcome
            do {
                outcome = try await loadImage(weakNode, for: next)
            } catch {
                return
            }
            guard !Task.isCancelled, let node = weakNode.object else { return }
            node.multiplexStorage.withLock { state in
                if state.loadingImageIdentifier == next {
                    state.loadingImageIdentifier = nil
                }
            }

            switch outcome {
            case .loaded(let image, let downloaded, let request):
                await node.finishedLoading(image: image, identifier: next, request: request, error: nil)
                if downloaded {
                    await emitEvent(weakNode, .didFinishDownload(identifier: next, error: nil))
                }
            case .failed(let error, let downloaded):
                await node.finishedLoading(image: nil, identifier: nil, error: error)
                if downloaded {
                    await emitEvent(weakNode, .didFinishDownload(identifier: next, error: error))
                }
                if (error as? MultiplexImageNodeError) != .bestImageIdentifierChanged {
                    return
                }
            }
        }
    }

    nonisolated private func beginLoadingNextImageIdentifier() -> ImageIdentifier? {
        guard let next = nextImageIdentifierToDownload() else { return nil }
        multiplexStorage.withLock { $0.loadingImageIdentifier = next }
        return next
    }

    @MainActor private func bestImmediatelyAvailableImageFromSourceProvider() -> (UIImage, ImageIdentifier)? {
        let (imageIdentifiers, loadedImageIdentifier, sourceProvider) = multiplexStorage.withLock {
            ($0.imageIdentifiers, $0.loadedImageIdentifier, $0.sourceProvider)
        }
        guard let sourceProvider, !imageIdentifiers.isEmpty else { return nil }
        let existingImage = image
        for imageIdentifier in imageIdentifiers {
            if imageIdentifier == loadedImageIdentifier {
                if let existingImage {
                    return (existingImage, imageIdentifier)
                }
                continue
            }
            if case .image(let image)? = sourceProvider(imageIdentifier) {
                return (image, imageIdentifier)
            }
        }
        return nil
    }

    nonisolated private static func download(
        _ weakNode: WeakReference<MultiplexImageNode>,
        _ request: ImageRequest,
        for imageIdentifier: ImageIdentifier,
        with loader: any ImageLoader,
        cache: (any ImageCache)?
    ) async throws -> LoadOutcome {
        await emitEvent(weakNode, .didStartDownload(identifier: imageIdentifier))
        try Task.checkCancellation()
        guard let retryPolicy = weakNode.object?.retryPolicy else { throw CancellationError() }

        let current = Mutex<ImageLoadHandle?>(nil)
        defer {
            if let handle = current.withLock({ $0 }) {
                weakNode.object?.withLoadState { state in
                    if state.currentHandle === handle {
                        state.currentHandle = nil
                    }
                }
            }
        }

        let (progressUpdates, progressContinuation) = AsyncStream<Double>.makeStream()
        let progressDelivery = Task { @MainActor in
            for await progress in progressUpdates {
                weakNode.object?.onEvent?(.didUpdateDownloadProgress(progress: progress, identifier: imageIdentifier))
            }
        }
        defer { progressContinuation.finish() }

        do {
            let (response, _) = try await ImageLoadRunner.run(
                request: request,
                loader: loader,
                retryPolicy: retryPolicy,
                onEvent: { event in
                    switch event {
                    case .progress(let progress):
                        progressContinuation.yield(progress)
                    case .preview(let preview, _):
                        guard let node = weakNode.object, let handle = current.withLock({ $0 }) else { return }
                        if node.withLoadState({ $0.currentHandle === handle }) {
                            node.setImageInternal(preview)
                        }
                    }
                },
                register: { handle in
                    guard let node = weakNode.object, !Task.isCancelled else { return false }
                    current.withLock { $0 = handle }
                    node.withLoadState { $0.currentHandle = handle }
                    node.updateVisibilityForImageLoad()
                    return true
                }
            )
            progressContinuation.finish()
            await progressDelivery.value
            if request.allowsCaching, let cache {
                cache.store(response: response, request: request)
            }
            return .loaded(response.image, downloaded: true, request: request)
        } catch let failure as ImageLoadRunner.Failure {
            progressContinuation.finish()
            await progressDelivery.value
            return .failed(failure.error, downloaded: true)
        } catch {
            throw CancellationError()
        }
    }

    @MainActor private func setDisplayedImageIdentifier(_ displayedImageIdentifier: ImageIdentifier?, image: UIImage?) {
        let changed = multiplexStorage.withLock { state -> Bool in
            guard state.displayedImageIdentifier != displayedImageIdentifier else { return false }
            state.displayedImageIdentifier = displayedImageIdentifier
            return true
        }
        if changed {
            onEvent?(.didDisplayUpdatedImage(image: image, identifier: displayedImageIdentifier))
        }
    }

    nonisolated func makeRequest(for url: URL, identifier: ImageIdentifier) -> ImageRequest {
        var request = baseRequest(for: url)
        request.options[MultiplexImageIdentifierOption.self] = identifier
        withLoadState { $0.requestModifier }?(&request)
        return request
    }

    nonisolated private static func emitEvent(
        _ weakNode: WeakReference<MultiplexImageNode>,
        _ event: Event
    ) async {
        await ImageLoadRunner.notifyHandler(
            weakNode,
            hasHandler: { $0.onEvent != nil },
            body: { node in node.onEvent?(event) }
        )
    }
}
