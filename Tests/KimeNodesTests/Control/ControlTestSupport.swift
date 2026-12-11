import Foundation
@testable import KimeNodes
import KimeTestSupport
import KimeUITestSupport
import UIKit

// Group: C (controls). Test-only helpers shared by the Control suites.
//
// - The receiver controllers replace upstream ASControlNodeTests' `ReceiverController` subclasses
//   (UIViewControllers, so that a nil-target action finds them on the responder chain of the view
//   they own). Main-actor classes are Sendable, as `addTarget(_:action:for:)` requires.
// - `ControlTestTouch` is a UITouch subclass with a fixed location and tap count, used to drive the
//   real touch-tracking path (touchesBegan/Moved/Ended/Cancelled).
// - `ControlTestTrackingNode` records the tracking hooks and can refuse to begin tracking.

/// Upstream `ReceiverController`: counts the actions it receives.
@MainActor class ControlTestReceiverController: UIViewController {
    var hits = 0
}

/// Upstream `ASActionController`: `action` plus three order-recording actions (the order is what
/// upstream checked with an ordered OCMock partial mock).
@MainActor final class ControlTestActionController: ControlTestReceiverController {
    var log: [String] = []

    @objc(action) func action() {
        hits += 1
    }

    @objc(firstAction) func firstAction() {
        log.append("first")
    }

    @objc(secondAction) func secondAction() {
        log.append("second")
    }

    @objc(thirdAction) func thirdAction() {
        log.append("third")
    }
}

/// Upstream `ASActionSenderController`.
@MainActor final class ControlTestActionSenderController: ControlTestReceiverController {
    @objc(action:) func action(_ sender: Any?) {
        hits += 1
    }
}

/// Upstream `ASActionSenderEventController`.
@MainActor final class ControlTestActionSenderEventController: ControlTestReceiverController {
    @objc(action:event:) func action(_ sender: Any?, event: UIEvent?) {
        hits += 1
    }
}

/// Upstream `ASGestureController`.
@MainActor final class ControlTestGestureController: ControlTestReceiverController {
    @objc(onGesture:) func onGesture(_ recognizer: UIGestureRecognizer) {
        hits += 1
    }

    @objc(action:) func action(_ sender: Any?) {
        hits += 1
    }
}

/// A touch at a fixed point (in any view's coordinates) with a fixed tap count.
@MainActor final class ControlTestTouch: UITouch {
    private let point: CGPoint
    private let taps: Int

    init(at point: CGPoint, tapCount: Int = 1) {
        self.point = point
        taps = tapCount
        super.init()
    }

    override func location(in view: UIView?) -> CGPoint {
        point
    }

    override func previousLocation(in view: UIView?) -> CGPoint {
        point
    }

    override var tapCount: Int {
        taps
    }
}

/// A control node recording `beginTracking` / `endTracking` calls.
final class ControlTestTrackingNode: ControlNode {
    nonisolated let hookCalls = CallRecorder<String>()
    nonisolated let beginsTracking: Bool

    nonisolated init(beginsTracking: Bool = true) {
        self.beginsTracking = beginsTracking
        super.init()
    }

    override func beginTracking(touch: UITouch, event: UIEvent?) -> Bool {
        hookCalls.append("begin")
        return beginsTracking
    }

    override func endTracking(touch: UITouch?, event: UIEvent?) {
        hookCalls.append("end")
    }
}

/// Registers one closure per single event in `events`, each recording its event into `recorder`
/// (the handler itself is not told which event fired).
@MainActor func controlTestRecord(
    _ node: ControlNode,
    _ events: [ControlNode.Event],
    into recorder: CallRecorder<ControlNode.Event>
) {
    for event in events {
        node.add(events: event) { _, _ in recorder.append(event) }
    }
}

/// Every touch-related event, for recording.
let controlTestTouchEvents: [ControlNode.Event] = [
    .touchDown, .touchDownRepeat, .touchDragInside, .touchDragOutside, .touchUpInside, .touchUpOutside, .touchCancel,
]

/// A loaded 100 × 100 control node.
@MainActor func controlTestLoadedNode<Node: ControlNode>(_ node: Node) -> Node {
    node.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
    _ = node.view
    return node
}

/// Upstream ASButtonNodeSnapshotTests `testImage`: `logo-square.png` as a template image.
func controlTestLogoImage() -> UIImage? {
    UIImage(contentsOfFile: Fixtures.resource("logo-square.png").path)?.withRenderingMode(.alwaysTemplate)
}
