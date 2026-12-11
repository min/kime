import Foundation
import KimeCore
@testable import KimeDisplay
import KimeLayout
import KimeUITestSupport
import Testing
import UIKit

// Upstream: Tests/ASDisplayNodeTests.mm — creation, bridged UIView/CALayer properties, frame
// derivation, point conversion, background colour / opacity, view and layer classes.
//
// Upstream `executeOffThread:` (dispatch_group on a private queue, waited synchronously) becomes
// `bridgeOffMain { … }`, an awaited detached task: none of these tests depends on the main run loop
// not turning while the background work runs.

// MARK: - Helpers (fileprivate; upstream helper classes and functions near the top of the file)

/// Runs `body` on a background thread (a detached task) and returns its result (upstream `executeOffThread:`).
private func bridgeOffMain<T: Sendable>(_ body: @escaping @Sendable () -> T) async -> T {
    await Task.detached {
        #expect(!bridgeIsMainThread(), "work must run off the main thread")
        return body()
    }.value
}

private func bridgeIsMainThread() -> Bool {
    Thread.isMainThread
}

/// Creates a window without a scene, as upstream did. `UIWindow(frame:)` / `UIWindow()` are deprecated
/// in iOS 26 in favour of `init(windowScene:)`; going through a protocol whose witness is itself
/// marked deprecated keeps the deprecation out of the tests (tests have no scene to pass).
@MainActor private protocol BridgeWindowMaking {
    static func bridgeMakeWindow(frame: CGRect?) -> UIWindow
}

extension UIWindow: BridgeWindowMaking {
    @available(iOS, deprecated: 26.0, message: "test-only window without a scene")
    fileprivate static func bridgeMakeWindow(frame: CGRect?) -> UIWindow {
        if let frame {
            UIWindow(frame: frame)
        } else {
            UIWindow()
        }
    }
}

@MainActor private func bridgeWindow(frame: CGRect? = nil) -> UIWindow {
    (UIWindow.self as any BridgeWindowMaking.Type).bridgeMakeWindow(frame: frame)
}

/// Upstream `UIDisplayNodeTestView`: a plain UIView subclass (not a `NodeView`).
private final class BridgeTestPlainView: UIView {}

/// Upstream `ASSynchronousTestDisplayNodeViaViewClass`.
private final class BridgeSynchronousViaViewClassNode: Node {
    override class var viewClass: UIView.Type {
        UIView.self
    }
}

/// Upstream `ASSynchronousTestDisplayNodeViaLayerClass`.
private final class BridgeSynchronousViaLayerClassNode: Node {
    override class var layerClass: CALayer.Type {
        CALayer.self
    }
}

/// Upstream `ASTestViewController` (an `ASDKViewController` with the status bar hidden). Adapted:
/// KimeControllers' node view controller is not available to this test target, so a plain view
/// controller uses the node's view as its view; the root node measures itself with its bounds in
/// `layout()` (upstream `_u_measureNodeWithBoundsIfNecessary:`), which is what lays out the subnode.
private final class BridgeTestViewController: UIViewController {
    let node: Node

    init(node: Node) {
        self.node = node
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func loadView() {
        view = node.view
    }

    override var prefersStatusBarHidden: Bool {
        true
    }
}

/// A main-actor box for state captured by view blocks.
@MainActor private final class BridgeViewBox {
    var view: UIView?
}

/// Upstream `-bogusImage`: a 1×1 image.
private func bridgeBogusImage() -> CGImage {
    let context = CGContext(
        data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    return context.makeImage()!
}

/// Upstream `_CGPointEqualToPointWithEpsilon`.
private func bridgePointsEqual(_ a: CGPoint, _ b: CGPoint, epsilon: CGFloat = 0.001) -> Bool {
    abs(a.x - b.x) < abs(epsilon) && abs(a.y - b.y) < abs(epsilon)
}

/// Upstream `_addTonsOfSubnodes` (breadth-first addition).
private func bridgeAddTonsOfSubnodes(_ parent: Node, fanout: Int, depth: Int, onCreate: (Node) -> Void) {
    guard depth > 0 else { return }
    for _ in 0..<fanout {
        let subnode = Node()
        parent.add(subnode: subnode)
        onCreate(subnode)
    }
    for index in 0..<fanout {
        bridgeAddTonsOfSubnodes(parent.subnodes[index], fanout: fanout, depth: depth - 1, onCreate: onCreate)
    }
}

/// Upstream `_getDeepSubnodeForRoot:withIndices:`.
private func bridgeDeepSubnode(_ root: Node, indices: ArraySlice<Int>) -> Node {
    guard let index = indices.first else { return root }
    let subnodes = root.subnodes
    #expect(!subnodes.isEmpty, "Node hierarchy isn't deep enough for given index array")
    return bridgeDeepSubnode(subnodes[index], indices: indices.dropFirst())
}

/// Upstream `checkConvertPoint:fromNode:selfNode:`: converts with nodes and with their views and
/// expects both to agree.
@MainActor private func bridgeConvert(
    _ point: CGPoint,
    from fromNode: Node,
    selfNode toNode: Node,
    sourceLocation: SourceLocation = #_sourceLocation
) -> CGPoint {
    let nodeConversion = toNode.convert(point: point, source: fromNode)
    let viewConversion = toNode.view.convert(point, from: fromNode.view)
    #expect(
        bridgePointsEqual(nodeConversion, viewConversion),
        "Conversion mismatch: node \(nodeConversion) view \(viewConversion)",
        sourceLocation: sourceLocation
    )
    return nodeConversion
}

/// Upstream `checkConvertPoint:toNode:selfNode:`.
@MainActor private func bridgeConvert(
    _ point: CGPoint,
    to toNode: Node,
    selfNode fromNode: Node,
    sourceLocation: SourceLocation = #_sourceLocation
) -> CGPoint {
    let nodeConversion = fromNode.convert(point: point, target: toNode)
    let viewConversion = fromNode.view.convert(point, to: toNode.view)
    #expect(
        bridgePointsEqual(nodeConversion, viewConversion),
        "Conversion mismatch: node \(nodeConversion) view \(viewConversion)",
        sourceLocation: sourceLocation
    )
    return nodeConversion
}

/// Upstream `ASConcatInsets`.
private func bridgeConcat(_ a: UIEdgeInsets, _ b: UIEdgeInsets) -> UIEdgeInsets {
    UIEdgeInsets(top: a.top + b.top, left: a.left + b.left, bottom: a.bottom + b.bottom, right: a.right + b.right)
}

/// Upstream `checkValuesMatchDefaults:isLayerBacked:`.
@MainActor private func bridgeCheckValuesMatchDefaults(_ node: Node, isLayerBacked: Bool) {
    let loaded = node.isLoaded
    let context: Comment = loaded ? "after loading \(isLayerBacked ? "layer" : "view")" : "without view"
    #expect(node.contents == nil, context)
    #expect(node.clipsToBounds == false, context)
    #expect(node.isOpaque == true, context)
    #expect(node.needsDisplayOnBoundsChange == false, context)
    #expect(node.allowsGroupOpacity == true, context)
    #expect(node.allowsEdgeAntialiasing == false, context)
    #expect(node.edgeAntialiasingMask == [.layerLeftEdge, .layerRightEdge, .layerBottomEdge, .layerTopEdge], context)
    #expect(node.isHidden == false, context)
    #expect(node.alpha == 1, context)
    #expect(node.bounds == .zero, context)
    #expect(node.frame == .zero, context)
    #expect(node.position == .zero, context)
    #expect(node.zPosition == 0, context)
    // Upstream hard-coded 3.0 (its 3x test device) for a loaded layer-backed node: the layer gets the
    // screen scale.
    #expect(node.contentsScale == (loaded && isLayerBacked ? ScreenScale.current : 1), context)
    #expect(node.contentsScaleForDisplay == ScreenScale.current, context)
    #expect(CATransform3DEqualToTransform(CATransform3DIdentity, node.transform), context)
    #expect(CATransform3DEqualToTransform(CATransform3DIdentity, node.subnodeTransform), context)
    #expect(node.backgroundColor == nil, context)
    #expect(node.contentMode == .scaleToFill, context)
    #expect(node.shadowOpacity == 0, context)
    #expect(node.shadowOffset == CGSize(width: 0, height: -3), context)
    #expect(node.shadowRadius == 3, context)
    #expect(node.borderWidth == 0, context)
    #expect(node.isDisplaySuspended == false, context)
    #expect(node.displaysAsynchronously == true, context)
    #expect(node.isAsyncTransactionContainer == false, context)
    #expect(node.debugName == nil, context)

    #expect(node.isAccessibilityElement == false, context)
    #expect(node.accessibilityLabel == nil, context)
    #expect(node.accessibilityHint == nil, context)
    #expect(node.accessibilityValue == nil, context)
    #expect(node.accessibilityTraits == .none, context)
    #expect(node.accessibilityFrame == .zero, context)
    #expect(node.accessibilityLanguage == nil, context)
    #expect(node.accessibilityElementsHidden == false, context)
    #expect(node.accessibilityViewIsModal == false, context)
    #expect(node.shouldGroupAccessibilityChildren == false, context)
    #expect(node.accessibilityCustomActions == nil, context)

    if !isLayerBacked {
        #expect(node.isUserInteractionEnabled == true, context)
        #expect(node.isExclusiveTouch == false, context)
        #expect(node.autoresizesSubviews == true, context)
        #expect(node.autoresizingMask == [], context)
        #expect(node.layoutMargins == UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8), context)
        #expect(node.preservesSuperviewLayoutMargins == false, context)
        #expect(node.safeAreaInsets == .zero, context)
        #expect(node.insetsLayoutMarginsFromSafeArea == true, context)
        if loaded {
            #expect(node.tintColor != nil, "populated by the UIView; \(context)")
        } else {
            #expect(node.tintColor == nil, context)
        }
    } else {
        #expect(
            node.isUserInteractionEnabled == false,
            "layer-backed nodes do not support isUserInteractionEnabled; \(context)"
        )
        #expect(node.isExclusiveTouch == false, "layer-backed nodes do not support isExclusiveTouch; \(context)")
        #expect(node.tintColor == nil, context)
    }
}

/// Upstream `checkDefaultPropertyValuesWithLayerBacking:`.
@MainActor private func bridgeCheckDefaultPropertyValues(isLayerBacked: Bool) {
    let node = Node()
    #expect(node.isLayerBacked == false, "default isLayerBacked broken without view")
    node.isLayerBacked = isLayerBacked
    #expect(node.isLayerBacked == isLayerBacked, "setting isLayerBacked broken")

    // The values can be fetched from the node before the view is realized.
    bridgeCheckValuesMatchDefaults(node, isLayerBacked: isLayerBacked)

    _ = node.layer // Force either view or layer loading
    #expect(node.isLoaded, "Didn't load view")

    // The values can be fetched from the node after the view is realized.
    bridgeCheckValuesMatchDefaults(node, isLayerBacked: isLayerBacked)
}

/// Upstream `checkValuesMatchSetValues:isLayerBacked:`.
@MainActor private func bridgeCheckValuesMatchSetValues(_ node: Node, image: CGImage, isLayerBacked: Bool) {
    let context: Comment = node.isLoaded ? "with view" : "before loading \(isLayerBacked ? "layer" : "view")"
    #expect(node.isLayerBacked == isLayerBacked, context)
    #expect((node.contents as AnyObject?) === image, context)
    #expect(node.clipsToBounds == true, context)
    #expect(node.isOpaque == false, context)
    #expect(node.needsDisplayOnBoundsChange == true, context)
    #expect(node.allowsGroupOpacity == false, context)
    #expect(node.allowsEdgeAntialiasing == true, context)
    #expect(node.edgeAntialiasingMask == [.layerLeftEdge, .layerTopEdge], context)
    #expect(node.isHidden == true, context)
    #expect(node.alpha == 0.5, context)
    #expect(node.bounds == CGRect(x: 10, y: 15, width: 42, height: 115.2), context)
    #expect(node.position == CGPoint(x: 10, y: 65), context)
    #expect(node.zPosition == 5.6, context)
    #expect(node.contentsScale == 0.5, context)
    #expect(CATransform3DEqualToTransform(CATransform3DMakeScale(0.5, 0.5, 1), node.transform), context)
    #expect(
        CATransform3DEqualToTransform(CATransform3DMakeTranslation(1337, 7357, 7007), node.subnodeTransform),
        context
    )
    #expect(node.backgroundColor == UIColor.clear, context)
    #expect(node.tintColor == UIColor.orange, context)
    #expect(node.contentMode == .bottom, context)
    #expect(node.shadowColor == UIColor.cyan.cgColor, context)
    #expect(node.shadowOpacity == 0.5, context)
    #expect(node.shadowOffset == CGSize(width: 1, height: 1), context)
    #expect(node.shadowRadius == 0.5, context)
    #expect(node.borderWidth == 0.5, context)
    #expect(node.borderColor == UIColor.orange.cgColor, context)
    #expect(node.isDisplaySuspended == true, context)
    #expect(node.displaysAsynchronously == false, context)
    #expect(node.isAsyncTransactionContainer == true, context)
    #expect(node.isUserInteractionEnabled == false, context)
    #expect(node.isExclusiveTouch == !isLayerBacked, context)
    #expect(node.debugName == "quack like a duck", context)

    #expect(node.isAccessibilityElement == true, context)
    #expect(node.accessibilityLabel == "Ship love", context)
    #expect(node.accessibilityHint == "Awesome things will happen", context)
    #expect(node.accessibilityValue == "1 of 2", context)
    #expect(node.accessibilityTraits == [.selected, .button], context)
    #expect(node.accessibilityFrame == CGRect(x: 1, y: 2, width: 3, height: 4), context)
    #expect(node.accessibilityLanguage == "mas", context)
    #expect(node.accessibilityElementsHidden == true, context)
    #expect(node.accessibilityViewIsModal == true, context)
    #expect(node.shouldGroupAccessibilityChildren == true, context)
    #expect(node.accessibilityNavigationStyle == .separate, context)
    #expect(node.accessibilityCustomActions?.first?.name == "custom action", context)
    #expect(node.accessibilityActivationPoint == CGPoint(x: 1, y: 1), context)
    #expect(node.accessibilityPath != nil, context)

    if !isLayerBacked {
        #expect(node.autoresizingMask == .flexibleLeftMargin, context)
        #expect(node.autoresizesSubviews == false, context)
        #expect(node.layoutMargins == UIEdgeInsets(top: 3, left: 5, bottom: 8, right: 11), context)
        #expect(node.preservesSuperviewLayoutMargins == true, context)
        #expect(node.insetsLayoutMarginsFromSafeArea == false, context)
    }
}

/// Upstream `checkSimpleBridgePropertiesSetPropagate:`.
@MainActor private func bridgeCheckSimpleBridgePropertiesSetPropagate(isLayerBacked: Bool) async {
    let image = bridgeBogusImage()
    let customAction = UIAccessibilityCustomAction(name: "custom action") { _ in true }
    let node = await bridgeOffMain { () -> Node in
        let node = Node()
        node.isLayerBacked = isLayerBacked

        node.contents = image
        node.clipsToBounds = true
        node.isOpaque = false
        node.needsDisplayOnBoundsChange = true
        node.allowsGroupOpacity = false
        node.allowsEdgeAntialiasing = true
        node.edgeAntialiasingMask = [.layerLeftEdge, .layerTopEdge]
        node.isHidden = true
        node.alpha = 0.5
        node.position = CGPoint(x: 10, y: 65)
        node.zPosition = 5.6
        node.bounds = CGRect(x: 10, y: 15, width: 42, height: 115.2)
        node.contentsScale = 0.5
        node.transform = CATransform3DMakeScale(0.5, 0.5, 1)
        node.subnodeTransform = CATransform3DMakeTranslation(1337, 7357, 7007)
        node.backgroundColor = .clear
        node.tintColor = .orange
        node.contentMode = .bottom
        node.shadowColor = UIColor.cyan.cgColor
        node.shadowOpacity = 0.5
        node.shadowOffset = CGSize(width: 1, height: 1)
        node.shadowRadius = 0.5
        node.borderWidth = 0.5
        node.borderColor = UIColor.orange.cgColor
        node.isDisplaySuspended = true
        node.displaysAsynchronously = false
        node.isAsyncTransactionContainer = true
        node.isUserInteractionEnabled = false
        node.debugName = "quack like a duck"

        node.isAccessibilityElement = true
        for index in 0..<4 {
            if index % 2 == 0 {
                node.accessibilityLabel = nil
                node.accessibilityHint = nil
                node.accessibilityValue = nil
            } else {
                node.accessibilityLabel = "Ship love"
                node.accessibilityHint = "Awesome things will happen"
                node.accessibilityValue = "1 of 2"
            }
        }
        node.accessibilityTraits = [.selected, .button]
        node.accessibilityFrame = CGRect(x: 1, y: 2, width: 3, height: 4)
        node.accessibilityLanguage = "mas"
        node.accessibilityElementsHidden = true
        node.accessibilityViewIsModal = true
        node.shouldGroupAccessibilityChildren = true
        node.accessibilityNavigationStyle = .separate
        node.accessibilityCustomActions = [customAction]
        node.accessibilityActivationPoint = CGPoint(x: 1, y: 1)
        node.accessibilityPath = UIBezierPath()

        if !isLayerBacked {
            node.isExclusiveTouch = true
            node.autoresizesSubviews = false
            node.autoresizingMask = .flexibleLeftMargin
            node.insetsLayoutMarginsFromSafeArea = false
            node.layoutMargins = UIEdgeInsets(top: 3, left: 5, bottom: 8, right: 11)
            node.preservesSuperviewLayoutMargins = true
        }
        return node
    }

    // The values can be fetched from the node before the view is realized.
    bridgeCheckValuesMatchSetValues(node, image: image, isLayerBacked: isLayerBacked)

    // The realized view/layer have the correct values.
    _ = node.layer
    bridgeCheckValuesMatchSetValues(node, image: image, isLayerBacked: isLayerBacked)

    // Change a value on the realized view and ensure it is fetched through the node.
    if isLayerBacked {
        node.layer.isHidden = false
    } else {
        node.view.isHidden = false
    }
    #expect(node.isHidden == false, "After the view is realized, the node should delegate properties to the view.")
}

/// Upstream `checkExternalViewAppliedPropertiesMatch:`.
@MainActor private func bridgeCheckExternalViewAppliedPropertiesMatch(_ node: Node) {
    let view = node.view
    #expect(view.backgroundColor == UIColor.blue, "backgroundColor not propagated to view")
    #expect(view.tintColor == UIColor.orange, "tintColor not propagated to view")
    #expect(view.frame == CGRect(x: 10, y: 20, width: 30, height: 40), "frame not propagated to view")
    #expect(view.autoresizingMask == .flexibleWidth, "autoresizingMask not propagated to view")
    #expect(view.isUserInteractionEnabled == true, "userInteractionEnabled not propagated to view")
}

/// Upstream `checkExternalLayerAppliedPropertiesMatch:`.
@MainActor private func bridgeCheckExternalLayerAppliedPropertiesMatch(_ node: Node) {
    let layer = node.layer
    #expect(layer is CAShapeLayer)
    #expect(layer.backgroundColor.map { UIColor.blue.cgColor == $0 } == true, "backgroundColor not propagated to layer")
    #expect(layer.frame == CGRect(x: 10, y: 20, width: 30, height: 40), "frame not propagated to layer")
}

/// Upstream `checkBackgroundColorOpaqueRelationshipWithViewLoaded:layerBacked:`.
@MainActor private func bridgeCheckBackgroundColorOpaqueRelationship(loaded: Bool, isLayerBacked: Bool) {
    let node = Node()
    node.isLayerBacked = isLayerBacked
    if loaded {
        _ = node.layer // Force load
    }

    // Upstream note: view.isOpaque and layer.isOpaque can differ after setting a background colour,
    // hence the backing-specific checks.
    #expect(node.isOpaque, "Node should start opaque")
    if isLayerBacked {
        #expect(node.layer.isOpaque, "Set background color should not have made this layer not opaque")
    } else {
        #expect(node.view.isOpaque, "Set background color should not have made this view not opaque")
    }

    node.backgroundColor = .clear

    // Kime, like upstream, differs from UIView: a clear background does not clear isOpaque.
    #expect(node.isOpaque, "Set background color should not have made this not opaque")
    if isLayerBacked {
        #expect(node.layer.isOpaque, "Set background color should not have made this layer not opaque")
    } else {
        #expect(node.view.isOpaque, "Set background color should not have made this view not opaque")
    }
}

// MARK: - Tests

@Suite @MainActor struct DisplayNodeBridgeTests {
    // MARK: Creation off the main thread

    // upstream: ASDisplayNodeTests.testViewCreatedOffThreadCanBeRealizedOnThread
    @Test func viewCreatedOffThreadCanBeRealizedOnThread() async {
        let node = await bridgeOffMain { Node() }
        let view: UIView? = node.view
        #expect(view != nil, "Getting node's view on-thread should succeed.")
    }

    // upstream: ASDisplayNodeTests.testNodeCreatedOffThreadWithExistingView
    @Test func nodeCreatedOffThreadWithExistingView() async {
        let view = BridgeTestPlainView()
        let node = await bridgeOffMain { Node(viewProvider: { view }) }

        #expect(!node.isLayerBacked, "Can't be layer backed")
        #expect(node.isSynchronous, "Node with plain view should be synchronous")
        #expect(!node.isLoaded, "Shouldn't have a view yet")
        #expect(node.view === view, "Getting node's view on-thread should succeed.")
    }

    // upstream: ASDisplayNodeTests.testNodeCreatedOffThreadWithLazyView
    @Test func nodeCreatedOffThreadWithLazyView() async {
        let box = BridgeViewBox()
        let node = await bridgeOffMain {
            Node(viewProvider: {
                #expect(Thread.isMainThread, "View block must run on the main queue")
                let view = BridgeTestPlainView()
                box.view = view
                return view
            })
        }

        #expect(box.view == nil, "View block should not be invoked yet")
        _ = node.view
        #expect(box.view != nil, "View block should have been invoked")
        #expect(node.view === box.view, "Getting node's view on-thread should succeed.")
        #expect(node.isSynchronous, "Node with plain view should be synchronous")
    }

    // upstream: ASDisplayNodeTests.testNodeCreatedWithLazyAsyncView
    // Adapted: upstream asserted that loading a view block returning a `_ASDisplayView` throws; in
    // Kime that misuse traps (untestable without exit tests). The synchronous flag is still checked.
    @Test func nodeCreatedWithLazyAsyncView() {
        let node = Node(viewProvider: {
            #expect(Thread.isMainThread, "View block must run on the main queue")
            return NodeView()
        })
        #expect(node.isSynchronous, "Node with externally provided view should be synchronous")
    }

    // MARK: Default and bridged property values

    // upstream: ASDisplayNodeTests.testDefaultPropertyValuesLayer
    @Test func defaultPropertyValuesLayer() {
        bridgeCheckDefaultPropertyValues(isLayerBacked: true)
    }

    // upstream: ASDisplayNodeTests.testDefaultPropertyValuesView
    @Test func defaultPropertyValuesView() {
        bridgeCheckDefaultPropertyValues(isLayerBacked: false)
    }

    // upstream: ASDisplayNodeTests.testSimpleUIViewBridgePropertiesSetOffThreadPropagate
    @Test func simpleUIViewBridgePropertiesSetOffThreadPropagate() async {
        await bridgeCheckSimpleBridgePropertiesSetPropagate(isLayerBacked: false)
    }

    // upstream: ASDisplayNodeTests.testSimpleCALayerBridgePropertiesSetOffThreadPropagate
    @Test func simpleCALayerBridgePropertiesSetOffThreadPropagate() async {
        await bridgeCheckSimpleBridgePropertiesSetPropagate(isLayerBacked: true)
    }

    // upstream: ASDisplayNodeTests.testPropertiesSetOffThreadBeforeLoadingExternalView
    @Test func propertiesSetOffThreadBeforeLoadingExternalView() async {
        let view = BridgeTestPlainView()
        let node = await bridgeOffMain { () -> Node in
            let node = Node(viewProvider: { view })
            node.backgroundColor = .blue
            node.tintColor = .orange
            node.frame = CGRect(x: 10, y: 20, width: 30, height: 40)
            node.autoresizingMask = .flexibleWidth
            node.isUserInteractionEnabled = true
            return node
        }
        bridgeCheckExternalViewAppliedPropertiesMatch(node)
    }

    // upstream: ASDisplayNodeTests.testPropertiesSetOnThreadAfterLoadingExternalView
    @Test func propertiesSetOnThreadAfterLoadingExternalView() {
        let view = BridgeTestPlainView()
        let node = Node(viewProvider: { view })

        // Load the backing view first
        _ = node.view

        node.backgroundColor = .blue
        node.tintColor = .orange
        node.frame = CGRect(x: 10, y: 20, width: 30, height: 40)
        node.autoresizingMask = .flexibleWidth
        node.isUserInteractionEnabled = true

        bridgeCheckExternalViewAppliedPropertiesMatch(node)
    }

    // upstream: ASDisplayNodeTests.testPropertiesSetOffThreadBeforeLoadingExternalLayer
    // (The CAShapeLayer is created inside the layer block: CALayer is not Sendable.)
    @Test func propertiesSetOffThreadBeforeLoadingExternalLayer() async {
        let node = await bridgeOffMain { () -> Node in
            let node = Node(layerProvider: { CAShapeLayer() })
            node.backgroundColor = .blue
            node.frame = CGRect(x: 10, y: 20, width: 30, height: 40)
            return node
        }
        bridgeCheckExternalLayerAppliedPropertiesMatch(node)
    }

    // upstream: ASDisplayNodeTests.testPropertiesSetOnThreadAfterLoadingExternalLayer
    @Test func propertiesSetOnThreadAfterLoadingExternalLayer() {
        let node = Node(layerProvider: { CAShapeLayer() })

        // Load the backing layer first
        _ = node.layer

        node.backgroundColor = .blue
        node.frame = CGRect(x: 10, y: 20, width: 30, height: 40)

        bridgeCheckExternalLayerAppliedPropertiesMatch(node)
    }

    // MARK: Frame, bounds, position

    // upstream: ASDisplayNodeTests.testDeriveFrameFromBoundsPositionAnchorPoint
    @Test func deriveFrameFromBoundsPositionAnchorPoint() async {
        let plainView = UIView(frame: .zero)
        plainView.layer.anchorPoint = CGPoint(x: 0.25, y: 0.75)
        plainView.layer.position = CGPoint(x: 10, y: 20)
        plainView.layer.bounds = CGRect(x: 0, y: 0, width: 60, height: 80)

        let node = await bridgeOffMain { () -> Node in
            let node = Node()
            node.anchorPoint = CGPoint(x: 0.25, y: 0.75)
            node.bounds = CGRect(x: 0, y: 0, width: 60, height: 80)
            node.position = CGPoint(x: 10, y: 20)
            return node
        }

        #expect(node.frame == plainView.frame, "Node frame should match UIView frame before realization.")
        #expect(node.view.frame == plainView.frame, "Realized view frame should match UIView frame.")
    }

    // upstream: ASDisplayNodeTests.testSetFrameSetsBoundsPosition
    @Test func setFrameSetsBoundsPosition() async {
        let plainView = UIView(frame: .zero)
        plainView.layer.anchorPoint = CGPoint(x: 0.25, y: 0.75)
        plainView.layer.frame = CGRect(x: 10, y: 20, width: 60, height: 80)

        let node = await bridgeOffMain { () -> Node in
            let node = Node()
            node.anchorPoint = CGPoint(x: 0.25, y: 0.75)
            node.frame = CGRect(x: 10, y: 20, width: 60, height: 80)
            return node
        }

        #expect(
            node.position == plainView.layer.position,
            "Node position should match UIView position before realization."
        )
        #expect(node.bounds == plainView.layer.bounds, "Node bounds should match UIView bounds before realization.")
        #expect(
            node.view.layer.position == plainView.layer.position,
            "Realized view position should match UIView position."
        )
        #expect(node.view.layer.bounds == plainView.layer.bounds, "Realized view bounds should match UIView bounds.")
    }

    // MARK: Point conversion

    // upstream: ASDisplayNodeTests.testDisplayNodePointConversionWithFrames
    @Test func displayNodePointConversionWithFrames() {
        func makePair(outerFrame: CGRect) -> (Node, Node) {
            let node = Node()
            let innerNode = Node()
            node.add(subnode: innerNode)
            node.frame = outerFrame
            innerNode.frame = CGRect(x: 10, y: 10, width: 20, height: 20)
            return (node, innerNode)
        }

        // Convert point *FROM* outer node's coordinate space to inner node's coordinate space
        var (node, innerNode) = makePair(outerFrame: CGRect(x: 100, y: 100, width: 100, height: 100))
        #expect(bridgeConvert(CGPoint(x: 105, y: 105), from: node, selfNode: innerNode) == CGPoint(x: 95, y: 95))

        // Convert point *FROM* inner node's coordinate space to outer node's coordinate space
        (node, innerNode) = makePair(outerFrame: CGRect(x: 100, y: 100, width: 100, height: 100))
        #expect(bridgeConvert(CGPoint(x: 5, y: 5), from: innerNode, selfNode: node) == CGPoint(x: 15, y: 15))

        // Convert point in inner node's coordinate space *TO* outer node's coordinate space
        (node, innerNode) = makePair(outerFrame: CGRect(x: 100, y: 100, width: 100, height: 100))
        #expect(bridgeConvert(CGPoint(x: 95, y: 95), to: node, selfNode: innerNode) == CGPoint(x: 105, y: 105))

        // Convert point in outer node's coordinate space *TO* inner node's coordinate space
        (node, innerNode) = makePair(outerFrame: CGRect(x: 0, y: 0, width: 100, height: 100))
        #expect(bridgeConvert(CGPoint(x: 5, y: 5), to: innerNode, selfNode: node) == CGPoint(x: -5, y: -5))
    }

    // upstream: ASDisplayNodeTests.testDisplayNodePointConversionWithNonZeroBounds
    @Test func displayNodePointConversionWithNonZeroBounds() {
        func makePair(outerBounds: CGRect, innerBounds: CGRect) -> (Node, Node) {
            let node = Node()
            let innerNode = Node()
            node.add(subnode: innerNode)
            node.anchorPoint = .zero
            innerNode.anchorPoint = .zero
            node.bounds = outerBounds
            innerNode.position = CGPoint(x: 23, y: 23)
            innerNode.bounds = innerBounds
            return (node, innerNode)
        }

        // Convert point *FROM* outer node's coordinate space to inner node's coordinate space
        var (node, innerNode) = makePair(
            outerBounds: CGRect(x: 20, y: 20, width: 100, height: 100),
            innerBounds: CGRect(x: 17, y: 17, width: 20, height: 20)
        )
        #expect(bridgeConvert(CGPoint(x: 42, y: 42), from: node, selfNode: innerNode) == CGPoint(x: 36, y: 36))

        // Convert point *FROM* inner node's coordinate space to outer node's coordinate space
        (node, innerNode) = makePair(
            outerBounds: CGRect(x: -1000, y: -1000, width: 1337, height: 1337),
            innerBounds: CGRect(x: 17, y: 17, width: 200, height: 200)
        )
        #expect(bridgeConvert(CGPoint(x: 5, y: 5), from: innerNode, selfNode: node) == CGPoint(x: 11, y: 11))

        // Convert point in inner node's coordinate space *TO* outer node's coordinate space
        (node, innerNode) = makePair(
            outerBounds: CGRect(x: 20, y: 20, width: 100, height: 100),
            innerBounds: CGRect(x: 17, y: 17, width: 20, height: 20)
        )
        #expect(bridgeConvert(CGPoint(x: 36, y: 36), to: node, selfNode: innerNode) == CGPoint(x: 42, y: 42))

        // Convert point in outer node's coordinate space *TO* inner node's coordinate space
        (node, innerNode) = makePair(
            outerBounds: CGRect(x: -1000, y: -1000, width: 1337, height: 1337),
            innerBounds: CGRect(x: 17, y: 17, width: 200, height: 200)
        )
        #expect(bridgeConvert(CGPoint(x: 11, y: 11), to: innerNode, selfNode: node) == CGPoint(x: 5, y: 5))
    }

    // upstream: ASDisplayNodeTests.testDisplayNodePointConversionWithNonZeroAnchorPoint
    @Test func displayNodePointConversionWithNonZeroAnchorPoint() {
        func makePair(
            outerBounds: CGRect,
            innerAnchorPoint: CGPoint,
            innerBounds: CGRect
        ) -> (Node, Node) {
            let node = Node()
            let innerNode = Node()
            node.add(subnode: innerNode)
            node.bounds = outerBounds
            innerNode.anchorPoint = innerAnchorPoint
            innerNode.position = CGPoint(x: 23, y: 23)
            innerNode.bounds = innerBounds
            return (node, innerNode)
        }

        // Convert point *FROM* outer node's coordinate space to inner node's coordinate space
        var (node, innerNode) = makePair(
            outerBounds: CGRect(x: 20, y: 20, width: 100, height: 100),
            innerAnchorPoint: CGPoint(x: 0.75, y: 1),
            innerBounds: CGRect(x: 17, y: 17, width: 20, height: 20)
        )
        #expect(bridgePointsEqual(
            bridgeConvert(CGPoint(x: 42, y: 42), from: node, selfNode: innerNode),
            CGPoint(x: 51, y: 56)
        ))

        // Convert point *FROM* inner node's coordinate space to outer node's coordinate space
        (node, innerNode) = makePair(
            outerBounds: CGRect(x: -1000, y: -1000, width: 1337, height: 1337),
            innerAnchorPoint: CGPoint(x: 0.3, y: 0.3),
            innerBounds: CGRect(x: 17, y: 17, width: 200, height: 200)
        )
        #expect(bridgePointsEqual(
            bridgeConvert(CGPoint(x: 55, y: 55), from: innerNode, selfNode: node),
            CGPoint(x: 1, y: 1)
        ))

        // Convert point in inner node's coordinate space *TO* outer node's coordinate space
        (node, innerNode) = makePair(
            outerBounds: CGRect(x: 20, y: 20, width: 100, height: 100),
            innerAnchorPoint: CGPoint(x: 0.75, y: 1),
            innerBounds: CGRect(x: 17, y: 17, width: 20, height: 20)
        )
        #expect(bridgePointsEqual(
            bridgeConvert(CGPoint(x: 51, y: 56), to: node, selfNode: innerNode),
            CGPoint(x: 42, y: 42)
        ))

        // Convert point in outer node's coordinate space *TO* inner node's coordinate space
        (node, innerNode) = makePair(
            outerBounds: CGRect(x: -1000, y: -1000, width: 1337, height: 1337),
            innerAnchorPoint: CGPoint(x: 0.3, y: 0.3),
            innerBounds: CGRect(x: 17, y: 17, width: 200, height: 200)
        )
        #expect(bridgePointsEqual(
            bridgeConvert(CGPoint(x: 1, y: 1), to: innerNode, selfNode: node),
            CGPoint(x: 55, y: 55)
        ))
    }

    // upstream: ASDisplayNodeTests.testDisplayNodePointConversionAgainstSelf
    @Test func displayNodePointConversionAgainstSelf() {
        var innerNode = Node()
        innerNode.frame = CGRect(x: 10, y: 10, width: 20, height: 20)
        var originalPoint = CGPoint(x: 105, y: 105)
        #expect(bridgePointsEqual(bridgeConvert(originalPoint, from: innerNode, selfNode: innerNode), originalPoint))

        innerNode = Node()
        innerNode.position = CGPoint(x: 23, y: 23)
        innerNode.bounds = CGRect(x: 17, y: 17, width: 20, height: 20)
        originalPoint = CGPoint(x: 42, y: 42)
        #expect(bridgeConvert(originalPoint, from: innerNode, selfNode: innerNode) == originalPoint)

        innerNode = Node()
        innerNode.anchorPoint = CGPoint(x: 0.3, y: 0.3)
        innerNode.position = CGPoint(x: 23, y: 23)
        innerNode.bounds = CGRect(x: 17, y: 17, width: 200, height: 200)
        originalPoint = CGPoint(x: 55, y: 55)
        #expect(bridgeConvert(originalPoint, from: innerNode, selfNode: innerNode) == originalPoint)

        innerNode = Node()
        innerNode.frame = CGRect(x: 10, y: 10, width: 20, height: 20)
        originalPoint = CGPoint(x: 95, y: 95)
        #expect(bridgeConvert(originalPoint, to: innerNode, selfNode: innerNode) == originalPoint)

        innerNode = Node()
        innerNode.position = CGPoint(x: 23, y: 23)
        innerNode.bounds = CGRect(x: 17, y: 17, width: 20, height: 20)
        originalPoint = CGPoint(x: 36, y: 36)
        #expect(bridgeConvert(originalPoint, to: innerNode, selfNode: innerNode) == originalPoint)

        innerNode = Node()
        innerNode.anchorPoint = CGPoint(x: 0.75, y: 1)
        innerNode.position = CGPoint(x: 23, y: 23)
        innerNode.bounds = CGRect(x: 17, y: 17, width: 20, height: 20)
        originalPoint = CGPoint(x: 51, y: 56)
        #expect(bridgeConvert(originalPoint, to: innerNode, selfNode: innerNode) == originalPoint)
    }

    // upstream: ASDisplayNodeTests.testDisplayNodePointConversionFailureFromDisjointHierarchies
    // Adapted: the XCTAssertThrows halves (conversion between nodes without a common ancestor)
    // trap in Kime and are untestable without exit tests; the same-hierarchy halves (XCTAssertNoThrow)
    // are kept.
    @Test func displayNodePointConversionFailureFromDisjointHierarchies() {
        let node = Node()
        let childNode = Node()
        node.add(subnode: childNode)

        _ = bridgeConvert(.zero, from: node, selfNode: childNode)
        _ = bridgeConvert(.zero, from: childNode, selfNode: node)
        _ = bridgeConvert(.zero, to: node, selfNode: childNode)
        _ = bridgeConvert(.zero, to: childNode, selfNode: node)
    }

    // upstream: ASDisplayNodeTests.testDisplayNodePointConversionOnDeepHierarchies
    @Test func displayNodePointConversionOnDeepHierarchies() {
        let node = Node()

        // 7 deep (six below root); each one positioned at position = (1, 1)
        bridgeAddTonsOfSubnodes(node, fanout: 2, depth: 6) { createdNode in
            createdNode.position = CGPoint(x: 1, y: 1)
        }

        let deepSubnode = bridgeDeepSubnode(node, indices: [1, 1, 1, 1, 1, 1])
        let convertedPoint = deepSubnode.convert(point: CGPoint(x: 55, y: 55), target: node)
        #expect(convertedPoint == CGPoint(x: 61, y: 61))
    }

    // upstream: ASDisplayNodeTests.testThatConvertPointGoesToWindowWhenPassedNil
    @Test func convertPointGoesToWindowWhenPassedNil() {
        let window = bridgeWindow(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        let node = Node()
        node.frame = CGRect(x: 10, y: 10, width: 10, height: 10)
        window.add(subnode: node)
        #expect(node.convert(point: node.bounds.origin, target: nil) == CGPoint(x: 10, y: 10))
    }

    // upstream: ASDisplayNodeTests.testThatConvertPointGoesToWindowWhenPassedNil_layerBacked
    @Test func convertPointGoesToWindowWhenPassedNilLayerBacked() {
        let window = bridgeWindow(frame: CGRect(x: 0, y: 0, width: 20, height: 20))
        let node = Node()
        node.isLayerBacked = true
        node.frame = CGRect(x: 10, y: 10, width: 10, height: 10)
        window.add(subnode: node)
        #expect(node.convert(point: node.bounds.origin, target: nil) == CGPoint(x: 10, y: 10))
    }

    // MARK: Background colour and opacity

    // upstream: ASDisplayNodeTests.testBackgroundColorOpaqueRelationshipView
    @Test func backgroundColorOpaqueRelationshipView() {
        bridgeCheckBackgroundColorOpaqueRelationship(loaded: true, isLayerBacked: false)
    }

    // upstream: ASDisplayNodeTests.testBackgroundColorOpaqueRelationshipLayer
    @Test func backgroundColorOpaqueRelationshipLayer() {
        bridgeCheckBackgroundColorOpaqueRelationship(loaded: true, isLayerBacked: true)
    }

    // upstream: ASDisplayNodeTests.testBackgroundColorOpaqueRelationshipNoView
    @Test func backgroundColorOpaqueRelationshipNoView() {
        bridgeCheckBackgroundColorOpaqueRelationship(loaded: false, isLayerBacked: false)
    }

    // upstream: ASDisplayNodeTests.testBackgroundColorOpaqueRelationshipNoLayer
    @Test func backgroundColorOpaqueRelationshipNoLayer() {
        bridgeCheckBackgroundColorOpaqueRelationship(loaded: false, isLayerBacked: true)
    }

    // MARK: View and layer classes

    // upstream: ASDisplayNodeTests.testInitWithViewClass
    @Test func initWithViewClass() {
        let scrollNode = Node(viewClass: UIScrollView.self)

        #expect(!scrollNode.isLayerBacked, "Can't be layer backed")
        #expect(!scrollNode.isLoaded, "Shouldn't have a view yet")

        scrollNode.frame = CGRect(x: 12, y: 52, width: 100, height: 53)
        scrollNode.alpha = 0.5

        #expect(scrollNode.view is UIScrollView, "scrollview should load as expected")
        #expect(
            scrollNode.frame == CGRect(x: 12, y: 52, width: 100, height: 53),
            "Should have set the frame on the scroll node"
        )
        #expect(scrollNode.alpha == 0.5, "Alpha not working")
    }

    // upstream: ASDisplayNodeTests.testInitWithLayerClass
    @Test func initWithLayerClass() {
        let transformNode = Node(layerClass: CATransformLayer.self)

        #expect(transformNode.isLayerBacked, "Created with layer class => should be layer-backed by default")
        #expect(!transformNode.isLoaded, "Shouldn't have a view yet")

        transformNode.frame = CGRect(x: 12, y: 52, width: 100, height: 53)
        transformNode.alpha = 0.5

        #expect(transformNode.layer is CATransformLayer, "transform layer should load as expected")
        #expect(
            transformNode.frame == CGRect(x: 12, y: 52, width: 100, height: 53),
            "Should have set the frame on the transform node"
        )
        #expect(transformNode.alpha == 0.5, "Alpha not working")
    }

    // upstream: ASDisplayNodeTests.testBounds
    @Test func bounds() {
        let node = Node()
        node.bounds = CGRect(x: 1, y: 2, width: 3, height: 4)
        node.frame = CGRect(x: 5, y: 6, width: 7, height: 8)

        #expect(node.bounds.origin.x == 1, "Wrong bounds.origin.x")
        #expect(node.bounds.origin.y == 2, "Wrong bounds.origin.y")
        #expect(node.bounds.size.width == 7, "Wrong bounds.size.width")
        #expect(node.bounds.size.height == 8, "Wrong bounds.size.height")
    }

    // upstream: ASDisplayNodeTests.testScreenScale
    // Adapted: `ASScreenScale()` is KimeCore's `ScreenScale.current`; compared with the scale of a
    // window's screen instead of the deprecated `UIScreen.main`.
    @Test func screenScale() {
        let window = bridgeWindow(frame: .zero)
        #expect(ScreenScale.current == window.screen.scale)
    }

    // upstream: ASDisplayNodeTests.testThatIfViewClassIsOverwrittenItsSynchronous
    @Test func viewClassOverrideMakesNodeSynchronous() {
        let node = BridgeSynchronousViaViewClassNode()
        #expect(
            node.isSynchronous,
            "Node should be synchronous if viewClass is overwritten and not a subclass of NodeView"
        )
    }

    // upstream: ASDisplayNodeTests.testThatIfLayerClassIsOverwrittenItsSynchronous
    @Test func layerClassOverrideMakesNodeSynchronous() {
        let node = BridgeSynchronousViaLayerClassNode()
        #expect(
            node.isSynchronous,
            "Node should be synchronous if layerClass is overwritten and not a subclass of NodeLayer"
        )
    }

    // MARK: Safe area

    // upstream: ASDisplayNodeTests.testThatSubnodeSafeAreaInsetsAreCalculatedCorrectly
    // Adapted: ASTestViewController (ASDKViewController) becomes a plain view controller whose view
    // is the node's view (see BridgeTestViewController).
    @Test func subnodeSafeAreaInsetsAreCalculatedCorrectly() {
        let rootNode = Node()
        let subnode = Node()

        rootNode.managesSubnodes = true
        rootNode.layoutProvider = { _, _ in
            InsetLayout(insets: LayoutInsets(top: 1, left: 2, bottom: 3, right: 4), child: subnode)
        }

        let viewController = BridgeTestViewController(node: rootNode)
        viewController.additionalSafeAreaInsets = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)

        // Safe area insets are not calculated for views that are not on screen.
        let window = bridgeWindow()
        window.rootViewController = viewController
        window.isHidden = false

        viewController.view.setNeedsLayout()
        viewController.view.layoutIfNeeded()

        let windowSafeArea = window.safeAreaInsets
        let expectedRootNodeSafeArea = bridgeConcat(
            UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10),
            windowSafeArea
        )
        let expectedSubnodeSafeArea = bridgeConcat(UIEdgeInsets(top: 9, left: 8, bottom: 7, right: 6), windowSafeArea)

        #expect(rootNode.safeAreaInsets == expectedRootNodeSafeArea, "window.safeAreaInsets \(windowSafeArea)")
        #expect(subnode.safeAreaInsets == expectedSubnodeSafeArea, "window.safeAreaInsets \(windowSafeArea)")

        window.isHidden = true
    }
}
