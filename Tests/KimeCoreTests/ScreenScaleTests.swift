import CoreGraphics
import Testing
#if canImport(UIKit)
    import UIKit
#endif
@testable import KimeCore

/// ScreenScale and pixel snapping (upstream ASScreenScale, ASFloorPixelValue, ASCeilPixelValue,
/// ASRoundPixelValue and the size/point variants), untested upstream.
///
/// Expected values follow upstream's formulas in ASInternalHelpers.mm:
///   floor((f + FLT_EPSILON) * scale) / scale
///   ceil((f - FLT_EPSILON) * scale) / scale
///   round(f * scale) / scale
/// and the worked examples in its comments.
@Suite struct ScreenScaleTests {
    /// The scale in effect when nothing pins it: 1 on the macOS host, the device's display scale
    /// when the suite runs on a simulator.
    private var unpinnedScale: CGFloat {
        #if canImport(UIKit)
            UITraitCollection.current.displayScale
        #else
            1
        #endif
    }

    // new: the default is 1 on the host (no UIKit) and the device scale on iOS
    @Test func defaultScale() {
        #expect(ScreenScale.current == unpinnedScale)
    }

    // new: withValue pins the scale for its scope only, and nests
    @Test func withValueIsScoped() {
        ScreenScale.withValue(3) {
            #expect(ScreenScale.current == 3)
            ScreenScale.withValue(2) {
                #expect(ScreenScale.current == 2)
            }
            #expect(ScreenScale.current == 3)
        }
        #expect(ScreenScale.current == unpinnedScale)
    }

    // new: the async withValue keeps the scale across suspension points
    @Test func asyncWithValue() async {
        await ScreenScale.withValue(2) {
            await Task.yield()
            #expect(ScreenScale.current == 2)
        }
        #expect(ScreenScale.current == unpinnedScale)
    }

    // new: upstream comment example — 100.66666666663 floors to 302 pixels at 3x, not 301
    // (The expected value is a typed constant: `#expect(x == 302.0 / 3.0)` with the literal
    // division inline fails even when both sides are bit-identical, a macro/type-checker quirk.)
    @Test func floorAbsorbsFloatGarbage() {
        let threeHundredTwoPixels: CGFloat = 302.0 / 3.0
        ScreenScale.withValue(3) {
            #expect(CGFloat(100.66666666663).flooredToPixel() == threeHundredTwoPixels)
        }
    }

    // new: upstream comment example — 100.666666666669 ceils to 302 pixels at 3x, not 303
    @Test func ceilAbsorbsFloatGarbage() {
        let threeHundredTwoPixels: CGFloat = 302.0 / 3.0
        ScreenScale.withValue(3) {
            #expect(CGFloat(100.666666666669).ceiledToPixel() == threeHundredTwoPixels)
        }
    }

    // new: ordinary floor/ceil/round values at 2x
    @Test func snappingAt2x() {
        ScreenScale.withValue(2) {
            #expect(CGFloat(1.3).flooredToPixel() == 1.0) // floor(2.6) / 2
            #expect(CGFloat(1.3).ceiledToPixel() == 1.5) // ceil(2.6) / 2
            #expect(CGFloat(1.3).roundedToPixel() == 1.5) // round(2.6) / 2
            #expect(CGFloat(1.2).roundedToPixel() == 1.0) // round(2.4) / 2
            #expect(CGFloat(1.5).flooredToPixel() == 1.5) // already aligned
            #expect(CGFloat(1.5).ceiledToPixel() == 1.5)
        }
    }

    // new: round is C `round` (half away from zero), floor/ceil handle negatives
    @Test func roundingDirection() {
        ScreenScale.withValue(1) {
            #expect(CGFloat(10.5).roundedToPixel() == 11)
            #expect(CGFloat(-10.5).roundedToPixel() == -11)
            #expect(CGFloat(-1.2).flooredToPixel() == -2)
            #expect(CGFloat(-1.2).ceiledToPixel() == -1)
        }
    }

    // new: values within FLT_EPSILON of a pixel boundary snap to that boundary
    @Test func epsilonBoundaries() {
        let epsilon = CGFloat(Float.ulpOfOne)
        ScreenScale.withValue(1) {
            #expect((CGFloat(5) - epsilon / 2).flooredToPixel() == 5)
            #expect((CGFloat(5) + epsilon / 2).ceiledToPixel() == 5)
            #expect((CGFloat(5) - epsilon * 2).flooredToPixel() == 4)
            #expect((CGFloat(5) + epsilon * 2).ceiledToPixel() == 6)
        }
    }

    // new: size and point variants apply per component (ASFloorSizeValues, ASCeilSizeValues, ASCeilPointValues)
    @Test func sizeAndPointVariants() {
        ScreenScale.withValue(2) {
            let size = CGSize(width: 1.3, height: 2.8)
            #expect(size.flooredToPixel() == CGSize(width: 1.0, height: 2.5))
            #expect(size.ceiledToPixel() == CGSize(width: 1.5, height: 3.0))
            #expect(size.roundedToPixel() == CGSize(width: 1.5, height: 3.0))
            #expect(CGPoint(x: 0.1, y: -0.1).ceiledToPixel() == CGPoint(x: 0.5, y: 0))
        }
    }
}
