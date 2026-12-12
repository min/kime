@testable import KimeDisplay
import KimeTestSupport
import KimeUITestSupport
import QuartzCore
import Synchronization
import Testing
import UIKit

// Upstream: Tests/ASDisplayNodeTests.mm (rendering, rasterization, placeholders, corner rounding).
//
// Group: D (display). Upstream's `ASTestDisplayNode` parts these tests use are rebuilt as
// `DisplayGroupTestNode`; its `setInterfaceState:` override that drained the CATransaction queue
// becomes explicit `waitForCATransactionQueue()` calls. ASImageNode (KimeNodes) becomes
// `DisplayGroupImageNode`.

/// Upstream `ASTestDisplayNode` (display and preload bookkeeping).
private final class DisplayGroupTestNode: Node {
    var didDisplayCount = 0
    var displayWillStartCount = 0
    var hasPreloaded = false

    /// Upstream `+displayWithParameters:isCancelled:` returning nil.
    override class var displayFunction: DisplayFunction? {
        .image { _, _ in nil }
    }

    override func didEnterPreload() {
        super.didEnterPreload()
        hasPreloaded = true
    }

    override func displayDidFinish() {
        super.displayDidFinish()
        didDisplayCount += 1
    }

    override func displayWillStart(asynchronously: Bool) {
        super.displayWillStart(asynchronously: asynchronously)
        displayWillStartCount += 1
    }
}

/// A plain node whose `layerAction(forKey:)` calls are recorded (upstream `OCMPartialMock(node)`).
private final class DisplayGroupActionRecordingNode: Node {
    var layerActionKeys: [String] = []

    override func layerAction(event: String) -> (any CAAction)? {
        layerActionKeys.append(event)
        return super.layerAction(event: event)
    }
}

/// A stand-in for ASImageNode: displays its image, or nothing when its bounds are empty (as
/// ASImageNode's `+displayWithParameters:` did).
private final class DisplayGroupImageNode: Node {
    struct Parameters: Sendable {
        let image: UIImage?
        let bounds: CGRect
    }

    nonisolated private let imageStorage = Mutex<UIImage?>(nil)

    nonisolated var image: UIImage? {
        get { imageStorage.withLock { $0 } }
        set { imageStorage.withLock { $0 = newValue } }
    }

    override class var displayFunction: DisplayFunction? {
        .image { parameters, _ in
            guard let parameters = parameters as? Parameters, !parameters.bounds.isEmpty else { return nil }
            return parameters.image
        }
    }

    override func drawParameters() -> (any Sendable)? {
        Parameters(image: image, bounds: bounds)
    }
}

/// Upstream's `UIScreen.mainScreen.bounds` (deprecated) becomes a fixed phone-sized frame; windows
/// come from KimeUITestSupport's `makeTestWindow(frame:)`.
@MainActor private func displayGroupWindow(frame: CGRect = CGRect(x: 0, y: 0, width: 320, height: 568)) -> UIWindow {
    makeTestWindow(frame: frame)
}

@Suite @MainActor struct DisplayNodeDisplayGroupTests {
    // upstream: ASDisplayNodeTests.testThatNodeGetsRenderedIfItGoesFromZeroSizeToRealSizeButOnlyOnce
    @Test func nodeGetsRenderedIfItGoesFromZeroSizeToRealSizeButOnlyOnce() throws {
        let image = try #require(UIImage(contentsOfFile: Fixtures.resource("logo-square.png").path))
        let node = DisplayGroupImageNode()
        node.image = image

        // When rendered at zero-size, we get no contents
        #expect(node.bounds.size == .zero)
        node.ensureDisplay(synchronously: true)
        #expect(node.contents == nil)

        // When size becomes positive, we got some new contents
        node.bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        node.ensureDisplay(synchronously: true)
        let contentsAfterRedisplay = try #require(node.contents)

        // When size changes again, we do not get new contents
        node.bounds = CGRect(x: 0, y: 0, width: 1000, height: 1000)
        node.ensureDisplay(synchronously: true)
        let keptContents = (contentsAfterRedisplay as AnyObject) === (node.contents as AnyObject)
        #expect(keptContents)
    }

    // upstream: ASDisplayNodeTests.testThatRasterizedNodesGetInterfaceStateUpdatesWhenContainerEntersHierarchy
    // Underlying issue for: https://github.com/facebook/AsyncDisplayKit/issues/2205
    @Test func rasterizedNodesGetInterfaceStateUpdatesWhenContainerEntersHierarchy() {
        let supernode = DisplayGroupTestNode()
        supernode.enableSubtreeRasterization()
        let subnode = DisplayGroupTestNode()
        supernode.debugName = "supernode"
        subnode.debugName = "subnode"
        let window = displayGroupWindow()
        supernode.add(subnode: subnode)
        window.add(subnode: supernode)
        window.makeKeyAndVisible()
        waitForCATransactionQueue()
        #expect(subnode.hierarchyState.contains(.rasterized))
        #expect(subnode.isVisible)
        supernode.view.removeFromSuperview()
        waitForCATransactionQueue()
        #expect(subnode.hierarchyState.contains(.rasterized))
        #expect(!subnode.isVisible)
    }

    // upstream: ASDisplayNodeTests.testThatRasterizedNodesGetInterfaceStateUpdatesWhenAddedToContainerThatIsInHierarchy
    // Underlying issue for: https://github.com/facebook/AsyncDisplayKit/issues/2205
    @Test func rasterizedNodesGetInterfaceStateUpdatesWhenAddedToContainerThatIsInHierarchy() {
        let supernode = DisplayGroupTestNode()
        supernode.enableSubtreeRasterization()
        let subnode = DisplayGroupTestNode()
        supernode.debugName = "supernode"
        subnode.debugName = "subnode"

        let window = displayGroupWindow()
        window.add(subnode: supernode)
        window.makeKeyAndVisible()
        supernode.add(subnode: subnode)
        waitForCATransactionQueue()
        #expect(subnode.hierarchyState.contains(.rasterized))
        #expect(subnode.isVisible)
        subnode.removeFromSupernode()
        waitForCATransactionQueue()
        #expect(!subnode.hierarchyState.contains(.rasterized))
        #expect(!subnode.isVisible)
    }

    // upstream: ASDisplayNodeTests.testThatRasterizingWrapperNodesIsNotAllowed
    // Dropped: upstream asserted that adding a view-block node to a rasterized supernode throws; the
    // Swift implementation traps (assertion), untestable without exit tests on iOS.

    // upstream: ASDisplayNodeTests.testThatSubnodesGetDisplayUpdatesIfRasterized
    @Test func subnodesGetDisplayUpdatesIfRasterized() {
        let supernode = DisplayGroupTestNode()
        supernode.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        supernode.enableSubtreeRasterization()

        let subnode = DisplayGroupTestNode()
        let subSubnode = DisplayGroupTestNode()

        supernode.debugName = "supernode"
        subnode.debugName = "subnode"
        let window = displayGroupWindow()
        subnode.add(subnode: subSubnode)
        supernode.add(subnode: subnode)
        window.add(subnode: supernode)
        window.makeKeyAndVisible()

        #expect(runRunLoop(until: { subnode.didDisplayCount == 1 }))
        #expect(runRunLoop(until: { subSubnode.didDisplayCount == 1 }))
        #expect(runRunLoop(until: { subnode.displayWillStartCount == 1 }))
        #expect(runRunLoop(until: { subSubnode.displayWillStartCount == 1 }))
    }

    // upstream: ASDisplayNodeTests.testThatSubnodeGetsInterfaceStateSetIfRasterized
    @Test func subnodeGetsInterfaceStateSetIfRasterized() {
        let node = DisplayGroupTestNode()
        node.debugName = "Node"
        node.enableSubtreeRasterization()

        let subnode = DisplayGroupTestNode()
        subnode.debugName = "Subnode"
        node.add(subnode: subnode)

        _ = node.view // Node needs to be loaded

        node.enterInterfaceState(.preload)
        waitForCATransactionQueue()

        #expect(node.interfaceState.contains(.preload))
        #expect(subnode.interfaceState.contains(.preload))
        #expect(node.hasPreloaded)
        #expect(subnode.hasPreloaded)
    }

    // upstream: ASDisplayNodeTests.testCornerRoundingTypeClippingRoundedCornersIsUsingASDisplayNodeCornerLayerDelegate
    @Test func clippingCornerLayersUseCornerLayerDelegate() {
        let node = DisplayGroupTestNode()
        node.cornerRoundingType = .clipping
        node.cornerRadius = 10
        let layers = node.clipCornerLayers
        #expect(layers.count == 4)
        for cornerLayer in layers {
            #expect(cornerLayer?.delegate is CornerLayerDelegate)
        }
    }

    // upstream: ASDisplayNodeTests.testLayerActionForKeyIsCalled
    @Test func layerActionForKeyIsCalled() {
        let window = displayGroupWindow(frame: .zero)
        window.makeKeyAndVisible()
        let node = DisplayGroupActionRecordingNode()

        window.layer.addSublayer(node.layer)
        #expect(node.layerActionKeys.contains(kCAOnOrderIn))
        node.layer.position = CGPoint(x: 10, y: 10)
        #expect(node.layerActionKeys.contains("position"))
    }

    // upstream: ASDisplayNodeTests.testPlaceholder
    @Test func placeholder() {
        let window = displayGroupWindow(frame: CGRect(x: 0, y: 0, width: 50, height: 50))
        let node = DisplayGroupTestNode()
        node.placeholderEnabled = true
        node.frame = window.bounds
        window.add(subnode: node)
        window.makeKeyAndVisible()

        let layer = node.layer
        let hasPlaceholderLayer = (layer.sublayers ?? []).contains { $0.zPosition == 9999 }
        #expect(hasPlaceholderLayer)
    }
}
