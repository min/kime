import Foundation
@testable import KimeNodes
import Synchronization
import Testing
import UIKit

// Group: I (images). New tests for the `ImageLoader` / `ImageCache` / `AnimatedImage` contract
// (upstream ASImageProtocols.h had no tests): the load handle (response, cancellation exactly once,
// resume data, progress and previews), the load context (priority delivered at registration and on
// every change, including a change made before the loader registers), the cache defaults, the
// retry policies, the animated-image defaults and the default providers.

private func testURL(_ name: String = "image") -> URL {
    URL(string: "https://example.com/\(name).png")!
}

/// A loader that waits for `gate` before registering its priority handler, to show that a priority
/// set in the meantime is not lost (gap 4).
private final class LateRegisteringLoader: ImageLoader {
    let gate = Mutex(false)
    let delivered = Mutex<[ImageLoadPriority]>([])

    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse {
        while !gate.withLock({ $0 }) {
            try await Task.sleep(for: .milliseconds(2))
        }
        context.onPriorityChange { priority in self.delivered.withLock { $0.append(priority) } }
        return ImageResponse(image: ImageTestImages.solid(.red, size: CGSize(width: 1, height: 1)), source: .network)
    }
}

/// An animated image implementing only the required members, to observe the protocol's defaults.
private final class ImageMinimalAnimatedImage: AnimatedImage {
    let coverImage: UIImage? = ImageTestImages.solid(.red, size: CGSize(width: 4, height: 2))
    let frameCount = 3
    let loopCount = 0
    func duration(index: Int) -> CFTimeInterval {
        Double(index + 1) * 0.1
    }

    func frame(index: Int) async -> CGImage? {
        nil
    }
}

@Suite(.timeLimit(.minutes(1))) struct ImageLoaderProtocolTests {
    // new: `image(for:)` returns the loader's response, source and user info included
    @Test func imageForReturnsTheResponse() async throws {
        let image = ImageTestImages.solid(.blue, size: CGSize(width: 3, height: 4))
        let loader = ImageFakeLoader(.respond(
            [.progress(value: 0.3)],
            ImageResponse(image: image, source: .diskCache, dataSize: 12, userInfo: "info")
        ))
        let response = try await loader.image(request: ImageRequest(url: testURL()))
        #expect(response.image === image)
        #expect(response.source == .diskCache)
        #expect(response.dataSize == 12)
        #expect(response.userInfo as? String == "info")
    }

    // new: `image(for:)` rethrows the loader's error
    @Test func imageForRethrowsLoadError() async {
        let loader = ImageFakeLoader(.fail(ImageLoadingError.httpStatus(code: 500)))
        await #expect(throws: ImageLoadingError.httpStatus(code: 500)) {
            _ = try await loader.image(request: ImageRequest(url: testURL()))
        }
    }

    // new: cancelling the task awaiting `image(for:)` cancels the load and throws CancellationError
    @Test func cancellingAwaitingTaskCancelsLoad() async throws {
        let loader = ImageFakeLoader(.hang)
        let task = Task { try await loader.image(request: ImageRequest(url: testURL())) }
        try #require(await loader.waitForRequests(1).count == 1)

        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(await imageEventually { loader.wasCancelled(0) })
    }

    // new: cancelling a handle twice cancels the load once; the first call's resume wish is kept
    @Test func handleCancelsExactlyOnce() async throws {
        let loader = ImageFakeLoader(.hang)
        let handle = loader.startLoading(request: ImageRequest(url: testURL()))
        try #require(await loader.waitForRequests(1).count == 1)

        handle.cancel(keepingResumeData: true)
        handle.cancel()
        handle.cancel(keepingResumeData: false)

        #expect(handle.isCancelled)
        await #expect(throws: CancellationError.self) { _ = try await handle.response }
        #expect(await imageEventually { loader.wasCancelled(0) })
        #expect(loader.cancellationCount(0) == 1)
        #expect(loader.log.contains(.cancelled(0, keepsResumeData: true)))
    }

    // new: a load that finishes is not cancelled, and the handle's response can be awaited twice
    @Test func finishedLoadIsNotCancelled() async throws {
        let image = ImageTestImages.solid(.green, size: CGSize(width: 1, height: 1))
        let loader = ImageFakeLoader(.hang)
        let handle = loader.startLoading(request: ImageRequest(url: testURL()))
        try #require(await loader.waitForRequests(1).count == 1)
        loader.finish(0, with: image)

        #expect(try await handle.response.image === image)
        #expect(try await handle.response.image === image)
        #expect(!loader.wasCancelled(0))
        #expect(!handle.isCancelled)
    }

    // new: progress is clamped and never decreases; previews arrive only while wanted
    @Test func progressAndPreviewEvents() async throws {
        let preview = ImageTestImages.solid(.gray, size: CGSize(width: 1, height: 1))
        let loader = ImageFakeLoader(.hang)
        let events = Mutex<[String]>([])
        let handle = loader.startLoading(request: ImageRequest(url: testURL())) { event in
            let entry = switch event {
            case .progress(let value): "progress \(value)"
            case .preview(let image, let value): "preview \(image === preview) \(value)"
            }
            events.withLock { $0.append(entry) }
        }
        try #require(await loader.waitForRequests(1).count == 1)

        loader.report(.progress(value: 0.25), to: 0)
        loader.report(.preview(image: preview, progress: 0.4), to: 0) // not wanted: dropped
        handle.wantsPreviews = true
        loader.report(.preview(image: preview, progress: 0.5), to: 0)
        loader.report(.progress(value: 0.3), to: 0) // lower than before: stays at 0.5
        loader.report(.progress(value: 7), to: 0) // clamped
        loader.finish(0, with: preview)
        _ = try await handle.response
        loader.report(.progress(value: 1), to: 0) // after the end: dropped

        #expect(events.withLock { $0 } == ["progress 0.25", "preview true 0.5", "progress 0.5", "progress 1.0"])
        #expect(handle.progress == 1)
    }

    // new: the priority handler gets the current priority at registration, then each change in order
    @Test func priorityHandlerGetsCurrentThenChanges() async throws {
        let loader = ImageFakeLoader(.hang)
        let handle = loader.startLoading(request: ImageRequest(url: testURL(), priority: .preload))
        try #require(await loader.waitForRequests(1).count == 1)
        #expect(await imageEventually { loader.priorities(0) == [.preload] })

        handle.priority = .visible
        handle.priority = .visible // unchanged: not delivered again
        handle.priority = .imminent

        #expect(loader.priorities(0) == [.preload, .visible, .imminent])
        #expect(handle.priority == .imminent)
        #expect(loader.contexts[0].priority == .imminent)
        handle.cancel()
    }

    // new: a priority set before the loader registers its handler is the one it receives (gap 4)
    @Test func priorityChangeBeforeRegistrationIsHonoured() async throws {
        let loader = LateRegisteringLoader()
        let handle = loader.startLoading(request: ImageRequest(url: testURL(), priority: .preload))
        handle.priority = .visible
        loader.gate.withLock { $0 = true }
        _ = try await handle.response
        #expect(loader.delivered.withLock { $0 } == [.visible])
    }

    // new: the load task starts at a task priority matching the request's priority
    @Test func taskPriorityFollowsRequestPriority() {
        #expect(ImageLoadHandle.taskPriority(for: .preload) == .utility)
        #expect(ImageLoadHandle.taskPriority(for: .imminent) == .medium)
        #expect(ImageLoadHandle.taskPriority(for: .visible) == .userInitiated)
    }

    // new: priorities are ordered preload < imminent < visible
    @Test func prioritiesAreOrdered() {
        #expect(ImageLoadPriority.preload < .imminent)
        #expect(ImageLoadPriority.imminent < .visible)
        #expect(ImageRequest(url: testURL()).priority == .imminent)
    }

    // new: the optional cache members default to "no memory image" and no-op store / clear
    @Test func cacheDefaultImplementations() async {
        let cache = ImageMinimalCache()
        let request = ImageRequest(url: testURL())
        #expect(cache.memoryCachedImage(request: request) == nil)
        cache.store(response: ImageResponse(image: UIImage(), source: .network), request: request)
        cache.clearFetchedImage(request: request)
        #expect(await cache.cachedImage(request: request) == nil)
    }

    // new: a response's content is a still image or an animation with its cover image
    @Test func responseContent() {
        let image = ImageTestImages.solid(.red, size: CGSize(width: 2, height: 2))
        let still = ImageResponse(image: image, source: .network)
        #expect(still.image === image)
        #expect(still.content.animatedImage == nil)
        let animated = ImageFakeAnimatedImage()
        let response = ImageResponse(content: .animated(image: animated), source: .memoryCache)
        #expect(response.content.animatedImage === animated)
        #expect(response.image === animated.coverImage)
    }

    // new: the animated-image defaults sum the frame durations and size frames from the cover image
    @Test func animatedImageDefaultImplementations() {
        let image = ImageMinimalAnimatedImage()
        #expect(abs(image.totalDuration - 0.6) < 0.0001)
        let cover = image.coverImage!.cgImage!
        #expect(image.bytesPerFrame == cover.bytesPerRow * cover.height)
    }

    // new: the default retry policy never retries
    @Test func defaultRetryPolicyNeverRetries() {
        let failure = ImageLoadFailure(request: ImageRequest(url: testURL()), error: URLError(.timedOut), attempt: 1)
        #expect(ImageRetryPolicy.none.delay(failure) == nil)
    }

    // new: exponential backoff retries transient errors with growing delays, up to the attempt limit
    @Test func exponentialBackoff() {
        let policy = ImageRetryPolicy.exponentialBackoff(
            maxAttempts: 3,
            initialDelay: .milliseconds(100),
            multiplier: 2
        )
        let request = ImageRequest(url: testURL())
        #expect(policy
            .delay(ImageLoadFailure(request: request, error: URLError(.timedOut), attempt: 1)) == .milliseconds(100))
        #expect(policy
            .delay(ImageLoadFailure(request: request, error: ImageLoadingError.httpStatus(code: 503), attempt: 2)) ==
            .milliseconds(200))
        #expect(policy.delay(ImageLoadFailure(request: request, error: URLError(.timedOut), attempt: 3)) == nil)
        #expect(policy
            .delay(ImageLoadFailure(request: request, error: ImageLoadingError.httpStatus(code: 404), attempt: 1)) ==
            nil)
        #expect(policy
            .delay(ImageLoadFailure(request: request, error: ImageLoadingError.undecodableData, attempt: 1)) == nil)
        #expect(ImageRetryPolicy.isTransient(error: ImageLoadingError.httpStatus(code: 429)))
        #expect(ImageRetryPolicy.isTransient(error: URLError(.notConnectedToInternet)))
        #expect(!ImageRetryPolicy.isTransient(error: URLError(.badURL)))
        #expect(!ImageRetryPolicy.isTransient(error: CancellationError()))
    }

    // new: the default providers are `URLSessionImageLoader.shared` and no cache
    @Test func defaultProviders() {
        #expect(ImageLoading.loader as? URLSessionImageLoader === URLSessionImageLoader.shared)
        #expect(ImageLoading.cache == nil)
    }
}
