import Foundation
@testable import KimeNodes
import Testing
import UIKit

// Group: I (images).
// Upstream: Tests/ASImageNodeBackingSizeTests.mm (`ASCroppedImageBackingSizeAndDrawRectInBounds`,
// now `ImageNode.croppedImageBackingSizeAndDrawRect`).

/// Upstream `_FitSizeWithAspectRatio`: the size of ratio `imageRatio` fitting inside `backingSize`.
private func fitSize(aspectRatio imageRatio: CGFloat, in backingSize: CGSize) -> CGSize {
    let backingRatio = backingSize.width / backingSize.height
    // fit size should be constrained in backing size
    if imageRatio > backingRatio {
        return CGSize(width: backingSize.width, height: backingSize.width / imageRatio)
    } else {
        return CGSize(width: backingSize.height * imageRatio, height: backingSize.height)
    }
}

/// Upstream `_FillSizeWithAspectRatio`: the size of ratio `imageRatio` filling `backingSize`.
private func fillSize(aspectRatio imageRatio: CGFloat, in backingSize: CGSize) -> CGSize {
    let backingRatio = backingSize.width / backingSize.height
    // backing size should be constrained in fill size
    if imageRatio > backingRatio {
        return CGSize(width: backingSize.height * imageRatio, height: backingSize.height)
    } else {
        return CGSize(width: backingSize.width, height: backingSize.width / imageRatio)
    }
}

@Suite struct ImageNodeBackingSizeTests {
    // upstream: ASImageNodeBackingSizeTests.testScaleAspectFitModeBackingSizeCalculation
    @Test func scaleAspectFitModeBackingSizeCalculation() {
        let imageSize = CGSize(width: 100, height: 100)
        let boundsSize = CGSize(width: 200, height: 400)

        let (backingSize, imageDrawRect) = ImageNode.croppedImageBackingSizeAndDrawRect(
            sourceImageSize: imageSize, boundsSize: boundsSize, contentMode: .scaleAspectFit,
            cropRect: .zero, forceUpscaling: false, forcedSize: .zero
        )
        let backingSizeShouldBe = fillSize(aspectRatio: boundsSize.width / boundsSize.height, in: imageSize)
        let drawRectSizeShouldBe = fitSize(aspectRatio: imageSize.width / imageSize.height, in: backingSizeShouldBe)
        #expect(backingSize == backingSizeShouldBe)
        #expect(imageDrawRect.size == drawRectSizeShouldBe)
    }

    // upstream: ASImageNodeBackingSizeTests.testScaleAspectFillModeBackingSizeCalculation
    @Test func scaleAspectFillModeBackingSizeCalculation() {
        let imageSize = CGSize(width: 100, height: 100)
        let boundsSize = CGSize(width: 200, height: 400)

        let (backingSize, imageDrawRect) = ImageNode.croppedImageBackingSizeAndDrawRect(
            sourceImageSize: imageSize, boundsSize: boundsSize, contentMode: .scaleAspectFill,
            cropRect: .zero, forceUpscaling: false, forcedSize: .zero
        )
        let backingSizeShouldBe = fitSize(aspectRatio: boundsSize.width / boundsSize.height, in: imageSize)
        let drawRectSizeShouldBe = fillSize(aspectRatio: imageSize.width / imageSize.height, in: backingSizeShouldBe)
        #expect(backingSize == backingSizeShouldBe)
        #expect(imageDrawRect.size == drawRectSizeShouldBe)
    }
}
