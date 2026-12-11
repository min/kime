import Foundation
import KimeDisplay
@testable import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

// Group: I (images).
// Upstream: Tests/ASNetworkImageNodeTests.mm.
//
// Upstream's OCMock partial mocks of `ASTestImageCache` / `ASTestImageDownloader` become
// `ImageFakeCache` (always a miss, as `ASTestImageCache`) and `ImageFakeLoader` (loads never finish,
// as `ASTestImageDownloader`). Expectations on `setProgressImageBlock:` become the load context's
// `wantsPreviews` as the loader sees it; `cancelImageDownloadForIdentifier:` becomes the
// cancellation of the load's task. Upstream's numeric download identifiers @0 / @1 become the first
// and second recorded load.

@Suite @MainActor struct NetworkImageNodeTests {
    let cache = ImageFakeCache()
    let loader = ImageFakeLoader(.hang)
    let node: AsyncImageNode

    init() {
        node = AsyncImageNode(cache: cache, loader: loader)
    }

    // upstream: ASNetworkImageNodeTests.DISABLED_testThatProgressBlockIsSetAndClearedCorrectlyOnVisibility
    @Test(.disabled("upstream disabled: flaky, facebook/AsyncDisplayKit#2898"))
    func progressBlockIsSetAndClearedCorrectlyOnVisibility() async throws {
        node.url = URL(string: "http://imageA")

        // Enter preload range, wait for download start.
        node.enterInterfaceState(.preload)
        let requests = await loader.waitForRequests(1, timeout: .seconds(5))
        let request = try #require(requests.first)
        #expect(request.url == URL(string: "http://imageA"))
        let context = try #require(loader.contexts.first)

        // Make the node visible.
        node.enterInterfaceState(.inHierarchy)
        #expect(context.wantsPreviews)

        // Make the node invisible.
        node.exitInterfaceState(.inHierarchy)
        #expect(!context.wantsPreviews)
    }

    // upstream: ASNetworkImageNodeTests.testThatProgressBlockIsSetAndClearedCorrectlyOnChangeURL
    @Test func progressBlockIsSetAndClearedCorrectlyOnChangeURL() async throws {
        _ = node.layer
        node.enterInterfaceState(.inHierarchy)

        // Set URL while visible, should set progress block
        node.url = URL(string: "http://imageA")
        try #require(await loader.waitForRequests(1, timeout: .seconds(5)).count == 1)
        let first = try #require(loader.contexts.first)
        #expect(await imageEventually(timeout: .seconds(5)) { first.wantsPreviews })

        // Change URL while visible, should clear prior block and set new one
        node.url = URL(string: "http://imageB")
        let requests = await loader.waitForRequests(2, timeout: .seconds(5))
        try #require(requests.count == 2)
        #expect(requests[1].url == URL(string: "http://imageB"))
        let second = loader.contexts[1]
        #expect(await imageEventually(timeout: .seconds(5)) { second.wantsPreviews })

        // Upstream did not make expectation order matter: only presence is checked.
        let loader = loader
        #expect(!first.wantsPreviews, "prior progress images not turned off")
        #expect(await imageEventually(timeout: .seconds(5)) { loader.wasCancelled(0) }, "prior download not cancelled")
    }

    // upstream: ASNetworkImageNodeTests.testThatAnimatedImageClearedCorrectlyOnChangeURL
    @Test func animatedImageClearedCorrectlyOnChangeURL() {
        _ = node.layer
        node.enterInterfaceState(.inHierarchy)

        // Set URL while visible, should set progress block
        node.animatedImage = ImageFakeAnimatedImage()
        node.set(url: URL(string: "http://imageA"), resetToDefault: true)

        #expect(node.animatedImage == nil)
    }

    // upstream: ASNetworkImageNodeTests.testThatSettingAnImageWillStayForEnteringAndExitingPreloadState
    @Test func settingAnImageWillStayForEnteringAndExitingPreloadState() {
        let image = UIImage()
        let networkImageNode = AsyncImageNode()
        networkImageNode.image = image
        networkImageNode.enterHierarchyState(.rangeManaged) // Ensures didExitPreloadState is called
        #expect(networkImageNode.image === image)
        networkImageNode.enterInterfaceState(.preload)
        #expect(networkImageNode.image === image)
        networkImageNode.exitInterfaceState(.preload)
        #expect(networkImageNode.image === image)
        networkImageNode.exitHierarchyState(.rangeManaged)
        #expect(networkImageNode.image === image)
    }

    // upstream: ASNetworkImageNodeTests.testThatSettingADefaultImageWillStayForEnteringAndExitingPreloadState
    @Test func settingADefaultImageWillStayForEnteringAndExitingPreloadState() {
        let image = UIImage()
        let networkImageNode = AsyncImageNode()
        networkImageNode.defaultImage = image
        networkImageNode.enterHierarchyState(.rangeManaged) // Ensures didExitPreloadState is called
        #expect(networkImageNode.defaultImage === image)
        networkImageNode.enterInterfaceState(.preload)
        #expect(networkImageNode.defaultImage === image)
        networkImageNode.exitInterfaceState(.preload)
        #expect(networkImageNode.defaultImage === image)
        networkImageNode.exitHierarchyState(.rangeManaged)
        #expect(networkImageNode.defaultImage === image)
    }
}
