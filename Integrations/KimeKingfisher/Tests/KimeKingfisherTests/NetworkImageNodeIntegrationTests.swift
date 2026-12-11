import Foundation
@testable import KimeKingfisher
import KimeNodes
import Kingfisher
import Testing
import UIKit

// `KingfisherImageLoader` driving real Kime nodes.

@Suite(.serialized, .timeLimit(.minutes(1))) struct NetworkImageNodeIntegrationTests {
    @Test func networkImageNodeLoadsThroughKingfisherThenFromItsCache() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: TestImages.png(width: 64, height: 48).chunks(3)), for: url)
        let loader = try KingfisherImageLoader(manager: makeManager())

        let node = AsyncImageNode(cache: loader, loader: loader)
        let image = try await node.loadImage(url: url)

        #expect(image.pixelSize == CGSize(width: 64, height: 48))
        #expect(node.image === image)
        #expect(node.downloadProgress == 1)
        #expect(StubURLProtocol.record(for: url).starts == 1)

        // A second node finds it in the cache: no second load.
        let second = AsyncImageNode(cache: loader, loader: loader)
        let cached = try await second.loadImage(url: url)
        #expect(cached.pixelSize == CGSize(width: 64, height: 48))
        #expect(StubURLProtocol.record(for: url).starts == 1)
    }

    @Test @MainActor func networkImageNodeSizeReachesKingfisher() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(chunks: [TestImages.png(width: 400, height: 400)]), for: url)
        let loader = try KingfisherImageLoader(manager: makeManager())
        let node = AsyncImageNode(cache: loader, loader: loader)
        node.contentMode = .scaleAspectFill
        node.contentsScale = 2
        node.frame = CGRect(x: 0, y: 0, width: 50, height: 50)

        let image = try await node.loadImage(url: url)

        // 50 pt at 2x → 100 px → bucket 108 px.
        #expect(image.pixelSize == CGSize(width: 108, height: 108))
        #expect(node.loadedRequest?.targetPixelSize == CGSize(width: 108, height: 108))
    }

    @Test func networkImageNodeSurfacesFailures() async throws {
        let url = uniqueURL()
        StubURLProtocol.register(.init(statusCode: 500), for: url)
        let loader = try KingfisherImageLoader(manager: makeManager())
        let node = AsyncImageNode(cache: loader, loader: loader)

        await #expect(throws: ImageLoadingError.httpStatus(code: 500)) {
            _ = try await node.loadImage(url: url)
        }
    }

    @Test func networkImageNodePlaysAnimatedGIFs() async throws {
        let url = uniqueURL("animated.gif")
        StubURLProtocol.register(.init(chunks: [TestImages.animatedGIF(frames: 4)]), for: url)
        let loader = try KingfisherImageLoader(manager: makeManager())
        let node = AsyncImageNode(cache: loader, loader: loader)

        _ = try await node.loadImage(url: url)

        let animated = try #require(node.animatedImage as? ImageIOAnimatedImage)
        #expect(animated.frameCount == 4)

        // A second node gets the animation from the memory cache.
        let second = AsyncImageNode(cache: loader, loader: loader)
        _ = try await second.loadImage(url: url)
        #expect(second.animatedImage === animated)
        #expect(StubURLProtocol.record(for: url).starts == 1)
    }

    @Test func installMakesKingfisherTheDefaultLoader() throws {
        defer { ImageLoading.set(loader: URLSessionImageLoader.shared, cache: nil) }
        let loader = try KingfisherImageLoader.install(manager: makeManager())

        let node = AsyncImageNode()

        #expect((node.loader as? KingfisherImageLoader) === loader)
        #expect((node.cache as? KingfisherImageLoader) === loader)
    }
}
