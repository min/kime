import Foundation
@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Testing
import UIKit

// Group: Kernel. New tests for the Swift-native replacement of upstream's `+initialize` override
// detection (`ASDisplayNodeMethodOverrides`, `ASSubclassOverridesSelector`): optional hooks
// (`layoutSpecThatFits` returning nil, `displayFunction` = nil), `layoutProvider` precedence,
// `implementsLayoutMethod`, touch forwarding, and `viewClass` / `layerClass` deciding `isSynchronous`.

// MARK: - Fakes

/// Calls recorded by the display functions below (display functions are class-level closures).
private let overrideDrawCalls = CallRecorder<String?>()
private let overrideImageCalls = CallRecorder<String?>()

/// A node that draws with `.draw`, passing a parameter from `drawParameters()`.
private final class OverrideDrawingNode: Node {
    override class var displayFunction: DisplayFunction? {
        .draw { context in
            overrideDrawCalls.append(context.parameters as? String)
            context.cgContext.setFillColor(UIColor.red.cgColor)
            context.cgContext.fill(context.bounds)
        }
    }

    override func drawParameters() -> (any Sendable)? {
        "draw-parameters"
    }
}

/// A node that displays with `.image`, passing a parameter from `drawParameters()`.
private final class OverrideImageNode: Node {
    override class var displayFunction: DisplayFunction? {
        .image { parameters, _ in
            overrideImageCalls.append(parameters as? String)
            return UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
                UIColor.blue.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
            }
        }
    }

    override func drawParameters() -> (any Sendable)? {
        "image-parameters"
    }
}

/// A node with manual layout: `layoutSpecThatFits` is not overridden (returns nil).
private final class OverrideManualLayoutNode: Node {
    let calculateSizeCalls = Counter()

    override func size(fitting: CGSize) -> CGSize {
        calculateSizeCalls.increment()
        return CGSize(width: 42, height: 17)
    }
}

/// A node whose `layoutSpecThatFits` override explicitly returns nil (falls back to manual layout).
private final class OverrideNilSpecNode: Node {
    let specCalls = Counter()
    let calculateSizeCalls = Counter()

    override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        specCalls.increment()
        return nil
    }

    override func size(fitting: CGSize) -> CGSize {
        calculateSizeCalls.increment()
        return CGSize(width: 42, height: 17)
    }
}

/// A node whose `layoutSpecThatFits` override wraps a 60×60 child.
private final class OverrideSpecNode: Node {
    let specCalls = Counter()
    let child: Node

    override init() {
        child = Node()
        child.style.preferredSize = CGSize(width: 60, height: 60)
        super.init()
    }

    override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        specCalls.increment()
        return InsetLayout(insets: LayoutInsets(), child: child)
    }
}

/// A node that overrides `implementsLayoutMethod`.
private final class OverrideImplementsLayoutNode: Node {
    override var implementsLayoutMethod: Bool {
        true
    }
}

/// A node that handles touches itself.
private final class OverrideTouchNode: Node {
    var touchesBeganCount = 0

    override func touchesBegan(touches: Set<UITouch>, event: UIEvent?) {
        touchesBeganCount += 1
    }
}

/// A superview standing in for the next responder; records touches passed up to it.
private final class OverrideResponderView: UIView {
    var touchesBeganCount = 0

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchesBeganCount += 1
    }
}

private final class OverrideDisplayViewSubclass: NodeView {}
private final class OverrideDisplayLayerSubclass: NodeLayer {}

private final class OverridePlainViewClassNode: Node {
    override class var viewClass: UIView.Type {
        UIView.self
    }
}

private final class OverridePlainLayerClassNode: Node {
    override class var layerClass: CALayer.Type {
        CALayer.self
    }
}

private final class OverrideDisplayViewClassNode: Node {
    override class var viewClass: UIView.Type {
        OverrideDisplayViewSubclass.self
    }
}

private final class OverrideDisplayLayerClassNode: Node {
    override class var layerClass: CALayer.Type {
        OverrideDisplayLayerSubclass.self
    }
}

// MARK: - Tests

@Suite(.serialized) struct OverrideDetectionTests {
    // MARK: Drawing

    // new: a node without a displayFunction draws nothing; its contents stay nil after display
    @Test @MainActor func nodeWithoutDisplayFunctionDrawsNothing() {
        let node = Node()
        #expect(node._displayFunction == nil)
        node.bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
        node.ensureDisplay(synchronously: true)
        #expect(node.contents == nil)
    }

    // new: a `.draw` displayFunction is called with the value returned by drawParameters()
    @Test @MainActor func drawFunctionReceivesDrawParameters() {
        overrideDrawCalls.removeAll()
        let node = OverrideDrawingNode()
        #expect(node._displayFunction != nil)
        node.bounds = CGRect(x: 0, y: 0, width: 10, height: 10)
        node.ensureDisplay(synchronously: true)
        #expect(overrideDrawCalls.values == ["draw-parameters"])
        #expect(node.contents != nil)
    }

    // new: an `.image` displayFunction is called with drawParameters() and its image becomes the contents
    @Test @MainActor func imageFunctionReceivesDrawParameters() {
        overrideImageCalls.removeAll()
        let node = OverrideImageNode()
        node.bounds = CGRect(x: 0, y: 0, width: 4, height: 4)
        node.ensureDisplay(synchronously: true)
        #expect(overrideImageCalls.values == ["image-parameters"])
        #expect(node.contents != nil)
    }

    // MARK: Layout

    // new: with no layoutSpecThatFits override (default nil), measurement uses calculateSizeThatFits
    @Test func defaultLayoutSpecFallsBackToCalculateSizeThatFits() {
        let node = OverrideManualLayoutNode()
        let layout = node.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: 100, height: 100)))
        #expect(layout.size == CGSize(width: 42, height: 17))
        #expect(node.calculateSizeCalls.count >= 1)
    }

    // new: a layoutSpecThatFits override returning nil falls back to calculateSizeThatFits
    @Test func nilLayoutSpecFallsBackToCalculateSizeThatFits() {
        let node = OverrideNilSpecNode()
        let layout = node.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: 100, height: 100)))
        #expect(layout.size == CGSize(width: 42, height: 17))
        #expect(node.specCalls.count >= 1)
        #expect(node.calculateSizeCalls.count >= 1)
    }

    // new: a layoutProvider takes precedence over a layoutSpecThatFits override
    @Test func layoutSpecBlockTakesPrecedenceOverLayoutSpecThatFits() {
        let node = OverrideSpecNode()
        let blockChild = Node()
        blockChild.style.preferredSize = CGSize(width: 30, height: 30)
        let blockCalls = Counter()
        node.layoutProvider = { _, _ in
            blockCalls.increment()
            return InsetLayout(insets: LayoutInsets(), child: blockChild)
        }

        let layout = node.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: 100, height: 100)))

        #expect(layout.size == CGSize(width: 30, height: 30))
        #expect(blockCalls.count >= 1)
        #expect(node.specCalls.count == 0)
    }

    // new: the layoutSpecThatFits override is used when no block is set
    @Test func layoutSpecThatFitsOverrideIsUsedWithoutBlock() {
        let node = OverrideSpecNode()
        let layout = node.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: 100, height: 100)))
        #expect(layout.size == CGSize(width: 60, height: 60))
        #expect(node.specCalls.count >= 1)
    }

    // new: implementsLayoutMethod is true iff a layoutProvider is set, or a subclass overrides it
    @Test func implementsLayoutMethod() {
        let node = Node()
        #expect(!node.implementsLayoutMethod)
        node.layoutProvider = { _, _ in InsetLayout(insets: LayoutInsets(), child: Node()) }
        #expect(node.implementsLayoutMethod)
        node.layoutProvider = nil
        #expect(!node.implementsLayoutMethod)

        #expect(OverrideImplementsLayoutNode().implementsLayoutMethod)
    }

    // MARK: Touches

    // new: a NodeView whose node does not override touchesBegan forwards it to the next responder
    @Test @MainActor func touchesWithoutOverrideAreForwardedToNextResponder() {
        let superview = OverrideResponderView()
        let node = Node()
        superview.addSubview(node.view)
        #expect(node.view is NodeView)

        node.view.touchesBegan([UITouch()], with: nil)

        #expect(superview.touchesBeganCount == 1)
    }

    // new: a node overriding touchesBegan receives the touch and it is not forwarded
    @Test @MainActor func touchesOverrideReceivesTouches() {
        let superview = OverrideResponderView()
        let node = OverrideTouchNode()
        superview.addSubview(node.view)

        node.view.touchesBegan([UITouch()], with: nil)

        #expect(node.touchesBeganCount == 1)
        #expect(superview.touchesBeganCount == 0)
    }

    // MARK: View and layer classes

    // new: viewClass / layerClass overrides decide isSynchronous
    @Test func viewAndLayerClassOverridesDecideSynchronous() {
        #expect(!Node().isSynchronous)
        #expect(OverridePlainViewClassNode().isSynchronous)
        #expect(OverridePlainLayerClassNode().isSynchronous)
        #expect(!OverrideDisplayViewClassNode().isSynchronous)
        #expect(!OverrideDisplayLayerClassNode().isSynchronous)
    }

    // new: the view class override is the class that gets instantiated
    @Test @MainActor func viewClassOverrideIsInstantiated() {
        #expect(OverrideDisplayViewClassNode().view is OverrideDisplayViewSubclass)
        let layerNode = OverrideDisplayLayerClassNode()
        layerNode.isLayerBacked = true
        #expect(layerNode.layer is OverrideDisplayLayerSubclass)
    }
}
