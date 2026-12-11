import Foundation
@testable import KimeDisplay
import KimeUITestSupport
import Testing
import UIKit

// Group: Kernel. New tests for `PendingState`, `BridgedKey`, `BridgedPropertyTable` and
// `PendingStateController` (upstream `_ASPendingState` / `ASPendingStateController`, which had no
// dedicated upstream tests beyond ASBridgedPropertiesTests).

/// A layer that records the order in which geometry setters are called.
private final class PendingStateRecordingLayer: CALayer {
    var setterCalls: [String] = []

    override var anchorPoint: CGPoint {
        didSet { setterCalls.append("anchorPoint") }
    }

    override var bounds: CGRect {
        didSet { setterCalls.append("bounds") }
    }

    override var position: CGPoint {
        didSet { setterCalls.append("position") }
    }
}

/// A plain view that counts `setNeedsLayout` / `setNeedsDisplay`.
private final class PendingStateCountingView: UIView {
    private(set) var setNeedsLayoutCount = 0
    private(set) var setNeedsDisplayCount = 0

    override func setNeedsLayout() {
        setNeedsLayoutCount += 1
        super.setNeedsLayout()
    }

    override func setNeedsDisplay() {
        setNeedsDisplayCount += 1
        super.setNeedsDisplay()
    }
}

/// Suspends until a block enqueued on the main queue now has run (one main turn). It does not spin
/// the run loop: a `@MainActor` test body runs as a main-queue job, and a run loop spun inside a
/// main-queue job never drains that queue (see BridgedPropertiesTests).
@MainActor private func pendingStateRunNextMainTurn() async {
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        DispatchQueue.main.async { continuation.resume() }
    }
}

@Suite struct PendingStateTests {
    // MARK: Flush ordering

    // new: Property declaration order puts anchorPoint and bounds before position, and frame last
    @Test func propertyOrderMatchesUpstreamApplicationOrder() throws {
        let order = PendingState.Property.allCases
        let anchorPoint = try #require(order.firstIndex(of: .anchorPoint))
        let bounds = try #require(order.firstIndex(of: .bounds))
        let position = try #require(order.firstIndex(of: .position))
        #expect(anchorPoint < position)
        #expect(bounds < position)
        #expect(order.last == .frame)
    }

    // new: properties recorded before load are applied in Property order, whatever order they were set in
    @Test @MainActor func recordedPropertiesAreAppliedInPropertyOrder() {
        var state = PendingState()
        state[.position] = CGPoint(x: 10, y: 20)
        state[.bounds] = CGRect(x: 0, y: 0, width: 60, height: 80)
        state[.anchorPoint] = CGPoint(x: 0.25, y: 0.75)

        let layer = PendingStateRecordingLayer()
        layer.setterCalls.removeAll()
        state.apply(to: layer)

        #expect(layer.setterCalls == ["anchorPoint", "bounds", "position"])

        // Same geometry as setting the properties on a plain layer in upstream's order.
        let reference = CALayer()
        reference.anchorPoint = CGPoint(x: 0.25, y: 0.75)
        reference.bounds = CGRect(x: 0, y: 0, width: 60, height: 80)
        reference.position = CGPoint(x: 10, y: 20)
        #expect(layer.frame == reference.frame)
    }

    // new: frame is applied last, so with special handling it wins over bounds and position
    @Test @MainActor func frameIsAppliedLastWithSpecialPropertiesHandling() {
        var state = PendingState()
        state[.frame] = CGRect(x: 10, y: 20, width: 30, height: 40)
        state[.bounds] = CGRect(x: 0, y: 0, width: 5, height: 5)
        state[.position] = CGPoint(x: 1, y: 1)

        let view = UIView()
        state.apply(to: view, specialPropertiesHandling: true)

        #expect(view.frame == CGRect(x: 10, y: 20, width: 30, height: 40))
    }

    // new: without special handling, frame is decomposed into bounds and position on the layer
    @Test @MainActor func frameIsDecomposedWithoutSpecialPropertiesHandling() {
        var state = PendingState()
        state[.anchorPoint] = CGPoint(x: 0.25, y: 0.75)
        state[.frame] = CGRect(x: 10, y: 20, width: 60, height: 80)

        let view = UIView()
        state.apply(to: view, specialPropertiesHandling: false)

        let reference = UIView()
        reference.layer.anchorPoint = CGPoint(x: 0.25, y: 0.75)
        reference.layer.frame = CGRect(x: 10, y: 20, width: 60, height: 80)
        #expect(view.layer.bounds == reference.layer.bounds)
        #expect(view.layer.position == reference.layer.position)
    }

    // new: off-main writes after load are flushed on the next main run-loop turn; last write wins
    @Test @MainActor func offMainWritesAfterLoadAreFlushedOnNextMainTurnLastWriteWins() async {
        let node = Node()
        _ = node.view
        // Values exactly representable as Float: UIView stores alpha as Float.
        runOnBackgroundThread {
            node.alpha = 0.25
            node.shadowRadius = 9
            node.alpha = 0.75
        }
        #expect(node.alpha == 1)
        #expect(node.shadowRadius == 3)
        await pendingStateRunNextMainTurn()
        #expect(node.alpha == 0.75)
        #expect(node.view.alpha == 0.75)
        #expect(node.shadowRadius == 9)
        #expect(!node.withLock { node.storage._pendingViewState.hasChanges })
    }

    // new: PendingStateController.flush() applies registered nodes' changes immediately
    @Test @MainActor func flushAppliesImmediately() {
        let node = Node()
        node.isLayerBacked = true
        _ = node.layer
        runOnBackgroundThread {
            node.zPosition = 4
        }
        #expect(node.layer.zPosition == 0)
        PendingStateController.shared.flush()
        #expect(node.layer.zPosition == 4)
        #expect(!node.withLock { node.storage._pendingViewState.hasChanges })
    }

    // new: setNeedsDisplay / setNeedsLayout recorded several times while pending are applied once
    @Test @MainActor func displayAndLayoutRequestsRecordedWhilePendingAreAppliedOnce() throws {
        let node = Node(viewClass: PendingStateCountingView.self)
        let view = try #require(node.view as? PendingStateCountingView)
        let initialLayoutCount = view.setNeedsLayoutCount
        let initialDisplayCount = view.setNeedsDisplayCount

        runOnBackgroundThread {
            node.setNeedsLayout()
            node.setNeedsDisplay()
            node.setNeedsLayout()
            node.setNeedsDisplay()
        }
        #expect(view.setNeedsLayoutCount == initialLayoutCount)
        #expect(view.setNeedsDisplayCount == initialDisplayCount)

        PendingStateController.shared.flush()
        #expect(view.setNeedsLayoutCount == initialLayoutCount + 1)
        #expect(view.setNeedsDisplayCount == initialDisplayCount + 1)
    }

    // new: needsDisplay / needsLayout flags of a PendingState are applied once to a view
    @Test @MainActor func pendingStateRequestFlagsApplyOnce() {
        var state = PendingState()
        state.needsDisplay = true
        state.needsLayout = true
        #expect(state.hasChanges)

        let view = PendingStateCountingView()
        let initialLayoutCount = view.setNeedsLayoutCount
        let initialDisplayCount = view.setNeedsDisplayCount
        state.apply(to: view, specialPropertiesHandling: true)

        #expect(view.setNeedsLayoutCount == initialLayoutCount + 1)
        #expect(view.setNeedsDisplayCount == initialDisplayCount + 1)
    }

    // new: hasChanges / clearChanges / isSet bookkeeping
    @Test func hasChangesAndClearChanges() {
        var state = PendingState()
        #expect(!state.hasChanges)
        #expect(!state.isSet(.alpha))

        state[.alpha] = 0.5
        #expect(state.hasChanges)
        #expect(state.isSet(.alpha))
        #expect(state[.alpha] == 0.5)

        state.clearChanges()
        #expect(!state.hasChanges)
        #expect(!state.isSet(.alpha))
        #expect(state[.alpha] == 1)

        state.needsLayout = true
        #expect(state.hasChanges)
        state.clearChanges()
        #expect(!state.needsLayout)
        #expect(!state.hasChanges)
    }

    // MARK: Layer-backed applicability

    // new: targets of view-only, viewOrLayer and layer properties
    @Test func propertyTargets() {
        #expect(PendingState.Property.isUserInteractionEnabled.target == .viewOnly)
        #expect(PendingState.Property.autoresizingMask.target == .viewOnly)
        #expect(PendingState.Property.tintColor.target == .viewOnly)
        #expect(PendingState.Property.accessibilityLabel.target == .viewOnly)
        #expect(PendingState.Property.alpha.target == .viewOrLayer)
        #expect(PendingState.Property.bounds.target == .viewOrLayer)
        #expect(PendingState.Property.backgroundColor.target == .viewOrLayer)
        #expect(PendingState.Property.shadowRadius.target == .layer)
        #expect(PendingState.Property.position.target == .layer)
        #expect(PendingState.Property.frame.target == .special)
    }

    // new: view-only properties are recorded but not applied to a layer; layer and viewOrLayer ones are
    @Test @MainActor func viewOnlyPropertiesAreRecordedButNotAppliedToLayer() {
        var state = PendingState()
        state[.isUserInteractionEnabled] = false
        state[.autoresizingMask] = .flexibleWidth
        state[.alpha] = 0.5
        state[.isHidden] = true
        state[.shadowRadius] = 7
        state[.zPosition] = 2

        let layer = CALayer()
        state.apply(to: layer)

        // viewOrLayer and layer targets reach the layer.
        #expect(layer.opacity == 0.5)
        #expect(layer.isHidden)
        #expect(layer.shadowRadius == 7)
        #expect(layer.zPosition == 2)
        // View-only values stay recorded (and readable) on the pending state.
        #expect(state.isSet(.isUserInteractionEnabled))
        #expect(state[.isUserInteractionEnabled] == false)
        #expect(state[.autoresizingMask] == .flexibleWidth)
        // The view-only table entries have no layer writer.
        #expect(BridgedPropertyTable.entry(for: .isUserInteractionEnabled).applyToLayer == nil)
        #expect(BridgedPropertyTable.entry(for: .autoresizingMask).applyToLayer == nil)
        #expect(BridgedPropertyTable.entry(for: .shadowRadius).applyToLayer != nil)
    }

    // new: a layer-backed node applies its layer and viewOrLayer pending properties when it loads
    @Test @MainActor func layerBackedNodeAppliesLayerPropertiesOnLoad() {
        let node = Node()
        node.isLayerBacked = true
        node.alpha = 0.25
        node.shadowRadius = 6
        node.clipsToBounds = true
        let layer = node.layer
        #expect(layer.opacity == 0.25)
        #expect(layer.shadowRadius == 6)
        #expect(layer.masksToBounds)
    }

    // MARK: Defaults

    // new: BridgedKey defaults match upstream _ASPendingState's init
    @Test func bridgedKeyDefaultsMatchUpstream() {
        #expect(BridgedKey.frame.defaultValue == .zero)
        #expect(BridgedKey.bounds.defaultValue == .zero)
        #expect(BridgedKey.position.defaultValue == .zero)
        #expect(BridgedKey.anchorPoint.defaultValue == CGPoint(x: 0.5, y: 0.5))
        #expect(BridgedKey.zPosition.defaultValue == 0)
        #expect(CATransform3DEqualToTransform(BridgedKey.transform.defaultValue, CATransform3DIdentity))
        #expect(CATransform3DEqualToTransform(BridgedKey.sublayerTransform.defaultValue, CATransform3DIdentity))
        #expect(BridgedKey.contents.defaultValue == nil)
        #expect(BridgedKey.contentsGravity.defaultValue == .resize)
        #expect(BridgedKey.contentsRect.defaultValue == CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(BridgedKey.contentsCenter.defaultValue == CGRect(x: 0, y: 0, width: 1, height: 1))
        #expect(BridgedKey.contentsScale.defaultValue == 1)
        #expect(BridgedKey.rasterizationScale.defaultValue == 1)
        #expect(BridgedKey.alpha.defaultValue == 1)
        #expect(BridgedKey.cornerRadius.defaultValue == 0)
        #expect(BridgedKey.contentMode.defaultValue == .scaleToFill)
        #expect(BridgedKey.clipsToBounds.defaultValue == false)
        #expect(BridgedKey.isOpaque.defaultValue == true)
        #expect(BridgedKey.isHidden.defaultValue == false)
        #expect(BridgedKey.needsDisplayOnBoundsChange.defaultValue == false)
        #expect(BridgedKey.backgroundColor.defaultValue == nil)
        #expect(BridgedKey.tintColor.defaultValue == nil)
        #expect(BridgedKey.shadowOpacity.defaultValue == 0)
        #expect(BridgedKey.shadowOffset.defaultValue == CGSize(width: 0, height: -3))
        #expect(BridgedKey.shadowRadius.defaultValue == 3)
        #expect(BridgedKey.borderWidth.defaultValue == 0)
        let black = CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [0, 0, 0, 1])
        #expect(BridgedKey.shadowColor.defaultValue?.components == black?.components)
        #expect(BridgedKey.borderColor.defaultValue?.components == black?.components)
        #expect(BridgedKey.edgeAntialiasingMask.defaultValue == [
            .layerLeftEdge,
            .layerRightEdge,
            .layerTopEdge,
            .layerBottomEdge,
        ])
        #expect(BridgedKey.autoresizesSubviews.defaultValue == true)
        #expect(BridgedKey.autoresizingMask.defaultValue == [])
        #expect(BridgedKey.isUserInteractionEnabled.defaultValue == true)
        #expect(BridgedKey.isExclusiveTouch.defaultValue == false)
        #expect(BridgedKey.layoutMargins.defaultValue == UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8))
        #expect(BridgedKey.preservesSuperviewLayoutMargins.defaultValue == false)
        #expect(BridgedKey.insetsLayoutMarginsFromSafeArea.defaultValue == true)
        #expect(BridgedKey.semanticContentAttribute.defaultValue == .unspecified)
        #expect(BridgedKey.isAccessibilityElement.defaultValue == false)
        #expect(BridgedKey.accessibilityLabel.defaultValue == nil)
        #expect(BridgedKey.accessibilityHint.defaultValue == nil)
        #expect(BridgedKey.accessibilityValue.defaultValue == nil)
        #expect(BridgedKey.accessibilityTraits.defaultValue == .none)
        #expect(BridgedKey.accessibilityFrame.defaultValue == .zero)
        #expect(BridgedKey.accessibilityLanguage.defaultValue == nil)
        #expect(BridgedKey.accessibilityElementsHidden.defaultValue == false)
        #expect(BridgedKey.accessibilityViewIsModal.defaultValue == false)
        #expect(BridgedKey.shouldGroupAccessibilityChildren.defaultValue == false)
        #expect(BridgedKey.accessibilityIdentifier.defaultValue == nil)
        #expect(BridgedKey.accessibilityNavigationStyle.defaultValue == .automatic)
        #expect(BridgedKey.accessibilityCustomActions.defaultValue == nil)
        #expect(BridgedKey.accessibilityPath.defaultValue == nil)
    }

    // new: an unset PendingState reads every key's default (allowsGroupOpacity / allowsEdgeAntialiasing
    // resolve to the framework defaults read from a fresh CALayer)
    @Test @MainActor func unsetPendingStateReadsDefaults() {
        let state = PendingState()
        #expect(state[.anchorPoint] == CGPoint(x: 0.5, y: 0.5))
        #expect(state[.shadowOffset] == CGSize(width: 0, height: -3))
        #expect(state[.shadowRadius] == 3)
        #expect(state[.layoutMargins] == UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8))
        #expect(state[.contentsRect] == CGRect(x: 0, y: 0, width: 1, height: 1))
        let freshLayer = CALayer()
        #expect(state[.allowsGroupOpacity] == freshLayer.allowsGroupOpacity)
        #expect(state[.allowsEdgeAntialiasing] == freshLayer.allowsEdgeAntialiasing)
    }

    // MARK: Capturing

    // new: capturing(from: layer) then apply(to:) reproduces the layer's bridged properties
    @Test @MainActor func capturingFromLayerRoundTrip() {
        let source = CALayer()
        source.anchorPoint = CGPoint(x: 0.2, y: 0.8)
        source.bounds = CGRect(x: 1, y: 2, width: 30, height: 40)
        source.position = CGPoint(x: 15, y: 25)
        source.zPosition = 3
        source.opacity = 0.4
        source.isHidden = true
        source.masksToBounds = true
        source.isOpaque = true
        source.shadowRadius = 5
        source.shadowOffset = CGSize(width: 2, height: 2)
        source.shadowOpacity = 0.6
        source.borderWidth = 1.5
        source.contentsScale = 2
        source.contentsGravity = .center
        source.transform = CATransform3DMakeScale(2, 2, 1)

        let captured = PendingState.capturing(from: source)
        #expect(captured.hasChanges)
        #expect(captured.isSet(.position))
        #expect(captured.isSet(.shadowRadius))

        let destination = CALayer()
        captured.apply(to: destination)

        #expect(destination.anchorPoint == source.anchorPoint)
        #expect(destination.bounds == source.bounds)
        #expect(destination.position == source.position)
        #expect(destination.zPosition == source.zPosition)
        #expect(destination.opacity == source.opacity)
        #expect(destination.isHidden == source.isHidden)
        #expect(destination.masksToBounds == source.masksToBounds)
        #expect(destination.isOpaque == source.isOpaque)
        #expect(destination.shadowRadius == source.shadowRadius)
        #expect(destination.shadowOffset == source.shadowOffset)
        #expect(destination.shadowOpacity == source.shadowOpacity)
        #expect(destination.borderWidth == source.borderWidth)
        #expect(destination.contentsScale == source.contentsScale)
        #expect(destination.contentsGravity == source.contentsGravity)
        #expect(CATransform3DEqualToTransform(destination.transform, source.transform))
    }

    // new: capturing(from: view) then apply(to:) reproduces the view's bridged properties
    @Test @MainActor func capturingFromViewRoundTrip() {
        let source = UIView()
        source.frame = CGRect(x: 10, y: 20, width: 30, height: 40)
        source.alpha = 0.3
        source.backgroundColor = .red
        source.tintColor = .purple
        source.isUserInteractionEnabled = false
        source.isExclusiveTouch = true
        source.autoresizingMask = [.flexibleWidth, .flexibleBottomMargin]
        source.autoresizesSubviews = false
        source.layoutMargins = UIEdgeInsets(top: 1, left: 2, bottom: 3, right: 4)
        source.preservesSuperviewLayoutMargins = true
        source.clipsToBounds = true
        source.isAccessibilityElement = true
        source.accessibilityLabel = "label"
        source.accessibilityIdentifier = "identifier"
        source.layer.shadowRadius = 4

        let captured = PendingState.capturing(from: source)
        #expect(captured.hasChanges)

        let destination = UIView()
        captured.apply(to: destination, specialPropertiesHandling: false)

        #expect(destination.frame == source.frame)
        #expect(destination.alpha == source.alpha)
        #expect(destination.backgroundColor == source.backgroundColor)
        #expect(destination.tintColor == source.tintColor)
        #expect(destination.isUserInteractionEnabled == source.isUserInteractionEnabled)
        #expect(destination.isExclusiveTouch == source.isExclusiveTouch)
        #expect(destination.autoresizingMask == source.autoresizingMask)
        #expect(destination.autoresizesSubviews == source.autoresizesSubviews)
        #expect(destination.layoutMargins == source.layoutMargins)
        #expect(destination.preservesSuperviewLayoutMargins == source.preservesSuperviewLayoutMargins)
        #expect(destination.clipsToBounds == source.clipsToBounds)
        #expect(destination.isAccessibilityElement == source.isAccessibilityElement)
        #expect(destination.accessibilityLabel == source.accessibilityLabel)
        #expect(destination.accessibilityIdentifier == source.accessibilityIdentifier)
        #expect(destination.layer.shadowRadius == source.layer.shadowRadius)
    }

    // new: BridgedPropertyTable reads and writes a loaded node's view/layer per target
    @Test @MainActor func bridgedPropertyTableReadsAndWritesPerTarget() {
        let view = UIView()
        BridgedPropertyTable.setValue(0.5, for: .alpha, view: view, layer: view.layer)
        BridgedPropertyTable.setValue(false, for: .isUserInteractionEnabled, view: view, layer: view.layer)
        BridgedPropertyTable.setValue(8, for: .shadowRadius, view: view, layer: view.layer)
        #expect(view.alpha == 0.5)
        #expect(!view.isUserInteractionEnabled)
        #expect(view.layer.shadowRadius == 8)
        #expect(BridgedPropertyTable.value(.alpha, view: view, layer: view.layer) == 0.5)
        #expect(BridgedPropertyTable.value(.isUserInteractionEnabled, view: view, layer: view.layer) == false)
        #expect(BridgedPropertyTable.value(.shadowRadius, view: view, layer: view.layer) == 8)

        let layer = CALayer()
        BridgedPropertyTable.setValue(0.25, for: .alpha, view: nil, layer: layer)
        #expect(layer.opacity == 0.25)
        #expect(BridgedPropertyTable.value(.alpha, view: nil, layer: layer) == 0.25)
    }

    // new: typed storage. Values of every kind read back as set, booleans packed together stay
    // independent, and a copy does not share later changes to the out-of-line (rare) values.
    @Test func typedStorageRoundTripsAndCopiesOnWrite() {
        var state = PendingState()
        state[.isHidden] = true
        state[.clipsToBounds] = false
        state[.alpha] = 0.5
        state[.shadowRadius] = 7
        state[.transform] = CATransform3DMakeScale(2, 2, 1)
        state[.accessibilityLabel] = "label"
        state[.backgroundColor] = .red
        #expect(state[.isHidden])
        #expect(!state[.clipsToBounds])
        #expect(state.isSet(.clipsToBounds))
        #expect(!state.isSet(.isOpaque))
        #expect(state[.isOpaque])
        #expect(state[.alpha] == 0.5)
        #expect(state[.shadowRadius] == 7)
        #expect(CATransform3DEqualToTransform(state[.transform], CATransform3DMakeScale(2, 2, 1)))
        #expect(state[.accessibilityLabel] == "label")
        #expect(state[.backgroundColor] == .red)

        let copy = state
        state[.shadowRadius] = 9
        state[.accessibilityLabel] = nil
        state[.isHidden] = false
        #expect(copy[.shadowRadius] == 7)
        #expect(copy[.accessibilityLabel] == "label")
        #expect(copy[.isHidden])
        #expect(state[.shadowRadius] == 9)
        #expect(state[.accessibilityLabel] == nil)
        #expect(state.isSet(.accessibilityLabel))

        state.clearChanges()
        #expect(!state.hasChanges)
        #expect(state[.shadowRadius] == 3)
    }

    // new: an untyped value of the wrong type is ignored (nothing recorded)
    @Test func rawValueOfWrongTypeIsIgnored() {
        var state = PendingState()
        state.setRawValue("not a number", for: .alpha)
        #expect(!state.isSet(.alpha))
        state.setRawValue(CGFloat(0.25), for: .alpha)
        #expect(state[.alpha] == 0.25)
        #expect(state.rawValue(for: .alpha) as? CGFloat == 0.25)
    }

    // new: the pending state is stored inline in every node; keep it (and the node storage) within
    // the allocation size class it was tuned for.
    @Test func pendingStateStaysSmall() {
        #expect(MemoryLayout<PendingState>.size <= 128)
        #expect(class_getInstanceSize(DisplayNodeStorage.self) <= 1024)
    }

    /// New (integrator): a nil `contents` must reach the layer as nil, not as a boxed nil (NSNull).
    @Test @MainActor func nilContentsSetBeforeLoadReachesTheLayerAsNil() {
        let node = Node()
        node.contents = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }.cgImage
        node.contents = nil
        #expect(node.contents == nil)
        let layer = node.layer
        #expect(layer.contents == nil)
        #expect(node.contents == nil)
    }

    @Test @MainActor func nilContentsSetAfterLoadReachesTheLayerAsNil() {
        let node = Node()
        let layer = node.layer
        node.contents = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { _ in }.cgImage
        #expect(layer.contents != nil)
        node.contents = nil
        #expect(layer.contents == nil)
        #expect(node.contents == nil)
    }
}
