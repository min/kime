import Foundation
@testable import KimeNodes
import KimeTestSupport
import Synchronization
import UIKit

// Group: I (images). Test-only helpers shared by the image suites: hand-written fakes for the
// `ImageLoader` / `ImageCache` protocols (replacing upstream's OCMock downloader and cache mocks), a
// fake animated image (upstream `ASTestAnimatedImage`), multiplex data source / delegate recorders,
// a `URLProtocol` stub for `URLSessionImageLoader`, and image factories.

// MARK: - Images

enum ImageTestImages {
    /// Upstream `TestResources/logo-square.png` (1175 x 1175 px).
    static var logoSquareURL: URL {
        Fixtures.resource("logo-square.png")
    }

    /// Upstream `TestResources/logo-square-black.png` (grayscale variant).
    static var logoSquareBlackURL: URL {
        Fixtures.resource("logo-square-black.png")
    }

    /// Upstream `-testImage` / `-_testImage`: `+[UIImage imageWithContentsOfFile:]` of logo-square.png.
    static func logoSquare() -> UIImage {
        UIImage(contentsOfFile: logoSquareURL.path) ?? UIImage()
    }

    /// Upstream `-testGrayscaleImage`.
    static func logoSquareBlack() -> UIImage {
        UIImage(contentsOfFile: logoSquareBlackURL.path) ?? UIImage()
    }

    /// The PNG bytes of logo-square.png.
    static func logoSquareData() -> Data {
        (try? Data(contentsOf: logoSquareURL)) ?? Data()
    }

    /// A solid image of `size` points at `scale` (upstream `makeImageWithColor` used scale 0 = screen).
    static func solid(_ color: UIColor, size: CGSize, scale: CGFloat = 1, opaque: Bool = false) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = opaque
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }
}

// MARK: - Polling

/// Poll on the caller's actor. UI tests must give main-actor providers a chance to run,
/// while URL protocol tests must be able to open their gates independently of the UI.
@discardableResult func imageEventually(
    timeout: Duration = .seconds(10),
    isolation: isolated (any Actor)? = #isolation,
    _ condition: @Sendable () -> Bool
) async -> Bool {
    // As `waitUntil`: gives up only after the timeout has passed and the condition was polled as
    // often as an idle machine would have allowed, so a starved test does not time out spuriously.
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    let minimumPolls = Int(timeout / .milliseconds(5))
    var polls = 0
    while !condition() {
        if clock.now > deadline, polls >= minimumPolls {
            return false
        }
        polls += 1
        try? await Task.sleep(for: .milliseconds(5))
    }
    return true
}

// MARK: - Fake loader

/// A controllable `ImageLoader` recording every request, priority change and cancellation in order
/// (replaces upstream's OCMock downloader mocks and `ASTestImageDownloader`). Loads are identified by
/// their index in `requests`.
final class ImageFakeLoader: ImageLoader {
    /// What `loadImage(for:context:)` does with a request.
    enum Behaviour: Sendable {
        /// Wait until the test finishes or fails the load, or until it is cancelled.
        case hang
        /// Report these events, then return the response.
        case respond([ImageLoadEvent], ImageResponse)
        /// Throw this error.
        case fail(any Error)
    }

    /// One recorded event, in order.
    enum LogEntry: Sendable, Equatable {
        case started(Int)
        /// A priority delivered to the load's `onPriorityChange` handler (the first is the priority
        /// at registration).
        case priority(ImageLoadPriority, Int)
        /// The load's task was cancelled; whether the node asked to keep resume data.
        case cancelled(Int, keepsResumeData: Bool)
        case finished(Int)
    }

    private struct State: Sendable {
        var requests: [ImageRequest] = []
        var contexts: [ImageLoadContext] = []
        var continuations: [Int: CheckedContinuation<ImageResponse, any Error>] = [:]
        var log: [LogEntry] = []
    }

    private let state = Mutex(State())
    private let behaviour: @Sendable (ImageRequest, Int) -> Behaviour

    init(behaviour: @escaping @Sendable (ImageRequest, Int) -> Behaviour = { _, _ in .hang }) {
        self.behaviour = behaviour
    }

    convenience init(_ behaviour: Behaviour) {
        self.init(behaviour: { _, _ in behaviour })
    }

    /// A loader that answers every request with `image` from `source`.
    convenience init(image: UIImage, source: ImageSource = .network) {
        self.init(.respond([], ImageResponse(image: image, source: source)))
    }

    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse {
        let index = state.withLock { state -> Int in
            state.requests.append(request)
            state.contexts.append(context)
            state.log.append(.started(state.requests.count - 1))
            return state.requests.count - 1
        }
        context.onPriorityChange { [weak self] priority in
            self?.state.withLock { $0.log.append(.priority(priority, index)) }
        }
        switch behaviour(request, index) {
        case .respond(let events, let response):
            for event in events {
                context.report(event: event)
            }
            state.withLock { $0.log.append(.finished(index)) }
            return response
        case .fail(let error):
            state.withLock { $0.log.append(.finished(index)) }
            throw error
        case .hang:
            return try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { continuation in
                    let cancelledEarly = state.withLock { state -> Bool in
                        if state.log
                            .contains(where: {
                                if case .cancelled(index, _) = $0 {
                                    true
                                } else {
                                    false
                                }
                            }) {
                            return true
                        }
                        state.continuations[index] = continuation
                        return false
                    }
                    if cancelledEarly {
                        continuation.resume(throwing: CancellationError())
                    }
                }
            } onCancel: {
                let continuation = state.withLock { state in
                    state.log.append(.cancelled(index, keepsResumeData: context.keepsResumeData))
                    return state.continuations.removeValue(forKey: index)
                }
                continuation?.resume(throwing: CancellationError())
            }
        }
    }

    // MARK: Inspection

    var requests: [ImageRequest] {
        state.withLock { $0.requests }
    }

    var contexts: [ImageLoadContext] {
        state.withLock { $0.contexts }
    }

    var log: [LogEntry] {
        state.withLock { $0.log }
    }

    /// How many times load `index` was cancelled.
    func cancellationCount(_ index: Int) -> Int {
        log.count(where: {
            if case .cancelled(index, _) = $0 {
                true
            } else {
                false
            }
        })
    }

    /// Whether load `index` was cancelled.
    func wasCancelled(_ index: Int) -> Bool {
        cancellationCount(index) > 0
    }

    /// The priorities delivered to load `index`, in order.
    func priorities(_ index: Int) -> [ImageLoadPriority] {
        log.compactMap {
            if case .priority(let priority, index) = $0 {
                priority
            } else {
                nil
            }
        }
    }

    /// Waits until at least `count` loads started; returns the requests (empty on timeout).
    func waitForRequests(
        _ count: Int,
        timeout: Duration = .seconds(10),
        isolation: isolated (any Actor)? = #isolation
    ) async -> [ImageRequest] {
        let reached = await imageEventually(timeout: timeout, isolation: isolation) { self.requests.count >= count }
        return reached ? requests : []
    }

    // MARK: Driving hanging loads

    func report(_ event: ImageLoadEvent, to index: Int) {
        let context = state.withLock { $0.contexts.indices.contains(index) ? $0.contexts[index] : nil }
        context?.report(event: event)
    }

    func finish(_ index: Int, with response: ImageResponse) {
        let continuation = state.withLock { state in
            state.log.append(.finished(index))
            return state.continuations.removeValue(forKey: index)
        }
        continuation?.resume(returning: response)
    }

    func finish(_ index: Int, with image: UIImage, source: ImageSource = .network) {
        finish(index, with: ImageResponse(image: image, source: source))
    }

    func fail(_ index: Int, with error: any Error) {
        let continuation = state.withLock { state in
            state.log.append(.finished(index))
            return state.continuations.removeValue(forKey: index)
        }
        continuation?.resume(throwing: error)
    }
}

/// A loader that returns at once without an image source of its own, to observe defaults.
struct ImageMinimalLoader: ImageLoader {
    let image: UIImage
    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse {
        ImageResponse(image: image, source: .network)
    }
}

// MARK: - Fake cache

/// A recording `ImageCache` keyed by `ImageRequest.cacheKey` (replaces upstream `ASTestImageCache`
/// and the OCMock cache mocks).
final class ImageFakeCache: ImageCache {
    enum Call: Sendable, Equatable {
        case cachedImage(ImageRequest)
        case memoryCachedImage(ImageRequest)
        case store(ImageRequest)
        case clearFetchedImage(ImageRequest)
    }

    private struct State: Sendable {
        var responses: [ImageCacheKey: ImageResponse] = [:]
        var memoryResponses: [ImageCacheKey: ImageResponse] = [:]
        var calls: [Call] = []
    }

    private let state = Mutex(State())
    /// When true, `cachedImage(for:)` waits until its task is cancelled, then returns nil.
    let hangsUntilCancelled: Bool
    /// When true, `store(_:for:)` keeps the response for later lookups (memory and asynchronous).
    let keepsStoredResponses: Bool

    /// A cache holding `images` for whole-image requests of their URLs (`ImageRequest(url:)`), and
    /// `responses` / `memoryResponses` by key.
    init(
        images: [URL: UIImage] = [:],
        synchronousImages: [URL: UIImage] = [:],
        responses: [ImageCacheKey: ImageResponse] = [:],
        memoryResponses: [ImageCacheKey: ImageResponse] = [:],
        hangsUntilCancelled: Bool = false,
        keepsStoredResponses: Bool = false
    ) {
        self.hangsUntilCancelled = hangsUntilCancelled
        self.keepsStoredResponses = keepsStoredResponses
        state.withLock { state in
            state.responses = responses
            state.memoryResponses = memoryResponses
            for (url, image) in images {
                state.responses[ImageRequest(url: url).cacheKey] = ImageResponse(image: image, source: .diskCache)
            }
            for (url, image) in synchronousImages {
                state.memoryResponses[ImageRequest(url: url).cacheKey] = ImageResponse(
                    image: image,
                    source: .memoryCache
                )
            }
        }
    }

    func cachedImage(request: ImageRequest) async -> ImageResponse? {
        let response = state.withLock { state in
            state.calls.append(.cachedImage(request))
            return state.responses[request.cacheKey] ?? state.memoryResponses[request.cacheKey]
        }
        if hangsUntilCancelled {
            try? await Task.sleep(for: .seconds(60))
            return nil
        }
        return response
    }

    func memoryCachedImage(request: ImageRequest) -> ImageResponse? {
        state.withLock { state in
            state.calls.append(.memoryCachedImage(request))
            return state.memoryResponses[request.cacheKey]
        }
    }

    func store(response: ImageResponse, request: ImageRequest) {
        state.withLock { state in
            state.calls.append(.store(request))
            if keepsStoredResponses {
                var stored = response
                stored.source = .memoryCache
                state.memoryResponses[request.cacheKey] = stored
            }
        }
    }

    func clearFetchedImage(request: ImageRequest) {
        state.withLock { $0.calls.append(.clearFetchedImage(request)) }
    }

    var calls: [Call] {
        state.withLock { $0.calls }
    }

    /// The URLs passed to the asynchronous lookup, in order.
    var asynchronousLookups: [URL] {
        calls.compactMap {
            if case .cachedImage(let request) = $0 {
                request.url
            } else {
                nil
            }
        }
    }

    /// The requests passed to `store(_:for:)`, in order.
    var stores: [ImageRequest] {
        calls.compactMap {
            if case .store(let request) = $0 {
                request
            } else {
                nil
            }
        }
    }

    /// The keys of the stored responses (when `keepsStoredResponses`).
    var storedKeys: Set<ImageCacheKey> {
        state.withLock { Set($0.memoryResponses.keys) }
    }
}

/// A cache implementing only the required member, to observe the protocol's defaults.
struct ImageMinimalCache: ImageCache {
    func cachedImage(request: ImageRequest) async -> ImageResponse? {
        nil
    }
}

// MARK: - Fake animated image

/// Upstream `ASTestAnimatedImage`: by default a 5-frame, 1 s, forever-looping image. Frames are
/// distinct 1 x 1 images decoded asynchronously; every request records its index and whether it ran
/// on the main thread. With `holdsFrames`, `frame(at:)` waits until `releaseFrames()`.
final class ImageFakeAnimatedImage: AnimatedImage {
    struct FrameRequest: Sendable, Equatable {
        let index: Int
        let onMainThread: Bool
    }

    private struct State: Sendable {
        var requests: [FrameRequest] = []
        var isHolding: Bool
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    let coverImage: UIImage?
    let frameCount: Int
    let loopCount: Int
    let frameDuration: CFTimeInterval
    /// The frame images, by index.
    let frames: [CGImage]
    private let state: Mutex<State>

    init(frameCount: Int = 5, frameDuration: CFTimeInterval = 0.2, loopCount: Int = 0, holdsFrames: Bool = false) {
        self.frameCount = frameCount
        self.frameDuration = frameDuration
        self.loopCount = loopCount
        frames = (0..<frameCount).map { index in
            ImageTestImages.solid(
                UIColor(white: CGFloat(index) / CGFloat(max(frameCount, 1)), alpha: 1),
                size: CGSize(width: 1, height: 1)
            ).cgImage!
        }
        coverImage = frames.first.map { UIImage(cgImage: $0) }
        state = Mutex(State(isHolding: holdsFrames))
    }

    func duration(index: Int) -> CFTimeInterval {
        frameDuration
    }

    func frame(index: Int) async -> CGImage? {
        let mustWait = state.withLock { state -> Bool in
            state.requests.append(FrameRequest(index: index, onMainThread: pthread_main_np() != 0))
            return state.isHolding
        }
        if mustWait {
            await withCheckedContinuation { continuation in
                let resumeNow = state.withLock { state -> Bool in
                    guard state.isHolding else { return true }
                    state.waiters.append(continuation)
                    return false
                }
                if resumeNow {
                    continuation.resume()
                }
            }
        }
        return frames.indices.contains(index) ? frames[index] : nil
    }

    /// Lets held frame requests complete.
    func releaseFrames() {
        let waiters = state.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.isHolding = false
            defer { state.waiters = [] }
            return state.waiters
        }
        for waiter in waiters {
            waiter.resume()
        }
    }

    /// Every frame request, in order.
    var frameRequests: [FrameRequest] {
        state.withLock { $0.requests }
    }
}

// MARK: - Multiplex source provider / event recorder

/// A recording multiplex source provider (replaces upstream's strict OCMock data source).
@MainActor final class ImageFakeMultiplexDataSource {
    enum Call: Equatable {
        case source(ImageIdentifier)
        case image(ImageIdentifier)
        case url(ImageIdentifier)
    }

    var calls: [Call] = []
    var imageProvider: (ImageIdentifier) -> UIImage? = { _ in nil }
    var urlProvider: (ImageIdentifier) -> URL? = { _ in nil }

    init() {}

    func attach(to node: MultiplexImageNode) {
        node.sourceProvider = { [weak self] identifier in
            self?.source(for: identifier)
        }
    }

    func source(for imageIdentifier: ImageIdentifier) -> MultiplexImageSource? {
        calls.append(.source(imageIdentifier))
        if let image = imageProvider(imageIdentifier) {
            calls.append(.image(imageIdentifier))
            return .image(image: image)
        }
        if let url = urlProvider(imageIdentifier) {
            calls.append(.url(imageIdentifier))
            return .url(url: url)
        }
        return nil
    }

    var sourceCalls: [ImageIdentifier] {
        calls.compactMap {
            if case .source(let identifier) = $0 {
                identifier
            } else {
                nil
            }
        }
    }

    var imageCalls: [ImageIdentifier] {
        calls.compactMap {
            if case .image(let identifier) = $0 {
                identifier
            } else {
                nil
            }
        }
    }

    var urlCalls: [ImageIdentifier] {
        calls.compactMap {
            if case .url(let identifier) = $0 {
                identifier
            } else {
                nil
            }
        }
    }
}

/// A recording multiplex event observer (replaces upstream's OCMock delegate).
@MainActor final class ImageFakeMultiplexDelegate {
    enum Event: Equatable {
        case didStartDownload(ImageIdentifier)
        case didUpdateProgress(Double, ImageIdentifier)
        /// Whether the new / previous image was non-nil, and the identifiers.
        case didUpdateImage(hasImage: Bool, ImageIdentifier?, hadPreviousImage: Bool, ImageIdentifier?)
        case didFinishDownloading(ImageIdentifier, failed: Bool)
        case didDisplay(ImageIdentifier?)
        case didFinishDisplay
    }

    var events: [Event] = []

    init() {}

    func attach(to node: MultiplexImageNode) {
        node.onEvent = { [weak self] event in
            guard let self else { return }
            switch event {
            case .didStartDownload(let identifier):
                events.append(.didStartDownload(identifier))
            case .didUpdateDownloadProgress(let progress, let identifier):
                events.append(.didUpdateProgress(progress, identifier))
            case .didFinishDownload(let identifier, let error):
                events.append(.didFinishDownloading(identifier, failed: error != nil))
            case .didUpdateImage(let image, let identifier, let previousImage, let previousIdentifier):
                events.append(.didUpdateImage(
                    hasImage: image != nil,
                    identifier,
                    hadPreviousImage: previousImage != nil,
                    previousIdentifier
                ))
            case .didDisplayUpdatedImage(_, let identifier):
                events.append(.didDisplay(identifier))
            case .didFinishDisplay:
                events.append(.didFinishDisplay)
            }
        }
    }
}

// MARK: - URLProtocol stub

/// A `URLProtocol` serving registered responses to a `URLSession` whose configuration lists it in
/// `protocolClasses`. It has no stored state: everything lives in the static, lock-guarded
/// `registry`, keyed by URL (each test uses unique URLs), so no unsafe annotation is needed.
final class ImageStubURLProtocol: URLProtocol {
    /// The response for one URL.
    struct Stub: Sendable {
        var statusCode = 200
        /// The body, delivered chunk by chunk.
        var chunks: [Data] = []
        /// When false, the body is delivered but loading never finishes (until stopped).
        var completes = true
        /// When true, `startLoading` waits for `openGate(for:)` (or `stopLoading`) before responding.
        var waitsForGate = false
    }

    /// What happened to one URL.
    struct Record: Sendable {
        var startCount = 0
        var stopCount = 0
        /// `URLSessionTask.priority` seen at each start.
        var startPriorities: [Float] = []
        var gateOpen = false
    }

    private struct Entry: Sendable {
        var stub: Stub
        var record = Record()
    }

    private static let registry = Mutex<[URL: Entry]>([:])

    /// A fresh URL unique to the calling test.
    static func uniqueURL(_ name: String = "image.png") -> URL {
        URL(string: "https://kime-image-stub.invalid/\(UUID().uuidString)/\(name)")!
    }

    static func register(_ stub: Stub, for url: URL) {
        registry.withLock { $0[url] = Entry(stub: stub) }
    }

    static func record(for url: URL) -> Record {
        registry.withLock { $0[url]?.record ?? Record() }
    }

    static func openGate(for url: URL) {
        registry.withLock { $0[url]?.record.gateOpen = true }
    }

    /// A session configuration routing every request through this stub.
    static func makeConfiguration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ImageStubURLProtocol.self]
        return configuration
    }

    override class func canInit(with request: URLRequest) -> Bool {
        guard let url = request.url else { return false }
        return registry.withLock { $0[url] != nil }
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let priority = task?.priority ?? -1
        let entry = Self.registry.withLock { registry -> Entry? in
            registry[url]?.record.startCount += 1
            registry[url]?.record.startPriorities.append(priority)
            return registry[url]
        }
        guard let stub = entry?.stub else {
            client?.urlProtocol(self, didFailWithError: URLError(.fileDoesNotExist))
            return
        }
        if stub.waitsForGate {
            // startLoading is synchronous: poll the registry until the test opens the gate.
            let deadline = Date(timeIntervalSinceNow: request.timeoutInterval)
            while Date() < deadline {
                let record = Self.record(for: url)
                if record.gateOpen || record.stopCount > 0 {
                    break
                }
                Thread.sleep(forTimeInterval: 0.005)
            }
            let record = Self.record(for: url)
            guard record.stopCount == 0 else { return }
            guard record.gateOpen else {
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            }
        }
        let length = stub.chunks.reduce(0) { $0 + $1.count }
        let response = HTTPURLResponse(
            url: url, statusCode: stub.statusCode, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Length": "\(length)", "Content-Type": "image/png"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        for chunk in stub.chunks {
            client?.urlProtocol(self, didLoad: chunk)
        }
        if stub.completes {
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {
        guard let url = request.url else { return }
        Self.registry.withLock { $0[url]?.record.stopCount += 1 }
    }
}

extension Data {
    /// The data split into `count` nearly equal chunks.
    func imageTestChunks(_ count: Int) -> [Data] {
        guard count > 1, !isEmpty else { return [self] }
        let size = (self.count + count - 1) / count
        return stride(from: 0, to: self.count, by: size).map { subdata(in: $0..<Swift.min($0 + size, self.count)) }
    }
}
