@testable import KimeDisplay
import KimeLayout
import Testing
import UIKit

// Upstream: Tests/ASLayoutFlatteningTests.mm.
// Group: L.
//
// KimeLayoutTests.LayoutFlatteningTests covers the same algorithm with host-safe stand-in elements.
// These are the upstream tests as written, with real `Node`s (and `EmptyLayout` for
// upstream's bare `ASLayoutSpec`), plus node-level checks of `measuredLayout` flattening.
// Upstream's "reused" checks are value equality (`XCTAssertEqualObjects` / `containsObject:`).

private func layout(
    _ element: any LayoutElement, position: CGPoint? = .zero, _ sublayouts: [ComputedLayout] = []
) -> ComputedLayout {
    ComputedLayout(element: element, size: CGSize(width: 100, height: 100), position: position, sublayouts: sublayouts)
}

/// Keeps the elements alive and records them by role, like upstream's subnode / layoutSpec blocks.
private final class FlatteningElements {
    var subnodes: [Node] = []
    var layoutSpecs: [EmptyLayout] = []
    var indirectSubnodes: [Node] = []

    func subnode() -> Node {
        subnodes.append(Node()); return subnodes.last!
    }

    func layoutSpec() -> EmptyLayout {
        layoutSpecs.append(EmptyLayout()); return layoutSpecs.last!
    }

    func indirectSubnode() -> Node {
        indirectSubnodes.append(Node()); return indirectSubnodes.last!
    }
}

@Suite @MainActor struct LayoutFlatteningTests {
    // upstream: ASLayoutFlatteningTests.testThatFlattenedLayoutContainsOnlyDirectSubnodesInValidOrder
    @Test func flattenedLayoutContainsOnlyDirectSubnodesInValidOrder() {
        let flattenedLayout: ComputedLayout
        do {
            let e = FlatteningElements()
            let sublayouts = [
                layout(e.subnode(), [
                    layout(e.indirectSubnode()),
                ]),
                layout(e.layoutSpec(), [
                    layout(e.subnode()),
                    layout(e.layoutSpec(), [
                        layout(e.layoutSpec()),
                        layout(e.subnode()),
                    ]),
                    layout(e.layoutSpec()),
                ]),
                layout(e.layoutSpec(), [
                    layout(e.subnode(), [
                        layout(e.indirectSubnode()),
                        layout(e.indirectSubnode(), [
                            layout(e.indirectSubnode()),
                        ]),
                    ]),
                ]),
                layout(e.subnode()),
            ]

            let rootNode = Node()
            let originalLayout = ComputedLayout(
                element: rootNode,
                size: CGSize(width: 1000, height: 1000),
                sublayouts: sublayouts
            )
            flattenedLayout = originalLayout.filteredNodeLayoutTree()
            let flattenedSublayouts = flattenedLayout.sublayouts

            #expect(originalLayout.elementID == flattenedLayout.elementID, "The root node should be reserved")
            #expect(flattenedLayout.position == nil, "Position of the root layout should be null")
            #expect(
                e.subnodes.count == flattenedSublayouts.count,
                "Flattened layout should only contain direct subnodes"
            )
            for (subnode, sublayout) in zip(e.subnodes, flattenedSublayouts) {
                #expect(
                    sublayout.element === subnode,
                    "Sublayouts should be in correct order (flattened in DFS fashion)"
                )
            }
        }

        // The elements went out of scope (upstream @autoreleasepool): the flattened layout retains them.
        for sublayout in flattenedLayout.sublayouts {
            #expect(sublayout.element != nil, "Sublayout elements should be retained")
            #expect(sublayout.sublayouts.isEmpty, "Sublayouts should not have their own sublayouts")
        }
    }

    // MARK: - Reusing layouts while flattening

    // upstream: ASLayoutFlatteningTests.testThatLayoutWithNonNullPositionIsNotReused
    @Test func layoutWithNonNullPositionIsNotReused() {
        let rootNode = Node()
        let originalLayout = layout(rootNode, position: CGPoint(x: 10, y: 10))
        let flattenedLayout = originalLayout.filteredNodeLayoutTree()
        #expect(originalLayout != flattenedLayout, "Layout should not be reused")
        #expect(flattenedLayout.position == nil, "Position of a root layout should be null")
    }

    // upstream: ASLayoutFlatteningTests.testThatLayoutWithNullPositionAndNoSublayoutIsReused
    @Test func layoutWithNullPositionAndNoSublayoutIsReused() {
        let rootNode = Node()
        let originalLayout = layout(rootNode, position: nil)
        let flattenedLayout = originalLayout.filteredNodeLayoutTree()
        #expect(originalLayout == flattenedLayout, "Layout should be reused")
        #expect(flattenedLayout.position == nil, "Position of a root layout should be null")
    }

    // upstream: ASLayoutFlatteningTests.testThatLayoutWithNullPositionAndFlattenedNodeSublayoutsIsReused
    @Test func layoutWithNullPositionAndFlattenedNodeSublayoutsIsReused() {
        let flattenedLayout: ComputedLayout
        do {
            let rootNode = Node()
            let e = FlatteningElements()
            let originalLayout = layout(rootNode, position: nil, [
                layout(e.subnode(), position: CGPoint(x: 10, y: 10)),
                layout(e.subnode(), position: CGPoint(x: 20, y: 20)),
                layout(e.subnode(), position: CGPoint(x: 30, y: 30)),
            ])
            flattenedLayout = originalLayout.filteredNodeLayoutTree()
            #expect(originalLayout == flattenedLayout, "Layout should be reused")
            #expect(flattenedLayout.position == nil, "Position of the root layout should be null")
        }

        for sublayout in flattenedLayout.sublayouts {
            #expect(sublayout.element != nil, "Sublayout elements should be retained")
            #expect(sublayout.sublayouts.isEmpty, "Sublayouts should not have their own sublayouts")
        }
    }

    // upstream: ASLayoutFlatteningTests.testThatLayoutWithNullPositionAndUnflattenedSublayoutsIsNotReused
    @Test func layoutWithNullPositionAndUnflattenedSublayoutsIsNotReused() {
        let flattenedLayout: ComputedLayout
        do {
            let rootNode = Node()
            let e = FlatteningElements()
            var reusedLayouts: [ComputedLayout] = []
            func reusedLayout(_ subnode: Node) -> ComputedLayout {
                reusedLayouts.append(layout(subnode))
                return reusedLayouts.last!
            }

            // Layouts with sublayouts of both nodes and layout specs should not be reused.
            // However, all flattened node sublayouts with valid position should be reused.
            let originalLayout = layout(rootNode, position: nil, [
                reusedLayout(e.subnode()),
                // The 2 node sublayouts below should be reused although they are in a layout spec
                // sublayout, because each of them has an absolute position of zero. This case can
                // happen, for example, as the result of a background/overlay layout spec.
                layout(e.layoutSpec(), [
                    reusedLayout(e.subnode()),
                    reusedLayout(e.subnode()),
                ]),
                layout(e.subnode(), [
                    layout(e.layoutSpec()),
                ]),
                layout(e.subnode(), [
                    layout(e.indirectSubnode()),
                ]),
                layout(e.subnode(), position: CGPoint(x: 10, y: 10)),
                // The 2 node sublayouts below shouldn't be reused because they have non-zero absolute positions.
                layout(e.layoutSpec(), position: CGPoint(x: 20, y: 20), [
                    layout(e.subnode()),
                    layout(e.subnode()),
                ]),
            ])
            flattenedLayout = originalLayout.filteredNodeLayoutTree()
            let flattenedSublayouts = flattenedLayout.sublayouts

            #expect(originalLayout != flattenedLayout, "Original layout should not be reused")
            #expect(originalLayout.elementID == flattenedLayout.elementID, "The root node should be reserved")
            #expect(flattenedLayout.position == nil, "Position of the root layout should be null")
            #expect(reusedLayouts.count <= flattenedSublayouts.count, "Some sublayouts can't be reused")
            #expect(
                e.subnodes.count == flattenedSublayouts.count,
                "Flattened layout should only contain direct subnodes"
            )
            var numberOfActualReusedLayouts = 0
            for (subnode, sublayout) in zip(e.subnodes, flattenedSublayouts) {
                #expect(
                    sublayout.element === subnode,
                    "Sublayouts should be in correct order (flattened in DFS fashion)"
                )
                if reusedLayouts.contains(sublayout) {
                    numberOfActualReusedLayouts += 1
                }
            }
            #expect(numberOfActualReusedLayouts == reusedLayouts.count, "Should reuse all layouts that can be reused")
        }

        for sublayout in flattenedLayout.sublayouts {
            #expect(sublayout.element != nil, "Sublayout elements should be retained")
            #expect(sublayout.sublayouts.isEmpty, "Sublayouts should not have their own sublayouts")
        }
    }

    // MARK: - Node-level flattening

    // new: a node's measuredLayout is the flattened layout of its spec: only direct subnodes, in
    // depth-first order, at absolute positions, with the root position null
    @Test func calculatedLayoutIsFlattened() throws {
        let a = Node()
        let b = Node()
        let c = Node()
        for node in [a, b, c] {
            node.style.preferredSize = CGSize(width: 10, height: 10)
        }
        let node = Node()
        node.managesSubnodes = true
        node.layoutProvider = { _, _ in
            let inner = StackLayout(direction: .horizontal, children: [b, c])
            return InsetLayout(
                insets: LayoutInsets(top: 5, left: 5, bottom: 5, right: 5),
                child: StackLayout(direction: .vertical, children: [a, inner])
            )
        }

        let layout = node.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: 100, height: 100)))
        let calculated = try #require(node.measuredLayout)
        #expect(calculated == layout)
        #expect(calculated.element === node)
        #expect(calculated.position == nil)
        #expect(calculated.sublayouts.count == 3)
        guard calculated.sublayouts.count == 3 else { return }
        #expect(calculated.sublayouts.map(\.elementID) == [a, b, c].map(ObjectIdentifier.init))
        #expect(calculated.sublayouts.allSatisfy { $0.sublayouts.isEmpty })
        #expect(calculated.sublayouts[0].position == CGPoint(x: 5, y: 5))
        #expect(calculated.sublayouts[1].position == CGPoint(x: 5, y: 15))
        #expect(calculated.sublayouts[2].position == CGPoint(x: 15, y: 15))
    }

    // new: with storesUnflattenedLayouts, unflattenedMeasuredLayout keeps the spec tree
    // whose flattening is measuredLayout
    @Test func unflattenedCalculatedLayoutIsStoredWhenRequested() throws {
        let previous = Node.storesUnflattenedLayouts
        Node.storesUnflattenedLayouts = true
        defer { Node.storesUnflattenedLayouts = previous }

        let child = Node()
        child.style.preferredSize = CGSize(width: 10, height: 10)
        let node = Node()
        node.managesSubnodes = true
        node.layoutProvider = { _, _ in
            InsetLayout(insets: LayoutInsets(top: 1, left: 1, bottom: 1, right: 1), child: child)
        }

        _ = node.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: 100, height: 100)))
        let unflattened = try #require(node.unflattenedMeasuredLayout)
        #expect(unflattened.filteredNodeLayoutTree() == node.measuredLayout)
        #expect(unflattened.sublayouts.contains { $0.type == .layoutContainer })
    }
}
