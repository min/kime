import Foundation
@testable import KimeNodes
import Photos
import Testing

// Group: I (images).
// Upstream: Tests/ASPhotosFrameworkImageRequestTests.mm (compiled under AS_USE_PHOTOS).
//
// `PhotosImageRequest` is a value type: upstream's `-copy` becomes a plain copy.

private let testAssetID = "testAssetID"

/// Upstream `+exampleImageRequest`.
private func exampleImageRequest() -> PhotosImageRequest {
    var request = PhotosImageRequest(assetIdentifier: testAssetID)
    request.options.isNetworkAccessAllowed = true
    request.options.normalizedCropRect = CGRect(x: 0.2, y: 0.1, width: 0.6, height: 0.8)
    request.targetSize = CGSize(width: 1024, height: 1536)
    request.contentMode = .aspectFill
    request.options.version = .original
    request.options.resizeMode = .fast
    return request
}

/// Upstream `+urlForExampleImageRequest`.
private func urlForExampleImageRequest() -> URL {
    URL(
        string: "ph://\(testAssetID)?width=1024&height=1536&version=2&contentmode=1&network=1&resizemode=1&deliverymode=0&crop_x=0.2&crop_y=0.1&crop_w=0.6&crop_h=0.8"
    )!
}

@Suite struct PhotosFrameworkImageRequestTests {
    // upstream: ASPhotosFrameworkImageRequestTests.testThatConvertingToURLWorks
    @Test func convertingToURLWorks() {
        #expect(exampleImageRequest().url == urlForExampleImageRequest())
    }

    // upstream: ASPhotosFrameworkImageRequestTests.testThatParsingFromURLWorks
    @Test func parsingFromURLWorks() {
        let url = urlForExampleImageRequest()
        #expect(PhotosImageRequest(url: url) == exampleImageRequest())
    }

    // upstream: ASPhotosFrameworkImageRequestTests.testThatCopyingWorks
    @Test func copyingWorks() {
        let example = exampleImageRequest()
        let copy = exampleImageRequest()
        #expect(example == copy)
    }
}
