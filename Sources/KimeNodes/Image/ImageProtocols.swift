import Foundation
import KimeCore
import Synchronization
import UIKit

// MARK: - Responses

/// Where a loaded image came from.
public enum ImageSource: Sendable, Hashable {
    case memoryCache
    case diskCache
    case network
    case file
}

/// The result of an image load, either a still image or an animation.
public enum ImageContent: Sendable {
    case still(image: UIImage)
    case animated(image: any AnimatedImage)

    /// The still image, or the animation's cover image.
    public var image: UIImage? {
        switch self {
        case .still(let image): image
        case .animated(let animatedImage): animatedImage.coverImage
        }
    }

    /// The animation, if this is one.
    public var animatedImage: (any AnimatedImage)? {
        if case .animated(let animatedImage) = self {
            animatedImage
        } else {
            nil
        }
    }
}

/// What a loader or cache returns for a request.
public struct ImageResponse: Sendable {
    public var content: ImageContent
    public var source: ImageSource
    public var dataSize: Int?
    public var duration: Duration?
    public var userInfo: (any Sendable)?

    public init(
        content: ImageContent,
        source: ImageSource,
        dataSize: Int? = nil,
        duration: Duration? = nil,
        userInfo: (any Sendable)? = nil
    ) {
        self.content = content
        self.source = source
        self.dataSize = dataSize
        self.duration = duration
        self.userInfo = userInfo
    }

    public init(
        image: UIImage,
        source: ImageSource,
        dataSize: Int? = nil,
        duration: Duration? = nil,
        userInfo: (any Sendable)? = nil
    ) {
        self.init(
            content: .still(image: image),
            source: source,
            dataSize: dataSize,
            duration: duration,
            userInfo: userInfo
        )
    }

    public var image: UIImage? {
        content.image
    }
}

/// Progress a loader reports while it works.
public enum ImageLoadEvent: Sendable {
    case progress(value: Double)
    case preview(image: UIImage, progress: Double)
}

/// Errors from Kime's image loading.
public enum ImageLoadingError: Error, Sendable, Hashable {
    case undecodableData
    case httpStatus(code: Int)
}

// MARK: - Loader

/// Loads images for async and multiplex image nodes.
public protocol ImageLoader: Sendable {
    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse
}

public extension ImageLoader {
    func startLoading(
        request: ImageRequest,
        onEvent: (@Sendable (ImageLoadEvent) -> Void)? = nil
    ) -> ImageLoadHandle {
        ImageLoadHandle(request: request, loader: self, onEvent: onEvent)
    }

    func image(request: ImageRequest) async throws -> ImageResponse {
        try await startLoading(request: request).response
    }
}

/// What a loader reads and reports while it loads one request.
public final class ImageLoadContext: Sendable {
    private struct State: Sendable {
        var priority: ImageLoadPriority
        var wantsPreviews = false
        var keepsResumeData = false
        var progress: Double = 0
        var isFinished = false
        var priorityHandlers: [@Sendable (ImageLoadPriority) -> Void] = []
    }

    public let request: ImageRequest
    private let state: Mutex<State>
    private let deliveryLock = Mutex(())
    private let onEvent: (@Sendable (ImageLoadEvent) -> Void)?

    public init(request: ImageRequest, onEvent: (@Sendable (ImageLoadEvent) -> Void)? = nil) {
        self.request = request
        state = Mutex(State(priority: request.priority))
        self.onEvent = onEvent
    }

    public var priority: ImageLoadPriority {
        state.withLock { $0.priority }
    }

    public var wantsPreviews: Bool {
        state.withLock { $0.wantsPreviews }
    }

    public var keepsResumeData: Bool {
        state.withLock { $0.keepsResumeData }
    }

    public var progress: Double {
        state.withLock { $0.progress }
    }

    /// Calls `handler` now with the current priority, then on every change until the load ends.
    public func onPriorityChange(handler: @escaping @Sendable (ImageLoadPriority) -> Void) {
        deliveryLock.withLock { _ in
            let current = state.withLock { state -> ImageLoadPriority? in
                guard !state.isFinished else { return nil }
                state.priorityHandlers.append(handler)
                return state.priority
            }
            if let current {
                handler(current)
            }
        }
    }

    /// Reports progress (clamped to 0...1 and never decreasing) or a preview (dropped while not wanted).
    public func report(event: ImageLoadEvent) {
        let forwarded: ImageLoadEvent? = state.withLock { state in
            guard !state.isFinished else { return nil }
            switch event {
            case .progress(let value):
                state.progress = min(max(value, state.progress), 1)
                return .progress(value: state.progress)
            case .preview(let image, let value):
                guard state.wantsPreviews else { return nil }
                state.progress = min(max(value, state.progress), 1)
                return .preview(image: image, progress: state.progress)
            }
        }
        if let forwarded {
            onEvent?(forwarded)
        }
    }

    // MARK: Driven by the handle

    func setPriority(_ priority: ImageLoadPriority) {
        deliveryLock.withLock { _ in
            let handlers = state.withLock { state -> [@Sendable (ImageLoadPriority) -> Void] in
                guard state.priority != priority, !state.isFinished else { return [] }
                state.priority = priority
                return state.priorityHandlers
            }
            for handler in handlers {
                handler(priority)
            }
        }
    }

    func setWantsPreviews(_ wantsPreviews: Bool) {
        state.withLock { $0.wantsPreviews = wantsPreviews }
    }

    func setKeepsResumeData(_ keepsResumeData: Bool) {
        state.withLock { $0.keepsResumeData = keepsResumeData }
    }

    func finish() {
        let handlers = state.withLock { state -> [@Sendable (ImageLoadPriority) -> Void] in
            state.isFinished = true
            defer { state.priorityHandlers = [] }
            return state.priorityHandlers
        }
        withExtendedLifetime(handlers) {}
    }
}

/// A running image load. Repeated cancellation is safe.
public final class ImageLoadHandle: Sendable {
    public let request: ImageRequest
    public let context: ImageLoadContext
    private let task: Task<ImageResponse, any Error>
    private let cancelled = Mutex(false)

    init(request: ImageRequest, loader: some ImageLoader, onEvent: (@Sendable (ImageLoadEvent) -> Void)?) {
        let context = ImageLoadContext(request: request, onEvent: onEvent)
        self.request = request
        self.context = context
        task = Task(priority: Self.taskPriority(for: request.priority)) {
            defer { context.finish() }
            return try await loader.loadImage(request: request, context: context)
        }
    }

    public var priority: ImageLoadPriority {
        get { context.priority }
        set { context.setPriority(newValue) }
    }

    public var wantsPreviews: Bool {
        get { context.wantsPreviews }
        set { context.setWantsPreviews(newValue) }
    }

    public var progress: Double {
        context.progress
    }

    public var isCancelled: Bool {
        cancelled.withLock { $0 }
    }

    public func cancel(keepingResumeData: Bool = false) {
        let first = cancelled.withLock { isCancelled -> Bool in
            defer { isCancelled = true }
            return !isCancelled
        }
        guard first else { return }
        if keepingResumeData {
            context.setKeepsResumeData(true)
        }
        task.cancel()
    }

    public var response: ImageResponse {
        get async throws {
            try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                cancel()
            }
        }
    }

    static func taskPriority(for priority: ImageLoadPriority) -> TaskPriority {
        switch priority {
        case .preload: .utility
        case .imminent: .medium
        case .visible: .userInitiated
        }
    }
}

// MARK: - Cache

/// A cache async and multiplex image nodes consult before loading, keyed by `ImageRequest.cacheKey`.
public protocol ImageCache: Sendable {
    func cachedImage(request: ImageRequest) async -> ImageResponse?
    func memoryCachedImage(request: ImageRequest) -> ImageResponse?
    func store(response: ImageResponse, request: ImageRequest)
    func clearFetchedImage(request: ImageRequest)
}

public extension ImageCache {
    func memoryCachedImage(request: ImageRequest) -> ImageResponse? {
        nil
    }

    func store(response: ImageResponse, request: ImageRequest) {}
    func clearFetchedImage(request: ImageRequest) {}
}

// MARK: - Retry policy

/// A failed attempt, passed to an `ImageRetryPolicy`.
public struct ImageLoadFailure: Sendable {
    public let request: ImageRequest
    public let error: any Error
    public let attempt: Int

    public init(request: ImageRequest, error: any Error, attempt: Int) {
        self.request = request
        self.error = error
        self.attempt = attempt
    }
}

/// Determines whether to retry a failed image load and how long to wait. Defaults to `.none`.
public struct ImageRetryPolicy: Sendable {
    public let delay: @Sendable (ImageLoadFailure) -> Duration?

    public init(delay: @escaping @Sendable (ImageLoadFailure) -> Duration?) {
        self.delay = delay
    }

    public static let none = ImageRetryPolicy { _ in nil }

    public static func exponentialBackoff(
        maxAttempts: Int = 3,
        initialDelay: Duration = .milliseconds(500),
        multiplier: Double = 2
    ) -> ImageRetryPolicy {
        ImageRetryPolicy { failure in
            guard failure.attempt < maxAttempts, isTransient(error: failure.error) else { return nil }
            return initialDelay * pow(multiplier, Double(failure.attempt - 1))
        }
    }

    public static func isTransient(error: any Error) -> Bool {
        if let error = error as? ImageLoadingError, case .httpStatus(let code) = error {
            return code == 408 || code == 429 || (500..<600).contains(code)
        }
        guard let error = error as? URLError else { return false }
        switch error.code {
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost, .dnsLookupFailed,
             .notConnectedToInternet, .resourceUnavailable, .badServerResponse, .secureConnectionFailed:
            return true
        default:
            return false
        }
    }
}

// MARK: - Animated images

/// An animated image an image node can play.
public protocol AnimatedImage: AnyObject, Sendable {
    var coverImage: UIImage? { get }
    var frameCount: Int { get }
    var loopCount: Int { get }
    func duration(index: Int) -> CFTimeInterval
    func frame(index: Int) async -> CGImage?
    var totalDuration: CFTimeInterval { get }
    var bytesPerFrame: Int { get }
}

public extension AnimatedImage {
    var totalDuration: CFTimeInterval {
        (0..<max(frameCount, 0)).reduce(0) { $0 + duration(index: $1) }
    }

    var bytesPerFrame: Int {
        guard let cgImage = coverImage?.cgImage else { return 0 }
        return cgImage.bytesPerRow * cgImage.height
    }
}

// MARK: - Default providers

/// The default providers for image nodes created without an explicit loader or cache.
public enum ImageLoading {
    public static var loader: any ImageLoader {
        // Call provider outside the non-recursive lock.
        let provider = providers.withLock { $0.loader }
        return provider()
    }

    public static var cache: (any ImageCache)? {
        let provider = providers.withLock { $0.cache }
        return provider()
    }

    public static func set(
        loader: @escaping @Sendable () -> any ImageLoader,
        cache: @escaping @Sendable () -> (any ImageCache)?
    ) {
        providers.withLock { $0 = Providers(loader: loader, cache: cache) }
    }

    public static func set(loader: any ImageLoader, cache: (any ImageCache)?) {
        set(loader: { loader }, cache: { cache })
    }

    struct Providers: Sendable {
        var loader: @Sendable () -> any ImageLoader
        var cache: @Sendable () -> (any ImageCache)?
    }

    private static let providers = Mutex(Providers(loader: { URLSessionImageLoader.shared }, cache: { nil }))
}
