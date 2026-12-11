import Foundation
import KimeNodes
import Nuke
import UIKit

// Each Kime request maps to a Nuke image request. Concurrent consumers can share the work managed by the
// pipeline.

/// Loads and caches the images of Kime's async and multiplex image nodes with a Nuke `ImagePipeline`.
///
/// ```swift
/// NukeImageLoader.install()          // every AsyncImageNode created afterwards uses Nuke
/// ```
public final class NukeImageLoader: ImageLoader, KimeNodes.ImageCache {
    /// The pipeline images are loaded and cached with.
    public let pipeline: ImagePipeline

    /// Makes the Nuke request for a Kime request. The default, `defaultRequest(for:)`, turns the
    /// target size into thumbnail options and the scale into the request's scale. Add processors,
    /// headers or options here (read your own `request.options`). It must return the same request
    /// for the same Kime request: it is used for loads and cache lookups alike. The priority it sets
    /// is replaced by the node's.
    public let makeRequest: @Sendable (KimeNodes.ImageRequest) -> Nuke.ImageRequest

    /// Whether `clearFetchedImage(request:)` removes the image from the pipeline's memory cache.
    public let trimsMemoryCacheOnClear: Bool

    /// Called with every task a load starts (for tests).
    let onTaskStarted: (@Sendable (ImageTask) -> Void)?

    /// Creates a loader using `pipeline` (default `ImagePipeline.shared`).
    public init(
        pipeline: ImagePipeline = .shared,
        trimsMemoryCacheOnClear: Bool = true,
        makeRequest: @escaping @Sendable (KimeNodes.ImageRequest) -> Nuke.ImageRequest = NukeImageLoader
            .defaultRequest(for:)
    ) {
        self.pipeline = pipeline
        self.trimsMemoryCacheOnClear = trimsMemoryCacheOnClear
        self.makeRequest = makeRequest
        onTaskStarted = nil
    }

    /// A loader that reports the tasks it starts (for tests).
    init(
        pipeline: ImagePipeline,
        makeRequest: @escaping @Sendable (KimeNodes.ImageRequest) -> Nuke.ImageRequest,
        onTaskStarted: @escaping @Sendable (ImageTask) -> Void
    ) {
        self.pipeline = pipeline
        trimsMemoryCacheOnClear = true
        self.makeRequest = makeRequest
        self.onTaskStarted = onTaskStarted
    }

    // MARK: - Installing

    /// Makes this loader the loader and cache of every async and multiplex image node created
    /// afterwards (`ImageLoading.set(loader:cache:)`).
    public func install() {
        ImageLoading.set(loader: self, cache: self)
    }

    /// Creates a loader and installs it as Kime's default loader and cache.
    @discardableResult public static func install(
        pipeline: ImagePipeline = .shared,
        trimsMemoryCacheOnClear: Bool = true,
        makeRequest: @escaping @Sendable (KimeNodes.ImageRequest) -> Nuke.ImageRequest = NukeImageLoader
            .defaultRequest(for:)
    ) -> NukeImageLoader {
        let loader = NukeImageLoader(
            pipeline: pipeline,
            trimsMemoryCacheOnClear: trimsMemoryCacheOnClear,
            makeRequest: makeRequest
        )
        loader.install()
        return loader
    }

    // MARK: - Requests

    /// The Nuke request for a Kime request: the URL; the target pixel size as thumbnail options
    /// (aspect fill or fit), so Image I/O decodes at the size the node draws at; the scale; and, when
    /// the Kime request has options that change the image, an image ID that includes them so that
    /// such images get their own cache entries.
    public static func defaultRequest(for request: KimeNodes.ImageRequest) -> Nuke.ImageRequest {
        var nukeRequest = Nuke.ImageRequest(url: request.url, priority: nukePriority(for: request.priority))
        nukeRequest.scale = request.scale
        if let pixelSize = request.targetPixelSize {
            nukeRequest.thumbnail = Nuke.ImageRequest.ThumbnailOptions(
                size: pixelSize,
                unit: .pixels,
                contentMode: request.contentMode == .fit ? .aspectFit : .aspectFill
            )
        }
        let key = request.cacheKey
        if !key.options.isEmpty {
            nukeRequest.imageID = key.original.stringValue
        }
        return nukeRequest
    }

    /// The Nuke request for `request`, at its priority.
    func nukeRequest(for request: KimeNodes.ImageRequest) -> Nuke.ImageRequest {
        var nukeRequest = makeRequest(request)
        nukeRequest.priority = Self.nukePriority(for: request.priority)
        return nukeRequest
    }

    // MARK: - ImageLoader

    /// Runs an `ImageTask` for the request: progress and previews go to the context, the context's
    /// priority to `ImageTask.priority`; cancelling the calling task cancels it.
    public func loadImage(request: KimeNodes.ImageRequest, context: ImageLoadContext) async throws -> KimeNodes
        .ImageResponse {
        let clock = ContinuousClock()
        let start = clock.now
        let nukeRequest = nukeRequest(for: request)
        let task = pipeline.imageTask(with: nukeRequest)
        onTaskStarted?(task)
        context.onPriorityChange { priority in
            task.priority = Self.nukePriority(for: priority)
        }

        let response: Nuke.ImageResponse = try await withTaskCancellationHandler {
            var progress = 0.0
            // `events` always ends with `.finished`, including on cancellation.
            for await event in task.events {
                switch event {
                case .progress(let value):
                    guard value.total > 0 else { continue }
                    progress = min(max(Double(value.fraction), progress), 1)
                    context.report(event: .progress(value: progress))
                case .preview(let preview):
                    context.report(event: .preview(image: preview.image, progress: progress))
                case .finished(.success(let response)):
                    return response
                case .finished(.failure(let error)):
                    throw Self.kimeError(for: error)
                }
            }
            throw CancellationError()
        } onCancel: {
            task.cancel()
        }

        let source = Self.source(of: response, for: request)
        let content = await content(of: response.container, request: request, nukeRequest: nukeRequest)
        return KimeNodes.ImageResponse(
            content: content,
            source: source,
            dataSize: response.container.data?.count,
            duration: start.duration(to: clock.now),
            userInfo: response
        )
    }

    // MARK: - ImageCache

    /// The image in the pipeline's memory cache for the request, if any (previews excluded); an
    /// animation stored by this loader plays.
    public func memoryCachedImage(request: KimeNodes.ImageRequest) -> KimeNodes.ImageResponse? {
        guard let container = pipeline.cache[nukeRequest(for: request)], !container.isPreview else { return nil }
        return KimeNodes.ImageResponse(
            content: Self.cachedContent(of: container, request: request),
            source: .memoryCache
        )
    }

    /// The image from the memory cache, else decoded from the disk cache (and processed as the
    /// request asks), never from the network: an `ImageTask` with `.returnCacheDataDontLoad`.
    /// Cancelling the calling task cancels the lookup and returns nil.
    public func cachedImage(request: KimeNodes.ImageRequest) async -> KimeNodes.ImageResponse? {
        if let response = memoryCachedImage(request: request) {
            return response
        }
        guard !Task.isCancelled else { return nil }
        var nukeRequest = nukeRequest(for: request)
        nukeRequest.options.insert(.returnCacheDataDontLoad)
        let task = pipeline.imageTask(with: nukeRequest)
        let response = await withTaskCancellationHandler {
            try? await task.response
        } onCancel: {
            task.cancel()
        }
        guard let response, !Task.isCancelled else { return nil }
        let content = await content(of: response.container, request: request, nukeRequest: nukeRequest)
        return KimeNodes.ImageResponse(
            content: content,
            source: Self.source(of: response, for: request),
            userInfo: response
        )
    }

    /// Nothing to do: the pipeline caches what it loads.
    public func store(response: KimeNodes.ImageResponse, request: KimeNodes.ImageRequest) {}

    /// Removes the image from the memory cache when `trimsMemoryCacheOnClear` is set.
    public func clearFetchedImage(request: KimeNodes.ImageRequest) {
        guard trimsMemoryCacheOnClear else { return }
        pipeline.cache.removeCachedImage(for: nukeRequest(for: request), caches: .memory)
    }

    // MARK: - Animated images

    /// Formats whose files can hold an animation.
    private static let animatableTypes: Set<AssetType> = [.gif, .png, .webp, .heic, .avif]

    /// What a loaded container shows: its animation (frames at the request's size), or the still.
    /// A thumbnail has no animation, so for a format that can animate the original data is looked
    /// up (GIF: loaded again if need be, through the pipeline's caches; other formats: from the data
    /// cache only) and an animation found is stored in the memory cache with the thumbnail.
    private func content(
        of container: Nuke.ImageContainer,
        request: KimeNodes.ImageRequest,
        nukeRequest: Nuke.ImageRequest
    ) async -> ImageContent {
        if let animation = container.animation {
            return .animated(image: NukeAnimatedImage(source: animation, coverImage: container.image, request: request))
        }
        guard nukeRequest.thumbnail != nil, !container.isPreview, let type = container.type,
              Self.animatableTypes.contains(type) else {
            return .still(image: container.image)
        }
        var dataRequest = nukeRequest
        dataRequest.thumbnail = nil
        dataRequest.processors = []
        if type != .gif {
            guard pipeline.configuration.dataCache != nil else { return .still(image: container.image) }
            dataRequest.options.insert(.returnCacheDataDontLoad)
        }
        guard let (data, _) = try? await pipeline.data(for: dataRequest),
              let animation = AnimatedImageSource(data: data) else {
            return .still(image: container.image)
        }
        let animated = Nuke.ImageContainer(image: container.image, type: type, data: data, animation: animation)
        if request.allowsCaching {
            pipeline.cache[nukeRequest] = animated
        }
        return .animated(image: NukeAnimatedImage(source: animation, coverImage: container.image, request: request))
    }

    /// A memory-cached container's content: the animation stored with it, or the still.
    private static func cachedContent(
        of container: Nuke.ImageContainer,
        request: KimeNodes.ImageRequest
    ) -> ImageContent {
        if let animation = container.animation {
            return .animated(image: NukeAnimatedImage(source: animation, coverImage: container.image, request: request))
        }
        return .still(image: container.image)
    }

    // MARK: - Mapping

    /// Where a Nuke response came from. Nuke does not tell a `URLCache` hit from the network.
    static func source(of response: Nuke.ImageResponse, for request: KimeNodes.ImageRequest) -> ImageSource {
        switch response.cacheType {
        case .memory: .memoryCache
        case .disk: .diskCache
        case nil: request.url.isFileURL ? .file : .network
        }
    }

    /// Kime priority → Nuke priority.
    static func nukePriority(for priority: ImageLoadPriority) -> Nuke.ImageRequest.Priority {
        switch priority {
        case .preload: .low
        case .imminent: .normal
        case .visible: .high
        }
    }

    /// Maps Nuke's errors onto Kime's where they mean the same thing; others are passed through.
    static func kimeError(for error: ImagePipeline.Error) -> any Error {
        if error.isCancelled {
            return CancellationError()
        }
        if case .dataLoadingFailed(let underlying) = error {
            if case .statusCodeUnacceptable(let code)? = underlying as? DataLoader.Error {
                return ImageLoadingError.httpStatus(code: code)
            }
            if let urlError = underlying as? URLError {
                return urlError.code == .cancelled ? CancellationError() : urlError
            }
        }
        switch error {
        case .dataIsEmpty, .decoderNotRegistered, .decodingFailed:
            return ImageLoadingError.undecodableData
        default:
            return error
        }
    }
}
