@testable import KimeNodes
import Testing
import UIKit

// Group: C (controls).
// Upstream: Tests/ASControlNodeTests.mm.
//
// Upstream macros: ACTION = @selector(action), ACTION_SENDER = @selector(action:),
// ACTION_SENDER_EVENT = @selector(action:event:), EVENT = ASControlNodeEventTouchUpInside.

private let action = #selector(ControlTestActionController.action)
private let actionSender = #selector(ControlTestActionSenderController.action(_:))
private let actionSenderEvent = #selector(ControlTestActionSenderEventController.action(_:event:))
private let event: ControlNode.Event = .touchUpInside

@Suite @MainActor struct ControlNodeTests {
    // upstream: ASControlNodeTests.testActionWithoutParameters
    @Test func actionWithoutParameters() {
        let controller = ControlTestActionController()
        let node = ControlNode()
        node.add(target: controller, action: action, events: event)
        controller.view.addSubview(node.view)
        node.sendActions(events: event, event: nil)
        #expect(controller.hits == 1, "Controller did not receive the action event")
    }

    // upstream: ASControlNodeTests.testActionAndSender
    @Test func actionAndSender() {
        let controller = ControlTestActionSenderController()
        let node = ControlNode()
        node.add(target: controller, action: actionSender, events: event)
        controller.view.addSubview(node.view)
        node.sendActions(events: event, event: nil)
        #expect(controller.hits == 1, "Controller did not receive the action event")
    }

    // upstream: ASControlNodeTests.testActionAndSenderAndEvent
    @Test func actionAndSenderAndEvent() {
        let controller = ControlTestActionSenderEventController()
        let node = ControlNode()
        node.add(target: controller, action: actionSenderEvent, events: event)
        controller.view.addSubview(node.view)
        node.sendActions(events: event, event: nil)
        #expect(controller.hits == 1, "Controller did not receive the action event")
    }

    // upstream: ASControlNodeTests.testActionWithoutTarget
    @Test func actionWithoutTarget() {
        let controller = ControlTestActionController()
        let node = ControlNode()
        node.add(target: nil, action: action, events: event)
        controller.view.addSubview(node.view)
        node.sendActions(events: event, event: nil)
        #expect(controller.hits == 1, "Controller did not receive the action event")
    }

    // upstream: ASControlNodeTests.testActionAndSenderWithoutTarget
    @Test func actionAndSenderWithoutTarget() {
        let controller = ControlTestActionSenderController()
        let node = ControlNode()
        node.add(target: nil, action: actionSender, events: event)
        controller.view.addSubview(node.view)
        node.sendActions(events: event, event: nil)
        #expect(controller.hits == 1, "Controller did not receive the action event")
    }

    // upstream: ASControlNodeTests.testActionAndSenderAndEventWithoutTarget
    @Test func actionAndSenderAndEventWithoutTarget() {
        let controller = ControlTestActionSenderEventController()
        let node = ControlNode()
        node.add(target: nil, action: actionSenderEvent, events: event)
        controller.view.addSubview(node.view)
        node.sendActions(events: event, event: nil)
        #expect(controller.hits == 1, "Controller did not receive the action event")
    }

    // upstream: ASControlNodeTests.testRemoveWithoutTargetRemovesTargetlessAction
    @Test func removeWithoutTargetRemovesTargetlessAction() {
        let controller = ControlTestActionSenderEventController()
        let node = ControlNode()
        node.add(target: nil, action: actionSenderEvent, events: event)
        node.remove(target: nil, action: actionSenderEvent, events: event)
        controller.view.addSubview(node.view)
        node.sendActions(events: event, event: nil)
        #expect(controller.hits == 0, "Controller did not receive exactly zero action events")
    }

    // upstream: ASControlNodeTests.testRemoveWithTarget
    @Test func removeWithTarget() {
        let controller = ControlTestActionSenderEventController()
        let node = ControlNode()
        node.add(target: controller, action: actionSenderEvent, events: event)
        node.remove(target: controller, action: actionSenderEvent, events: event)
        controller.view.addSubview(node.view)
        node.sendActions(events: event, event: nil)
        #expect(controller.hits == 0, "Controller did not receive exactly zero action events")
    }

    // upstream: ASControlNodeTests.testRemoveWithTargetRemovesAction
    @Test func removeWithTargetRemovesAction() {
        let controller = ControlTestActionSenderEventController()
        let node = ControlNode()
        node.add(target: controller, action: actionSenderEvent, events: event)
        node.remove(target: controller, action: actionSenderEvent, events: event)
        controller.view.addSubview(node.view)
        node.sendActions(events: event, event: nil)
        #expect(controller.hits == 0, "Controller did not receive exactly zero action events")
    }

    // upstream: ASControlNodeTests.testRemoveWithoutTargetRemovesTargetedAction
    @Test func removeWithoutTargetRemovesTargetedAction() {
        let controller = ControlTestActionSenderEventController()
        let node = ControlNode()
        node.add(target: controller, action: actionSenderEvent, events: event)
        node.remove(target: nil, action: actionSenderEvent, events: event)
        controller.view.addSubview(node.view)
        node.sendActions(events: event, event: nil)
        #expect(controller.hits == 0, "Controller did not receive exactly zero action events")
    }

    // upstream: ASControlNodeTests.testDuplicateEntriesWithoutTarget
    @Test func duplicateEntriesWithoutTarget() {
        let controller = ControlTestActionSenderEventController()
        let node = ControlNode()
        node.add(target: nil, action: actionSenderEvent, events: event)
        node.add(target: nil, action: actionSenderEvent, events: event)
        controller.view.addSubview(node.view)
        node.sendActions(events: event, event: nil)
        #expect(controller.hits == 1, "Controller did not receive exactly one action event")
    }

    // upstream: ASControlNodeTests.testDuplicateEntriesWithTarget
    @Test func duplicateEntriesWithTarget() {
        let controller = ControlTestActionSenderEventController()
        let node = ControlNode()
        node.add(target: controller, action: actionSenderEvent, events: event)
        node.add(target: controller, action: actionSenderEvent, events: event)
        controller.view.addSubview(node.view)
        node.sendActions(events: event, event: nil)
        #expect(controller.hits == 1, "Controller did not receive exactly one action event")
    }

    // upstream: ASControlNodeTests.testDuplicateEntriesWithAndWithoutTarget
    @Test func duplicateEntriesWithAndWithoutTarget() {
        let controller = ControlTestActionSenderEventController()
        let node = ControlNode()
        node.add(target: controller, action: actionSenderEvent, events: event)
        node.add(target: nil, action: actionSenderEvent, events: event)
        controller.view.addSubview(node.view)
        node.sendActions(events: event, event: nil)
        #expect(controller.hits == 2, "Controller did not receive exactly two action events")
    }

    // upstream: ASControlNodeTests.testDeeperHierarchyWithoutTarget
    @Test func deeperHierarchyWithoutTarget() {
        let controller = ControlTestActionController()
        let view = UIView()
        let node = ControlNode()
        node.add(target: nil, action: action, events: event)
        view.addSubview(node.view)
        controller.view.addSubview(view)
        node.sendActions(events: event, event: nil)
        #expect(controller.hits == 1, "Controller did not receive the action event")
    }

    // upstream: ASControlNodeTests.testTouchesWorkWithGestures
    @Test func touchesWorkWithGestures() {
        let controller = ControlTestGestureController()
        let node = ControlNode()
        node.add(target: controller, action: #selector(ControlTestGestureController.action(_:)), events: .touchUpInside)
        node.view.addGestureRecognizer(
            UITapGestureRecognizer(target: controller, action: #selector(ControlTestGestureController.onGesture(_:)))
        )
        controller.view.add(subnode: node)

        node.sendActions(events: event, event: nil)
        #expect(controller.hits == 1, "Controller did not receive the tap event")
    }

    // upstream: ASControlNodeTests.testActionsAreCalledInTheSameOrderAsTheyWereAdded
    @Test func actionsAreCalledInTheSameOrderAsTheyWereAdded() {
        // Upstream verified the order with an ordered OCMock partial mock; the controller logs instead.
        let controller = ControlTestActionController()
        let node = ControlNode()
        node.add(target: controller, action: #selector(ControlTestActionController.firstAction), events: .touchUpInside)
        node.add(
            target: controller,
            action: #selector(ControlTestActionController.secondAction),
            events: .touchUpInside
        )
        node.add(target: controller, action: #selector(ControlTestActionController.thirdAction), events: .touchUpInside)
        controller.view.add(subnode: node)

        node.sendActions(events: .touchUpInside, event: nil)

        #expect(controller.log == ["first", "second", "third"])
    }
}
