import Foundation
import KimeDisplay
@testable import KimeNodes
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// Group: I (images). New tests for what a network or multiplex image node asks its loader and cache
// for (upstream passed only a URL): the node's size and scale reach the loader and the cache key, two
// sizes of one URL are two cache entries, the source of every load is reported, a priority change
// right after a load starts is honoured, failed loads are retried as `retryPolicy` says, the request
// hook adjusts requests, `shouldCacheImage` reaches the request, a node that grows loads a larger
// image, and an animated image from the memory cache plays.

private func testURL(_ name: String) -> URL {
    URL(string: "https://example.com/\(name).png")!
}

/// Records the loads an async image node reports.
private final class ImageLoadRecorder: Sendable {
    enum Loaded: @unchecked Sendable {
        case still(UIImage, ImageLoadInfo)
        case animated(any AnimatedImage, ImageLoadInfo)

        var info: ImageLoadInfo {
            switch self {
            case .still(_, let info), .animated(_, let info): info
            }
        }
    }

    private let state = Mutex<(loads: [Loaded], errors: [String])>(([], []))

    func attach(to node: AsyncImageNode) {
        node.onImageLoad = { [weak self] image, info in
            self?.state.withLock { $0.loads.append(.still(image, info)) }
        }
        node.onAnimatedImageLoad = { [weak self] animatedImage, info in
            self?.state.withLock { $0.loads.append(.animated(animatedImage, info)) }
        }
        node.onFailure = { [weak self] error in
            self?.state.withLock { $0.errors.append(String(describing: error)) }
        }
    }

    nonisolated var loads: [Loaded] {
        state.withLock { $0.loads }
    }

    nonisolated var errors: [String] {
        state.withLock { $0.errors }
    }
}

/// A request option of a test app, part of the cache key.
private enum Variant: ImageRequestOption {
    typealias Value = String
}

@Suite(.timeLimit(.minutes(1))) @MainActor struct NetworkImageNodeRequestTests {
    /// A node of `size` points at scale 2, filling its bounds.
    private func makeNode(
        cache: (any ImageCache)?,
        loader: any ImageLoader,
        size: CGSize? = CGSize(width: 100, height: 50)
    ) -> AsyncImageNode {
        let node = AsyncImageNode(cache: cache, loader: loader)
        node.contentMode = .scaleAspectFill
        node.contentsScale = 2
        if let size {
            node.frame = CGRect(origin: .zero, size: size)
        }
        return node
    }

    // new: the node's size, scale and content mode reach the loader and the cache key (gap 1, 2)
    @Test func targetSizeReachesLoaderAndCacheKey() async throws {
        let cache = ImageFakeCache()
        let loader = ImageFakeLoader(.hang)
        let node = makeNode(cache: cache, loader: loader)
        node.url = testURL("a")
        node.enterInterfaceState(.preload)

        let request = try #require(await loader.waitForRequests(1).first)
        #expect(request.url == testURL("a"))
        #expect(request.targetSize == CGSize(width: 100, height: 50))
        #expect(request.scale == 2)
        #expect(request.contentMode == .fill)
        #expect(request.targetPixelSize == CGSize(width: 216, height: 108))
        #expect(request.priority == .preload)
        #expect(request.cacheKey.pixelSize == CGSize(width: 216, height: 108))
        // The cache was asked for the same request first.
        #expect(cache.calls.first == .cachedImage(request))

        // A node half as wide asks for another key.
        let narrow = makeNode(cache: cache, loader: loader, size: CGSize(width: 50, height: 50))
        narrow.url = testURL("a")
        narrow.enterInterfaceState(.preload)
        let requests = await loader.waitForRequests(2)
        try #require(requests.count == 2)
        #expect(requests[1].targetPixelSize == CGSize(width: 108, height: 108))
        #expect(requests[1].cacheKey != request.cacheKey)
        #expect(requests[1].cacheKey.original == request.cacheKey.original)
    }

    // new: a content mode that draws the image at its own size asks for the whole image
    @Test func centerContentModeAsksForTheWholeImage() async throws {
        let loader = ImageFakeLoader(.hang)
        let node = makeNode(cache: nil, loader: loader)
        node.contentMode = .center
        node.url = testURL("a")
        node.enterInterfaceState(.preload)

        let request = try #require(await loader.waitForRequests(1).first)
        #expect(request.targetSize == nil)
        #expect(request.targetPixelSize == nil)
        #expect(request.cacheKey == ImageRequest(url: testURL("a")).cacheKey)
    }

    // new: two sizes of one URL are stored under two keys and both stay in the cache (gap 2)
    @Test func twoSizesOfOneURLCoexistInTheCache() async {
        let cache = ImageFakeCache(keepsStoredResponses: true)
        let loader = ImageFakeLoader(behaviour: { request, _ in
            let side = request.targetPixelSize?.width ?? 1
            return .respond(
                [],
                ImageResponse(
                    image: ImageTestImages.solid(.red, size: CGSize(width: side, height: side)),
                    source: .network
                )
            )
        })
        let small = makeNode(cache: cache, loader: loader, size: CGSize(width: 40, height: 40))
        let large = makeNode(cache: cache, loader: loader, size: CGSize(width: 200, height: 200))
        for node in [small, large] {
            node.url = testURL("shared")
            node.enterInterfaceState(.preload)
        }

        #expect(await imageEventually { cache.storedKeys.count == 2 })
        #expect(Set(cache.storedKeys.map(\.url)) == [testURL("shared")])
        #expect(Set(cache.storedKeys.compactMap(\.pixelSize)) == [
            CGSize(width: 91, height: 91),
            CGSize(width: 431, height: 431),
        ])
        #expect(small.image?.size.width == 91)
        #expect(large.image?.size.width == 431)

        // A third node of the small size is served by the memory cache synchronously, at its size.
        let again = makeNode(cache: cache, loader: loader, size: CGSize(width: 40, height: 40))
        again.url = testURL("shared")
        again.displayWillStart(asynchronously: false)
        #expect(again.image?.size.width == 91)
        #expect(loader.requests.count == 2)
    }

    // new: the source of each path is reported: loader, asynchronous cache, memory cache, file (gap 3)
    @Test func sourceIsReportedForEveryPath() async throws {
        let url = testURL("source")
        let image = ImageTestImages.solid(.blue, size: CGSize(width: 2, height: 2))

        // The loader's own source (here: its disk cache) is passed on.
        let fromLoader = makeNode(
            cache: ImageFakeCache(),
            loader: ImageFakeLoader(image: image, source: .diskCache),
            size: nil
        )
        let loaderRecorder = ImageLoadRecorder()
        loaderRecorder.attach(to: fromLoader)
        fromLoader.url = url
        fromLoader.enterInterfaceState(.preload)
        #expect(await imageEventually { loaderRecorder.loads.count == 1 })
        let loaderInfo = try #require(loaderRecorder.loads.first?.info)
        #expect(loaderInfo.source == .diskCache)
        #expect(!loaderInfo.isSynchronousCacheHit)
        #expect(loaderInfo.attempts == 1)
        #expect(loaderInfo.url == url)

        // The node's cache, asynchronously.
        let fromCache = makeNode(cache: ImageFakeCache(images: [url: image]), loader: ImageFakeLoader(.hang), size: nil)
        let cacheRecorder = ImageLoadRecorder()
        cacheRecorder.attach(to: fromCache)
        fromCache.url = url
        fromCache.enterInterfaceState(.preload)
        #expect(await imageEventually { cacheRecorder.loads.count == 1 })
        #expect(cacheRecorder.loads.first?.info.source == .diskCache)

        // The node's memory cache, during a synchronous display.
        let fromMemory = makeNode(
            cache: ImageFakeCache(synchronousImages: [url: image]),
            loader: ImageFakeLoader(.hang),
            size: nil
        )
        let memoryRecorder = ImageLoadRecorder()
        memoryRecorder.attach(to: fromMemory)
        fromMemory.url = url
        fromMemory.displayWillStart(asynchronously: false)
        let memoryInfo = try #require(memoryRecorder.loads.first?.info)
        #expect(memoryInfo.source == .memoryCache)
        #expect(memoryInfo.isSynchronousCacheHit)

        // A file.
        let fromFile = makeNode(cache: nil, loader: ImageFakeLoader(.hang), size: nil)
        fromFile.cachesImage = false
        let fileRecorder = ImageLoadRecorder()
        fileRecorder.attach(to: fromFile)
        fromFile.url = ImageTestImages.logoSquareURL
        fromFile.enterInterfaceState(.preload)
        #expect(await imageEventually { fileRecorder.loads.count == 1 })
        #expect(fileRecorder.loads.first?.info.source == .file)
    }

    // new: a priority change right after the load starts reaches the loader (gap 4)
    @Test func priorityChangeRightAfterStartIsHonoured() async throws {
        let loader = ImageFakeLoader(.hang)
        let node = makeNode(cache: nil, loader: loader)
        node.url = testURL("a")
        node.enterInterfaceState(.preload)
        // In the same main-actor turn: the load task has not run, so there is no handle yet.
        node.enterInterfaceState(.inHierarchy)

        let request = try #require(await loader.waitForRequests(1).first)
        #expect(request.priority == .preload)
        #expect(await imageEventually { loader.priorities(0).last == .visible })
        #expect(loader.contexts[0].priority == .visible)

        node.exitInterfaceState(.inHierarchy)
        #expect(loader.priorities(0).last == .preload)
    }

    // new: priority follows the interface state while loading (upstream priority on visibility)
    @Test func priorityFollowsInterfaceState() async throws {
        let loader = ImageFakeLoader(.hang)
        let node = makeNode(cache: nil, loader: loader)
        node.url = testURL("a")
        node.enterInterfaceState(.preload)
        _ = try #require(await loader.waitForRequests(1).first)
        #expect(await imageEventually { loader.priorities(0) == [.preload] })

        // As upstream, the priority rises to imminent when the display starts.
        node.enterInterfaceState(.display)
        node.displayWillStart(asynchronously: true)
        #expect(loader.priorities(0).last == .imminent)
        node.enterInterfaceState(.inHierarchy)
        #expect(loader.priorities(0).last == .visible)
        #expect(loader.cancellationCount(0) == 0)
    }

    // new: transient failures are retried as the retry policy says, then the image loads (gap 7)
    @Test func retryPolicyRetriesTransientFailures() async {
        let image = ImageTestImages.solid(.green, size: CGSize(width: 2, height: 2))
        let loader = ImageFakeLoader(behaviour: { _, index in
            index < 2 ? .fail(URLError(.timedOut)) : .respond([], ImageResponse(image: image, source: .network))
        })
        let node = makeNode(cache: nil, loader: loader)
        node.retryPolicy = .exponentialBackoff(maxAttempts: 3, initialDelay: .milliseconds(1))
        let recorder = ImageLoadRecorder()
        recorder.attach(to: node)
        node.url = testURL("flaky")
        node.enterInterfaceState(.preload)

        #expect(await imageEventually { recorder.loads.count == 1 })
        #expect(loader.requests.count == 3)
        #expect(Set(loader.requests.map(\.url)) == [testURL("flaky")])
        #expect(recorder.loads.first?.info.attempts == 3)
        #expect(recorder.errors.isEmpty)
        #expect(node.image === image)
    }

    // new: without a retry policy, and for errors that are not transient, a failure is final (gap 7)
    @Test func failuresAreFinalWithoutRetry() async {
        let noRetry = ImageFakeLoader(.fail(URLError(.timedOut)))
        let first = makeNode(cache: nil, loader: noRetry)
        let firstRecorder = ImageLoadRecorder()
        firstRecorder.attach(to: first)
        first.url = testURL("a")
        first.enterInterfaceState(.preload)
        #expect(await imageEventually { firstRecorder.errors.count == 1 })
        #expect(noRetry.requests.count == 1)

        let notFound = ImageFakeLoader(.fail(ImageLoadingError.httpStatus(code: 404)))
        let second = makeNode(cache: nil, loader: notFound)
        second.retryPolicy = .exponentialBackoff(maxAttempts: 5, initialDelay: .milliseconds(1))
        let secondRecorder = ImageLoadRecorder()
        secondRecorder.attach(to: second)
        second.url = testURL("b")
        second.enterInterfaceState(.preload)
        #expect(await imageEventually { secondRecorder.errors.count == 1 })
        #expect(notFound.requests.count == 1)
    }

    // new: a custom retry policy sees each failure with its attempt number
    @Test func customRetryPolicySeesEachFailure() async {
        let seen = Mutex<[Int]>([])
        let loader = ImageFakeLoader(.fail(ImageLoadingError.httpStatus(code: 500)))
        let node = makeNode(cache: nil, loader: loader)
        node.retryPolicy = ImageRetryPolicy { failure in
            seen.withLock { $0.append(failure.attempt) }
            return failure.attempt < 2 ? .zero : nil
        }
        let recorder = ImageLoadRecorder()
        recorder.attach(to: node)
        node.url = testURL("a")
        node.enterInterfaceState(.preload)

        #expect(await imageEventually { recorder.errors.count == 1 })
        #expect(seen.withLock { $0 } == [1, 2])
        #expect(loader.requests.count == 2)
    }

    // new: cancelling during a retry wait stops retrying (the next attempt never starts)
    @Test func cancellingDuringRetryWaitStops() async throws {
        let loader = ImageFakeLoader(.fail(URLError(.timedOut)))
        let node = makeNode(cache: nil, loader: loader)
        node.retryPolicy = .exponentialBackoff(maxAttempts: 3, initialDelay: .seconds(30))
        node.url = testURL("a")
        node.enterInterfaceState(.preload)
        _ = try #require(await loader.waitForRequests(1).first)

        node.url = nil
        #expect(await imageEventually { node.currentRequest == nil })
        #expect(loader.requests.count == 1)
    }

    // new: the request hook adjusts every request before the cache and the loader see it (gap 1)
    @Test func requestModifierAdjustsRequests() async throws {
        let cache = ImageFakeCache()
        let loader = ImageFakeLoader(.hang)
        let node = makeNode(cache: cache, loader: loader)
        node.requestModifier = { request in
            request.options[Variant.self] = "dark"
            request.url = request.url.appending(queryItems: [URLQueryItem(
                name: "w",
                value: "\(Int(request.targetPixelSize?.width ?? 0))"
            )])
        }
        node.url = testURL("a")
        node.enterInterfaceState(.preload)

        let request = try #require(await loader.waitForRequests(1).first)
        #expect(request.url.absoluteString == "https://example.com/a.png?w=216")
        #expect(request.options[Variant.self] == "dark")
        #expect(request.cacheKey.stringValue.hasSuffix(";\(String(reflecting: Variant.self))=dark"))
        #expect(cache.asynchronousLookups == [request.url])
        #expect(node.currentRequest == request)
        // The URL the node was given is unchanged.
        #expect(node.url == testURL("a"))
    }

    // new: `shouldCacheImage = false` reaches the request, and the node does not store the image
    @Test func shouldCacheImageReachesTheRequest() async {
        let cache = ImageFakeCache(keepsStoredResponses: true)
        let loader = ImageFakeLoader(image: ImageTestImages.solid(.red, size: CGSize(width: 1, height: 1)))
        let node = makeNode(cache: cache, loader: loader)
        node.cachesImage = false
        let recorder = ImageLoadRecorder()
        recorder.attach(to: node)
        node.url = testURL("a")
        node.enterInterfaceState(.preload)

        #expect(await imageEventually { recorder.loads.count == 1 })
        #expect(loader.requests.first?.allowsCaching == false)
        #expect(cache.stores.isEmpty)
    }

    // new: a loaded image is stored under its request, and cleared under it on leaving the preload range
    @Test func loadedImageIsStoredAndClearedByRequest() async throws {
        let cache = ImageFakeCache()
        let loader = ImageFakeLoader(image: ImageTestImages.solid(.red, size: CGSize(width: 1, height: 1)))
        let node = makeNode(cache: cache, loader: loader)
        node.enterHierarchyState(.rangeManaged)
        let recorder = ImageLoadRecorder()
        recorder.attach(to: node)
        node.url = testURL("a")
        node.enterInterfaceState(.preload)
        #expect(await imageEventually { recorder.loads.count == 1 })
        let request = try #require(loader.requests.first)
        #expect(cache.stores == [request])
        #expect(node.loadedRequest == request)

        node.exitInterfaceState(.preload)
        #expect(cache.calls.last == .clearFetchedImage(request))
        #expect(node.loadedRequest == nil)
    }

    // new: a node that grows past its image's size bucket loads a larger image, keeping the smaller one meanwhile
    @Test func growingNodeLoadsALargerImage() async throws {
        let loader = ImageFakeLoader(.hang)
        let node = makeNode(cache: nil, loader: loader, size: CGSize(width: 50, height: 50))
        node.url = testURL("a")
        node.enterInterfaceState(.preload)
        _ = try #require(await loader.waitForRequests(1).first)
        let small = ImageTestImages.solid(.red, size: CGSize(width: 108, height: 108))
        loader.finish(0, with: small)
        #expect(await imageEventually { node.image === small })

        // Within the same bucket: nothing to do.
        node.frame = CGRect(x: 0, y: 0, width: 52, height: 52)
        node.layout()
        #expect(loader.requests.count == 1)

        node.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        node.layout()
        let requests = await loader.waitForRequests(2)
        try #require(requests.count == 2)
        #expect(requests[1].targetPixelSize == CGSize(width: 431, height: 431))
        #expect(node.image === small, "the smaller image stays while the larger one loads")

        let large = ImageTestImages.solid(.blue, size: CGSize(width: 431, height: 431))
        loader.finish(1, with: large)
        #expect(await imageEventually { node.image === large })
        #expect(node.loadedRequest == requests[1])
    }

    // new: an animated image in the memory cache plays, and is reported as animated (gap 5)
    @Test func animatedMemoryHitRestoresAnimation() throws {
        let url = testURL("animated")
        let animated = ImageFakeAnimatedImage()
        let cache = ImageFakeCache(memoryResponses: [
            ImageRequest(url: url).cacheKey: ImageResponse(content: .animated(image: animated), source: .memoryCache),
        ])
        let node = makeNode(cache: cache, loader: ImageFakeLoader(.hang), size: nil)
        let recorder = ImageLoadRecorder()
        recorder.attach(to: node)
        node.url = url
        node.displayWillStart(asynchronously: false)

        #expect(node.animatedImage === animated)
        guard case .animated(let reported, let info) = try #require(recorder.loads.first) else {
            Issue.record("the memory hit was reported as a still image")
            return
        }
        #expect(reported === animated)
        #expect(info.source == .memoryCache)
        #expect(info.isSynchronousCacheHit)
    }

    // new: an animated image from the asynchronous cache or the loader plays too (gap 5)
    @Test func animatedResponsesPlay() async {
        let animated = ImageFakeAnimatedImage()
        let loader = ImageFakeLoader(.respond([], ImageResponse(content: .animated(image: animated), source: .network)))
        let node = makeNode(cache: nil, loader: loader)
        let recorder = ImageLoadRecorder()
        recorder.attach(to: node)
        node.url = testURL("animated")
        node.enterInterfaceState(.preload)

        #expect(await imageEventually { recorder.loads.count == 1 })
        #expect(node.animatedImage === animated)
        if case .animated(_, let info) = recorder.loads.first {
            #expect(info.source == .network)
        } else {
            Issue.record("the animated image was reported as a still image")
        }
    }
}

@Suite(.timeLimit(.minutes(1))) @MainActor struct MultiplexImageNodeRequestTests {
    // new: a multiplex node's request carries its size, scale, identifier and modifier; it is cached by request
    @Test func multiplexRequestsCarrySizeAndIdentifier() async throws {
        let cache = ImageFakeCache(keepsStoredResponses: true)
        let loader = ImageFakeLoader(image: ImageTestImages.solid(.red, size: CGSize(width: 4, height: 4)))
        let dataSource = ImageFakeMultiplexDataSource()
        let node = MultiplexImageNode(cache: cache, loader: loader)
        node.contentMode = .scaleAspectFit
        node.contentsScale = 3
        node.frame = CGRect(x: 0, y: 0, width: 40, height: 20)
        dataSource.attach(to: node)
        node.requestModifier = { request in request.options[Variant.self] = "thumb" }
        let identifier = ImageIdentifier(base: "best")
        dataSource.urlProvider = { _ in testURL("best") }
        node.imageIdentifiers = [identifier]
        node.enterInterfaceState(.preload)

        let request = try #require(await loader.waitForRequests(1).first)
        #expect(request.url == testURL("best"))
        #expect(request.targetSize == CGSize(width: 40, height: 20))
        #expect(request.scale == 3)
        #expect(request.contentMode == .fit)
        #expect(request.options[MultiplexImageIdentifierOption.self] == identifier)
        #expect(request.options[Variant.self] == "thumb")
        // The identifier is not part of the key; the modifier's option is.
        #expect(!request.cacheKey.stringValue.contains("MultiplexImageIdentifierOption"))
        #expect(request.cacheKey.stringValue.contains("thumb"))
        #expect(await imageEventually { cache.stores == [request] })
        #expect(await imageEventually { node.loadedImageIdentifier == identifier })
    }

    // new: a multiplex load's priority follows the interface state, including right after it starts (gap 4)
    @Test func multiplexPriorityFollowsInterfaceState() async throws {
        let loader = ImageFakeLoader(.hang)
        let dataSource = ImageFakeMultiplexDataSource()
        let node = MultiplexImageNode(cache: nil, loader: loader)
        dataSource.attach(to: node)
        let identifier = ImageIdentifier(base: "a")
        dataSource.urlProvider = { _ in testURL("a") }
        node.imageIdentifiers = [identifier]
        node.enterInterfaceState(.preload)
        node.enterInterfaceState(.inHierarchy)

        _ = try #require(await loader.waitForRequests(1).first)
        #expect(await imageEventually { loader.priorities(0).last == .visible })
        node.exitInterfaceState(.inHierarchy)
        #expect(loader.priorities(0).last == .preload)
    }

    // new: a multiplex node retries as its retry policy says (gap 7)
    @Test func multiplexRetryPolicy() async {
        let image = ImageTestImages.solid(.green, size: CGSize(width: 2, height: 2))
        let loader = ImageFakeLoader(behaviour: { _, index in
            index == 0 ? .fail(URLError(.networkConnectionLost)) : .respond(
                [],
                ImageResponse(image: image, source: .network)
            )
        })
        let dataSource = ImageFakeMultiplexDataSource()
        let node = MultiplexImageNode(cache: nil, loader: loader)
        dataSource.attach(to: node)
        node.retryPolicy = .exponentialBackoff(maxAttempts: 2, initialDelay: .milliseconds(1))
        let identifier = ImageIdentifier(base: "a")
        dataSource.urlProvider = { _ in testURL("a") }
        node.imageIdentifiers = [identifier]
        node.enterInterfaceState(.preload)

        #expect(await imageEventually { node.loadedImageIdentifier == identifier })
        #expect(loader.requests.count == 2)
        #expect(node.image === image)
    }
}
