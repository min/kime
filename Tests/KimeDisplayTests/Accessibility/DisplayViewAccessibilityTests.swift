@testable import KimeDisplay
import KimeUITestSupport
import Testing
import UIKit
import WebKit

// Upstream: Tests/ASDisplayViewAccessibilityTests.mm.
//
// Group: A (accessibility and extras). Upstream used ASTextNode / ASButtonNode as leaf elements.
// Those belong to KimeNodes; what these tests exercise is KimeDisplay's element collection, so the
// leaves here are plain `Node`s configured the way those nodes configure themselves: an
// accessibility element whose label is the text (traits `.staticText`, or `.button` for the button).
// Upstream's `ASDKViewController` + `managesSubnodes` hosting (KimeControllers) is
// replaced by adding the node to the window with a full-window frame.

// MARK: - Fixtures

@MainActor private func accessibilityMakeWindow(height: CGFloat = 560) -> UIWindow {
    makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: height))
}

/// A stand-in for an `ASTextNode` / `ASButtonNode`: an accessibility element labelled `label`.
private func accessibilityLeaf(
    _ label: String,
    frame: CGRect = .zero,
    traits: UIAccessibilityTraits = .staticText,
    layerBacked: Bool = false
) -> Node {
    let node = Node()
    node.isAccessibilityElement = true
    node.accessibilityLabel = label
    node.accessibilityTraits = traits
    node.frame = frame
    node.isLayerBacked = layerBacked
    return node
}

@MainActor private func accessibilityLabel(of element: Any?) -> String? {
    (element as? NSObject)?.accessibilityLabel
}

private func accessibilityElements(_ elements: [Any], contain object: AnyObject) -> Bool {
    elements.contains { ($0 as AnyObject) === object }
}

/// Records the UIAccessibilityAction calls forwarded by its view (upstream used an OCMock partial mock).
private final class AccessibilityActionRecordingNode: Node {
    let calls = CallRecorder<String>()

    override func accessibilityActivate() -> Bool {
        calls.append("activate")
        return true
    }

    override func accessibilityIncrement() {
        calls.append("increment")
    }

    override func accessibilityDecrement() {
        calls.append("decrement")
    }

    override func accessibilityScroll(direction: UIAccessibilityScrollDirection) -> Bool {
        calls.append(direction == .down ? "scroll down" : "scroll other")
        return true
    }

    override func accessibilityPerformEscape() -> Bool {
        calls.append("escape")
        return true
    }

    override func accessibilityPerformMagicTap() -> Bool {
        calls.append("magicTap")
        return true
    }
}

/// Reports one accessibility element, as a modal view does when VoiceOver is running (upstream
/// stubbed `accessibilityElementCount` with OCMock).
private final class AccessibilityModalCountView: NodeView {
    override func accessibilityElementCount() -> Int {
        1
    }
}

private final class AccessibilityModalNode: Node {
    override class var viewClass: UIView.Type {
        AccessibilityModalCountView.self
    }
}

/// Upstream set `containerNode.accessibilityElements` (NSObject's informal property); in Swift the
/// node's `accessibilityElements` is an overridable property.
private final class AccessibilityElementsOverrideNode: Node {
    var overrideElements: [Any]?
    override var accessibilityElements: [Any]? {
        overrideElements ?? super.accessibilityElements
    }
}

/// Records the custom actions performed on it.
private final class AccessibilityCustomActionRecordingNode: Node {
    let performed = CallRecorder<String>()

    override func perform(accessibilityCustomAction: UIAccessibilityCustomAction) -> Bool {
        performed.append(accessibilityCustomAction.name)
        return true
    }
}

// `.serialized`: `customAccessibilitySort` installs the process-wide
// `AccessibilityCollection.userDefinedSortComparator`. The comparator is main-actor state and that
// test sets and resets it within one synchronous main-actor job, so no other main-actor code (every
// collection and sort runs there) can observe it; serializing the suite keeps it that way even if
// the test ever gains a suspension point.
@Suite(.serialized) @MainActor struct DisplayViewAccessibilityTests {
    // new: a container exposes interactive descendants (button, link, keyboard key traits) as custom
    // actions that perform `performAccessibilityCustomAction(_:)` on the node, instead of
    // aggregating their labels; renaming the node renames its action in place
    @Test func containerExposesInteractiveDescendantsAsCustomActions() throws {
        let container = Node()
        let window = accessibilityMakeWindow()
        defer { window.isHidden = true }
        window.add(subnode: container)
        window.makeKeyAndVisible()
        container.frame = CGRect(x: 0, y: 0, width: 200, height: 200)
        container.isAccessibilityContainer = true

        let text = accessibilityLeaf("hello", frame: CGRect(x: 0, y: 0, width: 200, height: 20))
        container.add(subnode: text)
        let button = AccessibilityCustomActionRecordingNode()
        button.isAccessibilityElement = true
        button.accessibilityLabel = "tap me"
        button.accessibilityTraits = .button
        button.frame = CGRect(x: 0, y: 30, width: 200, height: 20)
        container.add(subnode: button)
        let link = accessibilityLeaf(
            "a link",
            frame: CGRect(x: 0, y: 60, width: 200, height: 20),
            traits: .link,
            layerBacked: true
        )
        container.add(subnode: link)

        let elements = container.view.accessibilityElements ?? []
        #expect(elements.count == 1)
        let element = try #require(elements.first as? NSObject)
        #expect(element.accessibilityLabel == "hello")
        let actions = element.accessibilityCustomActions ?? []
        #expect(actions.map(\.name) == ["tap me", "a link"])

        let tap = try #require(actions.first)
        #expect(tap.actionHandler?(tap) == true)
        #expect(button.performed.values == ["tap me"])

        button.accessibilityLabel = "press me"
        #expect(tap.name == "press me")
    }

    // new: a layer-backed accessibility element is exposed through an element carrying its values,
    // whose frame is the node's frame in window coordinates
    @Test func layerBackedElementCarriesValuesAndWindowFrame() throws {
        let container = Node()
        let window = accessibilityMakeWindow()
        defer { window.isHidden = true }
        window.add(subnode: container)
        window.makeKeyAndVisible()
        container.frame = CGRect(x: 10, y: 20, width: 200, height: 200)

        let leaf = accessibilityLeaf("leaf", frame: CGRect(x: 5, y: 6, width: 50, height: 40), layerBacked: true)
        leaf.accessibilityHint = "a hint"
        leaf.accessibilityValue = "a value"
        leaf.accessibilityIdentifier = "leaf-id"
        container.add(subnode: leaf)

        let elements = container.view.accessibilityElements ?? []
        #expect(elements.count == 1)
        let element = try #require(elements.first as? UIAccessibilityElement)
        #expect(element.accessibilityContainer as AnyObject? === container.view)
        #expect(element.accessibilityLabel == "leaf")
        #expect(element.accessibilityHint == "a hint")
        #expect(element.accessibilityValue == "a value")
        #expect(element.accessibilityIdentifier == "leaf-id")
        #expect(element.accessibilityTraits == .staticText)
        #expect(element.accessibilityFrame == CGRect(x: 15, y: 26, width: 50, height: 40))
    }

    // upstream: ASDisplayViewAccessibilityTests.testAccessibilityElementsAccessors
    @Test func accessibilityElementsAccessors() {
        // Setup nodes with accessibility info
        let node = Node()
        let subnode = Node()

        let window = accessibilityMakeWindow()
        defer { window.isHidden = true }
        window.add(subnode: node)
        window.makeKeyAndVisible()

        let label = "foo"
        subnode.isAccessibilityElement = true
        subnode.accessibilityLabel = label
        node.add(subnode: subnode)
        #expect(accessibilityLabel(of: node.view.accessibilityElements?.first) == label)
    }

    // upstream: ASDisplayViewAccessibilityTests.testThatSubnodeAccessibilityLabelAggregationWorks
    @Test func subnodeAccessibilityLabelAggregation() {
        let node = Node()
        let innerNode1 = Node()
        let innerNode2 = Node()

        let window = accessibilityMakeWindow()
        defer { window.isHidden = true }
        window.add(subnode: node)
        window.makeKeyAndVisible()

        // Initialize nodes with relevant accessibility data
        node.isAccessibilityContainer = true
        innerNode1.accessibilityLabel = "hello"
        innerNode2.accessibilityLabel = "world"

        // Attach the subnodes to the parent node, then ensure their accessibility labels have been
        // aggregated to the parent's accessibility label
        node.add(subnode: innerNode1)
        node.add(subnode: innerNode2)
        let label = accessibilityLabel(of: node.view.accessibilityElements?.first)
        #expect(label == "hello, world", "Subnode accessibility label aggregation broken \(label ?? "nil")")
    }

    // upstream: ASDisplayViewAccessibilityTests.testThatContainerAccessibilityLabelOverrideStopsAggregation
    @Test func containerAccessibilityLabelOverrideStopsAggregation() {
        let node = Node()
        let innerNode = Node()

        let window = accessibilityMakeWindow()
        defer { window.isHidden = true }
        window.add(subnode: node)
        window.makeKeyAndVisible()

        node.isAccessibilityContainer = true
        node.accessibilityLabel = "hello"
        innerNode.accessibilityLabel = "world"

        // Attach the subnode to the parent node, then ensure the parent's accessibility label does
        // not get aggregated with the subnode's label
        node.add(subnode: innerNode)
        let label = accessibilityLabel(of: node.view.accessibilityElements?.first)
        #expect(label == "hello", "Container accessibility label override broken \(label ?? "nil")")
    }

    // upstream: ASDisplayViewAccessibilityTests.testAccessibilityLayerBackedContainerWithinAccessibilityContainer
    // Adapted: the layer-backed ASTextNodes are layer-backed labelled DisplayNodes.
    @Test func layerBackedContainerWithinAccessibilityContainer() {
        let container = Node()
        let window = accessibilityMakeWindow()
        defer { window.isHidden = true }
        window.add(subnode: container)
        window.makeKeyAndVisible()

        container.frame = CGRect(x: 50, y: 50, width: 200, height: 600)
        container.isAccessibilityContainer = true

        let subContainer = Node()
        subContainer.frame = CGRect(x: 50, y: 50, width: 200, height: 600)
        subContainer.isLayerBacked = true
        subContainer.isAccessibilityContainer = true
        container.add(subnode: subContainer)

        let text1 = accessibilityLeaf("hello", frame: CGRect(x: 50, y: 100, width: 200, height: 200), layerBacked: true)
        subContainer.add(subnode: text1)

        let text2 = accessibilityLeaf("world", frame: CGRect(x: 50, y: 300, width: 200, height: 200), layerBacked: true)
        subContainer.add(subnode: text2)

        let elements = container.view.accessibilityElements ?? []
        #expect(elements.count == 2)
        #expect(accessibilityLabel(of: elements.dropFirst().first) == "hello, world")
    }

    // upstream: ASDisplayViewAccessibilityTests.testAccessibilityNonLayerbackedNodesOperationInNonContainer
    // Adapted: the view-backed ASTextNodes are labelled DisplayNodes.
    @Test func nonLayerBackedNodesInNonContainer() {
        let container = Node()
        let window = accessibilityMakeWindow()
        defer { window.isHidden = true }
        window.add(subnode: container)
        window.makeKeyAndVisible()

        container.frame = CGRect(x: 50, y: 50, width: 200, height: 600)
        container.backgroundColor = .gray
        let text1 = accessibilityLeaf("hello", frame: CGRect(x: 50, y: 100, width: 200, height: 200))
        container.add(subnode: text1)
        container.layoutIfNeeded()
        container.layer.displayIfNeeded()
        let elements = container.view.accessibilityElements ?? []
        #expect(elements.count == 1)
        #expect(accessibilityLabel(of: elements.first) == "hello")

        let text2 = accessibilityLeaf("world", frame: CGRect(x: 50, y: 300, width: 200, height: 200))
        container.add(subnode: text2)
        container.layoutIfNeeded()
        container.layer.displayIfNeeded()
        waitForCATransactionQueue()
        let updatedElements = container.view.accessibilityElements ?? []
        #expect(updatedElements.count == 2)
        #expect(accessibilityLabel(of: updatedElements.first) == "hello")
        #expect(accessibilityLabel(of: updatedElements.last) == "world")

        let text3 = accessibilityLeaf("!!!!", frame: CGRect(x: 50, y: 400, width: 200, height: 100))
        text2.add(subnode: text3)
        container.layoutIfNeeded()
        container.layer.displayIfNeeded()
        waitForCATransactionQueue()
        let updatedElements2 = container.view.accessibilityElements ?? []
        // text3 won't be read out because it's overshadowed by text2
        #expect(updatedElements2.count == 2)
        #expect(accessibilityLabel(of: updatedElements2.first) == "hello")
        #expect(accessibilityLabel(of: updatedElements2.last) == "world")
    }

    // upstream: ASDisplayViewAccessibilityTests.testAccessibilityElementsAreNilForWrappedWKWebView
    @Test func accessibilityElementsAreNilForWrappedWKWebView() {
        let container = Node()
        let window = accessibilityMakeWindow()
        defer { window.isHidden = true }
        window.add(subnode: container)
        window.makeKeyAndVisible()

        container.frame = CGRect(x: 50, y: 50, width: 200, height: 600)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 200, height: 400))
        container.view.addSubview(webView)

        let htmlString = """
        <html>\
            <head>\
              <meta name='viewport' content='width=device-width' />\
            </head>\
            <body>\
              <h1>Texture is Awesome!</h1>\
              <p>Especially when web views inside nodes are accessible.</p>\
            </body>\
          </html>
        """
        webView.loadHTMLString(htmlString, baseURL: nil)

        // Accessibility elements should be nil in this case, because WKWebView handles
        // accessibility out of process.
        #expect(container.accessibilityElements == nil)
    }

    // MARK: UIAccessibilityAction forwarding

    // upstream: ASDisplayViewAccessibilityTests.testActionForwarding
    // Adapted: OCMock partial mock → a node subclass recording the forwarded calls.
    @Test func actionForwarding() {
        let node = AccessibilityActionRecordingNode()
        let view = node.view

        _ = view.accessibilityActivate()
        view.accessibilityIncrement()
        view.accessibilityDecrement()
        _ = view.accessibilityScroll(.down)
        _ = view.accessibilityPerformEscape()
        _ = view.accessibilityPerformMagicTap()

        #expect(node.calls.values == ["activate", "increment", "decrement", "scroll down", "escape", "magicTap"])
    }

    // MARK: accessibilityElements

    // upstream: ASDisplayViewAccessibilityTests.testThatAccessibilityElementsWorks
    // Adapted: ASTextNode / ASButtonNode → labelled DisplayNodes (traits `.staticText` / `.button`).
    @Test func accessibilityElementsWork() {
        let containerNode = Node()
        let window = accessibilityMakeWindow()
        defer { window.isHidden = true }
        window.add(subnode: containerNode)
        window.makeKeyAndVisible()

        containerNode.frame = CGRect(x: 0, y: 0, width: 100, height: 200)

        let label = accessibilityLeaf("test label", frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        let button = accessibilityLeaf("tap me", frame: CGRect(x: 0, y: 25, width: 100, height: 20), traits: .button)

        containerNode.add(subnode: label)
        containerNode.add(subnode: button)

        // force load
        _ = containerNode.view

        let elements = containerNode.view.accessibilityElements ?? []
        #expect(elements.count == 2)
        #expect((elements.first as? NodeView)?.node === label)
        #expect((elements.last as? NodeView)?.node === button)
    }

    // upstream: ASDisplayViewAccessibilityTests.testThatAccessibilityElementsOverrideWorks
    // Adapted: setting the node's informal `accessibilityElements` → overriding the property; the
    // override returns the label's view (an element UIKit can use) instead of the node itself.
    @Test func accessibilityElementsOverride() {
        let containerNode = AccessibilityElementsOverrideNode()
        containerNode.frame = CGRect(x: 0, y: 0, width: 100, height: 200)

        let label = accessibilityLeaf("test label", frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        let button = accessibilityLeaf("tap me", frame: CGRect(x: 0, y: 25, width: 100, height: 20), traits: .button)

        containerNode.add(subnode: label)
        containerNode.add(subnode: button)
        containerNode.overrideElements = [label.view]

        // force load
        _ = containerNode.view

        let elements = containerNode.view.accessibilityElements ?? []
        #expect(elements.count == 1)
        #expect((elements.first as AnyObject?) === label.view)
    }

    // upstream: ASDisplayViewAccessibilityTests.testHiddenAccessibilityElements
    @Test func hiddenAccessibilityElements() {
        let containerNode = Node()
        let window = accessibilityMakeWindow()
        defer { window.isHidden = true }
        window.add(subnode: containerNode)
        window.makeKeyAndVisible()

        containerNode.frame = CGRect(x: 0, y: 0, width: 100, height: 200)

        let label = accessibilityLeaf("test label", frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        let hiddenLabel = accessibilityLeaf("hidden label", frame: CGRect(x: 0, y: 24, width: 100, height: 20))
        hiddenLabel.isHidden = true

        containerNode.add(subnode: label)
        containerNode.add(subnode: hiddenLabel)

        // force load
        _ = containerNode.view

        let elements = containerNode.view.accessibilityElements ?? []
        #expect(elements.count == 1)
        #expect((elements.first as AnyObject?) === label.view)
    }

    // upstream: ASDisplayViewAccessibilityTests.testTransparentAccessibilityElements
    @Test func transparentAccessibilityElements() {
        let containerNode = Node()
        let window = accessibilityMakeWindow()
        defer { window.isHidden = true }
        window.add(subnode: containerNode)
        window.makeKeyAndVisible()
        containerNode.frame = CGRect(x: 0, y: 0, width: 100, height: 200)

        let label = accessibilityLeaf("test label", frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        let hiddenLabel = accessibilityLeaf("hidden label", frame: CGRect(x: 0, y: 24, width: 100, height: 20))
        hiddenLabel.alpha = 0

        containerNode.add(subnode: label)
        containerNode.add(subnode: hiddenLabel)

        // force load
        _ = containerNode.view

        let elements = containerNode.view.accessibilityElements ?? []
        #expect(elements.count == 1)
        #expect((elements.first as AnyObject?) === label.view)
    }

    // upstream: ASDisplayViewAccessibilityTests.testAccessibilityElementsNotInAppWindow
    // Adapted: hosted directly in the window instead of through ASDKViewController.
    @Test func accessibilityElementsNotInAppWindow() {
        let window = accessibilityMakeWindow(height: 568)
        defer { window.isHidden = true }
        let node = Node()
        node.frame = window.bounds
        window.add(subnode: node)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        let windowSize = window.frame.size
        let label = accessibilityLeaf("on screen", frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        let partiallyOnScreenNodeY = accessibilityLeaf(
            "partially on screen y", frame: CGRect(x: 0, y: windowSize.height - 10, width: 100, height: 20)
        )
        let partiallyOnScreenNodeX = accessibilityLeaf(
            "partially on screen x", frame: CGRect(x: windowSize.width - 10, y: 100, width: 100, height: 20)
        )
        let offScreenNodeY = accessibilityLeaf(
            "off screen y", frame: CGRect(x: 0, y: windowSize.height + 10, width: 100, height: 20)
        )
        let offScreenNodeX = accessibilityLeaf(
            "off screen x", frame: CGRect(x: windowSize.width + 1, y: 200, width: 100, height: 20)
        )
        let offScreenNode = accessibilityLeaf(
            "off screen", frame: CGRect(x: windowSize.width + 1, y: windowSize.height + 1, width: 100, height: 20)
        )

        for subnode in [
            label,
            partiallyOnScreenNodeY,
            partiallyOnScreenNodeX,
            offScreenNodeY,
            offScreenNodeX,
            offScreenNode,
        ] {
            node.add(subnode: subnode)
        }

        let elements = node.view.accessibilityElements ?? []
        #expect(elements.count == 3)
        #expect(accessibilityElements(elements, contain: label.view))
        #expect(accessibilityElements(elements, contain: partiallyOnScreenNodeX.view))
        #expect(accessibilityElements(elements, contain: partiallyOnScreenNodeY.view))
    }

    // upstream: ASDisplayViewAccessibilityTests.testAccessibilityElementsNotInAppWindowButInScrollView
    // Adapted: ASScrollNode (KimeNodes) → the node's view hosted inside a plain UIScrollView, which is
    // what the collection checks (any UIScrollView among the view's superviews disables the
    // on-screen filter).
    @Test func accessibilityElementsNotInAppWindowButInScrollView() {
        let window = accessibilityMakeWindow(height: 568)
        defer { window.isHidden = true }
        let scrollView = UIScrollView(frame: window.bounds)
        window.addSubview(scrollView)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        let windowSize = window.frame.size
        scrollView.contentSize = CGSize(width: windowSize.width, height: windowSize.height * 2)
        let node = Node()
        node.frame = CGRect(origin: .zero, size: scrollView.contentSize)
        scrollView.add(subnode: node)

        let label = accessibilityLeaf("on screen", frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        let partiallyOnScreenNodeY = accessibilityLeaf(
            "partially on screen y", frame: CGRect(x: 0, y: windowSize.height - 10, width: 100, height: 20)
        )
        let partiallyOnScreenNodeX = accessibilityLeaf(
            "partially on screen x", frame: CGRect(x: windowSize.width - 10, y: 100, width: 100, height: 20)
        )
        let offScreenNodeY = accessibilityLeaf(
            "off screen y", frame: CGRect(x: 0, y: windowSize.height + 10, width: 100, height: 20)
        )
        let offScreenNodeX = accessibilityLeaf(
            "off screen x", frame: CGRect(x: windowSize.width + 1, y: 200, width: 100, height: 20)
        )
        let offScreenNode = accessibilityLeaf(
            "off screen", frame: CGRect(x: windowSize.width + 1, y: windowSize.height + 1, width: 100, height: 20)
        )

        for subnode in [
            label,
            partiallyOnScreenNodeY,
            partiallyOnScreenNodeX,
            offScreenNodeY,
            offScreenNodeX,
            offScreenNode,
        ] {
            node.add(subnode: subnode)
        }

        let elements = node.view.accessibilityElements ?? []
        #expect(elements.count == 6)
        #expect(accessibilityElements(elements, contain: label.view))
        #expect(accessibilityElements(elements, contain: partiallyOnScreenNodeX.view))
        #expect(accessibilityElements(elements, contain: partiallyOnScreenNodeY.view))
        #expect(accessibilityElements(elements, contain: offScreenNodeY.view))
        #expect(accessibilityElements(elements, contain: offScreenNodeX.view))
        #expect(accessibilityElements(elements, contain: offScreenNode.view))
    }

    // upstream: ASDisplayViewAccessibilityTests.testAccessibilitySort
    // Adapted: upstream sorted nodes (NSObjects with an informal `accessibilityFrame`); Node is
    // not an NSObject, so the sorted elements are UIAccessibilityElements, which is what the
    // collection actually sorts (alongside views).
    @Test func accessibilitySort() {
        let container = UIView()
        func element(_ frame: CGRect) -> UIAccessibilityElement {
            let element = UIAccessibilityElement(accessibilityContainer: container)
            element.accessibilityFrame = frame
            return element
        }
        let node1 = element(CGRect(x: 0, y: 0, width: 50, height: 200))
        let node2 = element(CGRect(x: 0, y: 0, width: 100, height: 200))
        let node3 = element(CGRect(x: 0, y: 1, width: 100, height: 200))
        let node4 = element(CGRect(x: 1, y: 1, width: 100, height: 200))

        var elements: [Any] = [node2, node4, node3, node1]
        AccessibilityCollection.sortElements(&elements)
        #expect((elements[0] as AnyObject) === node1)
        #expect((elements[1] as AnyObject) === node2)
        #expect((elements[2] as AnyObject) === node3)
        #expect((elements[3] as AnyObject) === node4)
    }

    // upstream: ASDisplayViewAccessibilityTests.testCustomAccessibilitySort
    // Adapted as above; the comparator is reset afterwards (upstream leaked it into later tests).
    @Test func customAccessibilitySort() {
        // silly custom sorter that puts items with the largest height first.
        AccessibilityCollection.userDefinedSortComparator = { a, b in
            if a.accessibilityFrame.size.height == b.accessibilityFrame.size.height {
                return .orderedSame
            }
            return a.accessibilityFrame.size.height > b.accessibilityFrame.size
                .height ? .orderedAscending : .orderedDescending
        }
        defer { AccessibilityCollection.userDefinedSortComparator = nil }

        let container = UIView()
        func element(_ frame: CGRect) -> UIAccessibilityElement {
            let element = UIAccessibilityElement(accessibilityContainer: container)
            element.accessibilityFrame = frame
            return element
        }
        let node1 = element(CGRect(x: 0, y: 0, width: 50, height: 300))
        let node2 = element(CGRect(x: 0, y: 0, width: 100, height: 250))
        let node3 = element(CGRect(x: 0, y: 0, width: 100, height: 200))
        let node4 = element(CGRect(x: 0, y: 0, width: 100, height: 150))

        var elements: [Any] = [node2, node4, node3, node1]
        AccessibilityCollection.sortElements(&elements)
        #expect((elements[0] as AnyObject) === node1)
        #expect((elements[1] as AnyObject) === node2)
        #expect((elements[2] as AnyObject) === node3)
        #expect((elements[3] as AnyObject) === node4)
    }

    // upstream: ASDisplayViewAccessibilityTests.testSubnodeIsModal
    // Adapted: OCMock stub of `accessibilityElementCount` → a NodeView subclass returning 1;
    // hosted directly in the window instead of through ASDKViewController.
    @Test func subnodeIsModal() {
        let window = accessibilityMakeWindow(height: 568)
        defer { window.isHidden = true }
        let node = Node()
        node.frame = window.bounds
        window.add(subnode: node)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        let label1 = accessibilityLeaf("label1", frame: CGRect(x: 10, y: 80, width: 300, height: 20))
        node.add(subnode: label1)

        let label2 = accessibilityLeaf("label2", frame: CGRect(x: 10, y: label1.frame.maxY + 8, width: 300, height: 20))
        node.add(subnode: label2)

        let modalNode = AccessibilityModalNode()
        modalNode.frame = label1.frame.union(label2.frame).insetBy(dx: -8, dy: -8)
        node.add(subnode: modalNode)

        let label3 = accessibilityLeaf("label6", frame: CGRect(x: 8, y: 4, width: 200, height: 20))
        modalNode.add(subnode: label3)
        modalNode.accessibilityViewIsModal = true

        let elements = node.view.accessibilityElements ?? []
        #expect(elements.count == 1)
        #expect(accessibilityElements(elements, contain: modalNode.view))
    }

    // upstream: ASDisplayViewAccessibilityTests.testMultipleSubnodesAreModal
    // Adapted as `subnodeIsModal`.
    @Test func multipleSubnodesAreModal() {
        let window = accessibilityMakeWindow(height: 568)
        defer { window.isHidden = true }
        let node = Node()
        node.frame = window.bounds
        window.add(subnode: node)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        let label1 = accessibilityLeaf("label1", frame: CGRect(x: 10, y: 80, width: 300, height: 20))
        node.add(subnode: label1)

        let label2 = accessibilityLeaf("label2", frame: CGRect(x: 10, y: label1.frame.maxY + 8, width: 300, height: 20))
        node.add(subnode: label2)

        let modalNode1 = AccessibilityModalNode()
        modalNode1.frame = label1.frame.union(label2.frame).insetBy(dx: -8, dy: -8)

        let label3 = accessibilityLeaf("label6", frame: CGRect(x: 8, y: 4, width: 200, height: 20))
        modalNode1.add(subnode: label3)
        modalNode1.accessibilityViewIsModal = true

        let modalNode2 = AccessibilityModalNode()
        modalNode2.frame = modalNode1.frame.offsetBy(dx: 0, dy: modalNode1.frame.size.height + 10)

        let label4 = accessibilityLeaf("label6", frame: CGRect(x: 8, y: 4, width: 200, height: 20))
        modalNode2.add(subnode: label4)
        modalNode2.accessibilityViewIsModal = true

        // add modalNode1 last, and assert that it is the one that appears in accessibilityElements
        // (UIKit uses the last modal subview in subviews as the modal element).
        node.add(subnode: modalNode2)
        node.add(subnode: modalNode1)

        var elements = node.view.accessibilityElements ?? []
        #expect(elements.count == 1)
        #expect(accessibilityElements(elements, contain: modalNode1.view))

        // let's change which node is modal and make sure the elements get updated.
        modalNode1.accessibilityViewIsModal = false
        elements = node.view.accessibilityElements ?? []
        #expect(elements.count == 1)
        #expect(accessibilityElements(elements, contain: modalNode2.view))
    }

    // upstream: ASDisplayViewAccessibilityTests.testAccessibilityElementsHidden
    // Adapted: hosted directly in the window instead of through ASDKViewController.
    @Test func accessibilityElementsHidden() {
        let window = accessibilityMakeWindow(height: 568)
        defer { window.isHidden = true }
        let node = Node()
        node.frame = window.bounds
        window.add(subnode: node)
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        let label1 = accessibilityLeaf("on screen", frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        let label2 = accessibilityLeaf("partially on screen y", frame: CGRect(x: 0, y: 20, width: 100, height: 20))

        node.add(subnode: label1)
        node.add(subnode: label2)

        var elements = node.view.accessibilityElements ?? []
        #expect(elements.count == 2)
        #expect(accessibilityElements(elements, contain: label1.view))
        #expect(accessibilityElements(elements, contain: label2.view))

        node.accessibilityElementsHidden = true
        elements = node.view.accessibilityElements ?? []
        #expect(elements.isEmpty)

        node.accessibilityElementsHidden = false
        elements = node.view.accessibilityElements ?? []
        #expect(elements.count == 2)
        #expect(accessibilityElements(elements, contain: label1.view))
        #expect(accessibilityElements(elements, contain: label2.view))
    }
}
