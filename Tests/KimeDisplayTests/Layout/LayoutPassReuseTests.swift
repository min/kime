import Foundation
@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// New tests for the layout pass reusing measured layouts: measuring a root, setting its frame to the measured
// size and laying it out (what a host that sizes a node itself does every frame, for example a streaming
// Markdown node) computes each layout once.

/// A leaf whose measured width is `width`, counting its layout computations.
private final class ResizableLeafNode: Node {
    nonisolated let calculateCount = Counter()
    nonisolated private let storedWidth = Mutex<CGFloat>(40)

    nonisolated var width: CGFloat {
        get { storedWidth.withLock { $0 } }
        set {
            storedWidth.withLock { $0 = newValue }
            setNeedsLayout()
        }
    }

    override func size(fitting: CGSize) -> CGSize {
        CGSize(width: width, height: 20)
    }

    override func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        calculateCount.increment()
        return super.computeLayout(sizeRange: sizeRange)
    }
}

/// A node laying out `children` in a vertical stack, counting its layout computations.
private final class StackingNode: Node {
    nonisolated let calculateCount = Counter()
    nonisolated let children: [Node]

    nonisolated init(children: [Node]) {
        self.children = children
        super.init()
        managesSubnodes = true
    }

    override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        StackLayout(direction: .vertical, alignItems: .start, children: children)
    }

    override func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        calculateCount.increment()
        return super.computeLayout(sizeRange: sizeRange)
    }
}

private let widthRange = SizeRange(
    min: CGSize(width: 300, height: 0),
    max: CGSize(width: 300, height: CGFloat.infinity)
)

@Suite @MainActor struct LayoutPassReuseTests {
    private func measureThenLayOut(_ root: Node) {
        let size = root.measure(sizeRange: widthRange).size
        root.frame = CGRect(origin: .zero, size: size)
        root.view.layoutIfNeeded()
    }

    // new: a container whose size did not change but whose measured layout did (its child grew) applies its
    // new layout in the same layout pass, before the child lays itself out, so the child is not laid out at
    // stale bounds, computed again and made to re-measure every node above it
    @Test func containerWithSameSizeAppliesItsNewLayoutBeforeItsChild() {
        let leaf = ResizableLeafNode()
        let container = StackingNode(children: [leaf])
        container.style.preferredSize = CGSize(width: 200, height: 50)
        let root = StackingNode(children: [container])
        measureThenLayOut(root)
        #expect(leaf.frame.size == CGSize(width: 40, height: 20))

        // The leaf grows; the container is invalidated without being marked for layout (as when a parent
        // invalidates the layout caches of the nodes between it and a changed descendant).
        leaf.width = 80
        container.invalidateLayout()
        root.invalidateLayout()
        root.setNeedsLayout()
        let counts = (root.calculateCount.count, container.calculateCount.count, leaf.calculateCount.count)
        measureThenLayOut(root)

        #expect(root.calculateCount.count == counts.0 + 1, "the root is computed once")
        #expect(container.calculateCount.count == counts.1 + 1, "the container is computed once")
        #expect(leaf.calculateCount.count == counts.2 + 1, "the leaf is computed once")
        #expect(leaf.frame.size == CGSize(width: 80, height: 20))
        #expect(container.frame.size == CGSize(width: 200, height: 50))
    }

    // new: measuring, setting the frame to the measured size and laying out computes each layout once per cycle
    @Test func everyCycleComputesOnce() {
        let leaf = ResizableLeafNode()
        let root = StackingNode(children: [leaf])
        for cycle in 1...5 {
            leaf.width = CGFloat(40 + cycle * 10)
            root.invalidateLayout()
            root.setNeedsLayout()
            measureThenLayOut(root)
            #expect(root.calculateCount.count == cycle)
            #expect(leaf.calculateCount.count == cycle)
            #expect(leaf.frame.size == CGSize(width: CGFloat(40 + cycle * 10), height: 20))
        }
    }

    // new: bounds that differ from the measured size still lay the node out again at the bounds
    @Test func differentBoundsStillRecompute() {
        let leaf = ResizableLeafNode()
        _ = leaf.measure(sizeRange: widthRange)
        leaf.frame = CGRect(x: 0, y: 0, width: 300, height: 60)
        leaf.view.layoutIfNeeded()
        #expect(leaf.calculateCount.count == 2)
        #expect(leaf.measuredSize == CGSize(width: 300, height: 60))
    }

    // new: laying out a subnode with a newer pending layout during a parent's layoutSublayouts must not
    // walk back up Core Animation's superlayer chain and re-enter a dirty ancestor's layoutSublayers
    @Test func subnodeWithNewerPendingLayoutDoesNotReenterDirtyAncestor() {
        final class SwapContainerNode: Node {
            nonisolated let first: Node
            nonisolated let second: Node
            nonisolated let useSecond = Mutex(false)
            @MainActor var layoutCount = 0

            nonisolated init(first: Node, second: Node) {
                self.first = first
                self.second = second
                super.init()
                managesSubnodes = true
            }

            override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
                let child = useSecond.withLock { $0 } ? second : first
                return StackLayout(direction: .vertical, alignItems: .start, children: [child])
            }

            override func layout() {
                super.layout()
                layoutCount += 1
            }
        }

        final class ObservingStackNode: Node {
            nonisolated let child: Node
            @MainActor var didLayout: (@MainActor () -> Void)?

            nonisolated init(child: Node) {
                self.child = child
                super.init()
                managesSubnodes = true
            }

            override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
                StackLayout(direction: .vertical, alignItems: .start, children: [child])
            }

            override func layout() {
                super.layout()
                didLayout?()
            }
        }

        // When SwapContainerNode swaps `first` -> `second`, `addSubview(second.view)` marks
        // `container.layer` as needing layout. Calling `second.layer.layoutIfNeeded()` inside
        // `layoutSublayouts()` walks up to `container.layer` and re-enters `container.layoutSublayers()`
        // while `container.layoutPass()` is still on the stack, running `container.layout()` before
        // `second` finishes its own layout (or recursing unboundedly if an ancestor stays dirty).
        let first = ResizableLeafNode()
        let innerLeaf = ResizableLeafNode()
        let second = ObservingStackNode(child: innerLeaf)
        second.style.preferredSize = CGSize(width: 200, height: 50)
        let container = SwapContainerNode(first: first, second: second)
        container.style.preferredSize = CGSize(width: 200, height: 50)
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 300))
        window.addSubview(container.view)

        let fixedRange = SizeRange(size: CGSize(width: 200, height: 50))
        _ = container.measure(sizeRange: fixedRange)
        container.frame = CGRect(x: 0, y: 0, width: 200, height: 50)
        container.view.layoutIfNeeded()
        #expect(container.layoutCount == 1)

        // Pre-load `second` so it has a loaded layer, then give it a newer pending layout and swap it in.
        _ = second.view
        _ = second.measure(sizeRange: fixedRange)
        second.frame = CGRect(x: 0, y: 0, width: 200, height: 50)
        second.view.layoutIfNeeded()
        innerLeaf.width = 90
        second.invalidateLayout()

        var containerLayoutCountDuringChildLayout: Int?
        second.didLayout = {
            if containerLayoutCountDuringChildLayout == nil {
                containerLayoutCountDuringChildLayout = container.layoutCount
            }
        }

        container.useSecond.withLock { $0 = true }
        container.invalidateLayout()
        _ = container.measure(sizeRange: fixedRange)
        container.setNeedsLayout()
        container.view.layoutIfNeeded()

        #expect(
            containerLayoutCountDuringChildLayout == 1,
            "child layout must run inside container's layoutSublayouts without re-entering container.layoutSublayers"
        )
        #expect(innerLeaf.frame.size == CGSize(width: 90, height: 20))
        container.view.removeFromSuperview()
    }

    // new: measuring a node in another size range and then hitting its calculated layout clears the stale
    // pending layout so it does not look newer than the applied layout
    @Test func calculatedLayoutHitClearsStalePendingLayout() {
        let leaf = ResizableLeafNode()
        let rangeA = SizeRange(min: .zero, max: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
        let rangeB = SizeRange(min: .zero, max: CGSize(width: 300, height: 100))

        _ = leaf.measure(sizeRange: rangeB)
        leaf.frame = CGRect(origin: .zero, size: CGSize(width: 40, height: 20))
        leaf.view.layoutIfNeeded()

        // Measure in rangeA (creates pending with rangeA), then measure in rangeB (hits calculated).
        _ = leaf.measure(sizeRange: rangeA)
        _ = leaf.measure(sizeRange: rangeB)

        let hasNewer = leaf.withLock {
            leaf.lockedHasNewerPendingLayout(boundsSize: CGSize(width: 40, height: 20))
        }
        #expect(!hasNewer)
    }
}
