import Foundation
import KimeNodes
import Kingfisher
import Synchronization
import UIKit

// Kingfisher decodes each request at its target pixel size and preserves the encoded data for animated
// images in the disk cache.

/// Loads and caches images for Kime's async and multiplex image nodes with a `KingfisherManager`.
///
/// ```swift
/// KingfisherImageLoader.install()    // every AsyncImageNode created afterwards uses Kingfisher
/// ```
public final class KingfisherImageLoader: KimeNodes.ImageLoader, KimeNodes.ImageCache {
    /// What Kingfisher loads for one Kime request: the source (and with it the cache key) and options.
    public struct Request: Sendable {
        /// The source; its `cacheKey` is the base of the cache key.
        public var source: Source
        /// Kingfisher options: `.requestModifier`, `.targetCache`, a `.processor` to run before Kime's
        /// downsampling, … The loader adds Kime's processor and cache serializer (wrapping yours),
        /// `.downloadPriority`, `.callbackQueue(.untouch)` and an `.onDataReceived` handler.
        public var options: KingfisherOptionsInfo

        public init(source: Source, options: KingfisherOptionsInfo = []) {
            self.source = source
            self.options = options
        }

        /// A network source for `url` (cache key: the absolute string).
        public init(url: URL, options: KingfisherOptionsInfo = []) {
            self.init(source: url.convertToSource(), options: options)
        }
    }

    /// The manager images are loaded and cached with.
    public let manager: KingfisherManager

    /// Makes the Kingfisher request for a Kime request. Used for loads and cache lookups alike, so it
    /// must return the same source and processor for the same request.
    public let makeRequest: @Sendable (KimeNodes.ImageRequest) -> Request

    /// Whether `clearFetchedImage(request:)` removes the image from the memory cache.
    public let trimsMemoryCacheOnClear: Bool

    /// The running loads by context (for tests).
    private let inFlight = Mutex<[ObjectIdentifier: KingfisherInFlightDownload]>([:])

    /// Creates a loader using `manager` (default `KingfisherManager.shared`).
    public init(
        manager: KingfisherManager = .shared,
        trimsMemoryCacheOnClear: Bool = true,
        makeRequest: @escaping @Sendable (KimeNodes.ImageRequest) -> Request = { Request(url: $0.url) }
    ) {
        self.manager = manager
        self.trimsMemoryCacheOnClear = trimsMemoryCacheOnClear
        self.makeRequest = makeRequest
    }

    // MARK: - Installing

    /// Makes this loader the loader and cache of every async and multiplex image node created
    /// afterwards (`ImageLoading.set(loader:cache:)`).
    public func install() {
        ImageLoading.set(loader: self, cache: self)
    }

    /// Creates a loader and installs it as Kime's default loader and cache.
    @discardableResult public static func install(
        manager: KingfisherManager = .shared,
        trimsMemoryCacheOnClear: Bool = true,
        makeRequest: @escaping @Sendable (KimeNodes.ImageRequest) -> Request = { Request(url: $0.url) }
    ) -> KingfisherImageLoader {
        let loader = KingfisherImageLoader(
            manager: manager,
            trimsMemoryCacheOnClear: trimsMemoryCacheOnClear,
            makeRequest: makeRequest
        )
        loader.install()
        return loader
    }

    // MARK: - ImageLoader

    /// Retrieves the image (memory, disk, then network, as Kingfisher does) downsampled to the
    /// request's target size, following the context's priority and reporting progress and
    /// progressive-JPEG previews (while wanted). Cancelling the calling task cancels the download.
    public func loadImage(
        request: KimeNodes.ImageRequest,
        context: ImageLoadContext
    ) async throws -> ImageResponse {
        try Task.checkCancellation()
        let (source, options) = kingfisherRequest(for: request)
        let download = KingfisherInFlightDownload(context: context)
        let id = ObjectIdentifier(context)
        inFlight.withLock { $0[id] = download }
        defer { inFlight.withLock { $0[id] = nil } }
        let clock = ContinuousClock()
        let start = clock.now
        let outcome = ResumeOnce<RetrieveImageResult>()

        let result = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<
                RetrieveImageResult,
                any Error
            >) in
                outcome.install(continuation)
                let allOptions = options + [
                    .downloadPriority(Self.sessionPriority(for: context.priority)),
                    .callbackQueue(.untouch),
                    .onDataReceived { sessionTask, _ in download.dataReceived(by: sessionTask) },
                ]
                let task = manager.retrieveImage(
                    with: source,
                    options: allOptions,
                    downloadTaskUpdated: { newTask in download.setTask(newTask) },
                    completionHandler: { result in
                        outcome.resume(with: result.mapError { Self.kimeError(for: $0) })
                    }
                )
                download.setTask(task)
                // Called at once with the current priority, then on every change.
                context.onPriorityChange { priority in download.setPriority(Self.sessionPriority(for: priority)) }
            }
        } onCancel: {
            download.cancel()
            outcome.resume(with: .failure(CancellationError()))
        }

        let kimeSource = Self.imageSource(for: result.cacheType, url: request.url)
        if !request.allowsCaching, result.cacheType == .none {
            // Kingfisher always caches what it downloads: take it out again.
            let parsed = KingfisherParsedOptionsInfo(options)
            (parsed.targetCache ?? manager.cache).removeImage(
                forKey: source.cacheKey,
                processorIdentifier: parsed.cacheProcessorIdentifier,
                callbackQueue: .untouch,
                completionHandler: nil
            )
        }
        return ImageResponse(
            content: Self.content(for: result.image),
            source: kimeSource,
            dataSize: result.cacheType == .none ? result.data()?.count : nil,
            duration: start.duration(to: clock.now),
            userInfo: result
        )
    }

    // `keepsResumeData` is ignored: Kingfisher cannot resume a cancelled download.

    // MARK: - ImageCache

    /// The image in Kingfisher's memory cache for the request (its size and options), if any. An
    /// animation comes back animated.
    public func memoryCachedImage(request: KimeNodes.ImageRequest) -> ImageResponse? {
        let (source, options) = kingfisherRequest(for: request)
        let parsed = KingfisherParsedOptionsInfo(options)
        let cache = parsed.targetCache ?? manager.cache
        guard let image = cache.retrieveImageInMemoryCache(forKey: source.cacheKey, options: parsed) else {
            return nil
        }
        return ImageResponse(content: Self.content(for: image), source: .memoryCache)
    }

    /// The image from the memory cache, else the disk cache, never from the network: `retrieveImage`
    /// with `.onlyFromCache`. Kingfisher cannot cancel a cache read; cancelling the calling task
    /// returns nil at once and drops the result.
    public func cachedImage(request: KimeNodes.ImageRequest) async -> ImageResponse? {
        guard !Task.isCancelled else { return nil }
        let (source, options) = kingfisherRequest(for: request)
        let allOptions = options + [.onlyFromCache, .callbackQueue(.untouch)]
        let outcome = ResumeOnce<RetrieveImageResult>()
        let result = try? await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<
                RetrieveImageResult,
                any Error
            >) in
                outcome.install(continuation)
                manager.retrieveImage(with: source, options: allOptions) { result in
                    outcome.resume(with: result.mapError { $0 as any Error })
                }
            }
        } onCancel: {
            outcome.resume(with: .failure(CancellationError()))
        }
        guard let result else { return nil }
        return ImageResponse(
            content: Self.content(for: result.image),
            source: Self.imageSource(for: result.cacheType, url: request.url),
            userInfo: result
        )
    }

    // `store(response:request:)` keeps the default (no-op): the loader fills Kingfisher's cache itself.

    /// Removes the request's image from the memory cache when `trimsMemoryCacheOnClear` is set.
    public func clearFetchedImage(request: KimeNodes.ImageRequest) {
        guard trimsMemoryCacheOnClear else { return }
        let (source, options) = kingfisherRequest(for: request)
        let parsed = KingfisherParsedOptionsInfo(options)
        (parsed.targetCache ?? manager.cache).removeImage(
            forKey: source.cacheKey,
            processorIdentifier: parsed.cacheProcessorIdentifier,
            fromMemory: true,
            fromDisk: false
        )
    }

    // MARK: - Internal

    /// The running load for `context`, if any (for tests).
    func inFlightDownload(for context: ImageLoadContext) -> KingfisherInFlightDownload? {
        inFlight.withLock { $0[ObjectIdentifier(context)] }
    }

    /// The source and options for `request`: the app's, with Kime's processor and serializer wrapping
    /// the app's own.
    func kingfisherRequest(for request: KimeNodes.ImageRequest) -> (Source, KingfisherOptionsInfo) {
        let base = makeRequest(request)
        let parsed = KingfisherParsedOptionsInfo(base.options)
        let options = base.options + [
            .processor(KimeImageProcessor(request: request, base: parsed.processor)),
            .cacheSerializer(KimeCacheSerializer(base: parsed.cacheSerializer)),
        ]
        return (base.source, options)
    }

    /// A Kingfisher image as Kime content: the animation for an animation's cover image.
    static func content(for image: UIImage) -> ImageContent {
        if let animated = AnimatedCoverRegistry.shared.animatedImage(for: image) {
            return .animated(image: animated)
        }
        return .still(image: image)
    }

    /// Kingfisher's cache type as a Kime image source.
    static func imageSource(for cacheType: CacheType, url: URL) -> ImageSource {
        switch cacheType {
        case .memory: .memoryCache
        case .disk: .diskCache
        case .none: url.isFileURL ? .file : .network
        }
    }

    /// Kime priority → `URLSessionTask` priority.
    static func sessionPriority(for priority: ImageLoadPriority) -> Float {
        switch priority {
        case .preload: URLSessionTask.lowPriority
        case .imminent: URLSessionTask.defaultPriority
        case .visible: URLSessionTask.highPriority
        }
    }

    /// Maps Kingfisher's errors onto Kime's where they mean the same thing; others are passed through.
    static func kimeError(for error: KingfisherError) -> any Error {
        if error.isTaskCancelled {
            return CancellationError()
        }
        switch error {
        case .responseError(reason: .invalidHTTPStatusCode(let response)):
            return ImageLoadingError.httpStatus(code: response.statusCode)
        case .responseError(reason: .URLSessionError(let underlying))
            where (underlying as? URLError)?.code == .cancelled:
            return CancellationError()
        case .processorError(reason: .processingFailed):
            return ImageLoadingError.undecodableData
        default:
            return error
        }
    }
}

/// One running load: its `DownloadTask` (once Kingfisher returns it), the wanted priority, and the
/// preview decoder.
final class KingfisherInFlightDownload: Sendable {
    private struct State: Sendable {
        var task: DownloadTask?
        var isCancelled = false
        var priority: Float?
    }

    private let state = Mutex(State())
    private let context: ImageLoadContext
    private let previews = ProgressiveJPEGDecoder()

    init(context: ImageLoadContext) {
        self.context = context
    }

    /// The task, if Kingfisher started one (for tests).
    var task: DownloadTask? {
        state.withLock { $0.task }
    }

    /// Records the (new) task: applies the wanted priority, or cancels it if the load was cancelled.
    func setTask(_ task: DownloadTask?) {
        let (shouldCancel, priority) = state.withLock { state -> (Bool, Float?) in
            if let task {
                state.task = task
            }
            return (state.isCancelled, state.priority)
        }
        if shouldCancel {
            task?.cancel()
        } else if let priority {
            task?.sessionTask?.task.priority = priority
        }
    }

    func cancel() {
        let task = state.withLock { state -> DownloadTask? in
            state.isCancelled = true
            return state.task
        }
        task?.cancel()
    }

    /// Sets the session task's priority, now if it exists and when data arrives otherwise.
    func setPriority(_ priority: Float) {
        let task = state.withLock { state -> DownloadTask? in
            state.priority = priority
            return state.task
        }
        task?.sessionTask?.task.priority = priority
    }

    /// A chunk arrived: applies the wanted priority, reports progress, and a preview when wanted.
    func dataReceived(by sessionTask: SessionDataTask) {
        let urlTask = sessionTask.task
        if let priority = state.withLock({ $0.priority }), urlTask.priority != priority {
            urlTask.priority = priority
        }
        let expected = urlTask.countOfBytesExpectedToReceive
        let received = urlTask.countOfBytesReceived
        let progress = expected > 0 ? Double(received) / Double(expected) : nil
        if let progress {
            context.report(event: .progress(value: progress))
        }
        if context.wantsPreviews, let preview = previews.preview(for: sessionTask.mutableData) {
            context.report(event: .preview(image: preview, progress: progress ?? context.progress))
        }
    }
}

/// A result delivered once by whichever of several racing paths comes first; a result that arrives
/// before the continuation is installed resumes it on installation.
final class ResumeOnce<Value: Sendable>: Sendable {
    private struct State: Sendable {
        var continuation: CheckedContinuation<Value, any Error>?
        var pending: Result<Value, any Error>?
        var isResumed = false
    }

    private let state = Mutex(State())

    func install(_ continuation: CheckedContinuation<Value, any Error>) {
        let result = state.withLock { state -> Result<Value, any Error>? in
            guard !state.isResumed else { return nil }
            if let pending = state.pending {
                state.isResumed = true
                state.pending = nil
                return pending
            }
            state.continuation = continuation
            return nil
        }
        if let result {
            continuation.resume(with: result)
        }
    }

    func resume(with result: Result<Value, any Error>) {
        let continuation = state.withLock { state -> CheckedContinuation<Value, any Error>? in
            guard !state.isResumed else { return nil }
            guard let continuation = state.continuation else {
                if state.pending == nil {
                    state.pending = result
                }
                return nil
            }
            state.isResumed = true
            state.continuation = nil
            return continuation
        }
        continuation?.resume(with: result)
    }
}
