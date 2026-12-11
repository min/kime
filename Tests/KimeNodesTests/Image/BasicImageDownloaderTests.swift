import Foundation
@testable import KimeNodes
import Testing
import UIKit

// Group: I (images).
// Upstream: Tests/ASBasicImageDownloaderTests.mm.
//
// Upstream's two completion blocks and XCTest expectations become two concurrent consumers of the
// async API; each must finish (with an image or an error, as upstream only checked that the
// completion ran) within upstream's 30 s timeout.

@Suite struct BasicImageDownloaderTests {
    // upstream: ASBasicImageDownloaderTests.testAsynchronouslyDownloadTheSameURLTwice
    @Test(.timeLimit(.minutes(1))) func asynchronouslyDownloadTheSameURLTwice() async {
        let downloader = URLSessionImageLoader.shared
        let url = ImageTestImages.logoSquareURL

        async let first: Bool = {
            _ = try? await downloader.image(request: ImageRequest(url: url))
            return true
        }()
        async let second: Bool = {
            _ = try? await downloader.image(request: ImageRequest(url: url))
            return true
        }()

        let completed = await [first, second]
        #expect(completed == [true, true], "Both completion handlers should be called")
    }
}
