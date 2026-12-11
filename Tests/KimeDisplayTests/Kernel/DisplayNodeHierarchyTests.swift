import Foundation
import KimeCore
@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// Upstream: Tests/ASDisplayNodeTests.mm (hierarchy part): subnode mutation, retain/release,
// interface state, onDidLoad.
//
// Translation notes:
// - Upstream's nil-argument checks (`addSubnode:nil`, `insertSubnode:nil …`) cannot be written in
//   Swift (non-optional parameters) and are dropped.
// - Upstream `ASDisplayNodeFailAssert` misuse checks that recover (invalid index, inserting an
//   existing subnode out of bounds) are observed through `NonFatalAssertion.handler`.
// - Upstream's `ASTestDisplayNode -setInterfaceState:` waited for the CATransaction queue; Swift
//   cannot override the package `setInterfaceState(_:)`, so the tests call
//   `waitForCATransactionQueue()` after each state change instead.
// - `ASCellNode` does not exist in KimeDisplay: a node overriding `supportsRangeManagedInterfaceState`
//   to return true (what ASCellNode does) stands in for it.

// MARK: - Fakes and helpers

/// Creates a window without a scene (see `bridgeWindow` in DisplayNodeBridgeTests: going through a
/// protocol whose witness is deprecated keeps the iOS 26 deprecation out of the tests).
@MainActor private protocol HierarchyWindowMaking {
    static func hierarchyMakeWindow() -> UIWindow
}

extension UIWindow: HierarchyWindowMaking {
    @available(iOS, deprecated: 26.0, message: "test-only window without a scene")
    fileprivate static func hierarchyMakeWindow() -> UIWindow {
        UIWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
    }
}

@MainActor private func hierarchyWindow() -> UIWindow {
    (UIWindow.self as any HierarchyWindowMaking.Type).hierarchyMakeWindow()
}

/// Upstream `ASTestDisplayNode` (the interface-state part).
private final class HierarchyTestNode: Node {
    var displayRangeStateChangedToYES = false
    var displayRangeStateChangedToNO = false
    var hasPreloaded = false
    var preloadStateChangedToYES = false
    var preloadStateChangedToNO = false

    override func didEnterDisplay() {
        super.didEnterDisplay()
        displayRangeStateChangedToYES = true
    }

    override func didExitDisplay() {
        super.didExitDisplay()
        displayRangeStateChangedToNO = true
    }

    override func didEnterPreload() {
        super.didEnterPreload()
        preloadStateChangedToYES = true
        hasPreloaded = true
    }

    override func didExitPreload() {
        super.didExitPreload()
        preloadStateChangedToNO = true
    }
}

/// Stands in for `ASCellNode`: interface state comes from a range controller.
private final class HierarchyRangeManagedNode: Node {
    override var supportsRangeManagedInterfaceState: Bool {
        true
    }
}

/// Hands a node to another thread so its last reference is released there.
private final class HierarchyNodeBox: Sendable {
    private let storage: Mutex<Node?>

    init(_ node: Node? = nil) {
        storage = Mutex(node)
    }

    func set(_ node: Node?) {
        storage.withLock { $0 = node }
    }

    var node: Node? {
        storage.withLock { $0 }
    }

    /// Clears the box, releasing its reference on the calling thread.
    func clear() {
        storage.withLock { $0 = nil }
    }
}

/// Upstream `DeclareNodeNamed`.
private func hierarchyNode(_ name: String, layerBacked: Bool = false) -> Node {
    let node = Node()
    node.debugName = name
    if layerBacked {
        node.isLayerBacked = true
    }
    return node
}

/// Upstream `orderStringFromSubnodes`.
private func subnodeOrder(_ node: Node) -> String {
    node.subnodes.map { $0.debugName ?? "" }.joined(separator: ",")
}

/// Upstream `orderStringFromSubviews`.
@MainActor private func subviewOrder(_ view: UIView) -> String {
    view.subviews.map { NodeLookup.node(for: $0)?.debugName ?? "" }.joined(separator: ",")
}

/// Upstream `orderStringFromSublayers`.
@MainActor private func sublayerOrder(_ layer: CALayer) -> String {
    (layer.sublayers ?? []).map { NodeLookup.node(for: $0)?.debugName ?? "" }.joined(separator: ",")
}

/// Upstream `XCTAssertNodeSubnodeSubviewSublayerOrder`.
@MainActor private func expectOrder(
    _ node: Node,
    loaded: Bool,
    layerBacked: Bool,
    _ order: String,
    _ comment: Comment,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    #expect(subnodeOrder(node) == order, "Incorrect node order for \(comment)", sourceLocation: sourceLocation)
    if loaded {
        if !layerBacked {
            #expect(
                subviewOrder(node.view) == order,
                "Incorrect subviews for \(comment)",
                sourceLocation: sourceLocation
            )
        }
        #expect(
            sublayerOrder(node.layer) == order,
            "Incorrect sublayers for \(comment)",
            sourceLocation: sourceLocation
        )
    }
}

/// Upstream `XCTAssertNodesHaveParent`.
private func expectParent(
    _ parent: Node?,
    _ nodes: Node...,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    for node in nodes {
        #expect(
            node.supernode === parent,
            "\(node.debugName ?? "?") has the wrong parent",
            sourceLocation: sourceLocation
        )
    }
}

/// Upstream `XCTAssertNodesLoaded` / `XCTAssertNodesNotLoaded`.
private func expectLoaded(_ loaded: Bool, _ nodes: Node..., sourceLocation: SourceLocation = #_sourceLocation) {
    for node in nodes {
        #expect(
            node.isLoaded == loaded,
            "\(node.debugName ?? "?") loaded state should be \(loaded)",
            sourceLocation: sourceLocation
        )
    }
}

/// Runs `body` with a recording `NonFatalAssertion.handler` installed and returns the failures
/// reported (replaces upstream's `XCTAssertThrows` around `ASDisplayNodeFailAssert` misuse checks).
private func recordingNonFatalAssertions(_ body: () -> Void) -> [NonFatalError] {
    let recorder = CallRecorder<NonFatalError>()
    let previous = NonFatalAssertion.handler
    NonFatalAssertion.handler = { recorder.append($0) }
    defer { NonFatalAssertion.handler = previous }
    body()
    return recorder.values
}

// MARK: - Tests

@Suite @MainActor struct DisplayNodeHierarchyTests {
    // MARK: Retain and release

    // upstream: ASDisplayNodeTests.testReferenceCounting
    @Test func referenceCounting() {
        weak var weakNode: HierarchyTestNode?
        do {
            let node = HierarchyTestNode()
            weakNode = node
            #expect(weakNode != nil)
        }
        #expect(weakNode == nil)
    }

    // upstream: ASDisplayNodeTests.testAddingNodeToHierarchyRetainsNode
    @Test func addingNodeToHierarchyRetainsNode() {
        let view = UIView(frame: .zero)
        weak var weakNode: HierarchyTestNode?
        autoreleasepool {
            let node = HierarchyTestNode()
            view.addSubview(node.view)
            weakNode = node
        }
        #expect(weakNode != nil)
        withExtendedLifetime(view) {}
    }

    // upstream: ASDisplayNodeTests.testAddingSubnodeDoesNotCreateRetainCycle
    @Test func addingSubnodeDoesNotCreateRetainCycle() {
        weak var weakNode: HierarchyTestNode?
        weak var weakSubnode: HierarchyTestNode?
        do {
            let node = HierarchyTestNode()
            let subnode = HierarchyTestNode()
            node.add(subnode: subnode)
            weakNode = node
            weakSubnode = subnode

            #expect(weakNode != nil)
            #expect(weakSubnode != nil)
        }
        #expect(weakNode == nil)
        #expect(weakSubnode == nil)
    }

    // upstream: ASDisplayNodeTests.testThatUIKitDeallocationTrampoliningWorks
    // Adapted: Kime trampolines only the node's own UIKit objects (view, layer) to the main thread;
    // subclass ivars (upstream's gesture recognizer / image / array ivars) are ordinary Swift
    // properties released wherever the node is, so those assertions are dropped.
    @Test func uiKitDeallocationTrampolining() {
        weak var weakView: UIView?
        weak var weakLayer: CALayer?
        let box = HierarchyNodeBox()
        autoreleasepool {
            let node = HierarchyTestNode()
            weakView = node.view
            weakLayer = node.layer
            box.set(node)
        }

        // The main thread is blocked until the background thread has released the node.
        runOnBackgroundThread {
            box.clear()
        }

        #expect(weakView != nil, "UIView ivars should be deallocated on main.")
        #expect(weakLayer != nil, "CALayer ivars should be deallocated on main.")
        #expect(box.node == nil)

        let released = runRunLoop(until: { weakView == nil && weakLayer == nil })
        #expect(released)
    }

    // MARK: Adding, replacing and inserting subnodes

    // upstream: ASDisplayNodeTests.testSubnodes
    // The `addSubnode:nil` half is dropped (non-optional parameter).
    @Test func subnodes() {
        let parent = Node()
        parent.add(subnode: parent)
        #expect(parent.subnodes.count == 0, "We shouldn't have any subnodes")
    }

    // upstream: ASDisplayNodeTests.testReplaceSubnodeNoView
    @Test func replaceSubnodeNoView() {
        checkReplaceSubnode(loaded: false, layerBacked: false)
    }

    // upstream: ASDisplayNodeTests.testReplaceSubnodeNoLayer
    @Test func replaceSubnodeNoLayer() {
        checkReplaceSubnode(loaded: false, layerBacked: true)
    }

    // upstream: ASDisplayNodeTests.testReplaceSubnodeView
    @Test func replaceSubnodeView() {
        checkReplaceSubnode(loaded: true, layerBacked: false)
    }

    // upstream: ASDisplayNodeTests.testReplaceSubnodeLayer
    @Test func replaceSubnodeLayer() {
        checkReplaceSubnode(loaded: true, layerBacked: true)
    }

    private func checkReplaceSubnode(loaded: Bool, layerBacked: Bool) {
        let parent = hierarchyNode("parent", layerBacked: layerBacked)
        let a = hierarchyNode("a", layerBacked: layerBacked)
        let b = hierarchyNode("b", layerBacked: layerBacked)
        let c = hierarchyNode("c", layerBacked: layerBacked)
        let d = hierarchyNode("d", layerBacked: layerBacked)

        parent.add(subnode: a)
        parent.add(subnode: b)
        parent.add(subnode: c)

        if loaded {
            _ = parent.layer
            #expect(!d.isLoaded, "Should not yet be loaded")
        }

        // Check initial state
        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "a,b,c", "initial state")
        expectParent(parent, a, b, c)
        expectParent(nil, d)

        // Check replace 0th
        parent.replace(subnode: a, replacement: d)

        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "d,b,c", "after replace 0th")
        expectParent(parent, d, b, c)
        expectParent(nil, a)
        if loaded {
            expectLoaded(true, d)
        }

        parent.replace(subnode: d, replacement: a)

        // Check replace 1st
        parent.replace(subnode: b, replacement: d)

        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "a,d,c", "Replace")
        expectParent(parent, a, c, d)
        expectParent(nil, b)

        parent.replace(subnode: d, replacement: b)

        // Check replace 2nd
        parent.replace(subnode: c, replacement: d)

        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "a,b,d", "Replace")
        expectParent(parent, a, b, d)
        expectParent(nil, c)

        parent.replace(subnode: d, replacement: c)

        // Check initial again
        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "a,b,c", "check should back to initial")
        expectParent(parent, a, b, c)
        expectParent(nil, d)

        // Check replace 0th with 2nd
        parent.replace(subnode: a, replacement: c)

        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "c,b", "After replace 0th")
        expectParent(parent, c, b)
        expectParent(nil, a, d)
    }

    // upstream: ASDisplayNodeTests.testInsertSubnodeAtIndexView
    @Test func insertSubnodeAtIndexView() {
        checkInsertSubnodeAtIndex(loaded: true, layerBacked: false)
    }

    // upstream: ASDisplayNodeTests.testInsertSubnodeAtIndexLayer
    @Test func insertSubnodeAtIndexLayer() {
        checkInsertSubnodeAtIndex(loaded: true, layerBacked: true)
    }

    // upstream: ASDisplayNodeTests.testInsertSubnodeAtIndexNoView
    @Test func insertSubnodeAtIndexNoView() {
        checkInsertSubnodeAtIndex(loaded: false, layerBacked: false)
    }

    // upstream: ASDisplayNodeTests.testInsertSubnodeAtIndexNoLayer
    @Test func insertSubnodeAtIndexNoLayer() {
        checkInsertSubnodeAtIndex(loaded: false, layerBacked: true)
    }

    private func checkInsertSubnodeAtIndex(loaded: Bool, layerBacked: Bool) {
        let parent = hierarchyNode("parent", layerBacked: layerBacked)
        let a = hierarchyNode("a", layerBacked: layerBacked)
        let b = hierarchyNode("b", layerBacked: layerBacked)
        let c = hierarchyNode("c", layerBacked: layerBacked)

        // Load parent
        if loaded {
            _ = parent.layer
        }

        // Add another subnode to test creation after parent is loaded
        let d = hierarchyNode("d", layerBacked: layerBacked)
        if loaded {
            #expect(!d.isLoaded, "Should not yet be loaded")
        }

        // Check initial state
        #expect(parent.subnodes.count == 0, "Should have the right subnode count")

        // Check insert at 0th () => (a,b,c)
        parent.insert(subnode: c, index: 0)
        parent.insert(subnode: b, index: 0)
        parent.insert(subnode: a, index: 0)

        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "a,b,c", "initial state")
        expectParent(parent, a, b, c)
        expectParent(nil, d)

        expectLoaded(loaded, a, b, c)

        // Check insert at 1st (a,b,c) => (a,d,b,c)
        parent.insert(subnode: d, index: 1)
        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "a,d,b,c", "initial state")
        expectParent(parent, a, b, c, d)
        if loaded {
            expectLoaded(true, d)
        }

        // Reset
        d.removeFromSupernode()
        #expect(parent.subnodes.count == 3, "Should have the right subnode count")
        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "a,b,c", "Bad removal of d")
        expectParent(nil, d)

        // Check insert at last position
        parent.insert(subnode: d, index: 3)

        #expect(parent.subnodes.count == 4, "Should have the right subnode count")
        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "a,b,c,d", "insert at last position.")
        expectParent(parent, a, b, c, d)

        // Reset
        d.removeFromSupernode()
        #expect(parent.subnodes.count == 3, "Should have the right subnode count")
        #expect(d.supernode == nil, "d's parent is messed up")

        // Inserting a nil node is impossible in Swift (dropped).

        // Check insert at invalid index
        let failures = recordingNonFatalAssertions {
            parent.insert(subnode: d, index: NSNotFound)
            parent.insert(subnode: d, index: -1)
        }
        #expect(failures.count >= 2, "Should not allow insertion at invalid index")

        // Should have same state as before
        expectOrder(
            parent,
            loaded: loaded,
            layerBacked: layerBacked,
            "a,b,c",
            "Funny business should not corrupt state"
        )
        expectParent(parent, a, b, c)
        expectParent(nil, d)

        // Check reordering existing subnodes with the insert API
        // Move c to front
        parent.insert(subnode: c, index: 0)
        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "c,a,b", "Move to front when already a subnode")
        expectParent(parent, a, b, c)
        expectParent(nil, d)

        // Move c to middle
        parent.insert(subnode: c, index: 1)
        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "a,c,b", "Move c to middle")
        expectParent(parent, a, b, c)
        expectParent(nil, d)

        // Insert c at the index it's already at
        parent.insert(subnode: c, index: 1)
        expectOrder(
            parent,
            loaded: loaded,
            layerBacked: layerBacked,
            "a,c,b",
            "Funny business should not corrupt state"
        )
        expectParent(parent, a, b, c)
        expectParent(nil, d)

        // Insert c at 2nd when it's already in the array
        parent.insert(subnode: c, index: 2)
        expectOrder(
            parent,
            loaded: loaded,
            layerBacked: layerBacked,
            "a,b,c",
            "Funny business should not corrupt state"
        )
        expectParent(parent, a, b, c)
        expectParent(nil, d)
    }

    // upstream: ASDisplayNodeTests.testInsertSubviewAtIndexWithMeddlingViewsAndLayersViewBacked
    // Tests resiliency to having other views and layers inserted into the node's view or layer.
    @Test func insertSubviewAtIndexWithMeddlingViewsAndLayersViewBacked() {
        let parent = Node()

        let a = hierarchyNode("a")
        let b = hierarchyNode("b")
        let c = hierarchyNode("c")
        let nodeD = hierarchyNode("d")
        let d = nodeD.view
        let nodeE = hierarchyNode("e", layerBacked: true)
        let e = nodeE.layer

        _ = parent.layer

        // (a,b)
        parent.add(subnode: a)
        parent.add(subnode: b)
        #expect(sublayerOrder(parent.layer) == "a,b", "Didn't match")

        // (a,b) => (a,d,b)
        parent.view.insertSubview(d, aboveSubview: a.view)
        #expect(sublayerOrder(parent.layer) == "a,d,b", "Didn't match")

        // (a,d,b) => (a,e,d,b)
        parent.layer.insertSublayer(e, above: a.layer)
        #expect(sublayerOrder(parent.layer) == "a,e,d,b", "Didn't match")

        // (a,e,d,b) => (a,e,d,c,b)
        parent.insert(subnode: c, below: b)
        #expect(sublayerOrder(parent.layer) == "a,e,d,c,b", "Didn't match")

        #expect(parent.subnodes.count == 4, "Should have the right subnode count")
        #expect(parent.view.subviews.count == 4, "Should have the right subview count")
        #expect(parent.layer.sublayers?.count == 5, "Should have the right sublayer count")

        e.removeFromSuperlayer()
        #expect(parent.layer.sublayers?.count == 4, "Should have the right sublayer count")
    }

    // upstream: ASDisplayNodeTests.testAppleBugInsertSubview
    // Translation note: upstream's `DeclareLayerNamed` / `DeclareViewNamed` keep each node in a
    // local for the whole test. A layer does not keep its layer-backed node alive (upstream's
    // `asyncdisplaykit_node` is weak too), so the nodes are held in `nodes` here; otherwise they are
    // released at once and the order strings lose their names.
    @Test func appleBugInsertSubview() {
        let nodes = ["parent", "aa", "ab", "a", "ba", "bb", "bc", "bd", "c", "d", "ea", "eb", "ec"]
            .reduce(into: [String: Node]()) { nodes, name in
                nodes[name] = hierarchyNode(name, layerBacked: !["parent", "a", "c", "d"].contains(name))
            }
        defer { withExtendedLifetime(nodes) {} }
        let parent = nodes["parent"]!.view

        let aa = nodes["aa"]!.layer
        let ab = nodes["ab"]!.layer
        let a = nodes["a"]!.view
        let ba = nodes["ba"]!.layer
        let bb = nodes["bb"]!.layer
        let bc = nodes["bc"]!.layer
        let bd = nodes["bd"]!.layer
        let c = nodes["c"]!.view
        let d = nodes["d"]!.view
        let ea = nodes["ea"]!.layer
        let eb = nodes["eb"]!.layer
        let ec = nodes["ec"]!.layer

        parent.layer.addSublayer(aa)
        parent.layer.addSublayer(ab)
        parent.addSubview(a)
        parent.layer.addSublayer(ba)
        parent.layer.addSublayer(bb)
        parent.layer.addSublayer(bc)
        parent.layer.addSublayer(bd)
        parent.addSubview(d)
        parent.layer.addSublayer(ea)
        parent.layer.addSublayer(eb)
        parent.layer.addSublayer(ec)

        #expect(sublayerOrder(parent.layer) == "aa,ab,a,ba,bb,bc,bd,d,ea,eb,ec", "Should be in order")

        // Should insert at SUBVIEW index 1, right??
        parent.insertSubview(c, at: 1)

        // You would think it inserts at subview index 1, but instead it inserts at SUBLAYER index 1.
        #expect(
            sublayerOrder(parent.layer) == "aa,c,ab,a,ba,bb,bc,bd,d,ea,eb,ec",
            "Apple has fixed insertSubview:atIndex:. You must update insertSubnode: etc. APIs to accommodate this."
        )
    }

    // upstream: ASDisplayNodeTests.testInsertSubviewAtIndexWithMeddlingView
    @Test func insertSubviewAtIndexWithMeddlingView() {
        let parent = hierarchyNode("parent")
        let a = hierarchyNode("a")
        let b = hierarchyNode("b")
        let c = hierarchyNode("c")
        let nodeD = hierarchyNode("d")
        let d = nodeD.view

        _ = parent.layer

        // (a,b)
        parent.add(subnode: a)
        parent.add(subnode: b)
        #expect(sublayerOrder(parent.layer) == "a,b", "Didn't match")

        // (a,b) => (a,d,b)
        parent.view.insertSubview(d, aboveSubview: a.view)
        #expect(sublayerOrder(parent.layer) == "a,d,b", "Didn't match")

        // (a,d,b) => (a,d,>c<,b)
        parent.insert(subnode: c, below: b)
        #expect(sublayerOrder(parent.layer) == "a,d,c,b", "Didn't match")

        #expect(parent.subnodes.count == 4, "Should have the right subnode count")
        #expect(parent.view.subviews.count == 4, "Should have the right subview count")
        #expect(parent.layer.sublayers?.count == 4, "Should have the right sublayer count")
    }

    // upstream: ASDisplayNodeTests.testInsertSubnodeBelowWithView
    @Test func insertSubnodeBelowWithView() {
        checkInsertSubnodeBelow(loaded: true, layerBacked: false)
    }

    // upstream: ASDisplayNodeTests.testInsertSubnodeBelowWithNoView
    @Test func insertSubnodeBelowWithNoView() {
        checkInsertSubnodeBelow(loaded: false, layerBacked: false)
    }

    // upstream: ASDisplayNodeTests.testInsertSubnodeBelowWithNoLayer
    @Test func insertSubnodeBelowWithNoLayer() {
        checkInsertSubnodeBelow(loaded: false, layerBacked: true)
    }

    // upstream: ASDisplayNodeTests.testInsertSubnodeBelowWithLayer
    @Test func insertSubnodeBelowWithLayer() {
        checkInsertSubnodeBelow(loaded: true, layerBacked: true)
    }

    private func checkInsertSubnodeBelow(loaded: Bool, layerBacked: Bool) {
        let parent = hierarchyNode("parent", layerBacked: layerBacked)
        let a = hierarchyNode("a", layerBacked: layerBacked)
        let b = hierarchyNode("b", layerBacked: layerBacked)
        let c = hierarchyNode("c", layerBacked: layerBacked)

        parent.add(subnode: b)

        if loaded {
            _ = parent.layer
        }

        // (b) => (a, b)
        parent.insert(subnode: a, below: b)
        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "a,b", "Incorrect insertion below")
        expectParent(parent, a, b)
        expectParent(nil, c)

        // (a,b) => (c,a,b)
        parent.insert(subnode: c, below: a)
        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "c,a,b", "Incorrect insertion below")
        expectParent(parent, a, b, c)

        // Inserting below nil / inserting nil is impossible in Swift (dropped).

        // Check inserting below when you're already in the array
        // (c,a,b) => (a,c,b)
        parent.insert(subnode: c, below: b)
        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "a,c,b", "Incorrect insertion below")
        expectParent(parent, a, c, b)

        // Check what happens when you try to insert a node below itself (should do nothing)
        // (a,c,b) => (a,c,b)
        parent.insert(subnode: c, below: c)
        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "a,c,b", "Incorrect insertion below")
        expectParent(parent, a, c, b)
    }

    // upstream: ASDisplayNodeTests.testInsertSubnodeAboveWithView
    @Test func insertSubnodeAboveWithView() {
        checkInsertSubnodeAbove(loaded: true, layerBacked: false)
    }

    // upstream: ASDisplayNodeTests.testInsertSubnodeAboveWithNoView
    @Test func insertSubnodeAboveWithNoView() {
        checkInsertSubnodeAbove(loaded: false, layerBacked: false)
    }

    // upstream: ASDisplayNodeTests.testInsertSubnodeAboveWithLayer
    @Test func insertSubnodeAboveWithLayer() {
        checkInsertSubnodeAbove(loaded: true, layerBacked: true)
    }

    // upstream: ASDisplayNodeTests.testInsertSubnodeAboveWithNoLayer
    @Test func insertSubnodeAboveWithNoLayer() {
        checkInsertSubnodeAbove(loaded: false, layerBacked: true)
    }

    private func checkInsertSubnodeAbove(loaded: Bool, layerBacked: Bool) {
        let parent = hierarchyNode("parent", layerBacked: layerBacked)
        let a = hierarchyNode("a", layerBacked: layerBacked)
        let b = hierarchyNode("b", layerBacked: layerBacked)
        let c = hierarchyNode("c", layerBacked: layerBacked)

        parent.add(subnode: a)

        if loaded {
            _ = parent.layer
        }

        // (a) => (a,b)
        parent.insert(subnode: b, above: a)
        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "a,b", "Insert subnode above")
        expectParent(parent, a, b)
        expectParent(nil, c)

        // (a,b) => (a,c,b)
        parent.insert(subnode: c, above: a)
        expectOrder(parent, loaded: loaded, layerBacked: layerBacked, "a,c,b", "After insert c above a")

        // Inserting above nil / inserting nil is impossible in Swift (dropped).

        // Check inserting above when you're already in the array
        // (a,c,b) => (c,b,a)
        parent.insert(subnode: a, above: b)
        expectOrder(
            parent,
            loaded: loaded,
            layerBacked: layerBacked,
            "c,b,a",
            "Check inserting above when you're already in the array"
        )
        expectParent(parent, a, c, b)

        // Check what happens when you try to insert a node above itself (should do nothing)
        // (c,b,a) => (c,b,a)
        parent.insert(subnode: a, above: a)
        expectOrder(
            parent,
            loaded: loaded,
            layerBacked: layerBacked,
            "c,b,a",
            "Insert above self should not change anything"
        )
        expectParent(parent, a, c, b)
    }

    // MARK: Removing subnodes

    // upstream: ASDisplayNodeTests.testRemoveFromViewBackedLoadedSupernode
    @Test func removeFromViewBackedLoadedSupernode() {
        let a = hierarchyNode("a")
        let b = hierarchyNode("b")
        b.add(subnode: a)
        _ = a.view
        _ = b.view
        expectLoaded(true, a, b)
        #expect(a.supernode === b)
        #expect(a.view.superview === b.view)

        a.removeFromSupernode()
        #expect(a.supernode == nil)
        #expect(a.view.superview == nil)
    }

    // upstream: ASDisplayNodeTests.testRemoveFromLayerBackedLoadedSupernode
    @Test func removeFromLayerBackedLoadedSupernode() {
        let a = hierarchyNode("a", layerBacked: true)
        let b = hierarchyNode("b", layerBacked: true)
        b.add(subnode: a)
        _ = a.layer
        _ = b.layer
        expectLoaded(true, a, b)
        #expect(a.supernode === b)
        #expect(a.layer.superlayer === b.layer)

        a.removeFromSupernode()
        #expect(a.supernode == nil)
        #expect(a.layer.superlayer == nil)
    }

    // upstream: ASDisplayNodeTests.testRemoveLayerBackedFromViewBackedLoadedSupernode
    @Test func removeLayerBackedFromViewBackedLoadedSupernode() {
        let a = hierarchyNode("a", layerBacked: true)
        let b = hierarchyNode("b")
        b.add(subnode: a)
        _ = a.layer
        _ = b.view
        expectLoaded(true, a, b)
        #expect(a.supernode === b)
        #expect(a.layer.superlayer === b.layer)

        a.removeFromSupernode()
        #expect(a.supernode == nil)
        #expect(a.layer.superlayer == nil)
    }

    // MARK: External views

    // upstream: ASDisplayNodeTests.testSubnodeAddedBeforeLoadingExternalView
    @Test func subnodeAddedBeforeLoadingExternalView() throws {
        let view = UIView()
        let parentBox = HierarchyNodeBox()
        let childBox = HierarchyNodeBox()
        runOnBackgroundThread {
            let parent = Node(viewProvider: { view })
            let child = Node()
            parent.add(subnode: child)
            parentBox.set(parent)
            childBox.set(child)
        }
        let parent = try #require(parentBox.node)
        let child = try #require(childBox.node)

        #expect(parent.subnodes.count == 1, "Parent should have 1 subnode")
        #expect(child.supernode === parent, "Child has the wrong parent")
        #expect(view.subviews.count == 0, "View shouldn't have any subviews")

        _ = parent.view

        #expect(view.subviews.count == 1, "View should have 1 subview")
    }

    // upstream: ASDisplayNodeTests.testSubnodeAddedAfterLoadingExternalView
    @Test func subnodeAddedAfterLoadingExternalView() {
        let view = UIView()
        let parent = Node(viewProvider: { view })

        _ = parent.view

        let child = Node()
        parent.add(subnode: child)

        #expect(parent.subnodes.count == 1, "Parent should have 1 subnode")
        #expect(child.supernode === parent, "Child has the wrong parent")
        #expect(view.subviews.count == 1, "View should have 1 subview")
    }

    // MARK: Interface state

    // upstream: ASDisplayNodeTests.testInterfaceStateForNonCellNode
    // Nodes that are not range-managed get `preload` called and report the preload state.
    @Test func interfaceStateForNonCellNode() {
        let window = makeTestWindow(frame: .zero)
        let node = HierarchyTestNode()
        #expect(node.interfaceState == [])
        #expect(!node.hasPreloaded)

        window.addSubview(node.view)
        waitForCATransactionQueue()
        #expect(node.hasPreloaded)
        #expect(node.interfaceState == .inHierarchy)

        node.view.removeFromSuperview()
        waitForCATransactionQueue()
        // didExitPreload is not called on nodes that are not range-managed (it would cause
        // flashing during navigation push/pop), but the interface state must reflect the change.
        #expect(node.hasPreloaded)
        #expect(node.interfaceState == [])
    }

    // upstream: ASDisplayNodeTests.testInterfaceStateForCellNode
    // Adapted: a range-managed node (`supportsRangeManagedInterfaceState == true`) replaces ASCellNode.
    @Test func interfaceStateForCellNode() {
        let cellNode = HierarchyRangeManagedNode()
        let node = HierarchyTestNode()
        #expect(node.interfaceState == [])
        #expect(!node.hasPreloaded)

        // Simulate range handler updating cell node.
        cellNode.add(subnode: node)
        cellNode.enterInterfaceState(.preload)
        waitForCATransactionQueue()
        #expect(node.hasPreloaded)
        #expect(node.interfaceState == .preload)

        // Upstream's comment says the node should not adopt `InHierarchy` here, but its assertion
        // (kept) expects `InHierarchy`.
        let window = makeTestWindow(frame: .zero)
        window.addSubview(cellNode.view)
        waitForCATransactionQueue()
        #expect(node.hasPreloaded)
        #expect(node.interfaceState == .inHierarchy)
    }

    // upstream: ASDisplayNodeTests.testSetNeedsPreloadImmediateState
    // Adapted: range-managed node instead of ASCellNode.
    @Test func setNeedsPreloadImmediateState() {
        let cellNode = HierarchyRangeManagedNode()
        let node = HierarchyTestNode()
        cellNode.add(subnode: node)
        cellNode.enterInterfaceState(.preload)
        waitForCATransactionQueue()
        node.hasPreloaded = false
        cellNode.setNeedsPreload()
        #expect(node.hasPreloaded)
    }

    // upstream: ASDisplayNodeTests.testPreloadExitingAndEnteringRange
    // Adapted: range-managed node instead of ASCellNode.
    @Test func preloadExitingAndEnteringRange() {
        let cellNode = HierarchyRangeManagedNode()
        let node = HierarchyTestNode()
        cellNode.add(subnode: node)
        cellNode.hierarchyState = .rangeManaged

        // Simulate enter range, preload, exit range
        cellNode.enterInterfaceState(.preload)
        waitForCATransactionQueue()
        cellNode.exitInterfaceState(.preload)
        waitForCATransactionQueue()
        node.hasPreloaded = false
        cellNode.enterInterfaceState(.preload)
        waitForCATransactionQueue()

        #expect(node.hasPreloaded)
    }

    // upstream: ASDisplayNodeTests.testDidEnterDisplayIsCalledWhenNodesEnterDisplayRange
    @Test func didEnterDisplayIsCalledWhenNodesEnterDisplayRange() {
        let node = HierarchyTestNode()

        node.recursivelySetInterfaceState(.display)
        waitForCATransactionQueue()

        #expect(node.displayRangeStateChangedToYES)
    }

    // upstream: ASDisplayNodeTests.testDidExitDisplayIsCalledWhenNodesExitDisplayRange
    @Test func didExitDisplayIsCalledWhenNodesExitDisplayRange() {
        let node = HierarchyTestNode()

        node.recursivelySetInterfaceState(.display)
        waitForCATransactionQueue()
        node.recursivelySetInterfaceState(.preload)
        waitForCATransactionQueue()

        #expect(node.displayRangeStateChangedToNO)
    }

    // upstream: ASDisplayNodeTests.testDidEnterPreloadIsCalledWhenNodesEnterPreloadRange
    @Test func didEnterPreloadIsCalledWhenNodesEnterPreloadRange() {
        let node = HierarchyTestNode()

        node.recursivelySetInterfaceState(.preload)
        waitForCATransactionQueue()

        #expect(node.preloadStateChangedToYES)
    }

    // upstream: ASDisplayNodeTests.testDidExitPreloadIsCalledWhenNodesExitPreloadRange
    @Test func didExitPreloadIsCalledWhenNodesExitPreloadRange() {
        let node = HierarchyTestNode()
        node.hierarchyState = .rangeManaged

        node.recursivelySetInterfaceState(.preload)
        waitForCATransactionQueue()
        node.recursivelySetInterfaceState(.display)
        waitForCATransactionQueue()

        #expect(node.preloadStateChangedToNO)
    }

    // MARK: Deallocation safety

    // upstream: ASDisplayNodeTests.testThatLayerBackedSubnodesAreMarkedInvisibleBeforeDeallocWhenSupernodesViewIsRemovedFromHierarchyWhileBeingRetained
    // Underlying issue: https://github.com/facebook/AsyncDisplayKit/issues/2011
    @Test func layerBackedSubnodesAreMarkedInvisibleBeforeDeallocWhenSupernodesViewIsRemovedWhileRetained() {
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))

        var nodeView: UIView?
        autoreleasepool {
            let node = Node()
            nodeView = node.view
            node.debugName = "Node"

            let subnode = Node()
            subnode.isLayerBacked = true
            node.add(subnode: subnode)
            subnode.debugName = "Subnode"

            window.addSubview(node.view)
        }

        // nodeView must continue to be retained across this call, but the nodes must not. The
        // assertion is that this does not crash or assert.
        nodeView?.removeFromSuperview()
        #expect(nodeView?.superview == nil)
        withExtendedLifetime(window) {}
    }

    // upstream: ASDisplayNodeTests.testThatLayerDelegateDoesntDangleAndCauseCrash
    // The node's last reference is dropped on a background thread while main is blocked; then the
    // host view is released, which touches its sublayers' delegates. Must not crash.
    @Test func layerDelegateDoesNotDangleAndCauseCrash() {
        var host: UIView? = UIView()

        let box = HierarchyNodeBox()
        autoreleasepool {
            let node = Node()
            node.isLayerBacked = true
            host?.add(subnode: node)
            box.set(node)
        }
        runOnBackgroundThread {
            box.clear()
        }
        autoreleasepool {
            host = nil // Would crash here if UIView accessed a dangling sublayer delegate in dealloc.
        }
        #expect(host == nil)
    }

    // MARK: onDidLoad

    // upstream: ASDisplayNodeTests.testThatOnDidLoadThrowsIfCalledOnLoadedOffMain
    // Dropped: `onDidLoad` on a loaded node off main trips the thread-affinity assertion, which
    // traps; untestable without exit tests. See onDidLoadOnLoadedNodeRunsImmediately for the
    // non-trapping half.

    // new: onDidLoad on an already-loaded node runs the block immediately on main (upstream
    // `onDidLoad:` loaded branch).
    @Test func onDidLoadOnLoadedNodeRunsImmediately() {
        let node = HierarchyTestNode()
        _ = node.view
        let calls = CallRecorder<Int>()
        node.whenLoaded { _ in calls.append(0) }
        #expect(calls.values == [0])
    }

    // upstream: ASDisplayNodeTests.testThatOnDidLoadWorks
    @Test func onDidLoadWorks() {
        let node = HierarchyTestNode()
        let calls = CallRecorder<Int>()
        node.whenLoaded { _ in calls.append(0) }
        node.whenLoaded { _ in calls.append(1) }
        node.whenLoaded { _ in calls.append(2) }
        _ = node.view
        #expect(calls.values == [0, 1, 2])
    }

    // MARK: Enumeration

    // upstream: ASDisplayNodeTests.testSubnodesFastEnumeration
    @Test func subnodesEnumeration() {
        let parentNode = hierarchyNode("parentNode")
        let a = hierarchyNode("a")
        let b = hierarchyNode("b")
        let c = hierarchyNode("c")
        let d = hierarchyNode("d")
        _ = d.view

        let subnodes = [a, b, c, d]
        for node in subnodes {
            parentNode.add(subnode: node)
        }

        var i = 0
        for subnode in parentNode.subnodes {
            #expect(subnode === subnodes[i])
            i += 1
        }
        #expect(i == subnodes.count)
    }

    // upstream: ASDisplayNodeTests.testInsertExistingSubnode
    // Inserting an existing subnode out of bounds used to crash; it must now be refused.
    @Test func insertExistingSubnode() {
        let parent = hierarchyNode("parent")
        let child = hierarchyNode("child")

        parent.add(subnode: child)
        let failures = recordingNonFatalAssertions {
            parent.insert(subnode: child, index: 1)
        }
        #expect(!failures.isEmpty)
        #expect(parent.subnodes.count == 1)
    }

    // new: adding a node that is already a subnode is a no-op (it is not moved to the top).
    @Test func addSubnodeOfExistingSubnodeIsNoOp() {
        let parent = hierarchyNode("parent")
        let a = hierarchyNode("a")
        let b = hierarchyNode("b")
        parent.add(subnode: a)
        parent.add(subnode: b)

        let failures = recordingNonFatalAssertions {
            parent.add(subnode: a)
        }
        #expect(failures.isEmpty)
        #expect(subnodeOrder(parent) == "a,b")
        #expect(a.supernode === parent)
    }

    // new (upstream: ASDisplayNode `actionForLayer:forKey:`, reached as the delegate of
    // `_ASDisplayLayer`): a layer-backed node enters the hierarchy when its layer is ordered into
    // a window's layer tree (`kCAOnOrderIn`; Core Animation sends it only for trees in a window, as
    // upstream's testLayerActionForKeyIsCalled relies on) and exits when ordered out
    // (`kCAOnOrderOut`), its subnodes with it, also when the layer is moved by plain Core
    // Animation calls rather than through a node.
    @Test func layerBackedNodeFollowsItsLayerOrderInAndOut() {
        let window = hierarchyWindow()
        window.makeKeyAndVisible()
        let node = hierarchyNode("node", layerBacked: true)
        let child = hierarchyNode("child", layerBacked: true)
        node.add(subnode: child)
        #expect(!node.isInHierarchy)

        window.layer.addSublayer(node.layer)
        #expect(node.isInHierarchy)
        #expect(child.isInHierarchy)

        node.layer.removeFromSuperlayer()
        #expect(!node.isInHierarchy)
        #expect(!child.isInHierarchy)
        window.isHidden = true
    }
}
