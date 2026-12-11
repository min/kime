import Foundation
import KimeDisplay
@testable import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

// Group: I (images).
// Upstream: Tests/ASMultiplexImageNodeTests.mm.
//
// Upstream used strict, order-checking OCMock protocol mocks. They become recording fakes:
// `ImageFakeMultiplexDataSource`, `ImageFakeMultiplexDelegate`, `ImageFakeCache`,
// `ImageFakeLoader`; "strict" (no unexpected call) becomes assertions that the cache /
// loader / URL lookup were not used when upstream expected no such call.
//
// Upstream asserted that the identifier was loaded "immediately" after
// `reloadImageIdentifierSources`. The data source is `@MainActor` and loading runs in a task, so
// the tests await `loadedImageIdentifier` instead.
//
// Upstream's expectations encoded known BUGs (the data source asked twice for the image of an
// identifier that returns nil). Those duplicate calls are not required here: the tests check the
// calls upstream intended, in order, and tolerate (but do not demand) the duplicates.

private let one = ImageIdentifier(base: 1)
private let two = ImageIdentifier(base: 2)

/// The node with its recording collaborators (upstream `-setUp`).
@MainActor private struct MultiplexImageFixture {
    let cache: ImageFakeCache
    let loader: ImageFakeLoader
    let dataSource = ImageFakeMultiplexDataSource()
    let delegate = ImageFakeMultiplexDelegate()
    let imageNode: MultiplexImageNode

    init(cache: ImageFakeCache = ImageFakeCache(), loader: ImageFakeLoader = ImageFakeLoader(.hang)) {
        self.cache = cache
        self.loader = loader
        imageNode = MultiplexImageNode(cache: cache, loader: loader)
        dataSource.attach(to: imageNode)
        delegate.attach(to: imageNode)
    }

    func waitForLoadedIdentifier(_ identifier: ImageIdentifier, timeout: TimeInterval = 10) async -> Bool {
        let imageNode = imageNode
        return await waitUntil(timeout: timeout) { imageNode.loadedImageIdentifier == identifier }
    }
}

@Suite @MainActor struct MultiplexImageNodeTests {
    // upstream: ASMultiplexImageNodeTests.testDataSourceImageMethod
    @Test func dataSourceImageMethod() async {
        let test = MultiplexImageFixture()
        let imageIdentifier = one
        test.dataSource.imageProvider = { $0 == imageIdentifier ? ImageTestImages.logoSquare() : nil }

        test.imageNode.imageIdentifiers = [imageIdentifier]
        test.imageNode.reloadImageIdentifierSources()

        // Also expect it to be loaded.
        #expect(await test.waitForLoadedIdentifier(imageIdentifier), "imageIdentifier was not loaded")
        #expect(test.dataSource.imageCalls.first == imageIdentifier)
        // And for the image to be equivalent to the image we provided.
        #expect(
            test.imageNode.image?.pngData() == ImageTestImages.logoSquare().pngData(),
            "Loaded image isn't the one we provided"
        )
        // Strict mocks: nothing else was asked.
        #expect(test.dataSource.urlCalls.isEmpty)
        #expect(test.cache.calls.isEmpty)
        #expect(test.loader.requests.isEmpty)
    }

    // upstream: ASMultiplexImageNodeTests.testDataSourceURLMethod
    @Test func dataSourceURLMethod() async {
        let imageIdentifier = one
        let url = ImageTestImages.logoSquareURL
        let cache = ImageFakeCache(images: [url: ImageTestImages.logoSquare()])
        let test = MultiplexImageFixture(cache: cache)

        // First expect to be hit for the image directly, and fail to return it; then for the URL.
        test.dataSource.urlProvider = { $0 == imageIdentifier ? url : nil }

        test.imageNode.imageIdentifiers = [imageIdentifier]
        // Kick off loading.
        test.imageNode.reloadImageIdentifierSources()

        #expect(await test.waitForLoadedIdentifier(imageIdentifier), "imageIdentifier was not loaded")
        #expect(test.dataSource.sourceCalls.first == imageIdentifier)
        #expect(test.dataSource.imageCalls.isEmpty)
        #expect(test.dataSource.urlCalls.contains(imageIdentifier))
        // Mock the cache to do a cache-hit for the test image URL.
        #expect(cache.asynchronousLookups == [url])
        #expect(test.loader.requests.isEmpty)
        // And for the image to be equivalent to the image we provided.
        #expect(
            test.imageNode.image?.pngData() == ImageTestImages.logoSquare().pngData(),
            "Loaded image isn't the one we provided"
        )
    }

    // upstream: ASMultiplexImageNodeTests.testAddLowerQualityImageIdentifier
    @Test func addLowerQualityImageIdentifier() async {
        let test = MultiplexImageFixture()
        // Adding a lower quality image identifier should not cause any loading.
        let highResIdentifier = two, lowResIdentifier = one
        test.dataSource.imageProvider = { $0 == highResIdentifier ? ImageTestImages.logoSquare() : nil }

        test.imageNode.imageIdentifiers = [highResIdentifier]
        test.imageNode.reloadImageIdentifierSources()

        // At this point, we should have the high-res identifier loaded and the DS should have been hit once.
        #expect(await test.waitForLoadedIdentifier(highResIdentifier), "High res identifier should be loaded.")
        #expect(test.dataSource.imageCalls == [highResIdentifier])

        test.imageNode.imageIdentifiers = [highResIdentifier, lowResIdentifier]
        test.imageNode.reloadImageIdentifierSources()

        // At this point the high-res should still be loaded. Upstream's BUG asked the data source
        // for the high-res image again; it must never be asked for the low-res one.
        #expect(await test.waitForLoadedIdentifier(highResIdentifier), "High res identifier should be loaded.")
        #expect(!test.dataSource.imageCalls.contains(lowResIdentifier))
        #expect(test.dataSource.urlCalls.isEmpty)
        #expect(test.cache.calls.isEmpty)
        #expect(test.loader.requests.isEmpty)
    }

    // upstream: ASMultiplexImageNodeTests.testAddHigherQualityImageIdentifier
    @Test func addHigherQualityImageIdentifier() async {
        let test = MultiplexImageFixture()
        let lowResIdentifier = one, highResIdentifier = two
        test.dataSource.imageProvider = { _ in ImageTestImages.logoSquare() }

        test.imageNode.imageIdentifiers = [lowResIdentifier]
        test.imageNode.reloadImageIdentifierSources()

        // At this point, we should have the low-res identifier loaded and the DS should have been hit once.
        #expect(await test.waitForLoadedIdentifier(lowResIdentifier), "Low res identifier should be loaded.")
        #expect(test.dataSource.imageCalls == [lowResIdentifier])

        test.imageNode.imageIdentifiers = [highResIdentifier, lowResIdentifier]
        test.imageNode.reloadImageIdentifierSources()

        // At this point the high-res should be loaded, and the data source should been hit twice.
        #expect(await test.waitForLoadedIdentifier(highResIdentifier), "High res identifier should be loaded.")
        #expect(test.dataSource.imageCalls == [lowResIdentifier, highResIdentifier])
    }

    // upstream: ASMultiplexImageNodeTests.testIntermediateImageDownloading
    @Test func intermediateImageDownloading() async {
        let test = MultiplexImageFixture()
        test.imageNode.downloadsIntermediateImages = true

        // Let them call urlFor all they want (returns nil).

        // Set up a few identifiers to load.
        let identifierCount = 5
        let imageIdentifiers = (1...identifierCount).reversed().map { ImageIdentifier(base: $0) }
        let worst = imageIdentifiers[imageIdentifiers.count - 1]

        // Return nil for everything except the worst ID.
        test.dataSource.imageProvider = { $0 == worst ? ImageTestImages.logoSquare() : nil }

        test.imageNode.imageIdentifiers = imageIdentifiers
        test.imageNode.reloadImageIdentifierSources()

        #expect(await test.waitForLoadedIdentifier(worst))
        // The source provider is asked for each identifier, best first.
        #expect(Array(test.dataSource.sourceCalls.prefix(identifierCount)) == imageIdentifiers)
    }

    // upstream: ASMultiplexImageNodeTests.testUncachedDownload
    @Test(.timeLimit(.minutes(1))) func uncachedDownload() async throws {
        let url = ImageTestImages.logoSquareURL
        // Mock a 50%-progress URL download.
        let mockedProgress = 0.5
        let loader = ImageFakeLoader(.respond(
            [.progress(value: mockedProgress)],
            ImageResponse(image: ImageTestImages.logoSquare(), source: .network)
        ))
        // Mock a cache miss.
        let cache = ImageFakeCache()
        let test = MultiplexImageFixture(cache: cache, loader: loader)

        let imageIdentifier = one

        // Mock the source provider to return our test URL.
        test.dataSource.urlProvider = { $0 == imageIdentifier ? url : nil }

        test.imageNode.imageIdentifiers = [imageIdentifier]
        // Kick off loading.
        test.imageNode.reloadImageIdentifierSources()

        // Wait until the image is loaded.
        #expect(await test.waitForLoadedIdentifier(imageIdentifier, timeout: 30))

        #expect(test.dataSource.sourceCalls.first == imageIdentifier)
        #expect(test.dataSource.imageCalls.isEmpty)
        #expect(test.dataSource.urlCalls.contains(imageIdentifier))
        #expect(cache.asynchronousLookups == [url])

        let request = try #require(loader.requests.first)
        #expect(loader.requests.count == 1)
        #expect(request.url == url)
        // Upstream passed `shouldRetry: YES` to the downloader; retrying is now the node's
        // `retryPolicy`, and the request names the identifier it is for.
        #expect(request.options[MultiplexImageIdentifierOption.self] == imageIdentifier)
        #expect(request.priority == .preload)

        // The delegate gets start, 50% progress, image update and completion, in order. The
        // delegate is main-actor, so its calls land after `loadedImageIdentifier` is set (upstream
        // called it synchronously); wait for the last one before checking the sequence.
        let delegate = test.delegate
        #expect(await waitUntil {
            delegate.events.contains(.didFinishDownloading(imageIdentifier, failed: false))
        })
        let loadingEvents = test.delegate.events.filter {
            switch $0 {
            case .didDisplay, .didFinishDisplay: false
            default: true
            }
        }
        #expect(loadingEvents == [
            .didStartDownload(imageIdentifier),
            .didUpdateProgress(mockedProgress, imageIdentifier),
            .didUpdateImage(hasImage: true, imageIdentifier, hadPreviousImage: false, nil),
            .didFinishDownloading(imageIdentifier, failed: false),
        ])
    }

    // upstream: ASMultiplexImageNodeTests.testThatSettingAnImageExternallyWillThrow
    // Dropped: upstream asserted an Objective-C exception; Kime traps (programming error), which
    // would need an exit test, and exit tests are unavailable on the simulator. See the ledger.
}
