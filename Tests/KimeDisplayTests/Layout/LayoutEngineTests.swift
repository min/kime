import Foundation
@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// Upstream: Tests/ASLayoutEngineTests.mm (with ASLayoutTestNode and ASTLayoutFixture).
// Group: L.
//
// Upstream's nodes each own an OCMock strict class mock that the layout hooks forward to. Here
// `LayoutTestNode.calls` records the same hooks and `StrictCallExpectations` replays OCMock's rules:
// `expect` = OCMExpect (must happen after it is registered, also acts as a stub), `stub` = OCMStub,
// and a recorded call matching neither is an "unexpected method" failure. `verifyAll(delay:)` is
// OCMVerifyAllWithDelay. Upstream's `.onMainThread()` / `.offMainThread()` qualifiers are not checked:
// `LayoutTestNode.Call` does not record the thread.

/// OCMock strict-mock bookkeeping over `LayoutTestNode.calls`.
@MainActor private final class StrictCallExpectations {
    private struct Expectation {
        let node: LayoutTestNode
        let call: LayoutTestNode.Call
        /// Index into `node.calls` from which a matching call satisfies the expectation.
        let fromIndex: Int
    }

    private var pending: [Expectation] = []
    private var stubs: [ObjectIdentifier: [LayoutTestNode.Call]] = [:]
    private var checkedCallCount: [ObjectIdentifier: Int] = [:]
    /// See `LayoutEngineTests.stubCalculatedLayoutDidChange()`.
    var stubbedCalculatedLayoutDidChange = false

    func expect(_ call: LayoutTestNode.Call, on node: LayoutTestNode) {
        pending.append(Expectation(node: node, call: call, fromIndex: node.calls.count))
        stub(call, on: node)
    }

    func stub(_ call: LayoutTestNode.Call, on node: LayoutTestNode) {
        stubs[ObjectIdentifier(node), default: []].append(call)
    }

    private func isSatisfied(_ expectation: Expectation) -> Bool {
        expectation.node.calls.values.dropFirst(expectation.fromIndex).contains(expectation.call)
    }

    /// Waits up to `delay` for every pending expectation, then reports unmet expectations and
    /// unexpected calls (upstream `OCMVerifyAllWithDelay` on each node's strict mock).
    func verifyAll(
        _ nodes: [LayoutTestNode],
        delay: TimeInterval,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async {
        await waitUntil(timeout: delay) { self.pending.allSatisfy(self.isSatisfied) }
        for expectation in pending where !isSatisfied(expectation) {
            Issue.record(
                "Mock(\(expectation.node.debugName ?? "?")): expected \(expectation.call) was not invoked",
                sourceLocation: sourceLocation
            )
        }
        pending.removeAll()
        for node in nodes {
            let id = ObjectIdentifier(node)
            let calls = node.calls.values
            let allowed = stubs[id] ?? []
            for call in calls.dropFirst(checkedCallCount[id] ?? 0) where !allowed.contains(call) {
                Issue.record(
                    "Mock(\(node.debugName ?? "?")): unexpected method invoked: \(call)",
                    sourceLocation: sourceLocation
                )
            }
            checkedCallCount[id] = calls.count
        }
    }
}

/// Main-thread work injected while a transition measures in the background.
@MainActor private final class InjectedMainThreadWork {
    var body: (() -> Void)?
    private(set) var isDone = false

    func run() {
        isDone = true
        body?()
    }
}

@Suite @MainActor struct LayoutEngineTests {
    let nodeA: LayoutTestNode
    let nodeB: LayoutTestNode
    let nodeC: LayoutTestNode
    let nodeD: LayoutTestNode
    let nodeE: LayoutTestNode
    let fixture1: LayoutFixture
    let fixture2: LayoutFixture
    let fixture3: LayoutFixture
    let fixture4: LayoutFixture
    let fixture5: LayoutFixture

    /// Fixtures 1, 3 and 5 share the same exact node A layout spec block.
    let fixture1and3and5NodeALayoutSpecBlock: LayoutProvider

    let window: UIWindow
    let vc: UIViewController
    let allNodes: [LayoutTestNode]
    let verifyDelay: TimeInterval = 3
    private let mocks = StrictCallExpectations()

    // upstream: ASLayoutEngineTests.setUp
    init() {
        window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 10, height: 1))
        vc = UIViewController()
        nodeA = LayoutTestNode()
        nodeA.backgroundColor = .red

        // NOTE: nodeB has flexShrink, the others don't
        nodeB = LayoutTestNode()
        nodeB.style.flexShrink = 1
        nodeB.backgroundColor = .orange

        nodeC = LayoutTestNode()
        nodeC.backgroundColor = .yellow
        nodeD = LayoutTestNode()
        nodeD.backgroundColor = .green
        nodeE = LayoutTestNode()
        nodeE.backgroundColor = .blue
        allNodes = [nodeA, nodeB, nodeC, nodeD, nodeE]
        // ASSetDebugNames
        nodeA.debugName = "nodeA"
        nodeB.debugName = "nodeB"
        nodeC.debugName = "nodeC"
        nodeD.debugName = "nodeD"
        nodeE.debugName = "nodeE"

        let (b, c, d) = (nodeB, nodeC, nodeD)
        fixture1and3and5NodeALayoutSpecBlock = { _, _ in
            StackLayout(
                direction: .horizontal, spacing: 0, justifyContent: .spaceBetween, alignItems: .start,
                children: [b, c, d]
            )
        }
        fixture1 = LayoutFixture()
        fixture2 = LayoutFixture()
        fixture3 = LayoutFixture()
        fixture4 = LayoutFixture()
        fixture5 = LayoutFixture()
        configureFixture1()
        configureFixture2()
        configureFixture3()
        configureFixture4()
        configureFixture5()

        nodeA.frame = vc.view.bounds
        nodeA.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        vc.view.add(subnode: nodeA)

        window.rootViewController = vc
        window.makeKeyAndVisible()
    }

    /// Upstream `tearDown`: clears node A's spec block and verifies every mock.
    private func tearDown(sourceLocation: SourceLocation = #_sourceLocation) async {
        nodeA.layoutProvider = nil
        await mocks.verifyAll(allNodes, delay: verifyDelay, sourceLocation: sourceLocation)
    }

    // upstream: ASLayoutEngineTests.testFirstLayoutPassWhenInWindow
    @Test func firstLayoutPassWhenInWindow() async {
        runFirstLayoutPass(with: fixture1)
        await tearDown()
    }

    // upstream: ASLayoutEngineTests.testSetNeedsLayoutAndNormalLayoutPass
    @Test func setNeedsLayoutAndNormalLayoutPass() async {
        runFirstLayoutPass(with: fixture1)

        fixture2.apply()

        // skip nodeB because its layout doesn't change.
        for node in [nodeA, nodeC, nodeE] {
            fixture2.withSizeRanges(for: node) { sizeRange in
                mocks.expect(.calculateLayoutThatFits(sizeRange), on: node) // upstream: .onMainThread()
            }
            mocks.expect(.calculatedLayoutDidChange, on: node) // upstream: .onMainThread()
        }

        window.layoutIfNeeded()
        verifyFixture(fixture2)
        await tearDown()
    }

    // upstream: ASLayoutEngineTests.testLayoutTransitionWithAsyncMeasurement
    /// Transition from fixture1 to fixture2 on node A.
    ///
    /// Expect A and D to calculate once off main, and to receive measuredLayoutDidChange on main,
    /// then to get the measurement completion call on main, then to get animateLayoutTransition and
    /// didCompleteLayoutTransition on main.
    @Test func layoutTransitionWithAsyncMeasurement() async {
        stubCalculatedLayoutDidChange()
        runFirstLayoutPass(with: fixture1)

        // Upstream injected the main-thread work from the first off-main calculateLayoutThatFits of
        // A, C or E (OCMock `andDo`). Node A is measured first and its calculation starts by calling
        // its layout spec block, so the work is scheduled from a wrapper around that block instead.
        let injectedMainThreadWork = InjectedMainThreadWork()
        let scheduled = Mutex(false)
        let specBlockA = fixture2.layoutSpecBlocks[ObjectIdentifier(nodeA)]!.block
        fixture2.setLayoutSpecBlock({ node, constrainedSize in
            let isFirst = scheduled.withLock { scheduled in
                defer { scheduled = true }
                return !scheduled
            }
            if isFirst {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { injectedMainThreadWork.run() }
                }
            }
            return specBlockA(node, constrainedSize)
        }, for: nodeA)
        fixture2.apply()

        // Expect A, C, E to calculate new layouts off-main
        for node in [nodeA, nodeC, nodeE] {
            fixture2.withSizeRanges(for: node) { sizeRange in
                mocks.expect(.calculateLayoutThatFits(sizeRange), on: node) // upstream: .offMainThread()
            }
        }

        // The code in this section is designed to move in time order, all on the main thread:

        mocks.expect(.animateLayoutTransition, on: nodeA) // upstream: .onMainThread()
        mocks.expect(.didCompleteLayoutTransition, on: nodeA) // upstream: .onMainThread()

        // This work runs after background layout calculation starts, but before measurementCompletion.
        let window = window
        let fixture1 = fixture1
        injectedMainThreadWork.body = {
            window.layoutIfNeeded()

            // Ensure we're still on the old layout. We should stay on this until the transition completes.
            Self.verifyFixture(fixture1)
        }

        // Trigger the layout transition.
        nodeA.transitionLayout(animated: false, measureAsynchronously: true) {
            #expect(
                injectedMainThreadWork.isDone,
                "We hoped to get onto the main thread before the measurementCompletion callback ran."
            )
        }

        await mocks.verifyAll(allNodes, delay: verifyDelay)

        verifyFixture(fixture2)
        await tearDown()
    }

    // upstream: ASLayoutEngineTests.testLayoutTransitionWithSyncMeasurement
    /// Transition from fixture1 to fixture2 on node A.
    ///
    /// Expect A and D to calculate once on main, and to receive measuredLayoutDidChange on main,
    /// then to get animateLayoutTransition and didCompleteLayoutTransition on main.
    @Test func layoutTransitionWithSyncMeasurement() async throws {
        stubCalculatedLayoutDidChange()

        let layout5 = try #require(fixture5.layout)
        let layout1 = try #require(fixture1.layout)

        // Precondition
        #expect(layout5.size != layout1.size)

        // First, apply fixture 5 and run a measurement pass, but don't run a layout pass.
        // After this step, nodes will have pending layouts that are not yet applied.
        fixture5.apply()
        fixture5.withSizeRangesForAllNodes { node, sizeRange in
            mocks.expect(.calculateLayoutThatFits(sizeRange), on: node) // upstream: .onMainThread()
        }

        _ = nodeA.measure(sizeRange: SizeRange(size: layout5.size))

        // Assert that node A has layout size and size range from fixture 5
        #expect(nodeA.measuredSize == layout5.size)
        #expect(nodeA.measuredSizeRange == fixture5.firstSizeRange(for: nodeA))

        // Then switch to fixture 1 and kick off a synchronous layout transition.
        // Unapplied pending layouts from the previous measurement pass will be outdated.
        fixture1.apply()
        fixture1.withSizeRangesForAllNodes { node, sizeRange in
            mocks.expect(.calculateLayoutThatFits(sizeRange), on: node) // upstream: .onMainThread()
        }

        mocks.expect(.animateLayoutTransition, on: nodeA) // upstream: .onMainThread()
        mocks.expect(.didCompleteLayoutTransition, on: nodeA) // upstream: .onMainThread()

        nodeA.transitionLayout(animated: false, measureAsynchronously: false, completion: nil)

        // Assert that node A picks up new layout size and size range from fixture 1
        #expect(nodeA.measuredSize == layout1.size)
        #expect(nodeA.measuredSizeRange == fixture1.firstSizeRange(for: nodeA))

        window.layoutIfNeeded()
        verifyFixture(fixture1)
        await tearDown()
    }

    // upstream: ASLayoutEngineTests.DISABLE_testASetNeedsLayoutInterferingWithTheCurrentTransition
    // Dropped: disabled upstream (not run by XCTest; documents a known-incorrect behaviour).

    // upstream: ASLayoutEngineTests.testCallingSetNeedsLayoutOnANodeThatWasSubjectToMultipassLayout
    /// Start on fixture 3 where nodeB is force-shrunk via multipass layout. Apply fixture 1, which
    /// just changes nodeB's size and calls setNeedsLayout on it.
    ///
    /// Upstream documents this behaviour as broken and asserts the current (incorrect) behaviour:
    /// nodeB is remeasured against the second (fixed-width) constraint. The returned value (8) is
    /// clamped to the fixed width (7) and compared to the previous width (7), so the invalidation
    /// does not propagate up and the layout stays on fixture 3.
    @Test func callingSetNeedsLayoutOnANodeThatWasSubjectToMultipassLayout() async {
        stubCalculatedLayoutDidChange()
        runFirstLayoutPass(with: fixture3)

        // Switch to fixture 1, updating nodeB's desired size and calling setNeedsLayout.
        // Now nodeB will fit happily into the stack.
        // Upstream's `apply` leaves nodeA alone here: fixtures 1 and 3 share its layout spec block.
        // `LayoutFixture.apply()` cannot see that and would call setNeedsLayout on nodeA too.
        applyLeafTestSizes(of: fixture1)

        // (Upstream's `enforceCorrectBehavior` branch is compiled out: it would expect nodeB to be
        // remeasured with fixture 3's first range and node A to relayout to fixture 1.)
        mocks.expect(.calculateLayoutThatFits(nodeB.measuredSizeRange), on: nodeB)
        window.layoutIfNeeded()
        verifyFixture(fixture3)
        await tearDown()
    }

    // MARK: - Helpers

    private func verifyFixture(_ fixture: LayoutFixture, sourceLocation: SourceLocation = #_sourceLocation) {
        Self.verifyFixture(fixture, sourceLocation: sourceLocation)
    }

    private static func verifyFixture(_ fixture: LayoutFixture, sourceLocation: SourceLocation = #_sourceLocation) {
        let expected = fixture.layout

        // Ensure expected == frames
        let frames = fixture.rootNode.currentLayoutBasedOnFrames()
        #expect(
            expected == frames,
            """
            ComputedLayout verification failed – frames don't match expected.
            Got:
            \(frames.recursiveDescription)
            Expected:
            \(expected?.recursiveDescription ?? "nil")
            """,
            sourceLocation: sourceLocation
        )

        // Ensure expected == measuredLayout
        let calculated = fixture.rootNode.measuredLayout
        #expect(
            expected == calculated,
            """
            ComputedLayout verification failed – calculated layout doesn't match expected.
            Got:
            \(calculated?.recursiveDescription ?? "nil")
            Expected:
            \(expected?.recursiveDescription ?? "nil")
            """,
            sourceLocation: sourceLocation
        )
    }

    /// Stubs measuredLayoutDidChange for all nodes.
    ///
    /// It's not really a core layout engine method, and it's also currently bugged and gets called
    /// a lot, so for most tests it's better not to have expectations about it littered around
    /// (https://github.com/TextureGroup/Texture/issues/422).
    private func stubCalculatedLayoutDidChange() {
        mocks.stubbedCalculatedLayoutDidChange = true
        for node in allNodes {
            mocks.stub(.calculatedLayoutDidChange, on: node)
        }
    }

    private func runFirstLayoutPass(with fixture: LayoutFixture, sourceLocation: SourceLocation = #_sourceLocation) {
        fixture.apply()
        let stubbed = mocks.stubbedCalculatedLayoutDidChange
        fixture.withSizeRangesForAllNodes { node, sizeRange in
            mocks.expect(.calculateLayoutThatFits(sizeRange), on: node) // upstream: .onMainThread()
            if !stubbed {
                mocks.expect(.calculatedLayoutDidChange, on: node) // upstream: .onMainThread()
            }
        }

        // Trigger CA layout pass.
        window.layoutIfNeeded()

        // Make sure it went through.
        verifyFixture(fixture, sourceLocation: sourceLocation)
    }

    // MARK: - Fixtures

    private static let unboundedWidthOneHigh = SizeRange(min: .zero, max: CGSize(width: CGFloat.infinity, height: 1))

    /// Fixture 1: A basic horizontal stack, all single-pass.
    ///
    /// [A: HorizStack([B, C, D])]. A is (10x1), B is (1x1), C is (2x1), D is (1x1)
    private func configureFixture1() {
        let fixture = fixture1

        fixture.addSizeRange(Self.unboundedWidthOneHigh, for: nodeB)
        let layoutB = ComputedLayout(element: nodeB, size: CGSize(width: 1, height: 1), position: CGPoint(x: 0, y: 0))

        fixture.addSizeRange(Self.unboundedWidthOneHigh, for: nodeC)
        let layoutC = ComputedLayout(element: nodeC, size: CGSize(width: 2, height: 1), position: CGPoint(x: 4, y: 0))

        fixture.addSizeRange(Self.unboundedWidthOneHigh, for: nodeD)
        let layoutD = ComputedLayout(element: nodeD, size: CGSize(width: 1, height: 1), position: CGPoint(x: 9, y: 0))

        fixture.addSizeRange(SizeRange(size: CGSize(width: 10, height: 1)), for: nodeA)
        fixture.layout = ComputedLayout(
            element: nodeA, size: CGSize(width: 10, height: 1), position: nil, sublayouts: [layoutB, layoutC, layoutD]
        )

        fixture.setLayoutSpecBlock(fixture1and3and5NodeALayoutSpecBlock, for: nodeA)
    }

    /// Fixture 2: A simple transition away from fixture 1.
    ///
    /// [A: HorizStack([B, C, E])]. A is (10x1), B is (1x1), C is (4x1), E is (1x1)
    ///
    /// From fixture 1: B survives with same layout, C survives with new layout, D is removed, E
    /// joins with first layout.
    private func configureFixture2() {
        let fixture = fixture2

        fixture.addSizeRange(Self.unboundedWidthOneHigh, for: nodeB)
        let layoutB = ComputedLayout(element: nodeB, size: CGSize(width: 1, height: 1), position: CGPoint(x: 0, y: 0))

        fixture.addSizeRange(Self.unboundedWidthOneHigh, for: nodeC)
        let layoutC = ComputedLayout(element: nodeC, size: CGSize(width: 4, height: 1), position: CGPoint(x: 3, y: 0))

        fixture.addSizeRange(Self.unboundedWidthOneHigh, for: nodeE)
        let layoutE = ComputedLayout(element: nodeE, size: CGSize(width: 1, height: 1), position: CGPoint(x: 9, y: 0))

        fixture.addSizeRange(SizeRange(size: CGSize(width: 10, height: 1)), for: nodeA)
        fixture.layout = ComputedLayout(
            element: nodeA, size: CGSize(width: 10, height: 1), position: nil, sublayouts: [layoutB, layoutC, layoutE]
        )

        let (b, c, e) = (nodeB, nodeC, nodeE)
        fixture.setLayoutSpecBlock({ _, _ in
            StackLayout(
                direction: .horizontal, spacing: 0, justifyContent: .spaceBetween, alignItems: .start,
                children: [b, c, e]
            )
        }, for: nodeA)
    }

    /// Fixture 3: Multipass stack layout.
    ///
    /// [A: HorizStack([B, C, D])]. A is (10x1), B is (7x1), C is (2x1), D is (1x1)
    ///
    /// nodeB (which has flexShrink = 1) will return 8x1 for its size during the first stack pass,
    /// and it'll be subject to a second pass where it returns 7x1.
    private func configureFixture3() {
        let fixture = fixture3

        // nodeB wants 8,1 but it will settle for 7,1
        fixture.setReturnedSize(CGSize(width: 8, height: 1), for: nodeB)
        fixture.addSizeRange(Self.unboundedWidthOneHigh, for: nodeB)
        fixture.addSizeRange(SizeRange(min: CGSize(width: 7, height: 0), max: CGSize(width: 7, height: 1)), for: nodeB)
        let layoutB = ComputedLayout(element: nodeB, size: CGSize(width: 7, height: 1), position: CGPoint(x: 0, y: 0))

        fixture.addSizeRange(Self.unboundedWidthOneHigh, for: nodeC)
        let layoutC = ComputedLayout(element: nodeC, size: CGSize(width: 2, height: 1), position: CGPoint(x: 7, y: 0))

        fixture.addSizeRange(Self.unboundedWidthOneHigh, for: nodeD)
        let layoutD = ComputedLayout(element: nodeD, size: CGSize(width: 1, height: 1), position: CGPoint(x: 9, y: 0))

        fixture.addSizeRange(SizeRange(size: CGSize(width: 10, height: 1)), for: nodeA)
        fixture.layout = ComputedLayout(
            element: nodeA, size: CGSize(width: 10, height: 1), position: nil, sublayouts: [layoutB, layoutC, layoutD]
        )

        fixture.setLayoutSpecBlock(fixture1and3and5NodeALayoutSpecBlock, for: nodeA)
    }

    /// Fixture 4: A different simple transition away from fixture 1.
    ///
    /// [A: HorizStack([B, D, E])]. A is (10x1), B is (1x1), D is (2x1), E is (1x1)
    ///
    /// From fixture 1: B survives with same layout, C is removed, D survives with new layout, E
    /// joins with first layout. From fixture 2: B survives with same layout, C is removed, D joins
    /// with first layout, E survives with same layout. (Used only by the disabled upstream test.)
    private func configureFixture4() {
        let fixture = fixture4

        fixture.addSizeRange(Self.unboundedWidthOneHigh, for: nodeB)
        let layoutB = ComputedLayout(element: nodeB, size: CGSize(width: 1, height: 1), position: CGPoint(x: 0, y: 0))

        fixture.addSizeRange(Self.unboundedWidthOneHigh, for: nodeD)
        let layoutD = ComputedLayout(element: nodeD, size: CGSize(width: 2, height: 1), position: CGPoint(x: 4, y: 0))

        fixture.addSizeRange(Self.unboundedWidthOneHigh, for: nodeE)
        let layoutE = ComputedLayout(element: nodeE, size: CGSize(width: 1, height: 1), position: CGPoint(x: 9, y: 0))

        fixture.addSizeRange(SizeRange(size: CGSize(width: 10, height: 1)), for: nodeA)
        fixture.layout = ComputedLayout(
            element: nodeA, size: CGSize(width: 10, height: 1), position: nil, sublayouts: [layoutB, layoutD, layoutE]
        )

        let (b, d, e) = (nodeB, nodeD, nodeE)
        fixture.setLayoutSpecBlock({ _, _ in
            StackLayout(
                direction: .horizontal, spacing: 0, justifyContent: .spaceBetween, alignItems: .start,
                children: [b, d, e]
            )
        }, for: nodeA)
    }

    /// Fixture 5: Same as fixture 1, but with a bigger root node (node A).
    ///
    /// [A: HorizStack([B, C, D])]. A is (15x1), B is (1x1), C is (2x1), D is (1x1)
    private func configureFixture5() {
        let fixture = fixture5

        fixture.addSizeRange(Self.unboundedWidthOneHigh, for: nodeB)
        let layoutB = ComputedLayout(element: nodeB, size: CGSize(width: 1, height: 1), position: CGPoint(x: 0, y: 0))

        fixture.addSizeRange(Self.unboundedWidthOneHigh, for: nodeC)
        let layoutC = ComputedLayout(element: nodeC, size: CGSize(width: 2, height: 1), position: CGPoint(x: 4, y: 0))

        fixture.addSizeRange(Self.unboundedWidthOneHigh, for: nodeD)
        let layoutD = ComputedLayout(element: nodeD, size: CGSize(width: 1, height: 1), position: CGPoint(x: 9, y: 0))

        fixture.addSizeRange(SizeRange(size: CGSize(width: 15, height: 1)), for: nodeA)
        fixture.layout = ComputedLayout(
            element: nodeA, size: CGSize(width: 15, height: 1), position: nil, sublayouts: [layoutB, layoutC, layoutD]
        )

        fixture.setLayoutSpecBlock(fixture1and3and5NodeALayoutSpecBlock, for: nodeA)
    }
}
