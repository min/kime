@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// Upstream: Tests/ASDisplayNodeTests.mm, the layout tests (layout specs, subnode ordering, transitions).
// Group: L.

/// Upstream `DeclareNodeNamed(n)`: a plain node with a debug name.
private func namedNode(_ name: String) -> Node {
    let node = Node()
    node.debugName = name
    return node
}

/// Upstream `orderStringFromSubnodes`.
private func orderString(subnodesOf node: Node) -> String {
    node.subnodes.map { $0.debugName ?? "" }.joined(separator: ",")
}

/// Upstream `orderStringFromSubviews`.
@MainActor private func orderString(subviewsOf view: UIView) -> String {
    view.subviews.map { NodeLookup.node(for: $0)?.debugName ?? "" }.joined(separator: ",")
}

/// Upstream `orderStringFromSublayers`.
@MainActor private func orderString(sublayersOf layer: CALayer) -> String {
    (layer.sublayers ?? []).map { NodeLookup.node(for: $0)?.debugName ?? "" }.joined(separator: ",")
}

/// Upstream `XCTAssertNodeSubnodeSubviewSublayerOrder(n, YES /* loaded */, NO /* layer backed */, order, description)`.
@MainActor private func expectSubnodeSubviewSublayerOrder(
    _ node: Node, _ order: String, _ description: String,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(
        orderString(subnodesOf: node) == order,
        "Incorrect node order for \(description)",
        sourceLocation: sourceLocation
    )
    #expect(
        orderString(subviewsOf: node.view) == order,
        "Incorrect subviews for \(description)",
        sourceLocation: sourceLocation
    )
    #expect(
        orderString(sublayersOf: node.layer) == order,
        "Incorrect sublayers for \(description)",
        sourceLocation: sourceLocation
    )
}

private func identical(_ lhs: [Node], _ rhs: [Node]) -> Bool {
    lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { $0 === $1 }
}

/// State of the random-ordering test, shared with the (Sendable) layout spec block.
private struct RandomOrderState: Sendable {
    var allNodes: [Node]
    var testPrevious: [Node] = []
    var testPending: [Node] = []
    var testCount = 0

    /// Upstream's "shuffle and add" loop: a partial Fisher-Yates shuffle of 1...9 nodes.
    mutating func shuffledPrefix() -> [Node] {
        var result: [Node] = []
        let length = Int.random(in: 1...9)
        for n in 0..<length {
            allNodes.swapAt(n, n + Int.random(in: 0..<(10 - n)))
            result.append(allNodes[n])
        }
        return result
    }
}

@Suite @MainActor struct DisplayNodeLayoutGroupTests {
    // upstream: ASDisplayNodeTests.testThatItsSafeToAutomeasureANodeMidTransition
    @Test func itsSafeToAutomeasureANodeMidTransition() {
        let supernode = Node()
        _ = supernode.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: 100, height: 100)))
        let node = Node()
        node.bounds = CGRect(x: 0, y: 0, width: 50, height: 50)
        supernode.add(subnode: node)

        #expect(node.measuredLayout == nil)
        #expect(node.layer.needsLayout())

        supernode.transitionLayout(animated: false, measureAsynchronously: true, completion: nil)

        // Upstream: XCTAssertNoThrow. Reaching the next line is the assertion.
        node.view.layoutIfNeeded()
    }

    // upstream: ASDisplayNodeTests.testSettingPropertiesViaStyllableProtocol
    @Test func settingPropertiesViaStylableProtocol() {
        let node = Node()
        let returnedNode = node.styled { style in
            style.width = Dimension(points: 100)
            style.flexGrow = 1.0
            style.flexShrink = 1.0
        }

        #expect(returnedNode === node)
        #expect(node.style.width == Dimension(points: 100))
        #expect(node.style.flexGrow == 1.0, "flexGrow should have have the value 1.0")
        #expect(node.style.flexShrink == 1.0, "flexShrink should have have the value 1.0")
    }

    // upstream: ASDisplayNodeTests.testThatStackSpecOrdersSubnodesCorrectlyRandomness
    @Test func stackSpecOrdersSubnodesCorrectlyRandomness() {
        // The z-order of nodes matches the stack spec, including after several random relayouts / transitions.
        let node = Node()
        node.managesSubnodes = true

        let allNodes = ["a", "b", "c", "d", "e", "f", "g", "h", "i", "j"].map(namedNode)
        var initial = RandomOrderState(allNodes: allNodes)
        initial.testPrevious = initial.shuffledPrefix()
        let state = Mutex(initial)

        node.layoutProvider = { _, _ in
            let stack = StackLayout.vertical()
            stack.children = state.withLock { state in
                defer { state.testCount += 1 }
                if state.testCount == 0 {
                    return state.testPrevious
                }
                state.testPending = state.shuffledPrefix()
                return state.testPending
            }
            return stack
        }

        sizeToFit(node, SizeRange(size: CGSize(width: 100, height: 100)))
        node.view.layoutIfNeeded()

        // Because managesSubnodes is used, the subnodes array is constructed from the layout spec's
        // children.
        let testPrevious = state.withLock { $0.testPrevious }
        var expected = testPrevious.map { $0.debugName ?? "" }.joined(separator: ",")
        #expect(identical(node.subnodes, testPrevious), "subnodes: \(node.subnodes), array: \(testPrevious)")
        expectSubnodeSubviewSublayerOrder(node, expected, "Initial order")

        for n in 0..<25 {
            node.invalidateLayout()
            node.view.setNeedsLayout()
            node.view.layoutIfNeeded()

            let testPending = state.withLock { $0.testPending }
            #expect(identical(node.subnodes, testPending), "subnodes: \(node.subnodes), array: \(testPending)")
            expected = testPending.map { $0.debugName ?? "" }.joined(separator: ",")

            #expect(orderString(subnodesOf: node) == expected, "Incorrect node order for Random order #\(n)")
            #expect(orderString(subviewsOf: node.view) == expected, "Incorrect subviews for Random order #\(n)")
            #expect(orderString(sublayersOf: node.layer) == expected, "Incorrect sublayers for Random order #\(n)")
        }
    }

    // upstream: ASDisplayNodeTests.testThatStackSpecOrdersSubnodesCorrectly
    @Test func stackSpecOrdersSubnodesCorrectly() {
        // The z-order of nodes matches the stack spec, including after relayout / transition.
        let node = Node()
        node.managesSubnodes = true

        let a = namedNode("a")
        let b = namedNode("b")
        let c = namedNode("c")
        let d = namedNode("d")
        let e = namedNode("e")

        let nodesForwardOrder = [a, b, c, d]
        let nodesReverseOrder = [d, c, b, a]
        let addAndMoveOrder = [a, b, e, d, c]

        let testCount = Mutex(0)
        node.layoutProvider = { _, _ in
            let stack = StackLayout.vertical()
            let count = testCount.withLock { count in
                defer { count += 1 }
                return count
            }
            switch count {
            case 0: stack.children = nodesForwardOrder
            case 1: stack.children = nodesReverseOrder
            default: stack.children = addAndMoveOrder
            }
            return stack
        }

        sizeToFit(node, SizeRange(size: CGSize(width: 100, height: 100)))
        node.view.layoutIfNeeded()

        // Because managesSubnodes is used, the subnodes array is constructed from the layout spec's
        // children.
        #expect(identical(node.subnodes, nodesForwardOrder), "subnodes: \(node.subnodes), array: \(nodesForwardOrder)")
        expectSubnodeSubviewSublayerOrder(node, "a,b,c,d", "Forward order")

        node.invalidateLayout()
        node.view.setNeedsLayout()
        node.view.layoutIfNeeded()

        // It's critical that the items are in the new order so that event handling and apparent
        // z-position are correct. (Upstream FIXME: the reversal case was not passing at the time.)
        #expect(identical(node.subnodes, nodesReverseOrder), "subnodes: \(node.subnodes), array: \(nodesReverseOrder)")
        expectSubnodeSubviewSublayerOrder(node, "d,c,b,a", "Reverse order")

        node.invalidateLayout()
        node.view.setNeedsLayout()
        node.view.layoutIfNeeded()
        #expect(identical(node.subnodes, addAndMoveOrder), "subnodes: \(node.subnodes), array: \(addAndMoveOrder)")
        expectSubnodeSubviewSublayerOrder(node, "a,b,e,d,c", "AddAndMove order")
    }

    // upstream: ASDisplayNodeTests.testThatOverlaySpecOrdersSubnodesCorrectly
    @Test func overlaySpecOrdersSubnodesCorrectly() throws {
        let node = Node()
        node.managesSubnodes = true
        let underlay = namedNode("underlay")
        let overlay = namedNode("overlay")
        node.layoutProvider = { _, _ in
            // The inset spec here is crucial. If the nodes themselves are children, it passed before the fix.
            OverlayLayout(child: InsetLayout(insets: .zero, child: underlay), overlay: overlay)
        }

        sizeToFit(node, SizeRange(size: CGSize(width: 100, height: 100)))
        node.view.layoutIfNeeded()

        let underlayIndex = try #require(node.subnodes.firstIndex { $0 === underlay })
        let overlayIndex = try #require(node.subnodes.firstIndex { $0 === overlay })
        #expect(underlayIndex < overlayIndex)
    }

    // upstream: ASDisplayNodeTests.testThatBackgroundLayoutSpecOrdersSubnodesCorrectly
    @Test func backgroundLayoutSpecOrdersSubnodesCorrectly() throws {
        let node = Node()
        node.managesSubnodes = true
        let underlay = namedNode("underlay")
        let overlay = namedNode("overlay")
        node.layoutProvider = { _, _ in
            // The inset spec here is crucial. If the nodes themselves are children, it passed before the fix.
            BackgroundLayout(child: overlay, background: InsetLayout(insets: .zero, child: underlay))
        }

        sizeToFit(node, SizeRange(size: CGSize(width: 100, height: 100)))
        node.view.layoutIfNeeded()

        let underlayIndex = try #require(node.subnodes.firstIndex { $0 === underlay })
        let overlayIndex = try #require(node.subnodes.firstIndex { $0 === overlay })
        #expect(underlayIndex < overlayIndex)
    }
}
