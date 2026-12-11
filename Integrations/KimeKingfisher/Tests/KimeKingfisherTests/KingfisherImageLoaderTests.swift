import Foundation
@testable import KimeKingfisher
import KimeNodes
import Kingfisher
import Testing
import UIKit

// `KingfisherImageLoader` against Kingfisher's real downloader and cache, whose session is routed
// through a `URLProtocol` stub: nothing leaves the process.

@Suite(.timeLimit(.minutes(1))) struct KingfisherImageLoaderTests {
    private func makeLoader(
        makeRequest: @escaping @Sendable (KimeNodes.ImageRequest) -> KingfisherImageLoader
            .Request = { .init(url: $0.url) }
    ) throws -> KingfisherImageLoader {
        try KingfisherImageLoader(manager: makeManager(), makeRequest: makeRequest)
    }

    /// Waits until Kingfisher has written `request`'s image to its disk cache.
    private func waitForDisk(_ loader: KingfisherImageLoader, _ request: KimeNodes.ImageRequest) async -> Bool {
        let (source, options) = loader.kingfisherRequest(for: request)
        let identifier = KingfisherParsedOptionsInfo(options).cacheProcessorIdentifier
        let key = identifier.isEmpty ? source.cacheKey : "\(source.cacheKey)@\(identifier)"
        return await eventually { loader.manager.cache.diskStorage.isCached(forKey: key) }
    }

    // MARK: Loading

    @Test func successReturnsImageFromTheNetwork() async throws {
        let url = uniqueURL()
        let png = TestImages.png(width: 40, height: 30)
        StubURLProtocol.register(.init(chunks: [png]), for: url)
        let loader = try makeLoader()

        let response = try await loader.image(request: ImageRequest(url: url))

        #expect(response.image?.pixelSize == CGSize(width: 40, height: 30))
        #expect(response.content.animatedImage == nil)
        #expect(response.source == .network)
        #expect(response.dataSize == png.count)
        let result = try #require(response.userInfo as? RetrieveImageResult)
        #expect(result.cacheType == .none)
        #expect(result.source.url == url)
        #expect(StubURLProtocol.record(for: url).starts == 1)
    }

    @Test func httpErrorStatusThrowsKimeError() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(statusCode: 404, chunks: [Data("not found".utf8)]), for: url)
        let loader = try makeLoader()

        await #expect(throws: ImageLoadingError.httpStatus(code: 404)) {
            _ = try await loader.image(request: ImageRequest(url: url))
        }
    }

    @Test func undecodableDataThrowsKimeError() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [Data("definitely not an image".utf8)]), for: url)
        let loader = try makeLoader()

        await #expect(throws: ImageLoadingError.undecodableData) {
            _ = try await loader.image(request: ImageRequest(url: url))
        }
    }

    @Test func progressIsNonDecreasingAndReachesOne() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: TestImages.png(width: 200, height: 200).chunks(4)), for: url)
        let loader = try makeLoader()
        let recorder = EventRecorder()

        let handle = loader.startLoading(request: ImageRequest(url: url), onEvent: recorder.handler)
        _ = try await handle.response

        let progress = recorder.progress
        #expect(!progress.isEmpty)
        #expect(progress == progress.sorted())
        #expect(progress.allSatisfy { (0...1).contains($0) })
        #expect(progress.last == 1)
        #expect(handle.progress == 1)
    }

    // MARK: Cancellation

    @Test func cancellingTheHandleCancelsTheSessionTask() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png()], completes: false), for: url)
        let loader = try makeLoader()

        let handle = loader.startLoading(request: ImageRequest(url: url))
        #expect(await eventually { StubURLProtocol.record(for: url).starts == 1 })
        handle.cancel()

        await #expect(throws: CancellationError.self) { _ = try await handle.response }
        #expect(await eventually { StubURLProtocol.record(for: url).stops == 1 })
        #expect(loader.inFlightDownload(for: handle.context) == nil)
    }

    @Test func cancellingTheAwaitingTaskCancelsTheSessionTask() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png()], completes: false), for: url)
        let loader = try makeLoader()

        let task = Task { try await loader.image(request: ImageRequest(url: url)) }
        #expect(await eventually { StubURLProtocol.record(for: url).starts == 1 })
        task.cancel()

        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(await eventually { StubURLProtocol.record(for: url).stops == 1 })
    }

    // MARK: Priority

    @Test func priorityMapsOntoTheSessionTask() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png()], completes: false), for: url)
        let loader = try makeLoader()
        let handle = loader.startLoading(request: ImageRequest(url: url, priority: .preload))
        defer { handle.cancel() }

        #expect(await eventually { StubURLProtocol.record(for: url).starts == 1 })
        #expect(StubURLProtocol.record(for: url).startPriorities == [URLSessionTask.lowPriority])
        let download = try #require(loader.inFlightDownload(for: handle.context))
        #expect(await eventually { download.task?.sessionTask != nil })
        let sessionTask = try #require(download.task?.sessionTask?.task)

        handle.priority = .visible
        #expect(sessionTask.priority == URLSessionTask.highPriority)
        handle.priority = .imminent
        #expect(sessionTask.priority == URLSessionTask.defaultPriority)
    }

    @Test func priorityChangeRightAfterStartIsHonoured() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png()], completes: false), for: url)
        let loader = try makeLoader()

        let handle = loader.startLoading(request: ImageRequest(url: url, priority: .preload))
        handle.priority = .visible
        defer { handle.cancel() }

        #expect(await eventually { StubURLProtocol.record(for: url).starts == 1 })
        let download = try #require(loader.inFlightDownload(for: handle.context))
        #expect(await eventually { download.task?.sessionTask?.task.priority == URLSessionTask.highPriority })
    }

    // MARK: Previews

    @Test func previewsOnlyWhileWanted() async throws {
        let jpeg = TestImages.progressiveJPEG()
        let half = jpeg.count / 2
        let chunks = [jpeg.prefix(half), jpeg.dropFirst(half)].map { Data($0) }
        let loader = try makeLoader()

        // Wanted: the preview of the first half arrives before the rest is sent.
        let wantedURL = uniqueURL("progressive.jpg")
        StubURLProtocol.register(.init(chunks: chunks, pausesAfterFirstChunk: true), for: wantedURL)
        let wantedRecorder = EventRecorder()
        let wanted = loader.startLoading(request: ImageRequest(url: wantedURL), onEvent: wantedRecorder.handler)
        wanted.wantsPreviews = true
        #expect(await eventually { !wantedRecorder.previews.isEmpty })
        StubURLProtocol.resume(wantedURL)
        _ = try await wanted.response
        #expect(wantedRecorder.previews.first?.pixelSize == CGSize(width: 512, height: 512))

        // Not wanted: the first chunk is reported (progress), but without a preview.
        let unwantedURL = uniqueURL("progressive.jpg")
        StubURLProtocol.register(.init(chunks: chunks, pausesAfterFirstChunk: true), for: unwantedURL)
        let unwantedRecorder = EventRecorder()
        let unwanted = loader.startLoading(request: ImageRequest(url: unwantedURL), onEvent: unwantedRecorder.handler)
        #expect(await eventually { !unwantedRecorder.progress.isEmpty })
        StubURLProtocol.resume(unwantedURL)
        _ = try await unwanted.response
        #expect(unwantedRecorder.previews.isEmpty)
    }

    @Test func baselineJPEGsGetNoPreviews() async throws {
        let jpeg = TestImages.baselineJPEG()
        let half = jpeg.count / 2
        let url = uniqueURL("baseline.jpg")
        StubURLProtocol.register(
            .init(chunks: [jpeg.prefix(half), jpeg.dropFirst(half)].map { Data($0) }, pausesAfterFirstChunk: true),
            for: url
        )
        let loader = try makeLoader()
        let recorder = EventRecorder()
        let handle = loader.startLoading(request: ImageRequest(url: url), onEvent: recorder.handler)
        handle.wantsPreviews = true

        #expect(await eventually { !recorder.progress.isEmpty })
        StubURLProtocol.resume(url)
        _ = try await handle.response
        #expect(recorder.previews.isEmpty)
        #expect(ProgressiveJPEGDecoder.isProgressiveJPEG(jpeg) == false)
        #expect(ProgressiveJPEGDecoder.isProgressiveJPEG(TestImages.progressiveJPEG()) == true)
    }

    // MARK: Downsampling

    @Test func targetSizeDownsamplesToFill() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png(width: 400, height: 200)]), for: url)
        let loader = try makeLoader()
        // 50 x 25 pt at 2x → 100 x 50 px → buckets 108 x 54; filling them keeps 108 x 54.
        let request = ImageRequest(url: url, targetSize: CGSize(width: 50, height: 25), scale: 2, contentMode: .fill)

        let image = try #require(try await loader.image(request: request).image)

        #expect(image.pixelSize == CGSize(width: 108, height: 54))
        #expect(image.scale == 2)
    }

    @Test func targetSizeDownsamplesToFit() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png(width: 400, height: 200)]), for: url)
        let loader = try makeLoader()
        // 50 x 50 px → bucket 54; fitting 400 x 200 inside gives 54 x 27.
        let request = ImageRequest(url: url, targetSize: CGSize(width: 50, height: 50), scale: 1, contentMode: .fit)

        let image = try #require(try await loader.image(request: request).image)

        #expect(image.pixelSize == CGSize(width: 54, height: 27))
    }

    @Test func smallImagesAreNotEnlarged() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png(width: 20, height: 10)]), for: url)
        let loader = try makeLoader()
        let request = ImageRequest(url: url, targetSize: CGSize(width: 300, height: 300), scale: 3)

        let image = try #require(try await loader.image(request: request).image)

        #expect(image.pixelSize == CGSize(width: 20, height: 10))
    }

    @Test func twoSizesOfOneURLCoexistInTheCache() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png(width: 400, height: 400)]), for: url)
        let loader = try makeLoader()
        let small = ImageRequest(url: url, targetSize: CGSize(width: 40, height: 40), scale: 1)
        let large = ImageRequest(url: url, targetSize: CGSize(width: 200, height: 200), scale: 1)

        _ = try await loader.image(request: small)
        _ = try await loader.image(request: large)

        let smallHit = try #require(loader.memoryCachedImage(request: small))
        let largeHit = try #require(loader.memoryCachedImage(request: large))
        #expect(smallHit.source == .memoryCache)
        #expect(smallHit.image?.pixelSize == CGSize(width: 46, height: 46))
        #expect(largeHit.image?.pixelSize == CGSize(width: 216, height: 216))
        // The whole image is a third entry, not loaded yet.
        #expect(loader.memoryCachedImage(request: ImageRequest(url: url)) == nil)
    }

    @Test func cachedOriginalServesOtherSizesWithoutTheNetwork() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png(width: 400, height: 400)]), for: url)
        let loader = try makeLoader { .init(url: $0.url, options: [.cacheOriginalImage]) }
        let small = ImageRequest(url: url, targetSize: CGSize(width: 40, height: 40), scale: 1)
        let large = ImageRequest(url: url, targetSize: CGSize(width: 200, height: 200), scale: 1)

        _ = try await loader.image(request: small)
        let original = KingfisherParsedOptionsInfo([.cacheOriginalImage])
        #expect(await eventually { loader.manager.cache.isCached(
            forKey: url.absoluteString,
            processorIdentifier: original.cacheProcessorIdentifier
        ) })
        let response = try await loader.image(request: large)

        #expect(response.image?.pixelSize == CGSize(width: 216, height: 216))
        #expect(StubURLProtocol.record(for: url).starts == 1)
    }

    // MARK: Source and cache

    @Test func sourceIsReportedForEveryPath() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png(width: 64, height: 64)]), for: url)
        let loader = try makeLoader()
        let request = ImageRequest(url: url, targetSize: CGSize(width: 20, height: 20), scale: 1)

        #expect(try await loader.image(request: request).source == .network)
        #expect(try await loader.image(request: request).source == .memoryCache)
        #expect(loader.memoryCachedImage(request: request)?.source == .memoryCache)

        #expect(await waitForDisk(loader, request))
        loader.manager.cache.clearMemoryCache()
        #expect(loader.memoryCachedImage(request: request) == nil)
        let fromDisk = try await loader.image(request: request)
        #expect(fromDisk.source == .diskCache)
        #expect(fromDisk.image?.pixelSize == CGSize(width: 23, height: 23))

        loader.manager.cache.clearMemoryCache()
        #expect(await loader.cachedImage(request: request)?.source == .diskCache)
        #expect(await loader.cachedImage(request: request)?.source == .memoryCache)
        #expect(StubURLProtocol.record(for: url).starts == 1)
    }

    @Test func asynchronousMissReturnsNilWithoutTheNetwork() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png()]), for: url)
        let loader = try makeLoader()

        #expect(await loader.cachedImage(request: ImageRequest(url: url)) == nil)
        #expect(StubURLProtocol.record(for: url).starts == 0)
    }

    @Test func cancelledAsynchronousLookupReturnsNil() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png()]), for: url)
        let loader = try makeLoader()
        _ = try await loader.image(request: ImageRequest(url: url))

        let lookup = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await loader.cachedImage(request: ImageRequest(url: url))
        }
        #expect(await lookup.value == nil)
    }

    @Test func clearingTrimsTheMemoryCache() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png()]), for: url)
        let loader = try makeLoader()
        let request = ImageRequest(url: url, targetSize: CGSize(width: 10, height: 10), scale: 1)
        _ = try await loader.image(request: request)
        #expect(loader.memoryCachedImage(request: request) != nil)

        loader.clearFetchedImage(request: request)
        #expect(loader.memoryCachedImage(request: request) == nil)
    }

    @Test func clearingCanBeTurnedOff() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png()]), for: url)
        let loader = try KingfisherImageLoader(manager: makeManager(), trimsMemoryCacheOnClear: false)
        let request = ImageRequest(url: url)
        _ = try await loader.image(request: request)

        loader.clearFetchedImage(request: request)

        #expect(loader.memoryCachedImage(request: request) != nil)
    }

    @Test func requestsThatMayNotBeCachedAreRemovedFromTheCache() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png()]), for: url)
        let loader = try makeLoader()
        let request = ImageRequest(url: url, allowsCaching: false)

        _ = try await loader.image(request: request)

        #expect(await eventually { loader.memoryCachedImage(request: request) == nil })
    }

    // MARK: Customisation

    @Test func requestHookAddsHeadersAndProcessorsBeforeKimeDownsampling() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png(width: 200, height: 100)]), for: url)
        let loader = try makeLoader { request in
            .init(url: request.url, options: [
                .processor(BlackWhiteProcessor()),
                .requestModifier(AnyModifier { urlRequest in
                    var urlRequest = urlRequest
                    urlRequest.setValue("Bearer token", forHTTPHeaderField: "Authorization")
                    return urlRequest
                }),
            ])
        }
        let request = ImageRequest(url: url, targetSize: CGSize(width: 20, height: 20), scale: 1, contentMode: .fit)

        let response = try await loader.image(request: request)

        #expect(response.image?.pixelSize == CGSize(width: 23, height: 12))
        #expect(StubURLProtocol.record(for: url).headers.first?["Authorization"] == "Bearer token")
        let (_, options) = loader.kingfisherRequest(for: request)
        let identifier = KingfisherParsedOptionsInfo(options).processor.identifier
        #expect(identifier.contains(BlackWhiteProcessor().identifier))
        #expect(identifier.contains("#23x23-fit@1.0x"))
    }

    @Test func cacheRelevantRequestOptionsArePartOfTheKey() throws {
        enum Variant: KimeNodes.ImageRequestOption { typealias Value = String }
        let loader = try makeLoader()
        var dark = ImageRequest(url: uniqueURL())
        dark.options[Variant.self] = "dark"
        var light = dark
        light.options[Variant.self] = "light"

        let darkID = KingfisherParsedOptionsInfo(loader.kingfisherRequest(for: dark).1).processor.identifier
        let lightID = KingfisherParsedOptionsInfo(loader.kingfisherRequest(for: light).1).processor.identifier
        #expect(darkID != lightID)
        #expect(darkID.hasSuffix("=dark"))
    }

    // MARK: Animated images

    @Test func animatedGIFBecomesAnAnimatedImageDecodedOffMain() async throws {
        let url = uniqueURL("animated.gif")
        StubURLProtocol.register(.init(chunks: [TestImages.animatedGIF(frames: 3, delay: 0.05)]), for: url)
        let loader = try makeLoader()
        let request = ImageRequest(url: url, targetSize: CGSize(width: 8, height: 8), scale: 1, contentMode: .fit)

        let response = try await loader.image(request: request)

        let animated = try #require(response.content.animatedImage as? ImageIOAnimatedImage)
        #expect(animated.frameCount == 3)
        #expect(animated.loopCount == 0)
        #expect(abs(animated.totalDuration - 0.15) < 0.001)
        #expect(abs(animated.duration(index: 1) - 0.05) < 0.001)
        // 16 px frames, 8 px fit → bucket 16 px: not enlarged, not reduced.
        #expect(animated.coverImage?.pixelSize == CGSize(width: 16, height: 16))
        #expect(response.image === animated.coverImage)
        // Frames are decoded asynchronously, off the main thread (the node's buffer decodes ahead).
        let frame = await Task.detached { await animated.frame(index: 2) }.value
        #expect(frame?.width == 16)
        #expect(await animated.frame(index: 3) == nil)
    }

    @Test func animatedImagesAreRestoredFromTheMemoryAndDiskCaches() async throws {
        let url = uniqueURL("animated.gif")
        StubURLProtocol.register(.init(chunks: [TestImages.animatedGIF(frames: 4)]), for: url)
        let loader = try makeLoader()
        let request = ImageRequest(url: url)
        let loaded = try #require(try await loader.image(request: request).content.animatedImage)

        // Memory: the same animation.
        let memoryHit = try #require(loader.memoryCachedImage(request: request))
        #expect(memoryHit.content.animatedImage === loaded)

        // Disk: decoded again from the animation's data.
        #expect(await waitForDisk(loader, request))
        loader.manager.cache.clearMemoryCache()
        let diskHit = try #require(await loader.cachedImage(request: request))
        #expect(diskHit.source == .diskCache)
        #expect(diskHit.content.animatedImage?.frameCount == 4)
        #expect(StubURLProtocol.record(for: url).starts == 1)
    }

    @Test func animatedPNGBecomesAnAnimatedImage() async throws {
        let url = uniqueURL("animated.png")
        StubURLProtocol.register(.init(chunks: [TestImages.animatedPNG(frames: 4, delay: 0.05)]), for: url)
        let loader = try makeLoader()

        let response = try await loader.image(request: ImageRequest(url: url))

        let animated = try #require(response.content.animatedImage)
        #expect(animated.frameCount == 4)
        #expect(animated.loopCount == 2)
    }

    @Test func coverRegistryLetsUnusedAnimationsGo() {
        let registry = AnimatedCoverRegistry()
        let gif = TestImages.animatedGIF(frames: 2)
        for _ in 0..<64 {
            autoreleasepool {
                let animated = ImageIOAnimatedImage(data: gif)!
                let cover = registry.cover(for: animated)
                #expect(cover.map { registry.animatedImage(for: $0) === animated } == true)
            }
        }
        // Nobody keeps the covers, so pruning drops their entries.
        #expect(registry.entryCount < 32)
    }
}
