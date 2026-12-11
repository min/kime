import CoreGraphics
import Foundation
import KimeLayout
import KimeTestSupport
import Testing

// Host micro-benchmark: the feed cell's layout built with the layout builder against the
// hand-written spec, both measured end to end (build the spec tree, then lay it out), with cheap
// fixed-size leaves so that any builder overhead is as visible as possible.
//
// Timing is meaningless in debug and sanitizer builds, so the comparison only runs when asked:
//
//     KIME_PURE=1 KIME_LAYOUT_BENCH=1 swift test -c release --filter LayoutBuilderBenchmarkTests
//
// Trials of the two variants alternate, and the medians are compared.

@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["KIME_LAYOUT_BENCH"] == "1"))
struct LayoutBuilderBenchmarkTests {
    private static let range = SizeRange(
        min: CGSize(width: 375, height: 0),
        max: CGSize(width: 375, height: CGFloat.infinity)
    )

    @inline(never) private static func run(_ iterations: Int, bag: LeafBag, builder: Bool) -> CGFloat {
        var total: CGFloat = 0
        for _ in 0..<iterations {
            let spec = builder ? LayoutBuilderFixtures.feedCellBuilder(bag) : LayoutBuilderFixtures
                .feedCellHandWritten(bag)
            spec.isMutable = false
            total += spec.measure(sizeRange: range).size.height
        }
        return total
    }

    @inline(never) private static func build(_ iterations: Int, bag: LeafBag, builder: Bool) -> Int {
        var total = 0
        for _ in 0..<iterations {
            let spec = builder ? LayoutBuilderFixtures.feedCellBuilder(bag) : LayoutBuilderFixtures
                .feedCellHandWritten(bag)
            total += spec.children.count
        }
        return total
    }

    private static func median(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }

    // new: the builder's feed cell costs the same as the hand-written one (within 2%).
    @Test func feedCellBuilderMatchesHandWritten() {
        let bag = LeafBag(sizes: LayoutBuilderFixtures.feedCellSizes)
        let iterations = 20000
        let trials = 31
        var handWritten: [Double] = []
        var built: [Double] = []
        var sink: CGFloat = 0
        // Warm up both paths.
        sink += Self.run(iterations, bag: bag, builder: false)
        sink += Self.run(iterations, bag: bag, builder: true)
        let clock = ContinuousClock()
        for trial in 0..<trials {
            // Alternate which variant goes first, so drift affects both equally.
            for builder in trial.isMultiple(of: 2) ? [false, true] : [true, false] {
                let elapsed = clock.measure { sink += Self.run(iterations, bag: bag, builder: builder) }
                let nanoseconds = Double(elapsed.components.seconds) * 1e9 + Double(elapsed.components.attoseconds) /
                    1e9
                (builder ? { built.append(nanoseconds / Double(iterations)) } :
                    { handWritten.append(nanoseconds / Double(iterations)) })()
            }
        }
        let handWrittenMedian = Self.median(handWritten)
        let builtMedian = Self.median(built)
        let difference = (builtMedian - handWrittenMedian) / handWrittenMedian
        print(String(
            format: "feed cell layout: hand-written %.0f ns, builder %.0f ns, difference %+.2f%% (sink %.0f)",
            handWrittenMedian,
            builtMedian,
            difference * 100,
            Double(sink)
        ))
        #expect(abs(difference) <= 0.02)
    }

    @inline(never) private static func runGrid(_ iterations: Int, bag: LeafBag, grid: Bool) -> CGFloat {
        var total: CGFloat = 0
        for _ in 0..<iterations {
            let spec: any LayoutContainer = grid ? GridBenchmarkFixture.grid(bag) : GridBenchmarkFixture.stacks(bag)
            spec.isMutable = false
            total += spec.measure(sizeRange: GridBenchmarkFixture.range).size.height
        }
        return total
    }

    // new: a 3 × 4 GridLayout against the equivalent hand-built nest of stacks (a Column of Rows of
    // flexible centring wrappers; same frames, see GridLayoutTests), build plus layout. Reported,
    // and asserted only to be no slower than the nest by more than the noise allowance.
    @Test func gridMatchesStackNest() {
        let bag = LeafBag(sizes: GridBenchmarkFixture.sizes)
        let iterations = 10000
        var stacks: [Double] = []
        var grids: [Double] = []
        var sink: CGFloat = 0
        sink += Self.runGrid(iterations, bag: bag, grid: false)
        sink += Self.runGrid(iterations, bag: bag, grid: true)
        let clock = ContinuousClock()
        for trial in 0..<31 {
            for grid in trial.isMultiple(of: 2) ? [false, true] : [true, false] {
                let elapsed = clock.measure { sink += Self.runGrid(iterations, bag: bag, grid: grid) }
                let ns = (Double(elapsed.components.seconds) * 1e9 + Double(elapsed.components.attoseconds) / 1e9) /
                    Double(iterations)
                if grid {
                    grids.append(ns)
                } else {
                    stacks.append(ns)
                }
            }
        }
        let stackMedian = Self.median(stacks)
        let gridMedian = Self.median(grids)
        let difference = (gridMedian - stackMedian) / stackMedian
        print(String(
            format: "grid 3x4: stack nest %.0f ns, GridLayout %.0f ns, difference %+.2f%% (sink %.0f)",
            stackMedian,
            gridMedian,
            difference * 100,
            Double(sink)
        ))
        #expect(difference <= 0.02)
    }

    // new: spec construction alone (no layout), for reference; not asserted.
    @Test func feedCellConstructionOnly() {
        let bag = LayoutBuilderFixtures.feedCellSizes
        let leaves = LeafBag(sizes: bag)
        let clock = ContinuousClock()
        var handWritten: [Double] = []
        var built: [Double] = []
        var sink = 0
        for trial in 0..<31 {
            for builder in trial.isMultiple(of: 2) ? [false, true] : [true, false] {
                let elapsed = clock.measure { sink += Self.build(20000, bag: leaves, builder: builder) }
                let ns = (Double(elapsed.components.seconds) * 1e9 + Double(elapsed.components.attoseconds) / 1e9) /
                    20000
                if builder {
                    built.append(ns)
                } else {
                    handWritten.append(ns)
                }
            }
        }
        print(String(
            format: "feed cell construction: hand-written %.0f ns, builder %.0f ns (sink %d)",
            Self.median(handWritten),
            Self.median(built),
            sink
        ))
    }
}
