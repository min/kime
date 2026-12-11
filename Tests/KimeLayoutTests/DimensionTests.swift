import CoreGraphics
@testable import KimeLayout
import Testing

@Suite struct DimensionTests {
    #if os(macOS) // exit tests are unavailable on iOS
        // upstream: ASDimensionTests.testCreatingDimensionUnitAutos
        @Test func creatingDimensionUnitAutos() async {
            _ = Dimension(unit: .auto, value: 0)
            await #expect(processExitsWith: .failure) {
                _ = Dimension(unit: .auto, value: 100)
            }
            #expect(Dimension(string: "") == .auto)
            #expect(Dimension(string: "auto") == .auto)
        }
    #endif

    // upstream: ASDimensionTests.testCreatingDimensionUnitFraction
    @Test func creatingDimensionUnitFraction() {
        _ = Dimension(unit: .fraction, value: 0.5)
        #expect(Dimension(unit: .fraction, value: 0.5) == Dimension(string: "50%"))
    }

    // upstream: ASDimensionTests.testCreatingDimensionUnitPoints
    @Test func creatingDimensionUnitPoints() {
        _ = Dimension(unit: .points, value: 100)
        #expect(Dimension(unit: .points, value: 100) == Dimension(string: "100pt"))
    }

    // upstream: ASDimensionTests.testIntersectingOverlappingSizeRangesReturnsTheirIntersection
    @Test func intersectingOverlappingSizeRangesReturnsTheirIntersection() {
        //  range: |---------|
        //  other:      |----------|
        // result:      |----|
        let range = SizeRange(min: size(0, 0), max: size(10, 10))
        let other = SizeRange(min: size(7, 7), max: size(15, 15))
        #expect(range.intersection(other: other) == SizeRange(min: size(7, 7), max: size(10, 10)))
    }

    // upstream: ASDimensionTests.testIntersectingSizeRangeWithRangeThatContainsItReturnsSameRange
    @Test func intersectingSizeRangeWithRangeThatContainsItReturnsSameRange() {
        //  range:    |-----|
        //  other:  |---------|
        // result:    |-----|
        let range = SizeRange(min: size(2, 2), max: size(8, 8))
        let other = SizeRange(min: size(0, 0), max: size(10, 10))
        #expect(range.intersection(other: other) == SizeRange(min: size(2, 2), max: size(8, 8)))
    }

    // upstream: ASDimensionTests.testIntersectingSizeRangeWithRangeContainedWithinItReturnsContainedRange
    @Test func intersectingSizeRangeWithRangeContainedWithinItReturnsContainedRange() {
        //  range:  |---------|
        //  other:    |-----|
        // result:    |-----|
        let range = SizeRange(min: size(0, 0), max: size(10, 10))
        let other = SizeRange(min: size(2, 2), max: size(8, 8))
        #expect(range.intersection(other: other) == SizeRange(min: size(2, 2), max: size(8, 8)))
    }

    // upstream: ASDimensionTests.testIntersectingSizeRangeWithNonOverlappingRangeToRightReturnsSinglePointNearestOtherRange
    @Test func intersectingSizeRangeWithNonOverlappingRangeToRightReturnsSinglePointNearestOtherRange() {
        //  range: |-----|
        //  other:          |---|
        // result:       *
        let range = SizeRange(min: size(0, 0), max: size(5, 5))
        let other = SizeRange(min: size(10, 10), max: size(15, 15))
        #expect(range.intersection(other: other) == SizeRange(min: size(5, 5), max: size(5, 5)))
    }

    // upstream: ASDimensionTests.testIntersectingSizeRangeWithNonOverlappingRangeToLeftReturnsSinglePointNearestOtherRange
    @Test func intersectingSizeRangeWithNonOverlappingRangeToLeftReturnsSinglePointNearestOtherRange() {
        //  range:          |---|
        //  other: |-----|
        // result:          *
        let range = SizeRange(min: size(10, 10), max: size(15, 15))
        let other = SizeRange(min: size(0, 0), max: size(5, 5))
        #expect(range.intersection(other: other) == SizeRange(min: size(10, 10), max: size(10, 10)))
    }

    // MARK: - New tests (behaviour upstream documents but does not test)

    #if os(macOS) // exit tests are unavailable on iOS
        // new: invalid points / fraction values assert, as upstream's ASDimensionMake does
        @Test func invalidPointsAndFractionsAssert() async {
            await #expect(processExitsWith: .failure) { _ = Dimension(points: -1) }
            await #expect(processExitsWith: .failure) { _ = Dimension(fraction: 1.5) }
        }
    #endif

    // new: string parsing of fractional points and unknown strings (ASDimensionMake(NSString *))
    @Test func parsingStrings() {
        #expect(Dimension(string: "0.5pt") == Dimension(points: 0.5))
        #expect(Dimension(string: "25%") == Dimension(fraction: 0.25))
        #expect(Dimension(string: "garbage") == .auto)
    }

    // new: numeric literals are points
    @Test func literalsArePoints() {
        let integer: Dimension = 100
        let float: Dimension = 12.5
        #expect(integer == Dimension(points: 100))
        #expect(float == Dimension(points: 12.5))
    }

    // new: ASDimensionResolve for each unit
    @Test func resolvingDimensions() {
        #expect(Dimension.auto.resolve(parentSize: 200, autoSize: 42) == 42)
        #expect(Dimension(points: 10).resolve(parentSize: 200, autoSize: 42) == 10)
        #expect(Dimension(fraction: 0.25).resolve(parentSize: 200, autoSize: 42) == 50)
    }

    // new: NSStringFromASDimension formats
    @Test func dimensionDescriptions() {
        #expect(Dimension(points: 100).description == "100pt")
        #expect(Dimension(fraction: 0.5).description == "50%")
        #expect(Dimension.auto.description == "Auto")
        #expect(LayoutSize(width: Dimension(points: 10), height: .auto).description == "{10pt, Auto}")
    }

    // new: ASLayoutSizeResolveSize
    @Test func resolvingLayoutSize() {
        let layoutSize = LayoutSize(width: Dimension(fraction: 0.5), height: .auto)
        #expect(layoutSize.resolve(parentSize: size(300, 300), autoSize: size(1, 2)) == size(150, 2))
    }

    // new: constants ASSizeRangeZero / ASSizeRangeUnconstrained
    @Test func sizeRangeConstants() {
        #expect(SizeRange.zero == SizeRange(min: .zero, max: .zero))
        #expect(SizeRange.unconstrained.min == .zero)
        #expect(SizeRange.unconstrained.max == size(.infinity, .infinity))
    }

    // new: ASSizeRangeHasSignificantArea uses a 0.1 limit on max width and height
    @Test func significantArea() {
        #expect(SizeRange(min: .zero, max: size(1, 1)).hasSignificantArea)
        #expect(!SizeRange(min: .zero, max: size(0.1, 100)).hasSignificantArea)
        #expect(!SizeRange.zero.hasSignificantArea)
    }

    // new: ASSizeRangeClamp
    @Test func clamping() {
        let range = SizeRange(min: size(10, 20), max: size(100, 200))
        #expect(range.clamp(size: size(5, 500)) == size(10, 200))
        #expect(range.clamp(size: size(50, 60)) == size(50, 60))
    }

    // new: NSStringFromASSizeRange formats (exact and ranged)
    @Test func sizeRangeDescriptions() {
        #expect(SizeRange(size: size(10, 20)).description == "{{10, 20}}")
        #expect(SizeRange(min: size(1, 2), max: size(3, 4)).description == "{{1, 2}, {3, 4}}")
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: min > max asserts (ASSizeRangeMake)
        @Test func invalidSizeRangeAsserts() async {
            await #expect(processExitsWith: .failure) {
                _ = SizeRange(min: CGSize(width: 10, height: 0), max: CGSize(width: 5, height: 5))
            }
        }
    #endif

    // new: ASElementSizeResolveAutoSize — min overrides max overrides exact (CSS)
    @Test func resolvingElementSize() {
        let parent = size(200, 100)
        // Exact within range.
        #expect(ElementSize(width: Dimension(points: 50), height: Dimension(fraction: 0.5)).resolve(parentSize: parent)
            == SizeRange(min: size(50, 50), max: size(50, 50)))
        // Exact clipped to max.
        #expect(ElementSize(width: Dimension(points: 150), maxWidth: Dimension(points: 100)).resolve(parentSize: parent)
            == SizeRange(min: size(100, 0), max: size(100, .infinity)))
        // Exact clipped to min.
        #expect(ElementSize(width: Dimension(points: 10), minWidth: Dimension(points: 20)).resolve(parentSize: parent)
            == SizeRange(min: size(20, 0), max: size(20, .infinity)))
        // min overrides max.
        #expect(ElementSize(minWidth: Dimension(points: 80), maxWidth: Dimension(points: 40))
            .resolve(parentSize: parent)
            == SizeRange(min: size(80, 0), max: size(80, .infinity)))
        // Auto min/max take the auto range.
        #expect(ElementSize().resolve(
            parentSize: parent,
            autoSizeRange: SizeRange(min: size(1, 2), max: size(3, 4))
        )
            == SizeRange(min: size(1, 2), max: size(3, 4)))
    }

    // new: NSStringFromASElementSize
    @Test func elementSizeDescription() {
        let elementSize = ElementSize(
            width: Dimension(fraction: 0.25),
            maxWidth: Dimension(points: 200),
            minHeight: Dimension(fraction: 0.5)
        )
        #expect(elementSize.description == "<ElementSize: exact={25%, Auto}, min={Auto, 50%}, max={200pt, Auto}>")
    }

    // new: validity helpers (ASPointsValidForLayout / ASPointsValidForSize)
    @Test func validityHelpers() {
        #expect(CGFloat(0).isValidForLayout)
        #expect(!CGFloat(-1).isValidForLayout)
        #expect(!CGFloat.infinity.isValidForLayout)
        #expect(CGFloat(9_999_999).isValidForSize)
        #expect(!CGFloat(10_000_000).isValidForSize)
        #expect(!CGFloat.nan.isValidForSize)
        #expect(CGPoint(x: -5, y: 3).isValidForLayout)
    }
}
