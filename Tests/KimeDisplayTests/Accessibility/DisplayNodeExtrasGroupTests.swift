@testable import KimeDisplay
import KimeUITestSupport
import Testing
import UIKit

// Upstream: Tests/ASDisplayNodeTests.mm (responder and description tests).
//
// Group: A (accessibility and extras). The responder hooks of `Node` are forwarded from
// `NodeView` (NodeView+Events.swift); the node's base implementations ask the loaded view
// (UIKit's answer), so a node subclass may override them and a custom `NodeView` subclass may
// override UIKit's methods.

// MARK: - Fixtures

/// Upstream `UIResponderNodeTestView`.
private final class ExtrasResponderTestView: NodeView {
    var testIsFirstResponder = false

    override func becomeFirstResponder() -> Bool {
        testIsFirstResponder = true
        return true
    }

    override var canResignFirstResponder: Bool {
        true
    }

    override func resignFirstResponder() -> Bool {
        _ = super.resignFirstResponder()
        if testIsFirstResponder {
            testIsFirstResponder = false
            return true
        }
        return false
    }
}

/// Upstream `ASTestResponderNode`.
private final class ExtrasResponderTestNode: Node {
    override class var viewClass: UIView.Type {
        ExtrasResponderTestView.self
    }

    override var canBecomeFirstResponder: Bool {
        true
    }
}

/// Upstream `ASTestResponderNodeWithOverride`.
private final class ExtrasResponderNodeWithOverride: Node {
    override var canBecomeFirstResponder: Bool {
        true
    }
}

/// Upstream `UIResponderNodeTestDisplayViewCallingSuper`.
private final class ExtrasResponderDisplayViewCallingSuper: NodeView {
    override var canBecomeFirstResponder: Bool {
        true
    }
}

/// Upstream `UIResponderNodeTestViewCallingSuper`.
private final class ExtrasResponderViewCallingSuper: UIView {
    override var canBecomeFirstResponder: Bool {
        true
    }
}

/// Lets touches pass through while `passesThrough` is set, else uses the default hit testing.
private final class ExtrasHitTestNode: Node {
    var passesThrough = true

    override func hitTest(point: CGPoint, event: UIEvent?) -> UIView? {
        passesThrough ? nil : super.hitTest(point: point, event: event)
    }
}

@MainActor private func extrasMakeWindow() -> UIWindow {
    makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 568))
}

/// Whether `string` contains `object`'s address in hex (upstream `stringContainsPointer`, which
/// searched for the `%p` form; matching the digits accepts both padded and unpadded addresses).
private func extrasContainsPointer(_ string: String, _ object: AnyObject) -> Bool {
    string.contains(String(UInt(bitPattern: ObjectIdentifier(object)), radix: 16))
}

/// Upstream `checkNameInDescriptionIsLayerBacked:`.
@MainActor private func extrasCheckNameInDescription(isLayerBacked: Bool) {
    let node = Node()
    node.isLayerBacked = isLayerBacked

    #expect(!node.description.contains("debugName"), "Shouldn't reference 'debugName' in description")
    node.debugName = "big troll eater name"

    #expect(node.description.contains("big troll eater name"), "debugName didn't end up in description")
    _ = node.layer
    #expect(node.description.contains("big troll eater name"), "debugName didn't end up in description")
}

@Suite @MainActor struct DisplayNodeExtrasGroupTests {
    // MARK: - Responder

    // upstream: ASDisplayNodeTests.testOverriddenNodeFirstResponderBehavior
    @Test func overriddenNodeFirstResponderBehavior() {
        let node = ExtrasResponderTestNode()
        #expect(node.canBecomeFirstResponder)
        #expect(node.becomeFirstResponder())
    }

    // upstream: ASDisplayNodeTests.testOverriddenDisplayViewFirstResponderBehavior
    @Test func overriddenDisplayViewFirstResponderBehavior() {
        let window = extrasMakeWindow()
        defer { window.isHidden = true }
        let node = Node(viewClass: ExtrasResponderDisplayViewCallingSuper.self)

        // The node must be in a window, otherwise UIKit's responder answers are undefined. This
        // also creates the backing view.
        window.add(subnode: node)
        window.makeKeyAndVisible()

        #expect(node.canBecomeFirstResponder)
        #expect(node.becomeFirstResponder())
    }

    // upstream: ASDisplayNodeTests.testOverriddenViewFirstResponderBehavior
    @Test func overriddenViewFirstResponderBehavior() {
        let window = extrasMakeWindow()
        defer { window.isHidden = true }
        let node = Node(viewClass: ExtrasResponderViewCallingSuper.self)

        window.add(subnode: node)
        window.makeKeyAndVisible()

        #expect(node.canBecomeFirstResponder)
        #expect(node.becomeFirstResponder())
    }

    // upstream: ASDisplayNodeTests.testDefaultFirstResponderBehavior
    @Test func defaultFirstResponderBehavior() {
        let node = Node()
        #expect(!node.canBecomeFirstResponder)
        #expect(!node.becomeFirstResponder())
    }

    // upstream: ASDisplayNodeTests.testResponderMethodsBehavior
    // Moved to KimeNodes: EditableTextNodeTests.responderMethodsBehavior (EditableTextNode
    // forwards the responder methods to its UITextView).

    // upstream: ASDisplayNodeTests.testResponderOverrrideCanBecomeFirstResponder
    @Test func responderOverrideCanBecomeFirstResponder() throws {
        let window = extrasMakeWindow()
        defer { window.isHidden = true }
        let node = ExtrasResponderNodeWithOverride()

        window.add(subnode: node)
        window.makeKeyAndVisible()

        #expect(node.canBecomeFirstResponder)
        #expect(node.becomeFirstResponder())
        // Upstream compared the window's private `firstResponder` with the node's view; ask UIKit's
        // own `isFirstResponder` of the view instead (bypassing the forwarding to the node).
        let view = try #require(node.view as? NodeView)
        #expect(view.superIsFirstResponder)
        #expect(node.isFirstResponder)
    }

    // upstream: ASDisplayNodeTests.testUnsupportedResponderSetupWillThrow
    // Adapted: upstream asserted (in +initialize's `checkResponderCompatibility`) when a node
    // overriding a responder method was backed by a view that is not an `_ASDisplayView`. Kime has
    // no override detection, so nothing traps; the observable behaviour is that the node override
    // still answers when asked directly while UIKit, asking the plain view, gets UIView's answer.
    @Test func unsupportedResponderSetupDoesNotForward() {
        let node = ExtrasResponderTestNode()
        node.set(viewProvider: { UIView() })

        let view = node.view
        #expect(!(view is NodeView))
        #expect(node.canBecomeFirstResponder)
        #expect(!view.canBecomeFirstResponder)
    }

    // MARK: - Hit testing

    // new: hitTestSlop outsets the area point(inside:) accepts, through the view too
    @Test func hitTestSlopExtendsPointInside() {
        let node = Node()
        node.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let view = node.view

        #expect(node.pointInside(point: CGPoint(x: 50, y: 50), event: nil))
        #expect(!node.pointInside(point: CGPoint(x: -5, y: -5), event: nil))
        #expect(!view.point(inside: CGPoint(x: -5, y: -5), with: nil))

        node.hitTestSlop = UIEdgeInsets(top: -10, left: -10, bottom: -10, right: -10)
        #expect(node.pointInside(point: CGPoint(x: -5, y: -5), event: nil))
        #expect(view.point(inside: CGPoint(x: -5, y: -5), with: nil))
        #expect(view.point(inside: CGPoint(x: 105, y: 105), with: nil))
        #expect(!view.point(inside: CGPoint(x: -15, y: 50), with: nil))
    }

    // new: hit testing goes through the node and finds subnode views, including a subnode's slop
    @Test func hitTestFindsSubnodeViews() {
        let parent = Node()
        parent.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        let child = Node()
        child.frame = CGRect(x: 50, y: 50, width: 50, height: 50)
        parent.add(subnode: child)
        let view = parent.view

        #expect(view.hitTest(CGPoint(x: 60, y: 60), with: nil) === child.view)
        #expect(parent.hitTest(point: CGPoint(x: 60, y: 60), event: nil) === child.view)
        #expect(view.hitTest(CGPoint(x: 10, y: 10), with: nil) === view)
        #expect(view.hitTest(CGPoint(x: 45, y: 45), with: nil) === view)
        #expect(view.hitTest(CGPoint(x: 300, y: 300), with: nil) == nil)

        child.hitTestSlop = UIEdgeInsets(top: -10, left: -10, bottom: -10, right: -10)
        #expect(view.hitTest(CGPoint(x: 45, y: 45), with: nil) === child.view)
    }

    // new: a node overriding hitTest(_:with:) decides what its view returns
    @Test func nodeHitTestOverrideIsUsedByView() {
        let node = ExtrasHitTestNode()
        node.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let view = node.view
        #expect(view.hitTest(CGPoint(x: 50, y: 50), with: nil) == nil)
        node.passesThrough = false
        #expect(view.hitTest(CGPoint(x: 50, y: 50), with: nil) === view)
    }

    // MARK: - Descriptions

    // upstream: ASDisplayNodeTests.testDebugDescription
    // Adapted: upstream also searched UIView's private `-recursiveDescription` for the layers and the
    // view-backed node; here the view hierarchy is checked structurally and the node's own view's
    // description (which `-recursiveDescription` printed) is searched for the node's address.
    @Test func recursiveDebugDescriptionIncludesSubnodes() throws {
        // View node has subnodes. Make sure all of the nodes are included in the description.
        let parent = Node()

        let a = Node()
        a.isLayerBacked = true
        let b = Node()
        b.isLayerBacked = true
        b.frame = CGRect(x: 0, y: 0, width: 100, height: 123)
        let c = Node()

        for child in [a, b, c] {
            parent.add(subnode: child)
        }

        let nodeDescription = parent.recursiveDescription
        #expect(
            extrasContainsPointer(nodeDescription, a),
            "Layer backed node not present in recursiveDescription"
        )
        #expect(
            extrasContainsPointer(nodeDescription, b),
            "Layer-backed node not present in recursiveDescription"
        )
        #expect(
            extrasContainsPointer(nodeDescription, c),
            "View-backed node not present in recursiveDescription"
        )

        let view = parent.view
        let sublayers = try #require(view.layer.sublayers)
        #expect(sublayers.contains { $0 === a.layer }, "Layer backed node not present")
        #expect(sublayers.contains { $0 === b.layer }, "Layer-backed node not present")
        #expect(view.subviews.contains { $0 === c.view }, "View-backed node not present")
        #expect(extrasContainsPointer(c.view.description, c), "View-backed node not present")

        // Make sure layer descriptions have the display node in them.
        #expect(extrasContainsPointer(a.layer.debugDescription, a), "Layer backed node not present")
        #expect(extrasContainsPointer(b.layer.debugDescription, b), "Layer-backed node not present")
    }

    // upstream: ASDisplayNodeTests.testNameInDescriptionLayer
    @Test func nameInDescriptionLayer() {
        extrasCheckNameInDescription(isLayerBacked: true)
    }

    // upstream: ASDisplayNodeTests.testNameInDescriptionView
    @Test func nameInDescriptionView() {
        extrasCheckNameInDescription(isLayerBacked: false)
    }
}
