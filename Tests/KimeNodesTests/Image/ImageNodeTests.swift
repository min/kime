import Foundation
import KimeDisplay
@testable import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

// Group: I (images).
// Upstream: Tests/ASImageNodeTests.m.
//
// Upstream mocked UIImage with OCMock (stubbing `renderingMode`); real images with the matching
// rendering mode stand in. Upstream triggered `__enterHierarchy` through the layer delegate's
// `actionForLayer:forKey:kCAOnOrderIn`; Kime's entry point for that is `enterHierarchy()` /
// `exitHierarchy()`, called directly.

/// Upstream `ASImageTestNode`: counts `setNeedsDisplay` without calling super, so no display runs.
private final class ImageCountingTestNode: ImageNode {
    nonisolated let setNeedsDisplayCounter = Counter()

    nonisolated var setNeedsDisplayCount: Int {
        setNeedsDisplayCounter.count
    }

    nonisolated override func setNeedsDisplay() {
        // Do not call super so that the background mechanics do not fire up.
        setNeedsDisplayCounter.increment()
    }
}

/// A plain (automatic rendering mode) image, standing in for upstream's `OCMClassMock(UIImage.class)`.
private func plainImage() -> UIImage {
    ImageTestImages.solid(.red, size: CGSize(width: 1, height: 1))
}

/// A template image, standing in for the mock stubbed with `UIImageRenderingModeAlwaysTemplate`.
private func templateImage() -> UIImage {
    plainImage().withRenderingMode(.alwaysTemplate)
}

@Suite @MainActor struct ImageNodeTests {
    // upstream: ASImageNodeTests.testImage_didEnterHierarchy
    @Test func image_didEnterHierarchy() {
        let imageNode = ImageCountingTestNode()
        imageNode.isLayerBacked = true
        imageNode.image = plainImage()

        _ = imageNode.layer
        #expect(imageNode.isLoaded)

        let initialSetNeedsDisplayCount = imageNode.setNeedsDisplayCount
        #expect(initialSetNeedsDisplayCount == 1)

        imageNode.enterHierarchy()

        #expect(imageNode.setNeedsDisplayCount == initialSetNeedsDisplayCount)

        imageNode.exitHierarchy()
    }

    // upstream: ASImageNodeTests.testTemplateImage_didEnterHierarchy
    @Test func templateImage_didEnterHierarchy() {
        let imageNode = ImageCountingTestNode()
        imageNode.isLayerBacked = true
        imageNode.image = templateImage()

        _ = imageNode.layer
        #expect(imageNode.isLoaded)

        let initialSetNeedsDisplayCount = imageNode.setNeedsDisplayCount
        #expect(initialSetNeedsDisplayCount == 1)

        imageNode.enterHierarchy()

        #expect(imageNode.setNeedsDisplayCount == initialSetNeedsDisplayCount + 1)

        imageNode.exitHierarchy()
    }

    // upstream: ASImageNodeTests.testImage_tintColorDidChange
    @Test func image_tintColorDidChange() {
        let imageNode = ImageCountingTestNode()
        imageNode.image = plainImage()

        let initialSetNeedsDisplayCount = imageNode.setNeedsDisplayCount
        #expect(initialSetNeedsDisplayCount == 1)

        imageNode.tintColorDidChange()
        #expect(imageNode.setNeedsDisplayCount == initialSetNeedsDisplayCount)
    }

    // upstream: ASImageNodeTests.testTemplateImage_tintColorDidChange
    @Test func templateImage_tintColorDidChange() {
        let imageNode = ImageCountingTestNode()
        imageNode.image = templateImage()

        let initialSetNeedsDisplayCount = imageNode.setNeedsDisplayCount
        #expect(initialSetNeedsDisplayCount == 1)

        imageNode.tintColorDidChange()
        #expect(imageNode.setNeedsDisplayCount == initialSetNeedsDisplayCount + 1)
    }
}
