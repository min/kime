@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Testing
import UIKit

// Upstream: Tests/ASGraphicsContextTests.mm.
//
// Group: D (display). Upstream's setUp enabled the `ASExperimentalDrawingGlobal` experiment; Kime
// always uses the UIGraphicsImageRenderer path, so there is no configuration to set. XCTest
// expectations become counters checked after the synchronous call returns.

@Suite @MainActor struct GraphicsContextTests {
    // upstream: ASGraphicsContextTests.testCanceled
    @Test func canceled() {
        let size = CGSize(width: 100, height: 100)
        let cancelledChecks = Counter()
        let isCancelled: @Sendable () -> Bool = {
            cancelledChecks.increment()
            return true
        }

        let canceledImage = NodeGraphics.makeImage(
            traitCollection: .default,
            size: size,
            opaque: false,
            scale: 0,
            sourceImage: nil,
            isCancelled: isCancelled
        ) { _ in }

        #expect(canceledImage == nil)
        #expect(cancelledChecks.count >= 1)
    }

    // upstream: ASGraphicsContextTests.testCanceledNil
    @Test func canceledNil() {
        let size = CGSize(width: 100, height: 100)
        var workCount = 0
        let image = NodeGraphics.makeImage(
            traitCollection: .default,
            size: size,
            opaque: false,
            scale: 0,
            sourceImage: nil,
            isCancelled: nil
        ) { _ in
            workCount += 1
        }

        #expect(image != nil)
        #expect(workCount == 1)
    }

    // upstream: ASGraphicsContextTests.testTraitCollectionPassedToWork
    @Test func traitCollectionPassedToWork() {
        let size = CGSize(width: 100, height: 100)

        var darkStyle: UIUserInterfaceStyle?
        var traitCollectionDark = TraitCollection.default
        traitCollectionDark.userInterfaceStyle = .dark
        _ = NodeGraphics.makeImage(
            traitCollection: traitCollectionDark,
            size: size,
            opaque: false,
            scale: 0,
            sourceImage: nil,
            isCancelled: nil
        ) { _ in
            darkStyle = UITraitCollection.current.userInterfaceStyle
        }

        var lightStyle: UIUserInterfaceStyle?
        var traitCollectionLight = TraitCollection.default
        traitCollectionLight.userInterfaceStyle = .light
        _ = NodeGraphics.makeImage(
            traitCollection: traitCollectionLight,
            size: size,
            opaque: false,
            scale: 0,
            sourceImage: nil,
            isCancelled: nil
        ) { _ in
            lightStyle = UITraitCollection.current.userInterfaceStyle
        }

        #expect(darkStyle == .dark)
        #expect(lightStyle == .light)
    }
}
