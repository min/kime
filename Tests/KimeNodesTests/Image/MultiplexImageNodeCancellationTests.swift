import Foundation
import KimeDisplay
@testable import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

// Group: I (images). New tests for cancellation of a multiplex image node's in-flight load
// (upstream had none): exiting the preload range, changing the identifiers, and cancelling a
// caller of `loadImages()`. The data source returns remote URLs; the cache misses; loads hang until
// cancelled, observed through the cancellation of `ImageFakeLoader`'s load task.

private func testURL(_ name: String) -> URL {
    URL(string: "https://example.com/\(name).png")!
}

/// A node whose data source maps identifier `n` to `https://example.com/<n>.png`.
@MainActor private struct MultiplexCancellationFixture {
    let cache = ImageFakeCache()
    let loader = ImageFakeLoader(.hang)
    let dataSource = ImageFakeMultiplexDataSource()
    let node: MultiplexImageNode

    init() {
        node = MultiplexImageNode(cache: cache, loader: loader)
        dataSource.urlProvider = { testURL($0.description) }
        dataSource.attach(to: node)
    }
}

@Suite(.timeLimit(.minutes(1))) @MainActor struct MultiplexImageNodeCancellationTests {
    // new: exiting the preload range cancels the in-flight download
    @Test func exitingPreloadCancelsInFlightLoad() async throws {
        let fixture = MultiplexCancellationFixture()
        fixture.node.enterHierarchyState(.rangeManaged) // Ensures didExitPreloadState is called
        fixture.node.imageIdentifiers = [ImageIdentifier(base: 1)]
        fixture.node.enterInterfaceState(.preload)

        let request = try #require(await fixture.loader.waitForRequests(1).first)
        #expect(request.url == testURL("1"))

        fixture.node.exitInterfaceState(.preload)

        let loader = fixture.loader
        #expect(await imageEventually { loader.wasCancelled(0) })
        #expect(fixture.node.loadedImageIdentifier == nil)
    }

    // new: changing the identifiers to a new best identifier cancels the old download and loads the new one
    @Test func changingIdentifiersCancelsInFlightLoad() async throws {
        let fixture = MultiplexCancellationFixture()
        fixture.node.imageIdentifiers = [ImageIdentifier(base: 1)]
        fixture.node.enterInterfaceState(.preload)
        _ = try #require(await fixture.loader.waitForRequests(1).first)

        fixture.node.imageIdentifiers = [ImageIdentifier(base: 2)]

        let requests = await fixture.loader.waitForRequests(2)
        try #require(requests.count == 2)
        #expect(requests[1].url == testURL("2"))
        let loader = fixture.loader
        #expect(await imageEventually { loader.wasCancelled(0) })
        #expect(!loader.wasCancelled(1))
        // Exactly once, although the node cancels both its task and the handle.
        #expect(loader.cancellationCount(0) == 1)
    }

    // new: `reloadImageIdentifierSources()` cancels the in-flight download before asking again
    @Test func reloadCancelsInFlightLoad() async throws {
        let fixture = MultiplexCancellationFixture()
        fixture.node.imageIdentifiers = [ImageIdentifier(base: 1)]
        fixture.node.enterInterfaceState(.preload)
        _ = try #require(await fixture.loader.waitForRequests(1).first)

        fixture.node.reloadImageIdentifierSources()

        let loader = fixture.loader
        #expect(await imageEventually { loader.wasCancelled(0) })
    }

    // new: cancelling a caller of `loadImages()` cancels the download and throws CancellationError
    @Test func loadImagesCallerCancellation() async throws {
        let fixture = MultiplexCancellationFixture()
        fixture.node.imageIdentifiers = [ImageIdentifier(base: 1)]
        let node = fixture.node
        let task = Task { try await node.loadImages() }

        _ = try #require(await fixture.loader.waitForRequests(1).first)
        task.cancel()

        await #expect(throws: CancellationError.self) { _ = try await task.value }
        let loader = fixture.loader
        #expect(await imageEventually { loader.wasCancelled(0) })
    }

    // new: `loadImages()` returns the identifier whose image loaded
    @Test func loadImagesReturnsLoadedIdentifier() async throws {
        let fixture = MultiplexCancellationFixture()
        let identifier = ImageIdentifier(base: 1)
        fixture.node.imageIdentifiers = [identifier]
        let node = fixture.node
        let task = Task { try await node.loadImages() }

        _ = try #require(await fixture.loader.waitForRequests(1).first)
        fixture.loader.finish(0, with: ImageTestImages.solid(.red, size: CGSize(width: 4, height: 4)))

        #expect(try await task.value == identifier)
        #expect(node.loadedImageIdentifier == identifier)
    }

    // new: deallocating the node cancels its in-flight download
    @Test func deinitCancelsInFlightLoad() async throws {
        let fixture = MultiplexCancellationFixture()
        var node: MultiplexImageNode? = MultiplexImageNode(cache: fixture.cache, loader: fixture.loader)
        if let node {
            fixture.dataSource.attach(to: node)
        }
        node?.imageIdentifiers = [ImageIdentifier(base: 1)]
        node?.enterInterfaceState(.preload)
        _ = try #require(await fixture.loader.waitForRequests(1).first)
        weak let weakNode = node

        node = nil

        #expect(weakNode == nil, "the load task must not keep the node alive")
        let loader = fixture.loader
        #expect(await imageEventually { loader.wasCancelled(0) })
    }

    // new: `ImageIdentifier` equality and hashing follow the wrapped value
    @Test func imageIdentifierEquality() {
        #expect(ImageIdentifier(base: 1) == ImageIdentifier(base: 1))
        #expect(ImageIdentifier(base: 1) != ImageIdentifier(base: 2))
        #expect(ImageIdentifier(base: 1) != ImageIdentifier(base: "1"))
        #expect(Set([ImageIdentifier(base: "a"), ImageIdentifier(base: "a"), ImageIdentifier(base: "b")]).count == 2)
        #expect(ImageIdentifier(base: "x").description == "x")
    }
}
