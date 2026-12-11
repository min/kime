import CoreGraphics
@testable import KimeData
import Testing

private let display = RangeTuningParameters(leadingBufferScreenfuls: 1, trailingBufferScreenfuls: 0.5)

/// Upstream has no tests for range math; expected values follow ASAbstractLayoutController.mm,
/// ASLayoutRangeType.h and ASScrollDirection.mm.
@Suite struct RangeTuningTests {
    // MARK: Tuning parameters

    // new: ASRangeTuningParametersZero / ASRangeTuningParametersEqualToRangeTuningParameters
    @Test func zeroAndEquality() {
        #expect(RangeTuningParameters.zero == RangeTuningParameters(
            leadingBufferScreenfuls: 0,
            trailingBufferScreenfuls: 0
        ))
        #expect(display == RangeTuningParameters(leadingBufferScreenfuls: 1, trailingBufferScreenfuls: 0.5))
        #expect(display != RangeTuningParameters(leadingBufferScreenfuls: 0.5, trailingBufferScreenfuls: 1))
    }

    // new: +[ASAbstractLayoutController defaultTuningParameters]
    @Test func defaultTable() {
        let table = RangeTuningTable.default
        #expect(table[.full, .display] == RangeTuningParameters(
            leadingBufferScreenfuls: 1,
            trailingBufferScreenfuls: 0.5
        ))
        #expect(table[.full, .preload] == RangeTuningParameters(
            leadingBufferScreenfuls: 2.5,
            trailingBufferScreenfuls: 1.5
        ))
        #expect(table[.minimum, .display] == RangeTuningParameters(
            leadingBufferScreenfuls: 0.25,
            trailingBufferScreenfuls: 0.25
        ))
        #expect(table[.minimum, .preload] == RangeTuningParameters(
            leadingBufferScreenfuls: 0.5,
            trailingBufferScreenfuls: 0.25
        ))
        #expect(table[.visibleOnly, .display] == .zero)
        #expect(table[.visibleOnly, .preload] == .zero)
        #expect(table[.lowMemory, .display] == .zero)
        #expect(table[.lowMemory, .preload] == .zero)
    }

    // new: -setTuningParameters:forRangeMode:rangeType: changes one entry only
    @Test func settingOneEntry() {
        var table = RangeTuningTable.default
        let custom = RangeTuningParameters(leadingBufferScreenfuls: 4, trailingBufferScreenfuls: 3)
        table[.minimum, .preload] = custom
        #expect(table[.minimum, .preload] == custom)
        #expect(table[.minimum, .display] == RangeTuningParameters(
            leadingBufferScreenfuls: 0.25,
            trailingBufferScreenfuls: 0.25
        ))
        #expect(table[.full, .preload] == RangeTuningParameters(
            leadingBufferScreenfuls: 2.5,
            trailingBufferScreenfuls: 1.5
        ))
        #expect(table != .default)
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: -tuningParametersForRangeMode:rangeType: asserts on an out-of-bounds mode
        @Test func unspecifiedModeTraps() async {
            await #expect(processExitsWith: .failure) {
                _ = RangeTuningTable.default[.unspecified, .display]
            }
        }
    #endif

    // new: -tuningParametersForRangeType: / -setTuningParameters:forRangeType: use the full mode
    @Test func rangeTypeConvenienceUsesFullMode() {
        var controller = CollectionLayoutController()
        #expect(controller.tuningParameters(for: .preload) == RangeTuningParameters(
            leadingBufferScreenfuls: 2.5,
            trailingBufferScreenfuls: 1.5
        ))
        controller.setTuningParameters(.zero, for: .display)
        #expect(controller.tuningParameters(for: .full, rangeType: .display) == .zero)
        #expect(controller.tuningParameters(for: .minimum, rangeType: .display) == RangeTuningParameters(
            leadingBufferScreenfuls: 0.25,
            trailingBufferScreenfuls: 0.25
        ))
        controller.setTuningParameters(display, for: .lowMemory, rangeType: .preload)
        #expect(controller.tuningParameters[.lowMemory, .preload] == display)
    }

    // new: ASLayoutRangeModeCount / ASLayoutRangeTypeCount and raw values
    @Test func modeAndTypeCounts() {
        #expect(LayoutRangeMode.count == 4)
        #expect(LayoutRangeType.count == 2)
        #expect(LayoutRangeMode.unspecified.rawValue == -1)
        #expect(LayoutRangeMode.minimum.rawValue == 0)
        #expect(LayoutRangeMode.lowMemory.rawValue == 3)
        #expect(LayoutRangeType.allCases == [.display, .preload])
    }

    // MARK: Screenful buffers

    // new: ASDirectionalScreenfulBufferHorizontal
    @Test func horizontalBuffer() {
        #expect(DirectionalScreenfulBuffer.horizontal(scrollDirection: .right, tuningParameters: display)
            == DirectionalScreenfulBuffer(positiveDirection: 1, negativeDirection: 0.5))
        #expect(DirectionalScreenfulBuffer.horizontal(scrollDirection: .left, tuningParameters: display)
            == DirectionalScreenfulBuffer(positiveDirection: 0.5, negativeDirection: 1))
        // Not moving right (including not moving at all) puts the leading buffer on the negative side.
        #expect(DirectionalScreenfulBuffer.horizontal(scrollDirection: [], tuningParameters: display)
            == DirectionalScreenfulBuffer(positiveDirection: 0.5, negativeDirection: 1))
        #expect(DirectionalScreenfulBuffer.horizontal(scrollDirection: [.right, .down], tuningParameters: display)
            == DirectionalScreenfulBuffer(positiveDirection: 1, negativeDirection: 0.5))
    }

    // new: ASDirectionalScreenfulBufferVertical
    @Test func verticalBuffer() {
        #expect(DirectionalScreenfulBuffer.vertical(scrollDirection: .down, tuningParameters: display)
            == DirectionalScreenfulBuffer(positiveDirection: 1, negativeDirection: 0.5))
        #expect(DirectionalScreenfulBuffer.vertical(scrollDirection: .up, tuningParameters: display)
            == DirectionalScreenfulBuffer(positiveDirection: 0.5, negativeDirection: 1))
        #expect(DirectionalScreenfulBuffer.vertical(scrollDirection: .right, tuningParameters: display)
            == DirectionalScreenfulBuffer(positiveDirection: 0.5, negativeDirection: 1))
    }

    // MARK: Rect expansion

    // new: CGRectExpandHorizontally / CGRectExpandVertically
    @Test func expandAlongOneAxis() {
        let rect = CGRect(x: 10, y: 20, width: 100, height: 200)
        let buffer = DirectionalScreenfulBuffer(positiveDirection: 1, negativeDirection: 0.5)
        #expect(rect.expandedHorizontally(by: buffer) == CGRect(x: -40, y: 20, width: 250, height: 200))
        #expect(rect.expandedVertically(by: buffer) == CGRect(x: 10, y: -80, width: 100, height: 500))
    }

    // new: CGRectExpandToRangeWithScrollableDirections, vertical scrolling down and up
    @Test func expandVertically() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 200)
        #expect(rect.expandedToRange(display, scrollableDirections: .vertical, scrollDirection: .down)
            == CGRect(x: 0, y: -100, width: 100, height: 500))
        #expect(rect.expandedToRange(display, scrollableDirections: .vertical, scrollDirection: .up)
            == CGRect(x: 0, y: -200, width: 100, height: 500))
    }

    // new: CGRectExpandToRangeWithScrollableDirections, horizontal scrolling right and left
    @Test func expandHorizontally() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 200)
        #expect(rect.expandedToRange(display, scrollableDirections: .horizontal, scrollDirection: .right)
            == CGRect(x: -50, y: 0, width: 250, height: 200))
        #expect(rect.expandedToRange(display, scrollableDirections: .horizontal, scrollDirection: .left)
            == CGRect(x: -100, y: 0, width: 250, height: 200))
    }

    // new: CGRectExpandToRangeWithScrollableDirections expands both axes when both scroll
    @Test func expandBothAxes() {
        let rect = CGRect(x: 0, y: 0, width: 100, height: 200)
        let all: ScrollDirection = [.horizontal, .vertical]
        #expect(rect.expandedToRange(display, scrollableDirections: all, scrollDirection: [.right, .down])
            == CGRect(x: -50, y: -100, width: 250, height: 500))
        // Not scrolling: leading buffer goes to the negative side on both axes.
        #expect(rect.expandedToRange(display, scrollableDirections: all, scrollDirection: [])
            == CGRect(x: -100, y: -200, width: 250, height: 500))
    }

    // new: CGRectExpandToRangeWithScrollableDirections leaves non-scrollable axes and zero ranges alone
    @Test func noExpansion() {
        let rect = CGRect(x: 5, y: 5, width: 100, height: 200)
        #expect(rect.expandedToRange(display, scrollableDirections: [], scrollDirection: .down) == rect)
        #expect(rect.expandedToRange(.zero, scrollableDirections: .vertical, scrollDirection: .down) == rect)
        #expect(rect.expandedToRange(display, scrollableDirections: .vertical, scrollDirection: .right)
            == CGRect(x: 5, y: -195, width: 100, height: 500))
    }

    // MARK: Scroll direction

    // new: ASScrollDirectionContains* helpers and the direction constants
    @Test func scrollDirectionContainment() {
        #expect(ScrollDirection.horizontal == [.left, .right])
        #expect(ScrollDirection.vertical == [.up, .down])
        #expect(ScrollDirection.right.rawValue == 1)
        #expect(ScrollDirection.left.rawValue == 2)
        #expect(ScrollDirection.up.rawValue == 4)
        #expect(ScrollDirection.down.rawValue == 8)
        #expect(ScrollDirection.up.containsVerticalDirection)
        #expect(!ScrollDirection.up.containsHorizontalDirection)
        #expect(ScrollDirection.left.containsHorizontalDirection)
        #expect(!ScrollDirection.left.containsVerticalDirection)
        #expect(!ScrollDirection().containsVerticalDirection)
        #expect(!ScrollDirection().containsHorizontalDirection)
        let both: ScrollDirection = [.right, .down]
        #expect(both.containsVerticalDirection && both.containsHorizontalDirection)
    }

    // new: ASScrollDirectionInvertHorizontally / ASScrollDirectionInvertVertically swap exact values only
    @Test func scrollDirectionInversion() {
        #expect(ScrollDirection.right.invertedHorizontally == .left)
        #expect(ScrollDirection.left.invertedHorizontally == .right)
        #expect(ScrollDirection.horizontal.invertedHorizontally == .horizontal)
        #expect(ScrollDirection.up.invertedHorizontally == .up)
        #expect(ScrollDirection.up.invertedVertically == .down)
        #expect(ScrollDirection.down.invertedVertically == .up)
        #expect(ScrollDirection.vertical.invertedVertically == .vertical)
    }

    // new: ASScrollDirectionApplyTransform
    @Test func scrollDirectionApplyingTransform() {
        let flipX = CGAffineTransform(scaleX: -1, y: 1)
        let flipY = CGAffineTransform(scaleX: 1, y: -1)
        let flipBoth = CGAffineTransform(scaleX: -1, y: -1)
        #expect(ScrollDirection.right.applying(transform: .identity) == .right)
        #expect(ScrollDirection.right.applying(transform: flipX) == .left)
        #expect(ScrollDirection.left.applying(transform: flipX) == .right)
        #expect(ScrollDirection.up.applying(transform: flipX) == .up) // no horizontal direction, and d >= 0
        #expect(ScrollDirection.up.applying(transform: flipY) == .down)
        #expect(ScrollDirection.down.applying(transform: flipBoth) == .up) // a < 0 but nothing horizontal: d branch
        #expect(ScrollDirection.right.applying(transform: flipY) == .right)
        // a < 0 with a horizontal component takes the horizontal branch only; the combined value is
        // not an exact single direction, so it comes back unchanged.
        #expect(ScrollDirection([.right, .down]).applying(transform: flipBoth) == [.right, .down])
    }
}
