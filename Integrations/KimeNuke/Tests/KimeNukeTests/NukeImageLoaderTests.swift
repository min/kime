import Foundation
import KimeNodes
@testable import KimeNuke
import Nuke
import Synchronization
import Testing
import UIKit

// `NukeImageLoader` against a scriptable Nuke `DataLoading` (and, for HTTP status handling, the real
// `DataLoader` over a `URLProtocol` stub): nothing leaves the process.

private typealias KimeRequest = KimeNodes.ImageRequest

/// A request option of a test app, part of the cache key.
private enum Variant: ImageRequestOption {
    typealias Value = String
}

@Suite(.timeLimit(.minutes(1))) struct NukeImageLoaderTests {
    let dataLoader = MockDataLoader()

    private func makeLoader(
        diskCache: Bool = false,
        progressive: Bool = false,
        makeRequest: @escaping @Sendable (KimeRequest) -> Nuke.ImageRequest = NukeImageLoader.defaultRequest(for:)
    ) throws -> NukeImageLoader {
        try NukeImageLoader(
            pipeline: makePipeline(loader: dataLoader, diskCache: diskCache, progressive: progressive),
            makeRequest: makeRequest
        )
    }

    // MARK: Loading

    @Test func successReturnsImageAndSource() async throws {
        let url = uniqueURL()
        dataLoader.register(.init(chunks: [TestImages.png(width: 40, height: 30)]), for: url)
        let loader = try makeLoader()

        let response = try await loader.image(request: KimeRequest(url: url))

        #expect(response.image?.pixelSize == CGSize(width: 40, height: 30))
        #expect(response.content.animatedImage == nil)
        #expect(response.source == .network)
        #expect(response.duration != nil)
        let nukeResponse = try #require(response.userInfo as? Nuke.ImageResponse)
        #expect(nukeResponse.request.url == url)
        #expect(dataLoader.record(for: url).starts == 1)
    }

    @Test func httpErrorStatusThrowsKimeError() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(statusCode: 404, body: Data("not found".utf8)), for: url)
        let pipeline = try makePipeline(loader: DataLoader(configuration: StubURLProtocol.configuration()))
        let loader = NukeImageLoader(pipeline: pipeline)

        await #expect(throws: ImageLoadingError.httpStatus(code: 404)) {
            _ = try await loader.image(request: KimeRequest(url: url))
        }
    }

    @Test func undecodableDataThrowsKimeError() async throws {
        let url = uniqueURL()
        dataLoader.register(.init(chunks: [Data("definitely not an image".utf8)]), for: url)
        let loader = try makeLoader()

        await #expect(throws: ImageLoadingError.undecodableData) {
            _ = try await loader.image(request: KimeRequest(url: url))
        }
    }

    @Test func progressIsNonDecreasing() async throws {
        let url = uniqueURL()
        dataLoader.register(.init(chunks: TestImages.png(width: 200, height: 200).chunks(4)), for: url)
        let loader = try makeLoader()
        let recorder = EventRecorder()

        _ = try await loader.startLoading(request: KimeRequest(url: url), onEvent: recorder.handler).response

        let progress = recorder.progress
        #expect(progress.count >= 2)
        #expect(progress == progress.sorted())
        #expect(progress.allSatisfy { (0...1).contains($0) })
        #expect(progress.last == 1)
    }

    @Test func cancellingTheHandleCancelsTheLoadOnce() async throws {
        let url = uniqueURL()
        dataLoader.register(.init(chunks: TestImages.png().chunks(2), completes: false), for: url)
        let loader = try makeLoader()

        let handle = loader.startLoading(request: KimeRequest(url: url))
        #expect(await eventually { dataLoader.record(for: url).starts == 1 })
        handle.cancel()
        handle.cancel()

        await #expect(throws: CancellationError.self) { _ = try await handle.response }
        #expect(await eventually { dataLoader.record(for: url).cancellations == 1 })
    }

    @Test func cancellingTheCallerCancelsTheLoad() async throws {
        let url = uniqueURL()
        dataLoader.register(.init(chunks: TestImages.png().chunks(2), completes: false), for: url)
        let loader = try makeLoader()

        let task = Task { try await loader.image(request: KimeRequest(url: url)) }
        #expect(await eventually { dataLoader.record(for: url).starts == 1 })
        task.cancel()

        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(await eventually { dataLoader.record(for: url).cancellations == 1 })
    }

    @Test func priorityMapping() {
        #expect(NukeImageLoader.nukePriority(for: .preload) == .low)
        #expect(NukeImageLoader.nukePriority(for: .imminent) == .normal)
        #expect(NukeImageLoader.nukePriority(for: .visible) == .high)
    }

    @Test func priorityChangesReachTheRunningTask() async throws {
        let url = uniqueURL()
        dataLoader.register(.init(chunks: [TestImages.png()], completes: false), for: url)
        let started = Mutex<[ImageTask]>([])
        let loader = try NukeImageLoader(
            pipeline: makePipeline(loader: dataLoader),
            makeRequest: NukeImageLoader.defaultRequest(for:),
            onTaskStarted: { task in started.withLock { $0.append(task) } }
        )
        // Changed right after starting, before the loader has registered its handler.
        let handle = loader.startLoading(request: KimeRequest(url: url, priority: .preload))
        handle.priority = .visible
        #expect(await eventually { started.withLock { $0.count } == 1 })
        let task = try #require(started.withLock { $0.first })

        #expect(await eventually { task.priority == .high })
        handle.priority = .imminent
        #expect(task.priority == .normal)
        handle.priority = .preload
        #expect(task.priority == .low)
        handle.cancel()
    }

    @Test func previewsReachTheHandleOnlyWhileWanted() async throws {
        let jpeg = TestImages.progressiveJPEG()
        let half = jpeg.count / 2
        let chunks = [jpeg.prefix(half), jpeg.dropFirst(half)].map { Data($0) }
        let loader = try makeLoader(progressive: true)

        // Wanted: the preview of the first half arrives before the rest is sent.
        let wantedURL = uniqueURL("progressive.jpg")
        dataLoader.register(.init(chunks: chunks, pausesAfterFirstChunk: true), for: wantedURL)
        let wantedRecorder = EventRecorder()
        let wanted = loader.startLoading(request: KimeRequest(url: wantedURL), onEvent: wantedRecorder.handler)
        wanted.wantsPreviews = true
        #expect(await eventually { !wantedRecorder.previews.isEmpty })
        dataLoader.resume(wantedURL)
        _ = try await wanted.response
        #expect(wantedRecorder.previews.first?.pixelSize == CGSize(width: 512, height: 512))

        // Not wanted: nothing reaches the handler.
        let unwantedURL = uniqueURL("progressive.jpg")
        dataLoader.register(.init(chunks: chunks, pausesAfterFirstChunk: true), for: unwantedURL)
        let unwantedRecorder = EventRecorder()
        let unwanted = loader.startLoading(request: KimeRequest(url: unwantedURL), onEvent: unwantedRecorder.handler)
        #expect(await eventually { !unwantedRecorder.progress.isEmpty })
        dataLoader.resume(unwantedURL)
        _ = try await unwanted.response
        #expect(unwantedRecorder.previews.isEmpty)
    }

    // MARK: Target size

    @Test func targetSizeDownsamplesWithThumbnailOptions() async throws {
        let url = uniqueURL()
        dataLoader.register(.init(chunks: [TestImages.png(width: 400, height: 400)]), for: url)
        let loader = try makeLoader()
        let request = KimeRequest(url: url, targetSize: CGSize(width: 50, height: 25), scale: 2, contentMode: .fill)

        let response = try await loader.image(request: request)

        // 100 x 50 px → buckets 108 x 54; a square image filling that is 108 px on each side.
        #expect(response.image?.pixelSize == CGSize(width: 108, height: 108))
        #expect(response.image?.scale == 2)
        let nukeRequest = loader.nukeRequest(for: request)
        #expect(nukeRequest.thumbnail == Nuke.ImageRequest.ThumbnailOptions(
            size: CGSize(width: 108, height: 54),
            unit: .pixels,
            contentMode: .aspectFill
        ))
    }

    @Test func twoSizesOfOneURLCoexistInTheCache() async throws {
        let url = uniqueURL()
        dataLoader.register(.init(chunks: [TestImages.png(width: 400, height: 400)]), for: url)
        let loader = try makeLoader()
        let small = KimeRequest(url: url, targetSize: CGSize(width: 20, height: 20), scale: 1)
        let large = KimeRequest(url: url, targetSize: CGSize(width: 100, height: 100), scale: 2)

        _ = try await loader.image(request: small)
        _ = try await loader.image(request: large)

        #expect(loader.memoryCachedImage(request: small)?.image?.pixelSize == CGSize(
            width: 23,
            height: 23
        )) // 20 px → bucket 23
        #expect(loader.memoryCachedImage(request: large)?.image?.pixelSize == CGSize(width: 216, height: 216))
        #expect(loader.memoryCachedImage(request: KimeRequest(url: url)) == nil, "the whole image was never loaded")
    }

    @Test func cacheRelevantOptionsGetTheirOwnEntries() async throws {
        let url = uniqueURL()
        dataLoader.register(.init(chunks: [TestImages.png(width: 40, height: 40)]), for: url)
        let loader = try makeLoader()
        var dark = KimeRequest(url: url)
        dark.options[Variant.self] = "dark"

        _ = try await loader.image(request: dark)

        #expect(loader.memoryCachedImage(request: dark) != nil)
        #expect(loader.memoryCachedImage(request: KimeRequest(url: url)) == nil)
    }

    // MARK: Cache

    @Test func memoryHitIsReportedAsMemoryCache() throws {
        let url = uniqueURL()
        let loader = try makeLoader()
        let image = TestImages.image(width: 12, height: 8)
        loader.pipeline.cache[loader.nukeRequest(for: KimeRequest(url: url))] = Nuke.ImageContainer(image: image)

        let cached = loader.memoryCachedImage(request: KimeRequest(url: url))

        #expect(cached?.image === image)
        #expect(cached?.source == .memoryCache)
        #expect(dataLoader.record(for: url).starts == 0)
        #expect(loader.memoryCachedImage(request: KimeRequest(url: uniqueURL())) == nil)
    }

    @Test func asynchronousLookupReadsTheDiskCacheWithoutTheNetwork() async throws {
        let url = uniqueURL()
        let loader = try makeLoader(diskCache: true)
        loader.pipeline.cache.storeCachedData(TestImages.png(width: 20, height: 10), for: Nuke.ImageRequest(url: url))
        #expect(loader.memoryCachedImage(request: KimeRequest(url: url)) == nil)

        let cached = await loader.cachedImage(request: KimeRequest(url: url))

        #expect(cached?.image?.pixelSize == CGSize(width: 20, height: 10))
        #expect(cached?.source == .diskCache)
        #expect(dataLoader.record(for: url).starts == 0)
    }

    @Test func loadFromTheDiskCacheIsReportedAsDiskCache() async throws {
        let url = uniqueURL()
        let loader = try makeLoader(diskCache: true)
        loader.pipeline.cache.storeCachedData(TestImages.png(width: 20, height: 10), for: Nuke.ImageRequest(url: url))

        let response = try await loader.image(request: KimeRequest(url: url))

        #expect(response.source == .diskCache)
        #expect(dataLoader.record(for: url).starts == 0)
    }

    @Test func asynchronousMissReturnsNilWithoutTheNetwork() async throws {
        let url = uniqueURL()
        dataLoader.register(.init(chunks: [TestImages.png()]), for: url)
        let loader = try makeLoader(diskCache: true)

        #expect(await loader.cachedImage(request: KimeRequest(url: url)) == nil)
        #expect(dataLoader.record(for: url).starts == 0)
    }

    @Test func cancelledAsynchronousLookupReturnsNil() async throws {
        let url = uniqueURL()
        let loader = try makeLoader(diskCache: true)
        loader.pipeline.cache.storeCachedData(TestImages.png(), for: Nuke.ImageRequest(url: url))

        let lookup = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await loader.cachedImage(request: KimeRequest(url: url))
        }
        #expect(await lookup.value == nil)
    }

    @Test func loadedImageIsServedFromTheMemoryCacheUntilCleared() async throws {
        let url = uniqueURL()
        dataLoader.register(.init(chunks: [TestImages.png()]), for: url)
        let loader = try makeLoader()
        _ = try await loader.image(request: KimeRequest(url: url))

        #expect(loader.memoryCachedImage(request: KimeRequest(url: url)) != nil)
        #expect(await loader.cachedImage(request: KimeRequest(url: url))?.source == .memoryCache)
        #expect(dataLoader.record(for: url).starts == 1)

        loader.clearFetchedImage(request: KimeRequest(url: url))
        #expect(loader.memoryCachedImage(request: KimeRequest(url: url)) == nil)
    }

    @Test func clearingCanBeTurnedOff() throws {
        let url = uniqueURL()
        let loader = try NukeImageLoader(pipeline: makePipeline(loader: dataLoader), trimsMemoryCacheOnClear: false)
        loader.pipeline.cache[loader.nukeRequest(for: KimeRequest(url: url))] = Nuke
            .ImageContainer(image: TestImages.image(
                width: 2,
                height: 2
            ))

        loader.clearFetchedImage(request: KimeRequest(url: url))

        #expect(loader.memoryCachedImage(request: KimeRequest(url: url)) != nil)
    }

    // MARK: Customisation

    @Test func requestHookAddsHeadersAndProcessorsToLoadsAndCacheKeys() async throws {
        let url = uniqueURL()
        dataLoader.register(.init(chunks: [TestImages.png(width: 100, height: 50)]), for: url)
        let loader = try makeLoader { request in
            var urlRequest = URLRequest(url: request.url)
            urlRequest.setValue("Bearer token", forHTTPHeaderField: "Authorization")
            return Nuke.ImageRequest(urlRequest: urlRequest, processors: [.resize(width: 20, unit: .pixels)])
        }

        let response = try await loader.image(request: KimeRequest(url: url))

        #expect(response.image?.pixelSize == CGSize(width: 20, height: 10))
        #expect(dataLoader.record(for: url).headers.first?["Authorization"] == "Bearer token")
        // The memory cache holds the processed image under the processed request's key.
        #expect(loader.memoryCachedImage(request: KimeRequest(url: url))?.image?.pixelSize == CGSize(
            width: 20,
            height: 10
        ))
        #expect(loader.pipeline.cache[Nuke.ImageRequest(url: url)] == nil)
    }

    // MARK: Animated images

    @Test func animatedGIFBecomesAnAnimatedImage() async throws {
        let url = uniqueURL("animated.gif")
        dataLoader.register(.init(chunks: [TestImages.animatedGIF(frames: 3, delay: 0.05)]), for: url)
        let loader = try makeLoader()

        let response = try await loader.image(request: KimeRequest(url: url))

        let animated = try #require(response.content.animatedImage as? NukeAnimatedImage)
        #expect(animated.frameCount == 3)
        #expect(animated.loopCount == 0)
        #expect(abs(animated.totalDuration - 0.15) < 0.001)
        #expect(abs(animated.duration(index: 1) - 0.05) < 0.001)
        #expect(animated.coverImage?.pixelSize == CGSize(width: 16, height: 16))
        let frame = await animated.frame(index: 2)
        #expect(frame?.width == 16)
        #expect(await animated.frame(index: 3) == nil)
    }

    @Test func downsampledAnimatedGIFKeepsItsAnimationAndPlaysFromTheMemoryCache() async throws {
        let url = uniqueURL("animated.gif")
        dataLoader.register(.init(chunks: [TestImages.animatedGIF(frames: 4, delay: 0.05)]), for: url)
        let loader = try makeLoader()
        let request = KimeRequest(url: url, targetSize: CGSize(width: 4, height: 4), scale: 2, contentMode: .fit)

        let response = try await loader.image(request: request)

        let animated = try #require(response.content.animatedImage as? NukeAnimatedImage)
        #expect(animated.frameCount == 4)
        #expect(animated.maxPixelSize == nil, "16 px frames already fit a 16 px bucket")
        let memory = try #require(loader.memoryCachedImage(request: request))
        #expect((memory.content.animatedImage as? NukeAnimatedImage)?.frameCount == 4)
    }

    @Test func animatedFramesAreDecodedAtTheRequestedSize() async throws {
        let gif = TestImages.animatedGIF(frames: 2, delay: 0.1)
        let animated = try #require(NukeAnimatedImage(data: gif, maxPixelSize: 8))
        let frame = await animated.frame(index: 1)
        #expect(frame?.width == 8)
        #expect(animated.bytesPerFrame == 8 * 8 * 4)
        #expect(NukeAnimatedImage(data: TestImages.png()) == nil)
    }
}
