import Synchronization

// Group: I (images). Kime-only helper (no upstream counterpart).

/// A continuation that may be resumed from several racing paths (completion, cancellation handler)
/// and is resumed exactly once. A value delivered before the continuation is installed is kept and
/// resumes it on installation.
final class ResumeOnce<Value: Sendable>: Sendable {
    private struct State: Sendable {
        var continuation: CheckedContinuation<Value, Never>?
        var pendingValue: Value?
        var isResumed = false
    }

    private let state = Mutex(State())

    /// Installs the continuation; resumes it at once if a value already arrived.
    func install(_ continuation: CheckedContinuation<Value, Never>) {
        let value = state.withLock { state -> Value? in
            guard !state.isResumed else { return nil }
            if let value = state.pendingValue {
                state.isResumed = true
                state.pendingValue = nil
                return value
            }
            state.continuation = continuation
            return nil
        }
        if let value {
            continuation.resume(returning: value)
        }
    }

    /// Resumes with `value` unless already resumed (or a value is already pending).
    func resume(returning value: Value) {
        let continuation = state.withLock { state -> CheckedContinuation<Value, Never>? in
            guard !state.isResumed else { return nil }
            guard let continuation = state.continuation else {
                if state.pendingValue == nil {
                    state.pendingValue = value
                }
                return nil
            }
            state.isResumed = true
            state.continuation = nil
            return continuation
        }
        continuation?.resume(returning: value)
    }
}
