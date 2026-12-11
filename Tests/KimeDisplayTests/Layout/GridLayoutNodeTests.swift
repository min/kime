import Foundation
@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// new: GridLayout and LayersLayout on real display nodes: automatic subnode management,
// frames applied to the subnodes, measurement off the main thread, and a layout transition between
// two builder layouts.

/// A node whose builder layout switches on a lock-protected state.
private final class GridStateNode: Node {
    nonisolated private let state = Mutex(1)
    nonisolated let a = GridStateNode.leaf(40, 20)
    nonisolated let b = GridStateNode.leaf(30, 30)
    nonisolated let c = GridStateNode.leaf(20, 10)
    nonisolated let badge = GridStateNode.leaf(10, 10)

    nonisolated private static func leaf(_ width: CGFloat, _ height: CGFloat) -> Node {
        let node = Node()
        node.style.preferredSize = CGSize(width: width, height: height)
        return node
    }

    nonisolated var layoutState: Int {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }

    nonisolated override init() {
        super.init()
        managesSubnodes = true
    }

    @LayoutBuilder nonisolated override func layout(sizeRange: SizeRange)
        -> (any LayoutContainer)? {
        if layoutState == 1 {
            // Columns 50 and 100 - 10 - 50 = 40, at x 0 and 60.
            GridLayout(columns: [.fixed(points: 50), .flexible()], spacing: 10, alignment: .topLeading) {
                CellRow { a; b }
            }
        } else {
            // One flexible column of 100: c, then a badged b (badge centred on b).
            GridLayout(columnCount: 1, spacing: 10, alignment: .topLeading) {
                c
                Layers(alignment: .center) { b; badge }
            }
        }
    }
}

private let range = SizeRange(min: .zero, max: CGSize(width: 100, height: CGFloat.infinity))

@Suite @MainActor struct GridLayoutNodeTests {
    // new: the grid's cells become managed subnodes, in order, at the grid's frames.
    @Test func managesSubnodesAndAppliesFrames() {
        let node = GridStateNode()
        sizeToFit(node, range)
        node.view.layoutIfNeeded()
        #expect(node.bounds.size == CGSize(width: 100, height: 30))
        #expect(node.subnodes.count == 2)
        guard node.subnodes.count == 2 else { return }
        #expect(node.subnodes[0] === node.a && node.subnodes[1] === node.b)
        #expect(node.a.frame == CGRect(x: 0, y: 0, width: 40, height: 20))
        #expect(node.b.frame == CGRect(x: 60, y: 0, width: 30, height: 30))
    }

    // new: a grid is measured off the main thread, then applied on it.
    @Test func measuresOffMain() async {
        let node = GridStateNode()
        _ = node.view
        let size = await Task.detached {
            node.measure(sizeRange: range).size
        }.value
        #expect(size == CGSize(width: 100, height: 30))
        node.bounds = CGRect(origin: .zero, size: size)
        node.view.layoutIfNeeded()
        #expect(node.subnodes.count == 2)
    }

    // new: an animated, asynchronously measured layout transition from one builder grid to another
    // inserts and removes subnodes and moves the remaining ones.
    @Test func layoutTransition() async {
        let node = GridStateNode()
        _ = node.a.view
        _ = node.b.view
        sizeToFit(node, range)
        node.view.layoutIfNeeded()
        #expect(node.subnodes.count == 2)

        node.layoutState = 2
        node.invalidateLayout()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            node.transitionLayout(animated: true, measureAsynchronously: true) {
                DispatchQueue.main.async { continuation.resume() }
            }
        }
        #expect(await waitUntil { node.subnodes.count == 3 })
        guard node.subnodes.count == 3 else { return }
        // Which index an inserted subnode gets in an animated transition is the transition's policy;
        // the grid's part is that exactly the laid-out nodes are managed.
        let managed = Set(node.subnodes.map(ObjectIdentifier.init))
        #expect(managed == Set([node.c, node.b, node.badge].map(ObjectIdentifier.init)))
        #expect(node.a.supernode == nil)
        // Row 0: c (10 tall); row 1 at y 20: the 30 × 30 layers with the badge centred at (10, 10).
        #expect(await waitUntil { node.b.frame == CGRect(x: 0, y: 20, width: 30, height: 30) })
        #expect(node.c.frame == CGRect(x: 0, y: 0, width: 20, height: 10))
        #expect(node.badge.frame == CGRect(x: 10, y: 30, width: 10, height: 10))
        #expect(node.measuredSize == CGSize(width: 100, height: 50))
    }
}
