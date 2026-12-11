import Foundation
import KimeCore
import KimeData
import Synchronization
import UIKit

/// Carries a main-actor value into a `@Sendable` closure that runs on main.
@MainActor final class MainActorBox<Value> {
    let value: Value

    init(_ value: Value) {
        self.value = value
    }
}

/// Wraps a main-actor completion closure as a `@Sendable` `HierarchyChangeSet.Completion`.
@MainActor func changeSetCompletion(_ completion: (@MainActor (Bool) -> Void)?) -> HierarchyChangeSet.Completion? {
    guard let completion else { return nil }
    let box = MainActorBox<@MainActor (Bool) -> Void>(completion)
    return { finished in
        MainThread.perform { box.value(finished) }
    }
}

/// One-shot async result waiter supporting delivery before or after awaiting, plus task cancellation.
final class AsyncResultWaiter<Value: Sendable>: Sendable {
    private struct State {
        var result: Value?
        var continuation: CheckedContinuation<Value, any Error>?
        var isCancelled = false
    }

    private enum WaitAction {
        case resume(Value)
        case cancel
        case store
    }

    private let state = Mutex(State())

    init() {}

    func deliver(_ value: Value) {
        let continuation = state.withLock { state -> CheckedContinuation<Value, any Error>? in
            guard state.result == nil, !state.isCancelled else { return nil }
            state.result = value
            defer { state.continuation = nil }
            return state.continuation
        }
        continuation?.resume(returning: value)
    }

    func wait() async throws -> Value {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Value, any Error>) in
                let action = state.withLock { state -> WaitAction in
                    if let result = state.result {
                        return .resume(result)
                    }
                    if state.isCancelled {
                        return .cancel
                    }
                    state.continuation = continuation
                    return .store
                }
                switch action {
                case .resume(let value): continuation.resume(returning: value)
                case .cancel: continuation.resume(throwing: CancellationError())
                case .store: break
                }
            }
        } onCancel: {
            let continuation = state.withLock { state -> CheckedContinuation<Value, any Error>? in
                guard state.result == nil else { return nil }
                state.isCancelled = true
                defer { state.continuation = nil }
                return state.continuation
            }
            continuation?.resume(throwing: CancellationError())
        }
    }
}

/// Vertical flip transform for inverted lists and their cells.
let listInvertedTransform = CATransform3DMakeScale(1, -1, 1)

/// Wraps a cell node block (or eager cell node) to apply range management, interaction delegate, and inversion.
nonisolated func makeWrappedCellNodeBlock(
    block: CellFactory?,
    cell: CellNode?,
    rangeManaged: Bool,
    inverted: Bool,
    owner: SharedWeakReference<some CellNodeInteractionDelegate>
) -> CellFactory {
    { [block, cell] in
        let node = block?() ?? cell ?? CellNode()
        if rangeManaged {
            node.enterHierarchyState(.rangeManaged)
        }
        if node.interactionDelegate == nil {
            node.interactionDelegate = owner.object
        }
        if inverted {
            node.transform = listInvertedTransform
        }
        return node
    }
}

extension UIView {
    @MainActor static func performWithoutAnimationIf(_ withoutAnimation: Bool, _ body: () -> Void) {
        if withoutAnimation {
            UIView.performWithoutAnimation(body)
        } else {
            body()
        }
    }
}
