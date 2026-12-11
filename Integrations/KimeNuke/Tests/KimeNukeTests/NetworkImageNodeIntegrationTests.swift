import Foundation
import KimeNodes
@testable import KimeNuke
import Nuke
import Synchronization
import Testing
import UIKit

// `NukeImageLoader` driving real Kime nodes.

/// Records the sources a node reports.
private final class SourceRecorder: Sendable {
    private let sources = Mutex<[ImageSource]>([])

    func attach(to node: AsyncImageNode) {
        node.onImageLoad = { [self] _, info in
            sources.withLock { $0.append(info.source) }
        }
        node.onAnimatedImageLoad = { [self] _, info in
            sources.withLock { $0.append(info.source) }
        }
    }

    var all: [ImageSource] {
        sources.withLock { $0 }
    }
}

@Suite(.serialized, .timeLimit(.minutes(1))) struct NetworkImageNodeIntegrationTests {
    let dataLoader = MockDataLoader()

    @Test func networkImageNodeLoadsThroughNukeThenFromItsCache() async throws {
        let url = uniqueURL()
        dataLoader.register(.init(chunks: TestImages.png(width: 64, height: 48).chunks(3)), for: url)
        let loader = try NukeImageLoader(pipeline: makePipeline(loader: dataLoader))

        let node = AsyncImageNode(cache: loader, loader: loader)
        let image = try await node.loadImage(url: url)

        #expect(image.pixelSize == CGSize(width: 64, height: 48))
        #expect(node.image === image)
        #expect(node.downloadProgress == 1)
        #expect(dataLoader.record(for: url).starts == 1)

        // A second node finds it in the cache: no second load.
        let second = AsyncImageNode(cache: loader, loader: loader)
        let cached = try await second.loadImage(url: url)
        #expect(cached.pixelSize == CGSize(width: 64, height: 48))
        #expect(dataLoader.record(for: url).starts == 1)
    }

    @MainActor @Test func nodeSizeReachesNukeAndSourcesAreReported() async throws {
        let url = uniqueURL()
        dataLoader.register(.init(chunks: [TestImages.png(width: 400, height: 400)]), for: url)
        let loader = try NukeImageLoader(pipeline: makePipeline(loader: dataLoader))

        let node = AsyncImageNode(cache: loader, loader: loader)
        node.contentMode = .scaleAspectFill
        node.contentsScale = 2
        node.frame = CGRect(x: 0, y: 0, width: 50, height: 50)
        let recorder = SourceRecorder()
        recorder.attach(to: node)
        _ = try await node.loadImage(url: url)

        #expect(await eventually { recorder.all.count == 1 })
        #expect(recorder.all == [.network])
        #expect(node.image?.pixelSize == CGSize(width: 108, height: 108))

        // A node of the same size is served from Nuke's memory cache during a synchronous display.
        let second = AsyncImageNode(cache: loader, loader: loader)
        second.contentMode = .scaleAspectFill
        second.contentsScale = 2
        second.frame = CGRect(x: 0, y: 0, width: 50, height: 50)
        let secondRecorder = SourceRecorder()
        secondRecorder.attach(to: second)
        second.url = url
        second.displayWillStart(asynchronously: false)
        #expect(secondRecorder.all == [.memoryCache])
        #expect(second.image?.pixelSize == CGSize(width: 108, height: 108))
        #expect(dataLoader.record(for: url).starts == 1)
    }

    @Test func networkImageNodeSurfacesFailures() async throws {
        let url = uniqueURL()
        dataLoader.register(.init(statusCode: 500, chunks: []), for: url)
        let loader = try NukeImageLoader(pipeline: makePipeline(loader: dataLoader))
        let node = AsyncImageNode(cache: loader, loader: loader)

        await #expect(throws: ImageLoadingError.httpStatus(code: 500)) {
            _ = try await node.loadImage(url: url)
        }
    }

    @Test func networkImageNodePlaysAnimatedGIFs() async throws {
        let url = uniqueURL("animated.gif")
        dataLoader.register(.init(chunks: [TestImages.animatedGIF(frames: 4)]), for: url)
        let loader = try NukeImageLoader(pipeline: makePipeline(loader: dataLoader))
        let node = AsyncImageNode(cache: loader, loader: loader)

        _ = try await node.loadImage(url: url)

        let animated = try #require(node.animatedImage as? NukeAnimatedImage)
        #expect(animated.frameCount == 4)
    }

    @Test func installMakesNukeTheDefaultLoader() throws {
        defer { ImageLoading.set(loader: URLSessionImageLoader.shared, cache: nil) }
        let loader = try NukeImageLoader.install(pipeline: makePipeline(loader: dataLoader))

        let node = AsyncImageNode()

        #expect((node.loader as? NukeImageLoader) === loader)
        #expect((node.cache as? NukeImageLoader) === loader)
    }
}
