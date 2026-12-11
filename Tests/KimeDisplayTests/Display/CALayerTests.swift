import QuartzCore
import Testing

// Upstream: Tests/ASCALayerTests.mm.
//
// Group: D (display). Tests that confirm what Texture assumes about Core Animation behaviour.
// Upstream excluded them from the normal test action ("You can run them yourself to investigate
// and confirm CA behavior"), so each is disabled here too. OCMock partial mocks of CALayer are
// replaced by a CALayer subclass that records `layoutSublayers` calls and forwards to super.

private let skippedUpstream: Comment = "skipped upstream: not run in the normal test action, only to investigate Core Animation behaviour"

/// Replaces `[OCMockObject partialMockForObject:[CALayer layer]]` with `expect … andForwardToRealObject`.
private final class LayoutRecordingLayer: CALayer {
    private(set) var layoutSublayersCount = 0
    /// Upstream `andDo:` blocks.
    var onLayoutSublayers: (() -> Void)?

    override func layoutSublayers() {
        layoutSublayersCount += 1
        onLayoutSublayers?()
        super.layoutSublayers()
    }
}

/// Upstream `DeclareLayerAndSublayer()`.
private func declareLayerAndSublayer() -> (layer: LayoutRecordingLayer, sublayer: LayoutRecordingLayer) {
    let layer = LayoutRecordingLayer()
    let sublayer = LayoutRecordingLayer()
    layer.addSublayer(sublayer)
    return (layer, sublayer)
}

@Suite @MainActor struct CALayerTests {
    // upstream: ASCALayerTests.testThatLayerBeginsWithCleanLayout
    @Test(.disabled(skippedUpstream)) func layerBeginsWithCleanLayout() {
        #expect(!CALayer().needsLayout())
    }

    // upstream: ASCALayerTests.testThatAddingSublayersDirtysLayout
    @Test(.disabled(skippedUpstream)) func addingSublayersDirtiesLayout() {
        let layer = CALayer()
        layer.addSublayer(CALayer())
        #expect(layer.needsLayout())
    }

    // upstream: ASCALayerTests.testThatRemovingSublayersDirtysLayout
    @Test(.disabled(skippedUpstream)) func removingSublayersDirtiesLayout() {
        let (layer, sublayer) = declareLayerAndSublayer()
        layer.layoutIfNeeded()
        #expect(!layer.needsLayout())
        sublayer.removeFromSuperlayer()
        #expect(layer.needsLayout())
    }

    // upstream: ASCALayerTests.testDirtySublayerLayoutDoesntDirtySuperlayer
    @Test(.disabled(skippedUpstream)) func dirtySublayerLayoutDoesNotDirtySuperlayer() {
        let (layer, sublayer) = declareLayerAndSublayer()
        layer.layoutIfNeeded()
        let layerCount = layer.layoutSublayersCount
        let sublayerCount = sublayer.layoutSublayersCount

        // Dirtying sublayer doesn't dirty superlayer.
        sublayer.setNeedsLayout()
        #expect(sublayer.needsLayout())
        #expect(!layer.needsLayout())
        // NOTE: We specifically don't expect layer to get layoutSublayers
        sublayer.layoutIfNeeded()
        #expect(sublayer.layoutSublayersCount == sublayerCount + 1)
        #expect(layer.layoutSublayersCount == layerCount)
    }

    // upstream: ASCALayerTests.testDirtySuperlayerLayoutDoesntDirtySublayerLayout
    @Test(.disabled(skippedUpstream)) func dirtySuperlayerLayoutDoesNotDirtySublayerLayout() {
        let (layer, sublayer) = declareLayerAndSublayer()
        layer.layoutIfNeeded()
        let layerCount = layer.layoutSublayersCount
        let sublayerCount = sublayer.layoutSublayersCount

        // Dirtying superlayer doesn't dirty sublayer.
        layer.setNeedsLayout()
        #expect(layer.needsLayout())
        #expect(!sublayer.needsLayout())
        // NOTE: We specifically don't expect sublayer to get layoutSublayers
        layer.layoutIfNeeded()
        #expect(layer.layoutSublayersCount == layerCount + 1)
        #expect(sublayer.layoutSublayersCount == sublayerCount)
    }

    // upstream: ASCALayerTests.testDirtyHierarchyIsLaidOutTopDown
    @Test(.disabled(skippedUpstream)) func dirtyHierarchyIsLaidOutTopDown() {
        let (layer, sublayer) = declareLayerAndSublayer()
        sublayer.setNeedsLayout()

        #expect(layer.needsLayout())
        #expect(sublayer.needsLayout())

        var superlayerLaidOut = false
        var sublayerSawSuperlayerLaidOut: Bool?
        layer.onLayoutSublayers = { superlayerLaidOut = true }
        sublayer.onLayoutSublayers = { sublayerSawSuperlayerLaidOut = superlayerLaidOut }

        layer.layoutIfNeeded()
        #expect(layer.layoutSublayersCount == 1)
        #expect(sublayer.layoutSublayersCount == 1)
        #expect(sublayerSawSuperlayerLaidOut == true)
    }
}
