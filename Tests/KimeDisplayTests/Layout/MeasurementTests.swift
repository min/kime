import Foundation
@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// New tests for node measurement: layout caching by constrained size and layout version, the async
// `measuredLayout(fitting:)`, concurrent measurement, `willCalculateLayout` and measurement options
// (upstream ASDisplayNode+Layout.mm `layoutThatFits:parentSize:`, ASDisplayNodeLayout, ASDisplayNode+Beta.h).
// Group: L.

/// A node laid out as a vertical stack of two fixed-size leaves, counting its layout hooks.
private final class CountingNode: Node {
    nonisolated let calculateCount = Counter()
    nonisolated let willCalculateRanges = CallRecorder<SizeRange>()
    nonisolated let top: Node
    nonisolated let bottom: Node

    nonisolated override init() {
        top = Node()
        top.style.preferredSize = CGSize(width: 40, height: 10)
        bottom = Node()
        bottom.style.preferredSize = CGSize(width: 20, height: 30)
        super.init()
        managesSubnodes = true
    }

    override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        StackLayout(direction: .vertical, alignItems: .start, children: [top, bottom])
    }

    override func willComputeLayout(sizeRange: SizeRange) {
        willCalculateRanges.append(sizeRange)
        super.willComputeLayout(sizeRange: sizeRange)
    }

    override func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        calculateCount.increment()
        return super.computeLayout(sizeRange: sizeRange)
    }
}

/// A node whose layout is a vertical stack holding one `CountingNode`.
private final class StackParentNode: Node {
    nonisolated let child = CountingNode()

    nonisolated override init() {
        super.init()
        managesSubnodes = true
    }

    override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        StackLayout(direction: .vertical, alignItems: .start, children: [child])
    }
}

private let rangeA = SizeRange(min: .zero, max: CGSize(width: 100, height: 100))
private let rangeB = SizeRange(min: .zero, max: CGSize(width: 200, height: 200))

@Suite @MainActor struct MeasurementTests {
    // new: a second layoutThatFits with the same range returns the cached layout without calling
    // calculateLayoutThatFits again; a different range recalculates
    @Test func layoutIsCachedByConstrainedSize() {
        let node = CountingNode()

        let first = node.measure(sizeRange: rangeA)
        #expect(node.calculateCount.count == 1)
        #expect(first.size == CGSize(width: 40, height: 40))

        let second = node.measure(sizeRange: rangeA)
        #expect(node.calculateCount.count == 1, "same range and version: cached")
        #expect(second == first)
        #expect(node.measuredLayout == first)
        #expect(node.measuredSize == first.size)
        #expect(node.measuredSizeRange == rangeA)

        _ = node.measure(sizeRange: rangeB)
        #expect(node.calculateCount.count == 2, "different range: recalculated")
        #expect(node.measuredSizeRange == rangeB)
    }

    // new: a stack passes an undefined (NaN) parent dimension to its children; a child whose own layout
    // is still valid is not measured again when only the parent is invalidated. (Upstream compares the
    // parent sizes with CGSizeEqualToSize, which is never true for NaN, and measures the child again.)
    @Test func childOfAStackKeepsItsLayoutWhenOnlyTheParentIsInvalidated() {
        let parent = StackParentNode()
        let first = parent.measure(sizeRange: rangeA)
        #expect(parent.child.calculateCount.count == 1)

        parent.invalidateLayout()
        let second = parent.measure(sizeRange: rangeA)
        #expect(parent.child.calculateCount.count == 1, "the child's layout version and constraints did not change")
        #expect(second == first)

        parent.child.invalidateLayout()
        parent.invalidateLayout()
        _ = parent.measure(sizeRange: rangeA)
        #expect(parent.child.calculateCount.count == 2, "an invalidated child is measured again")
    }

    // new: setNeedsLayout bumps layoutVersion, so the same range is recalculated
    @Test func setNeedsLayoutBumpsVersionAndRecalculates() {
        let node = CountingNode()
        _ = node.measure(sizeRange: rangeA)
        let version = node.layoutVersion.load(ordering: .relaxed)

        node.setNeedsLayout()
        #expect(node.layoutVersion.load(ordering: .relaxed) > version)

        _ = node.measure(sizeRange: rangeA)
        #expect(node.calculateCount.count == 2)
    }

    // new: invalidateLayout bumps layoutVersion, so the same range is recalculated
    @Test func invalidateCalculatedLayoutBumpsVersionAndRecalculates() {
        #expect(Node().layoutVersion.load(ordering: .relaxed) == 1, "layoutVersion starts at 1")
        let node = CountingNode()
        _ = node.measure(sizeRange: rangeA)
        let version = node.layoutVersion.load(ordering: .relaxed)

        node.invalidateLayout()
        #expect(node.layoutVersion.load(ordering: .relaxed) > version)

        _ = node.measure(sizeRange: rangeA)
        #expect(node.calculateCount.count == 2)
        _ = node.measure(sizeRange: rangeA)
        #expect(node.calculateCount.count == 2, "valid again after recalculation")
    }

    // new: the async measuredLayout(fitting:) returns the synchronous result and shares its cache
    @Test func asyncMeasurementEqualsSyncAndSharesCache() async {
        let node = CountingNode()

        let asyncLayout = await node.measureAsync(sizeRange: rangeA)
        #expect(node.calculateCount.count == 1)

        let syncLayout = node.measure(sizeRange: rangeA)
        #expect(syncLayout == asyncLayout)
        #expect(node.calculateCount.count == 1, "the synchronous call hits the cache filled by the async one")

        let again = await node.measureAsync(sizeRange: rangeA)
        #expect(again == syncLayout)
        #expect(node.calculateCount.count == 1, "and the other way round")

        // Same result as a fresh node measured synchronously.
        let reference = CountingNode()
        let referenceLayout = reference.measure(sizeRange: rangeA)
        #expect(asyncLayout.size == referenceLayout.size)
        #expect(asyncLayout.sublayouts.map(\.frame) == referenceLayout.sublayouts.map(\.frame))
    }

    // new: measuredLayout(fitting:parentSize:) resolves relative dimensions against the parent size
    @Test func asyncMeasurementWithParentSize() async {
        let node = Node()
        node.style.width = Dimension(fraction: 0.5)
        node.style.height = Dimension(points: 10)

        let parentSize = CGSize(width: 80, height: 80)
        let asyncLayout = await node.measureAsync(sizeRange: rangeA, parentSize: parentSize)
        #expect(asyncLayout.size == CGSize(width: 40, height: 10))
        #expect(node.measure(sizeRange: rangeA, parentSize: parentSize) == asyncLayout)
    }

    // new: measuring from many concurrent tasks returns consistent results
    @Test func concurrentMeasurementIsConsistent() async {
        let node = CountingNode()
        let expected = CountingNode().measure(sizeRange: rangeA)

        let layouts = await withTaskGroup(of: ComputedLayout.self) { group in
            for index in 0..<64 {
                group.addTask {
                    index.isMultiple(of: 2)
                        ? await node.measureAsync(sizeRange: rangeA)
                        : node.measure(sizeRange: rangeA)
                }
            }
            var result: [ComputedLayout] = []
            for await layout in group {
                result.append(layout)
            }
            return result
        }

        #expect(layouts.count == 64)
        let first = layouts[0]
        #expect(layouts.allSatisfy { $0 == first })
        #expect(first.size == expected.size)
        #expect(first.sublayouts.map(\.frame) == expected.sublayouts.map(\.frame))
        #expect(node.measuredLayout == first)
    }

    // new: measuring the same node from many threads at once returns consistent results
    @Test func measurementFromManyThreadsIsConsistent() {
        let node = CountingNode()
        let results = CallRecorder<ComputedLayout>()
        runOnNewThreads(16) { _ in
            results.append(node.measure(sizeRange: rangeA))
        }
        let layouts = results.values
        #expect(layouts.count == 16)
        #expect(layouts.allSatisfy { $0 == layouts[0] })
    }

    // new: willCalculateLayout is called with the constrained size before a new layout is
    // calculated, and not for cached results
    @Test func willCalculateLayoutIsCalled() {
        let node = CountingNode()

        _ = node.measure(sizeRange: rangeA)
        #expect(node.willCalculateRanges.values == [rangeA])

        _ = node.measure(sizeRange: rangeA)
        #expect(node.willCalculateRanges.values == [rangeA], "not called for a cached layout")

        _ = node.measure(sizeRange: rangeB)
        #expect(node.willCalculateRanges.values == [rangeA, rangeB])
    }

    // new: measurementOptions default to none and record nothing
    @Test func noMeasurementOptionsRecordNothing() {
        let node = CountingNode()
        #expect(node.measurementOptions == [])
        _ = node.measure(sizeRange: rangeA)
        #expect(node.performanceMeasurements == PerformanceMeasurements())
    }

    // new: with measurement options, each layout spec and layout computation pass is recorded
    @Test func measurementOptionsRecordPasses() {
        let node = CountingNode()
        node.measurementOptions = [.layoutProvider, .layoutComputation]
        #expect(node.measurementOptions == [.layoutProvider, .layoutComputation])

        _ = node.measure(sizeRange: rangeA)
        var measurements = node.performanceMeasurements
        #expect(measurements.layoutProviderPassCount == 1)
        #expect(measurements.layoutComputationPassCount == 1)
        #expect(measurements.layoutProviderTotalTime >= 0)
        #expect(measurements.layoutComputationTotalTime >= 0)

        // A cached result is not a new pass.
        _ = node.measure(sizeRange: rangeA)
        #expect(node.performanceMeasurements == measurements)

        _ = node.measure(sizeRange: rangeB)
        measurements = node.performanceMeasurements
        #expect(measurements.layoutProviderPassCount == 2)
        #expect(measurements.layoutComputationPassCount == 2)
    }

    // new: only the selected phase is recorded
    @Test func measurementOptionsRecordOnlySelectedPhase() {
        let node = CountingNode()
        node.measurementOptions = [.layoutProvider]

        _ = node.measure(sizeRange: rangeA)
        let measurements = node.performanceMeasurements
        #expect(measurements.layoutProviderPassCount == 1)
        #expect(measurements.layoutComputationPassCount == 0)
        #expect(measurements.layoutComputationTotalTime == 0)
    }
}
