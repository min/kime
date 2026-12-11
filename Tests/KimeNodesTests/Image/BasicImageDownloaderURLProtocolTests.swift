import Foundation
import ImageIO
@testable import KimeNodes
import Synchronization
import Testing
import UIKit
import UniformTypeIdentifiers

// Group: I (images). New tests for `URLSessionImageLoader` against a stubbed network: the session
// configuration lists `ImageStubURLProtocol` in `protocolClasses`, so requests never leave the
// process. Covers decoding, HTTP errors, undecodable data, progress, cancellation reaching the
// URL loading system (`stopLoading`), sharing of one session task by concurrent loads of the same
// URL (context subscribers), priority mapping (upstream
// `NSURLSessionTaskPriorityWithImageDownloaderPriority`) and changes through the handle, downsampling
// to the request's target size, the reported source, and animated images.

private func makeDownloader(_ configuration: URLSessionConfiguration = ImageStubURLProtocol
    .makeConfiguration()) -> URLSessionImageLoader {
    URLSessionImageLoader(configuration: configuration)
}

/// The number of loads waiting on `url`'s live context, or 0 if there is none.
private func subscriberCount(_ downloader: URLSessionImageLoader, _ url: URL) -> Int {
    let context = downloader.contexts.withLock { $0[url] }
    return context?.state.withLock { $0.subscribers.count } ?? 0
}

/// An animated GIF of `frames` 32 x 16 px frames, `delay` seconds each, looping forever.
private func animatedGIF(frames: Int, delay: Double) -> Data {
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames, nil)!
    CGImageDestinationSetProperties(
        destination,
        [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
    )
    let colors: [UIColor] = [.red, .green, .blue, .yellow]
    for index in 0..<frames {
        let image = ImageTestImages.solid(colors[index % colors.count], size: CGSize(width: 32, height: 16)).cgImage!
        CGImageDestinationAddImage(
            destination,
            image,
            [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary
        )
    }
    CGImageDestinationFinalize(destination)
    return data as Data
}

@Suite(.timeLimit(.minutes(1))) struct BasicImageDownloaderURLProtocolTests {
    // new: a successful response is decoded into an image of the served PNG, from the network
    @Test func successDecodesImage() async throws {
        let data = ImageTestImages.logoSquareData()
        try #require(!data.isEmpty)
        let url = ImageStubURLProtocol.uniqueURL()
        ImageStubURLProtocol.register(.init(chunks: [data]), for: url)

        let response = try await makeDownloader().image(request: ImageRequest(url: url))

        let image = try #require(response.image)
        let expected = try #require(UIImage(data: data))
        #expect(image.size == expected.size)
        #expect(image.cgImage?.width == 1175)
        #expect(image.cgImage?.height == 1175)
        #expect(response.source == .network)
        #expect(response.dataSize == data.count)
        #expect(response.duration != nil)
        #expect(ImageStubURLProtocol.record(for: url).startCount == 1)
    }

    // new: a non-success HTTP status throws `ImageLoadingError.httpStatus`
    @Test func httpErrorStatusThrows() async {
        let url = ImageStubURLProtocol.uniqueURL()
        ImageStubURLProtocol.register(.init(statusCode: 404, chunks: [Data("not found".utf8)]), for: url)

        await #expect(throws: ImageLoadingError.httpStatus(code: 404)) {
            _ = try await makeDownloader().image(request: ImageRequest(url: url))
        }
    }

    // new: data that is not an image throws `ImageLoadingError.undecodableData`
    @Test func undecodableDataThrows() async {
        let url = ImageStubURLProtocol.uniqueURL()
        ImageStubURLProtocol.register(.init(chunks: [Data("definitely not a png".utf8)]), for: url)

        await #expect(throws: ImageLoadingError.undecodableData) {
            _ = try await makeDownloader().image(request: ImageRequest(url: url))
        }
    }

    // new: progress reaches the handle's event handler in 0...1, non-decreasing, before the response
    @Test func progressEvents() async throws {
        let data = ImageTestImages.logoSquareData()
        let url = ImageStubURLProtocol.uniqueURL()
        ImageStubURLProtocol.register(.init(chunks: data.imageTestChunks(4)), for: url)
        let progress = Mutex<[Double]>([])

        let handle = makeDownloader().startLoading(request: ImageRequest(url: url)) { event in
            if case .progress(let value) = event {
                progress.withLock { $0.append(value) }
            }
        }
        _ = try await handle.response

        let values = progress.withLock { $0 }
        #expect(!values.isEmpty)
        #expect(values.allSatisfy { (0...1).contains($0) })
        #expect(values == values.sorted())
        #expect(handle.progress == values.last)
    }

    // new: cancelling the handle cancels the session task, which stops the URL protocol
    @Test func cancellationStopsLoading() async throws {
        let data = ImageTestImages.logoSquareData()
        let url = ImageStubURLProtocol.uniqueURL()
        // Deliver the first chunk, then never finish.
        ImageStubURLProtocol.register(
            .init(chunks: Array(data.imageTestChunks(4).prefix(1)), completes: false),
            for: url
        )
        let downloader = makeDownloader()

        let handle = downloader.startLoading(request: ImageRequest(url: url))
        try #require(await imageEventually { ImageStubURLProtocol.record(for: url).startCount == 1 })

        handle.cancel()
        await #expect(throws: CancellationError.self) { _ = try await handle.response }
        #expect(await imageEventually { ImageStubURLProtocol.record(for: url).stopCount >= 1 })
        // The last load went away: the context was cancelled and removed.
        #expect(await imageEventually { downloader.contexts.withLock { $0[url] == nil } })
    }

    // new: cancelling the task awaiting `image(for:)` cancels the load
    @Test func cancellingTheAwaitingTaskStopsLoading() async throws {
        let url = ImageStubURLProtocol.uniqueURL()
        ImageStubURLProtocol.register(.init(chunks: [], completes: false), for: url)
        let downloader = makeDownloader()

        let task = Task { try await downloader.image(request: ImageRequest(url: url)) }
        try #require(await imageEventually { ImageStubURLProtocol.record(for: url).startCount == 1 })
        task.cancel()

        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(await imageEventually { ImageStubURLProtocol.record(for: url).stopCount >= 1 })
    }

    // new: two concurrent loads of the same URL share one session task and both get the image
    @Test func concurrentRequestsShareOneSessionTask() async throws {
        let data = ImageTestImages.logoSquareData()
        let url = ImageStubURLProtocol.uniqueURL()
        ImageStubURLProtocol.register(.init(chunks: [data], waitsForGate: true), for: url)
        let downloader = makeDownloader()

        let first = Task { try await downloader.image(request: ImageRequest(url: url)) }
        let second = Task { try await downloader.image(request: ImageRequest(url: url)) }

        // Both loads joined the same context before the response arrives.
        #expect(await imageEventually { subscriberCount(downloader, url) == 2 })
        ImageStubURLProtocol.openGate(for: url)

        let firstImage = try await first.value.image
        let secondImage = try await second.value.image
        #expect(firstImage != nil)
        #expect(secondImage != nil)
        #expect(ImageStubURLProtocol.record(for: url).startCount == 1)
    }

    // new: two sizes of one URL share the download and are decoded each at its own size
    @Test func twoSizesOfOneURLShareOneDownload() async throws {
        let data = ImageTestImages.logoSquareData()
        let url = ImageStubURLProtocol.uniqueURL()
        ImageStubURLProtocol.register(.init(chunks: [data], waitsForGate: true), for: url)
        let downloader = makeDownloader()
        let small = ImageRequest(url: url, targetSize: CGSize(width: 44, height: 44), scale: 3)
        let large = ImageRequest(url: url, targetSize: CGSize(width: 200, height: 200), scale: 2)

        let smallTask = Task { try await downloader.image(request: small) }
        let largeTask = Task { try await downloader.image(request: large) }
        #expect(await imageEventually { subscriberCount(downloader, url) == 2 })
        ImageStubURLProtocol.openGate(for: url)

        let smallImage = try #require(try await smallTask.value.image)
        let largeImage = try #require(try await largeTask.value.image)
        #expect(ImageStubURLProtocol.record(for: url).startCount == 1)
        // 44 pt × 3 = 132 px → bucket 153 px; 200 pt × 2 = 400 px → bucket 431 px.
        #expect(smallImage.cgImage?.width == 153)
        #expect(smallImage.scale == 3)
        #expect(largeImage.cgImage?.width == 431)
        #expect(largeImage.scale == 2)
        #expect(small.cacheKey != large.cacheKey)
    }

    // new: cancelling one of two loads keeps the shared session task running for the other
    @Test func cancellingOneOfTwoCallersKeepsTask() async throws {
        let data = ImageTestImages.logoSquareData()
        let url = ImageStubURLProtocol.uniqueURL()
        ImageStubURLProtocol.register(.init(chunks: [data], waitsForGate: true), for: url)
        let downloader = makeDownloader()

        let cancelled = downloader.startLoading(request: ImageRequest(url: url))
        let kept = downloader.startLoading(request: ImageRequest(url: url))
        try #require(await imageEventually { subscriberCount(downloader, url) == 2 })

        cancelled.cancel()
        await #expect(throws: CancellationError.self) { _ = try await cancelled.response }
        #expect(await imageEventually { subscriberCount(downloader, url) == 1 })
        #expect(ImageStubURLProtocol.record(for: url).stopCount == 0)

        ImageStubURLProtocol.openGate(for: url)
        let image = try await kept.response.image
        #expect(image != nil)
        #expect(ImageStubURLProtocol.record(for: url).startCount == 1)
    }

    // new: image priorities map onto URLSessionTask priorities (low / default / high)
    @Test func priorityMapping() {
        #expect(URLSessionImageLoader.sessionTaskPriority(for: .preload) == URLSessionTask.lowPriority)
        #expect(URLSessionImageLoader.sessionTaskPriority(for: .imminent) == URLSessionTask.defaultPriority)
        #expect(URLSessionImageLoader.sessionTaskPriority(for: .visible) == URLSessionTask.highPriority)
    }

    // new: the request's priority is applied to the session task, and the handle's priority updates it
    @Test func priorityAppliedToSessionTask() async throws {
        let data = ImageTestImages.logoSquareData()
        let url = ImageStubURLProtocol.uniqueURL()
        ImageStubURLProtocol.register(.init(chunks: [data], waitsForGate: true), for: url)
        let downloader = makeDownloader()

        let handle = downloader.startLoading(request: ImageRequest(url: url, priority: .visible))
        try #require(await imageEventually { ImageStubURLProtocol.record(for: url).startCount == 1 })
        #expect(ImageStubURLProtocol.record(for: url).startPriorities == [URLSessionTask.highPriority])

        handle.priority = .preload
        let sessionTask = downloader.contexts.withLock { $0[url] }?.sessionTask as? URLSessionTask
        #expect(sessionTask?.priority == URLSessionTask.lowPriority)

        ImageStubURLProtocol.openGate(for: url)
        _ = try await handle.response
    }

    // new: a priority change made right after starting, before the session task exists, is honoured
    @Test func priorityChangeRightAfterStartIsHonoured() async throws {
        let data = ImageTestImages.logoSquareData()
        let url = ImageStubURLProtocol.uniqueURL()
        ImageStubURLProtocol.register(.init(chunks: [data], waitsForGate: true), for: url)
        let downloader = makeDownloader()

        let handle = downloader.startLoading(request: ImageRequest(url: url, priority: .preload))
        handle.priority = .visible
        try #require(await imageEventually { ImageStubURLProtocol.record(for: url).startCount == 1 })

        let sessionTask = downloader.contexts.withLock { $0[url] }?.sessionTask as? URLSessionTask
        #expect(await imageEventually { sessionTask?.priority == URLSessionTask.highPriority })
        ImageStubURLProtocol.openGate(for: url)
        _ = try await handle.response
    }

    // new: a target size downsamples with Image I/O to the size bucket, at the request's scale
    @Test func targetSizeDownsamples() async throws {
        let url = ImageStubURLProtocol.uniqueURL()
        ImageStubURLProtocol.register(.init(chunks: [ImageTestImages.logoSquareData()]), for: url)
        let request = ImageRequest(url: url, targetSize: CGSize(width: 100, height: 50), scale: 2, contentMode: .fill)

        let image = try #require(try await makeDownloader().image(request: request).image)

        // 200 x 100 px → buckets 216 x 108; a square image filling that is 216 px on each side.
        #expect(image.cgImage?.width == 216)
        #expect(image.cgImage?.height == 216)
        #expect(image.scale == 2)
        #expect(image.size == CGSize(width: 108, height: 108))
    }

    // new: aspect fit decodes so that the image fits inside the target
    @Test func aspectFitDownsamplesToTheShorterSide() async throws {
        let url = ImageStubURLProtocol.uniqueURL()
        ImageStubURLProtocol.register(.init(chunks: [ImageTestImages.logoSquareData()]), for: url)
        let request = ImageRequest(url: url, targetSize: CGSize(width: 100, height: 50), scale: 2, contentMode: .fit)

        let image = try #require(try await makeDownloader().image(request: request).image)

        #expect(image.cgImage?.width == 108)
        #expect(image.cgImage?.height == 108)
    }

    // new: an image smaller than the target is not enlarged
    @Test func smallImagesAreNotEnlarged() async throws {
        let url = ImageStubURLProtocol.uniqueURL()
        let png = ImageTestImages.solid(.red, size: CGSize(width: 20, height: 10)).pngData()!
        ImageStubURLProtocol.register(.init(chunks: [png]), for: url)
        let request = ImageRequest(url: url, targetSize: CGSize(width: 300, height: 300), scale: 3)

        let image = try #require(try await makeDownloader().image(request: request).image)

        #expect(image.cgImage?.width == 20)
        #expect(image.cgImage?.height == 10)
    }

    // new: a response the session answered from its URLCache is reported as a disk-cache hit
    @Test func urlCacheHitIsReportedAsDiskCache() async throws {
        let url = ImageStubURLProtocol.uniqueURL()
        let data = ImageTestImages.solid(.green, size: CGSize(width: 4, height: 4)).pngData()!
        let configuration = ImageStubURLProtocol.makeConfiguration()
        let urlCache = URLCache(memoryCapacity: 4 * 1024 * 1024, diskCapacity: 0)
        configuration.urlCache = urlCache
        let response = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Cache-Control": "max-age=3600"]
        )!
        urlCache.storeCachedResponse(CachedURLResponse(response: response, data: data), for: URLRequest(url: url))

        let loaded = try await makeDownloader(configuration).image(request: ImageRequest(url: url))

        #expect(loaded.source == .diskCache)
        #expect(loaded.image?.cgImage?.width == 4)
        #expect(ImageStubURLProtocol.record(for: url).startCount == 0)
    }

    // new: a `file:` URL is reported as a file
    @Test func fileURLsAreReportedAsFiles() async throws {
        let response = try await makeDownloader().image(request: ImageRequest(url: ImageTestImages.logoSquareURL))
        #expect(response.source == .file)
        #expect(response.image?.cgImage?.width == 1175)
    }

    // new: an animated GIF becomes an animated image whose frames decode off the main thread, at the target size
    @Test func animatedGIFBecomesAnAnimatedImage() async throws {
        let url = ImageStubURLProtocol.uniqueURL("animated.gif")
        ImageStubURLProtocol.register(.init(chunks: [animatedGIF(frames: 3, delay: 0.05)]), for: url)
        let request = ImageRequest(url: url, targetSize: CGSize(width: 8, height: 8), scale: 1, contentMode: .fit)

        let response = try await makeDownloader().image(request: request)

        let animated = try #require(response.content.animatedImage as? ImageIOAnimatedImage)
        #expect(animated.frameCount == 3)
        #expect(animated.loopCount == 0)
        #expect(abs(animated.totalDuration - 0.15) < 0.001)
        #expect(abs(animated.duration(index: 1) - 0.05) < 0.001)
        // 8 px fit → bucket 16 px on the longer side.
        #expect(animated.coverImage?.cgImage?.width == 16)
        let frame = await animated.frame(index: 2)
        #expect(frame?.width == 16)
        #expect(frame?.height == 8)
        #expect(await animated.frame(index: 3) == nil)
    }
}
