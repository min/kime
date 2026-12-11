import Foundation
import Synchronization

/// Identifies a closure registered with `ControlNode.addAction(for:_:)`.
public struct ControlActionToken: Sendable, Hashable {
    let rawValue: UInt64

    /// A process-wide unique token.
    static func next() -> ControlActionToken {
        ControlActionToken(rawValue: counter.add(1, ordering: .relaxed).newValue)
    }

    private static let counter = Atomic<UInt64>(0)
}

/// One registration in a control node's dispatch table.
struct ControlTargetAction: Sendable {
    enum Kind: Sendable {
        /// A selector sent to a weakly held target. `createdWithNoTarget` registrations walk the
        /// responder chain instead.
        case targetAction(target: WeakTarget, action: Selector, createdWithNoTarget: Bool)
        /// A closure registration.
        case handler(token: ControlActionToken, handler: ControlActionHandler)
        /// An `events(matching:)` registration: each matching event is yielded to the stream.
        case stream(token: ControlActionToken, continuation: AsyncStream<ControlNode.Event>.Continuation)
    }

    /// A weak reference to a target-action target.
    struct WeakTarget: Sendable {
        weak var object: (any AnyObject & Sendable)?
    }

    var kind: Kind

    /// Whether the registered target has been deallocated. Stale registrations are skipped and pruned.
    var isStale: Bool {
        if case .targetAction(let target, _, let createdWithNoTarget) = kind {
            return !createdWithNoTarget && target.object == nil
        }
        return false
    }

    /// The token of a closure or stream registration; nil for target-action.
    var token: ControlActionToken? {
        switch kind {
        case .targetAction: nil
        case .handler(let token, _), .stream(let token, _): token
        }
    }

    /// Same live target (or both created without a target and still targetless) and same action. Closure and
    /// stream registrations are never equal to another registration.
    func isDuplicate(of other: ControlTargetAction) -> Bool {
        guard case .targetAction(let target, let action, let noTarget) = kind,
              case .targetAction(let otherTarget, let otherAction, let otherNoTarget) = other.kind,
              action == otherAction else { return false }
        let lhs = target.object, rhs = otherTarget.object
        if let lhs, let rhs {
            return lhs === rhs
        }
        return lhs == nil && rhs == nil && noTarget && otherNoTarget
    }

    /// Whether this registration matches `target`/`action` for removal (nil target or action = any).
    func matches(target: (any AnyObject & Sendable)?, action: Selector?) -> Bool {
        guard case .targetAction(let entryTarget, let entryAction, _) = kind else { return false }
        if let target, entryTarget.object !== target {
            return false
        }
        if let action, action != entryAction {
            return false
        }
        return true
    }
}
