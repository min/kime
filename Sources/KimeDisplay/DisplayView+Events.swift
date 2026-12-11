import KimeCore
import UIKit

/// Overrides forward to the node; the node's base implementations call the `super…` helpers for UIView behaviour.
extension NodeView {
    @inline(__always) private func forwardTouch(_ toNode: (Node) -> Void, orSuper: () -> Void) {
        if let node {
            toNode(node)
        } else {
            orSuper()
        }
    }

    @inline(__always) private func forwardReentrant<Result>(
        _ method: ResponderReentrancy.Method,
        toNode: (Node) -> Result,
        orSuper: () -> Result
    ) -> Result {
        guard let node = resolvedNode else { return orSuper() }
        let bit = method.bit
        guard responderCallsInProgress & bit == 0 else { return orSuper() }
        responderCallsInProgress |= bit
        defer { responderCallsInProgress &= ~bit }
        return toNode(node)
    }

    open override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        forwardTouch {
            $0.touchesBegan(touches: touches, event: event)
        } orSuper: {
            super.touchesBegan(touches, with: event)
        }
    }

    open override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        forwardTouch {
            $0.touchesMoved(touches: touches, event: event)
        } orSuper: {
            super.touchesMoved(touches, with: event)
        }
    }

    open override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        forwardTouch {
            $0.touchesEnded(touches: touches, event: event)
        } orSuper: {
            super.touchesEnded(touches, with: event)
        }
    }

    open override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        forwardTouch {
            $0.touchesCancelled(touches: touches, event: event)
        }
        orSuper: {
            super.touchesCancelled(touches, with: event)
        }
    }

    open override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        forwardReentrant(
            .hitTest,
            toNode: { $0.hitTest(point: point, event: event) },
            orSuper: { super.hitTest(point, with: event) }
        )
    }

    open override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        forwardReentrant(
            .pointInside,
            toNode: { $0.pointInside(point: point, event: event) },
            orSuper: { super.point(inside: point, with: event) }
        )
    }

    open override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        resolvedNode?.gestureRecognizerShouldBegin(gestureRecognizer: gestureRecognizer)
            ?? super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    open override var canBecomeFirstResponder: Bool {
        forwardReentrant(.canBecome, toNode: { $0.canBecomeFirstResponder }, orSuper: { super.canBecomeFirstResponder })
    }

    open override func becomeFirstResponder() -> Bool {
        forwardReentrant(.become, toNode: { $0.becomeFirstResponder() }, orSuper: { super.becomeFirstResponder() })
    }

    open override var canResignFirstResponder: Bool {
        forwardReentrant(.canResign, toNode: { $0.canResignFirstResponder }, orSuper: { super.canResignFirstResponder })
    }

    open override func resignFirstResponder() -> Bool {
        forwardReentrant(.resign, toNode: { $0.resignFirstResponder() }, orSuper: { super.resignFirstResponder() })
    }

    open override var isFirstResponder: Bool {
        forwardReentrant(.isFirst, toNode: { $0.isFirstResponder }, orSuper: { super.isFirstResponder })
    }

    open override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        resolvedNode?.canPerform(action: action, sender: sender)
            ?? super.canPerformAction(action, withSender: sender)
    }

    // MARK: UIView behaviour for the node's base implementations

    package func superTouchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
    }

    package func superTouchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesMoved(touches, with: event)
    }

    package func superTouchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
    }

    package func superTouchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
    }

    package func superHitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        super.hitTest(point, with: event)
    }

    package func superPoint(inside point: CGPoint, with event: UIEvent?) -> Bool {
        super.point(inside: point, with: event)
    }

    package func superGestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    package var superCanBecomeFirstResponder: Bool {
        super.canBecomeFirstResponder
    }

    package func superBecomeFirstResponder() -> Bool {
        super.becomeFirstResponder()
    }

    package var superCanResignFirstResponder: Bool {
        super.canResignFirstResponder
    }

    package func superResignFirstResponder() -> Bool {
        super.resignFirstResponder()
    }

    package var superIsFirstResponder: Bool {
        super.isFirstResponder
    }

    package func superCanPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        super.canPerformAction(action, withSender: sender)
    }
}

/// Bit positions for `NodeView.responderCallsInProgress`.
@MainActor enum ResponderReentrancy {
    enum Method: UInt8 {
        case hitTest, pointInside, canBecome, become, canResign, resign, isFirst

        var bit: UInt8 {
            1 << rawValue
        }
    }
}
