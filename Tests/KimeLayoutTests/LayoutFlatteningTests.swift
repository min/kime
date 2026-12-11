import CoreGraphics
import KimeCore
@testable import KimeLayout
import KimeTestSupport
import Testing

// Upstream ASLayoutFlatteningTests is a KimeDisplay suite, but the flattening algorithm
// (`-[ASLayout filteredNodeLayoutTree]`) lives in ASLayout. These are its tests with host-safe test
// elements in place of ASDisplayNode (display-node typed `TestNode`) and ASLayoutContainer (`EmptyLayout`).
// Upstream's "reused" checks are value equality (`XCTAssertEqualObjects` / `containsObject:`), which
// carry over to the value-typed `Layout` unchanged.

private func layout(
    _ element: any LayoutElement, position: CGPoint? = .zero, _ sublayouts: [ComputedLayout] = []
) -> ComputedLayout {
    ComputedLayout(element: element, size: CGSize(width: 100, height: 100), position: position, sublayouts: sublayouts)
}

/// Keeps the elements alive and records them by role, like upstream's subnode / layoutSpec blocks.
private final class Elements {
    var subnodes: [TestNode] = []
    var layoutSpecs: [EmptyLayout] = []
    var indirectSubnodes: [TestNode] = []

    func subnode() -> TestNode {
        subnodes.append(TestNode(.red)); return subnodes.last!
    }

    func layoutContainer() -> EmptyLayout {
        layoutSpecs.append(EmptyLayout()); return layoutSpecs.last!
    }

    func indirectSubnode() -> TestNode {
        indirectSubnodes.append(TestNode(.blue)); return indirectSubnodes.last!
    }
}

@Suite struct LayoutFlatteningTests {
    // upstream: ASLayoutFlatteningTests.testThatFlattenedLayoutContainsOnlyDirectSubnodesInValidOrder
    @Test func flattenedLayoutContainsOnlyDirectSubnodesInValidOrder() {
        let e = Elements()
        let sublayouts = [
            layout(e.subnode(), [
                layout(e.indirectSubnode()),
            ]),
            layout(e.layoutContainer(), [
                layout(e.subnode()),
                layout(e.layoutContainer(), [
                    layout(e.layoutContainer()),
                    layout(e.subnode()),
                ]),
                layout(e.layoutContainer()),
            ]),
            layout(e.layoutContainer(), [
                layout(e.subnode(), [
                    layout(e.indirectSubnode()),
                    layout(e.indirectSubnode(), [
                        layout(e.indirectSubnode()),
                    ]),
                ]),
            ]),
            layout(e.subnode()),
        ]
        let rootNode = TestNode(.green)
        let originalLayout = ComputedLayout(
            element: rootNode,
            size: CGSize(width: 1000, height: 1000),
            sublayouts: sublayouts
        )
        let flattenedLayout = originalLayout.filteredNodeLayoutTree()
        let flattenedSublayouts = flattenedLayout.sublayouts

        #expect(originalLayout.elementID == flattenedLayout.elementID, "The root node should be reserved")
        #expect(flattenedLayout.position == nil, "Position of the root layout should be null")
        #expect(e.subnodes.count == flattenedSublayouts.count, "Flattened layout should only contain direct subnodes")
        for (subnode, sublayout) in zip(e.subnodes, flattenedSublayouts) {
            #expect(
                ObjectIdentifier(subnode) == sublayout.elementID,
                "Sublayouts should be in correct order (flattened in DFS fashion)"
            )
        }
        for sublayout in flattenedSublayouts {
            #expect(sublayout.sublayouts.isEmpty, "Sublayouts should not have their own sublayouts")
        }
    }

    // upstream: ASLayoutFlatteningTests.testThatLayoutWithNonNullPositionIsNotReused
    @Test func layoutWithNonNullPositionIsNotReused() {
        let rootNode = TestNode(.green)
        let originalLayout = layout(rootNode, position: CGPoint(x: 10, y: 10))
        let flattenedLayout = originalLayout.filteredNodeLayoutTree()
        #expect(originalLayout != flattenedLayout, "Layout should not be reused")
        #expect(flattenedLayout.position == nil, "Position of a root layout should be null")
    }

    // upstream: ASLayoutFlatteningTests.testThatLayoutWithNullPositionAndNoSublayoutIsReused
    @Test func layoutWithNullPositionAndNoSublayoutIsReused() {
        let rootNode = TestNode(.green)
        let originalLayout = layout(rootNode, position: nil)
        let flattenedLayout = originalLayout.filteredNodeLayoutTree()
        #expect(originalLayout == flattenedLayout, "Layout should be reused")
        #expect(flattenedLayout.position == nil, "Position of a root layout should be null")
    }

    // upstream: ASLayoutFlatteningTests.testThatLayoutWithNullPositionAndFlattenedNodeSublayoutsIsReused
    @Test func layoutWithNullPositionAndFlattenedNodeSublayoutsIsReused() {
        let flattenedLayout: ComputedLayout
        do {
            let rootNode = TestNode(.green)
            let e = Elements()
            let originalLayout = layout(rootNode, position: nil, [
                layout(e.subnode(), position: CGPoint(x: 10, y: 10)),
                layout(e.subnode(), position: CGPoint(x: 20, y: 20)),
                layout(e.subnode(), position: CGPoint(x: 30, y: 30)),
            ])
            flattenedLayout = originalLayout.filteredNodeLayoutTree()
            #expect(originalLayout == flattenedLayout, "Layout should be reused")
            #expect(flattenedLayout.position == nil, "Position of the root layout should be null")
        }
        // The elements went out of scope: the flattened layout must have retained them.
        for sublayout in flattenedLayout.sublayouts {
            #expect(sublayout.element != nil, "Sublayout elements should be retained")
            #expect(sublayout.sublayouts.isEmpty, "Sublayouts should not have their own sublayouts")
        }
    }

    // upstream: ASLayoutFlatteningTests.testThatLayoutWithNullPositionAndUnflattenedSublayoutsIsNotReused
    @Test func layoutWithNullPositionAndUnflattenedSublayoutsIsNotReused() {
        let flattenedLayout: ComputedLayout
        do {
            let rootNode = TestNode(.green)
            let e = Elements()
            var reusedLayouts: [ComputedLayout] = []
            func reusedLayout(_ subnode: TestNode) -> ComputedLayout {
                reusedLayouts.append(layout(subnode))
                return reusedLayouts.last!
            }

            // Layouts with sublayouts of both nodes and layout specs should not be reused.
            // However, all flattened node sublayouts with valid position should be reused.
            let originalLayout = layout(rootNode, position: nil, [
                reusedLayout(e.subnode()),
                // The 2 node sublayouts below should be reused although they are in a layout spec sublayout,
                // because each of them has an absolute position of zero (e.g. background/overlay specs).
                layout(e.layoutContainer(), [
                    reusedLayout(e.subnode()),
                    reusedLayout(e.subnode()),
                ]),
                layout(e.subnode(), [
                    layout(e.layoutContainer()),
                ]),
                layout(e.subnode(), [
                    layout(e.indirectSubnode()),
                ]),
                layout(e.subnode(), position: CGPoint(x: 10, y: 10)),
                // The 2 node sublayouts below shouldn't be reused because they have non-zero absolute positions.
                layout(e.layoutContainer(), position: CGPoint(x: 20, y: 20), [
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
                    ObjectIdentifier(subnode) == sublayout.elementID,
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

    // MARK: - New tests for ASLayout

    // new: the initializer ceils size and position to pixels (ASCeilPixelValue / ASCeilPointValues)
    @Test func initializerCeilsToPixels() {
        let node = TestNode(.red)
        let layout = ScreenScale.withValue(3) {
            ComputedLayout(element: node, size: CGSize(width: 10.1, height: 10), position: CGPoint(x: 0.2, y: 1))
        }
        #expect(abs(layout.size.width - 31.0 / 3) < 0.0001)
        #expect(layout.size.height == 10)
        #expect(abs(layout.position!.x - 1.0 / 3) < 0.0001)
        #expect(layout.position!.y == 1)
    }

    // new: assigning position later stores it as given (upstream's synthesized setter)
    @Test func assignedPositionIsNotCeiled() {
        var layout = ComputedLayout(element: TestNode(.red), size: CGSize(width: 10, height: 10))
        layout.position = CGPoint(x: 0.2, y: 0.2)
        #expect(layout.position == CGPoint(x: 0.2, y: 0.2))
    }

    // new: frame clamps a null position to the origin; frame(for:) finds direct sublayouts only
    @Test func frames() {
        let child = TestNode(.red)
        let grandchild = TestNode(.blue)
        let root = ComputedLayout(element: TestNode(.green), size: CGSize(width: 50, height: 50), sublayouts: [
            ComputedLayout(
                element: child,
                size: CGSize(width: 10, height: 20),
                position: CGPoint(x: 5, y: 6),
                sublayouts: [
                    ComputedLayout(element: grandchild, size: CGSize(width: 1, height: 1), position: .zero),
                ]
            ),
        ])
        #expect(root.frame == CGRect(x: 0, y: 0, width: 50, height: 50))
        #expect(root.frame(element: child) == CGRect(x: 5, y: 6, width: 10, height: 20))
        #expect(root.frame(element: grandchild) == nil)
    }

    // new: layouts reference their element weakly; flattened sublayouts retain theirs
    @Test func elementIsWeak() {
        var node: TestNode? = TestNode(.red)
        let layout = ComputedLayout(element: node!, size: .zero)
        #expect(layout.element != nil)
        node = nil
        #expect(layout.element == nil)
    }

    // new: recursiveDescription indents with "    |" per level
    @Test func recursiveDescriptionIndents() {
        let root = ComputedLayout(element: TestNode(.green), size: CGSize(width: 50, height: 50), sublayouts: [
            ComputedLayout(element: TestNode(.red), size: CGSize(width: 10, height: 10), position: .zero),
        ])
        let lines = root.recursiveDescription.split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[1].hasPrefix("    | "))
    }
}
