import KimeDisplay
@testable import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

// Group: C (controls).
// New suite (no upstream file): Kime's closure/typed event API (`addAction(for:_:)`,
// `removeAction(_:)`, `events(matching:)`) and the touch-tracking path that generates the events.
//
// Event semantics are upstream ASControlNode's (touchesBegan/Moved/Ended/Cancelled, `__exitHierarchy`,
// `_cancelTrackingWithEvent:`): a touch-down sends touchDown (touchDownRepeat when tapCount > 1);
// a touch-up sends touchUpInside inside the expanded bounds and touchUpOutside beyond them; a cancel
// or leaving the hierarchy while tracking sends touchCancel; a disabled control ignores touches.
// `sendActions(for:with:)` itself does not check `isEnabled` (upstream), so the "disabled" test goes
// through touches. Touches are `ControlTestTouch` instances (a UITouch subclass with a fixed
// location and tap count) passed straight to the node's touch methods.

/// A point far outside any expanded bounds of a 100 × 100 node (upstream outsets by 70 pt on phones).
private let farOutside = CGPoint(x: 1000, y: 1000)
private let inside = CGPoint(x: 50, y: 50)

@Suite @MainActor struct ControlNodeEventAPITests {
    // MARK: - Closure registrations

    // new: a handler is called with the sending node and the UIEvent, for its registered event only
    @Test func handlerReceivesSenderAndEventForMatchingEventsOnly() {
        let node = ControlNode()
        let senders = CallRecorder<ObjectIdentifier>()
        let events = CallRecorder<UIEvent?>()
        node.add(events: .touchUpInside) { sender, event in
            senders.append(ObjectIdentifier(sender))
            events.append(event)
        }

        node.sendActions(events: .touchDown, event: nil)
        node.sendActions(events: .valueChanged, event: nil)
        #expect(senders.count == 0)

        let uiEvent = UIEvent()
        node.sendActions(events: .touchUpInside, event: uiEvent)
        #expect(senders.values == [ObjectIdentifier(node)])
        #expect(events.count == 1)
        #expect(events.values.first.flatMap(\.self) === uiEvent)
    }

    // new: one registration covers every event of its mask; a multi-event send dispatches event by event
    @Test func oneRegistrationForSeveralEvents() {
        let node = ControlNode()
        let calls = Counter()
        node.add(events: [.touchDown, .touchUpInside]) { _, _ in calls.increment() }

        node.sendActions(events: .touchDown, event: nil)
        #expect(calls.count == 1)
        node.sendActions(events: .touchUpInside, event: nil)
        #expect(calls.count == 2)
        node.sendActions(events: .touchUpOutside, event: nil)
        #expect(calls.count == 2)
        node.sendActions(events: [.touchDown, .touchUpInside], event: nil)
        #expect(calls.count == 4)
    }

    // new: removeAction(_:) removes exactly the registration of its token
    @Test func removeActionByToken() {
        let node = ControlNode()
        let log = CallRecorder<String>()
        let first = node.add(events: .touchUpInside) { _, _ in log.append("first") }
        node.add(events: .touchUpInside) { _, _ in log.append("second") }

        node.remove(token: first)
        node.sendActions(events: .touchUpInside, event: nil)
        #expect(log.values == ["second"])

        // Removing again is harmless.
        node.remove(token: first)
        node.sendActions(events: .touchUpInside, event: nil)
        #expect(log.values == ["second", "second"])
    }

    // new: a token from one registration covering several events removes it for all of them
    @Test func removeActionRemovesEveryEventOfTheRegistration() {
        let node = ControlNode()
        let calls = Counter()
        let token = node.add(events: [.touchDown, .touchUpInside]) { _, _ in calls.increment() }
        node.remove(token: token)
        node.sendActions(events: [.touchDown, .touchUpInside], event: nil)
        #expect(calls.count == 0)
    }

    // new: closures and target-actions share one dispatch table and run in registration order
    @Test func handlersAndTargetActionsRunInRegistrationOrder() {
        let controller = ControlTestActionController()
        let node = ControlNode()
        node.add(target: controller, action: #selector(ControlTestActionController.firstAction), events: .touchUpInside)
        node.add(events: .touchUpInside) { _, _ in controller.log.append("handler") }
        node.add(
            target: controller,
            action: #selector(ControlTestActionController.secondAction),
            events: .touchUpInside
        )
        controller.view.add(subnode: node)

        node.sendActions(events: .touchUpInside, event: nil)

        #expect(controller.log == ["first", "handler", "second"])
    }

    // new: adding a closure enables user interaction, as adding a target does (upstream)
    @Test func addActionEnablesUserInteraction() {
        let node = ControlNode()
        #expect(!node.isUserInteractionEnabled)
        node.add(events: .touchUpInside) { _, _ in }
        #expect(node.isUserInteractionEnabled)
    }

    // new: a closure can be registered from a background task and is then called on main
    @Test func addActionFromBackgroundTask() async {
        let node = ControlNode()
        let calledOnMain = CallRecorder<Bool>()
        let token = await Task.detached {
            node.add(events: .touchUpInside) { _, _ in calledOnMain.append(Thread.isMainThread) }
        }.value
        _ = token
        node.sendActions(events: .touchUpInside, event: nil)
        #expect(calledOnMain.values == [true])
    }

    // MARK: - Async sequence

    // new: events(matching:) yields the matching events sent, in order, and nothing else
    @Test func eventsStreamYieldsMatchingEventsInOrder() async {
        let node = ControlNode()
        var iterator = node.events(matching: [.touchDown, .touchUpInside]).makeAsyncIterator()

        node.sendActions(events: .touchDown, event: nil)
        node.sendActions(events: .valueChanged, event: nil)
        node.sendActions(events: .touchUpInside, event: nil)

        #expect(await iterator.next() == .touchDown)
        #expect(await iterator.next() == .touchUpInside)
    }

    // new: the sequence ends when the consuming task is cancelled and receives nothing afterwards
    @Test func eventsStreamFinishesWhenConsumingTaskIsCancelled() async {
        let node = ControlNode()
        let received = CallRecorder<ControlNode.Event>()
        let stream = node.events(matching: .touchUpInside)
        let consumer = Task {
            for await event in stream {
                received.append(event)
            }
            return true
        }

        node.sendActions(events: .touchUpInside, event: nil)
        #expect(await waitUntil { received.count == 1 })

        consumer.cancel()
        #expect(await consumer.value, "the for-await loop ended")

        node.sendActions(events: .touchUpInside, event: nil)
        #expect(received.count == 1)
    }

    // new: two sequences on one control each receive every matching event
    @Test func severalEventsStreamsEachReceiveEvents() async {
        let node = ControlNode()
        var first = node.events(matching: .touchUpInside).makeAsyncIterator()
        var second = node.events(matching: [.touchUpInside, .touchCancel]).makeAsyncIterator()

        node.sendActions(events: .touchUpInside, event: nil)
        node.sendActions(events: .touchCancel, event: nil)

        #expect(await first.next() == .touchUpInside)
        #expect(await second.next() == .touchUpInside)
        #expect(await second.next() == .touchCancel)
    }

    // MARK: - Events from touch tracking

    // new: a touch inside sends touchDown then touchUpInside, highlighting while tracking, through the tracking hooks
    @Test func touchInsideSendsTouchDownThenTouchUpInside() {
        let node = controlTestLoadedNode(ControlTestTrackingNode())
        let received = CallRecorder<ControlNode.Event>()
        controlTestRecord(node, controlTestTouchEvents, into: received)

        node.touchesBegan(touches: [ControlTestTouch(at: inside)], event: nil)
        #expect(received.values == [.touchDown])
        #expect(node.isTracking)
        #expect(node.isTouchInside)
        #expect(node.isHighlighted)

        node.touchesEnded(touches: [ControlTestTouch(at: inside)], event: nil)
        #expect(received.values == [.touchDown, .touchUpInside])
        #expect(!node.isTracking)
        #expect(!node.isTouchInside)
        #expect(!node.isHighlighted)
        #expect(node.hookCalls.values == ["begin", "end"])
    }

    // new: a touch ending beyond the expanded bounds sends touchUpOutside
    @Test func touchEndingOutsideExpandedBoundsSendsTouchUpOutside() {
        let node = controlTestLoadedNode(ControlNode())
        let received = CallRecorder<ControlNode.Event>()
        controlTestRecord(node, controlTestTouchEvents, into: received)

        node.touchesBegan(touches: [ControlTestTouch(at: inside)], event: nil)
        node.touchesEnded(touches: [ControlTestTouch(at: farOutside)], event: nil)

        #expect(received.values == [.touchDown, .touchUpOutside])
    }

    // new: dragging inside sends touchDragInside; dragging beyond the expanded bounds sends touchDragOutside and unhighlights
    @Test func dragSendsDragInsideAndDragOutside() {
        let node = controlTestLoadedNode(ControlNode())
        let received = CallRecorder<ControlNode.Event>()
        controlTestRecord(node, controlTestTouchEvents, into: received)

        node.touchesBegan(touches: [ControlTestTouch(at: inside)], event: nil)
        node.touchesMoved(touches: [ControlTestTouch(at: CGPoint(x: 60, y: 60))], event: nil)
        #expect(node.isHighlighted)
        node.touchesMoved(touches: [ControlTestTouch(at: farOutside)], event: nil)
        #expect(!node.isHighlighted)
        #expect(!node.isTouchInside)

        #expect(received.values == [.touchDown, .touchDragInside, .touchDragOutside])
    }

    // new: a touch with tapCount > 1 sends touchDownRepeat instead of touchDown
    @Test func repeatedTapSendsTouchDownRepeat() {
        let node = controlTestLoadedNode(ControlNode())
        let received = CallRecorder<ControlNode.Event>()
        controlTestRecord(node, controlTestTouchEvents, into: received)

        node.touchesBegan(touches: [ControlTestTouch(at: inside, tapCount: 2)], event: nil)

        #expect(received.values == [.touchDownRepeat])
    }

    // new: cancelled touches send touchCancel and end tracking
    @Test func touchesCancelledSendsTouchCancel() {
        let node = controlTestLoadedNode(ControlNode())
        let received = CallRecorder<ControlNode.Event>()
        controlTestRecord(node, controlTestTouchEvents, into: received)

        node.touchesBegan(touches: [ControlTestTouch(at: inside)], event: nil)
        node.touchesCancelled(touches: [ControlTestTouch(at: inside)], event: nil)

        #expect(received.values == [.touchDown, .touchCancel])
        #expect(!node.isTracking)
        #expect(!node.isHighlighted)
    }

    // new: two touches beginning at once cancel instead of tracking
    @Test func multipleTouchesCancel() {
        let node = controlTestLoadedNode(ControlNode())
        let received = CallRecorder<ControlNode.Event>()
        controlTestRecord(node, controlTestTouchEvents, into: received)

        node.touchesBegan(
            touches: [ControlTestTouch(at: inside), ControlTestTouch(at: CGPoint(x: 10, y: 10))],
            event: nil
        )

        #expect(received.values == [.touchCancel])
        #expect(!node.isTracking)
    }

    // new: a touch-up without tracking (iOS sometimes sends touchesEnded twice) sends nothing
    @Test func touchEndedWithoutTrackingSendsNothing() {
        let node = controlTestLoadedNode(ControlNode())
        let received = CallRecorder<ControlNode.Event>()
        controlTestRecord(node, controlTestTouchEvents, into: received)

        node.touchesBegan(touches: [ControlTestTouch(at: inside)], event: nil)
        node.touchesEnded(touches: [ControlTestTouch(at: inside)], event: nil)
        node.touchesEnded(touches: [ControlTestTouch(at: inside)], event: nil)

        #expect(received.values == [.touchDown, .touchUpInside])
    }

    // new: beginTracking returning false stops the touch from tracking or sending events
    @Test func beginTrackingReturningFalsePreventsTracking() {
        let node = controlTestLoadedNode(ControlTestTrackingNode(beginsTracking: false))
        let received = CallRecorder<ControlNode.Event>()
        controlTestRecord(node, controlTestTouchEvents, into: received)

        node.touchesBegan(touches: [ControlTestTouch(at: inside)], event: nil)
        node.touchesEnded(touches: [ControlTestTouch(at: inside)], event: nil)

        #expect(received.count == 0)
        #expect(!node.isTracking)
        #expect(node.hookCalls.values == ["begin"])
    }

    // new: a disabled control ignores touches, so its handlers are not called
    @Test func handlerNotCalledWhenDisabled() {
        let node = controlTestLoadedNode(ControlTestTrackingNode())
        let received = CallRecorder<ControlNode.Event>()
        controlTestRecord(node, controlTestTouchEvents, into: received)
        node.isEnabled = false

        node.touchesBegan(touches: [ControlTestTouch(at: inside)], event: nil)
        node.touchesMoved(touches: [ControlTestTouch(at: inside)], event: nil)
        node.touchesEnded(touches: [ControlTestTouch(at: inside)], event: nil)
        node.touchesCancelled(touches: [ControlTestTouch(at: inside)], event: nil)

        #expect(received.count == 0)
        #expect(!node.isTracking)
        #expect(node.hookCalls.count == 0)
    }

    // new: a tracking control that leaves the hierarchy sends touchCancel (upstream __exitHierarchy)
    @Test func exitingHierarchyWhileTrackingSendsTouchCancel() {
        let window = makeTestWindow()
        let container = Node()
        window.add(subnode: container)
        let node = ControlNode()
        container.add(subnode: node)
        node.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        let received = CallRecorder<ControlNode.Event>()
        controlTestRecord(node, controlTestTouchEvents, into: received)

        node.touchesBegan(touches: [ControlTestTouch(at: inside)], event: nil)
        node.removeFromSupernode()

        #expect(received.values == [.touchDown, .touchCancel])
        #expect(!node.isTracking)
    }

    // new: touch-generated events reach the async sequence too
    @Test func touchEventsReachEventsStream() async {
        let node = controlTestLoadedNode(ControlNode())
        var iterator = node.events(matching: [.touchDown, .touchUpInside]).makeAsyncIterator()

        node.touchesBegan(touches: [ControlTestTouch(at: inside)], event: nil)
        node.touchesEnded(touches: [ControlTestTouch(at: inside)], event: nil)

        #expect(await iterator.next() == .touchDown)
        #expect(await iterator.next() == .touchUpInside)
    }
}
