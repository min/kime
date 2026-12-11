import Synchronization

/// Tracks the state of a batch fetch across threads. Use `performBatchFetch(_:)` to run an asynchronous
/// fetch and record its outcome, or `waitUntilNotFetching()` to await its completion.
public final class BatchContext: Sendable {
    /// The current state of a batch fetch.
    public enum State: Sendable, Hashable {
        case fetching
        case cancelled
        case completed
    }

    private struct Storage {
        var state: State = .completed
        var waiters: [UInt64: CheckedContinuation<Void, Never>] = [:]
        var nextWaiterID: UInt64 = 0
    }

    private let storage = Mutex(Storage())

    /// A context in the `.completed` state.
    public init() {}

    public var state: State {
        storage.withLock { $0.state }
    }

    /// Whether a batch fetch is in flight.
    public var isFetching: Bool {
        state == .fetching
    }

    /// Whether the owner cancelled the batch fetch.
    public var isCancelled: Bool {
        state == .cancelled
    }

    /// Enters `.fetching`. Pair with `complete(didComplete:)`.
    public func begin() {
        setState(.fetching)
    }

    /// Enters `.completed` if `didComplete` is true; otherwise does nothing. Only a completed context
    /// lets the owner attempt another fetch, e.g. when a table reaches the end of its data.
    public func complete(didComplete: Bool) {
        if didComplete {
            setState(.completed)
        }
    }

    /// Enters `.cancelled`. Call only when something corrupted the batch fetching process.
    public func cancel() {
        setState(.cancelled)
    }

    /// Begins a fetch, runs `operation`, and completes with its result. If `operation` throws, or the
    /// task is cancelled while it runs, the context is cancelled (and the error rethrown).
    public nonisolated(nonsending) func perform(
        operation: nonisolated(nonsending) () async throws -> Bool
    ) async rethrows {
        begin()
        let didComplete: Bool
        do {
            didComplete = try await operation()
        } catch {
            cancel()
            throw error
        }
        if Task.isCancelled {
            cancel()
        } else {
            complete(didComplete: didComplete)
        }
    }

    /// Returns once the context is not fetching (immediately if it is not), or when the waiting task
    /// is cancelled.
    public func waitUntilNotFetching() async {
        let id = storage.withLock { storage in
            defer { storage.nextWaiterID += 1 }
            return storage.nextWaiterID
        }
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let resumeNow = storage.withLock { storage in
                    // Checked under the lock: a cancellation handler that ran before registration
                    // found nothing to resume, so the flag must be honoured here.
                    if storage.state != .fetching || Task.isCancelled {
                        return true
                    }
                    storage.waiters[id] = continuation
                    return false
                }
                if resumeNow {
                    continuation.resume()
                }
            }
        } onCancel: {
            let continuation = storage.withLock { $0.waiters.removeValue(forKey: id) }
            continuation?.resume()
        }
    }

    private func setState(_ state: State) {
        let waiters = storage.withLock { storage -> [CheckedContinuation<Void, Never>] in
            storage.state = state
            guard state != .fetching, !storage.waiters.isEmpty else { return [] }
            defer { storage.waiters.removeAll() }
            return Array(storage.waiters.values)
        }
        for waiter in waiters {
            waiter.resume()
        }
    }
}
