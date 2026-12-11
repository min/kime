import Foundation
import KimeDisplay
@testable import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

// Group: I (images). New tests for cancellation of a network image node's in-flight load (upstream
// `_cancelImageDownloadWithResumePossibility:` paths had no direct tests): exiting the preload
// range (keeping resume data), changing the URL, deallocating the node, and cancelling a caller of
// `loadImage(from:)`. Cancellation is observed as the cancellation of `ImageFakeLoader`'s load task,
// which must happen exactly once per load.

private func testURL(_ name: String) -> URL {
    URL(string: "https://example.com/\(name).png")!
}

@Suite(.timeLimit(.minutes(1))) @MainActor struct NetworkImageNodeCancellationTests {
    let cache = ImageFakeCache()
    let loader = ImageFakeLoader(.hang)

    // new: exiting the preload range cancels the load once, telling the loader to keep resume data
    @Test func exitingPreloadCancelsInFlightLoad() async throws {
        let node = AsyncImageNode(cache: cache, loader: loader)
        node.enterHierarchyState(.rangeManaged) // Ensures didExitPreloadState is called
        node.url = testURL("a")
        node.enterInterfaceState(.preload)

        let request = try #require(await loader.waitForRequests(1).first)
        #expect(request.url == testURL("a"))
        #expect(!loader.wasCancelled(0))

        node.exitInterfaceState(.preload)

        let loader = loader
        #expect(await imageEventually { loader.wasCancelled(0) })
        #expect(loader.log.contains(.cancelled(0, keepsResumeData: true)), "the load may resume: resume data is kept")
        // Exactly once, although the node cancels both its task and the handle.
        #expect(loader.cancellationCount(0) == 1)
    }

    // new: changing the URL cancels the old load once and starts loading the new URL
    @Test func changingURLCancelsInFlightLoad() async throws {
        let node = AsyncImageNode(cache: cache, loader: loader)
        node.url = testURL("a")
        node.enterInterfaceState(.preload)
        _ = try #require(await loader.waitForRequests(1).first)

        node.url = testURL("b")

        let requests = await loader.waitForRequests(2)
        try #require(requests.count == 2)
        #expect(requests[1].url == testURL("b"))
        let loader = loader
        #expect(await imageEventually { loader.wasCancelled(0) })
        #expect(!loader.wasCancelled(1))
        // A URL change is not a resumable cancellation.
        #expect(loader.log.contains(.cancelled(0, keepsResumeData: false)))
        #expect(loader.cancellationCount(0) == 1)
    }

    // new: setting the URL to nil cancels the in-flight load
    @Test func clearingURLCancelsInFlightLoad() async throws {
        let node = AsyncImageNode(cache: cache, loader: loader)
        node.url = testURL("a")
        node.enterInterfaceState(.preload)
        _ = try #require(await loader.waitForRequests(1).first)

        node.url = nil

        let loader = loader
        #expect(await imageEventually { loader.wasCancelled(0) })
        #expect(loader.requests.count == 1)
    }

    // new: deallocating the node cancels its in-flight load (upstream dealloc)
    @Test func deinitCancelsInFlightLoad() async throws {
        var node: AsyncImageNode? = AsyncImageNode(cache: cache, loader: loader)
        node?.url = testURL("a")
        node?.enterInterfaceState(.preload)
        _ = try #require(await loader.waitForRequests(1).first)
        weak let weakNode = node

        node = nil

        #expect(weakNode == nil, "the load task must not keep the node alive")
        let loader = loader
        #expect(await imageEventually { loader.wasCancelled(0) })
    }

    // new: cancelling a caller of `loadImage(from:)` cancels its load and throws CancellationError
    @Test func loadImageCallerCancellation() async throws {
        let node = AsyncImageNode(cache: cache, loader: loader)
        let url = testURL("a")
        let task = Task { try await node.loadImage(url: url) }

        let request = try #require(await loader.waitForRequests(1).first)
        #expect(request.url == url)

        task.cancel()

        await #expect(throws: CancellationError.self) { _ = try await task.value }
        let loader = loader
        #expect(await imageEventually { loader.wasCancelled(0) })
    }

    // new: `loadImage(from:)` returns the loaded image and sets it on the node
    @Test func loadImageReturnsDownloadedImage() async throws {
        let node = AsyncImageNode(cache: cache, loader: loader)
        let url = testURL("a")
        let image = ImageTestImages.solid(.blue, size: CGSize(width: 8, height: 6))
        let task = Task { try await node.loadImage(url: url) }

        _ = try #require(await loader.waitForRequests(1).first)
        loader.finish(0, with: image)

        let loaded = try await task.value
        #expect(loaded.size == image.size)
        #expect(node.url == url)
        #expect(node.image != nil)
        #expect(!loader.wasCancelled(0))
    }

    // new: load failures are rethrown by `loadImage(from:)`
    @Test func loadImageRethrowsDownloadError() async throws {
        let failing = ImageFakeLoader(.fail(ImageLoadingError.httpStatus(code: 503)))
        let node = AsyncImageNode(cache: cache, loader: failing)
        await #expect(throws: ImageLoadingError.httpStatus(code: 503)) {
            _ = try await node.loadImage(url: testURL("a"))
        }
    }
}
