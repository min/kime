import KimeCore
import Synchronization
import UIKit

/// Groups asynchronous operations whose results are applied on main together once all finish.
package final class AsyncTransaction: Sendable {
    package enum State: Sendable, Equatable {
        case open, committed, canceled, complete
    }

    package static let defaultPriority = 0

    package typealias Completion = @MainActor @Sendable (_ transaction: AsyncTransaction, _ canceled: Bool) -> Void
    package typealias OperationCompletion = @MainActor @Sendable (_ value: (any Sendable)?, _ canceled: Bool) -> Void

    private struct Storage {
        var state: State = .open
        var operations: [Operation] = []
        var pendingCount = 0
        var completionRequested = false
        var waiters: [CheckedContinuation<Void, Never>] = []
    }

    private struct Operation {
        var value: (any Sendable)?
        var completion: OperationCompletion?
    }

    private let storage = Mutex(Storage())
    private let group = DispatchGroup()
    package let completion: Completion?

    package init(completion: Completion? = nil) {
        self.completion = completion
    }

    package var state: State {
        storage.withLock { $0.state }
    }

    /// Adds an operation executed on `queue`; its result is passed to `completion` on main.
    package func addOperation(
        priority: Int = AsyncTransaction.defaultPriority,
        queue: DispatchQueue,
        block: @escaping @Sendable () -> (any Sendable)?,
        completion: OperationCompletion?
    ) {
        let index = storage.withLock { storage -> Int? in
            assert(storage.state == .open, "You can only add operations to open transactions")
            guard storage.state == .open else { return nil }
            storage.operations.append(Operation(value: nil, completion: completion))
            storage.pendingCount += 1
            return storage.operations.count - 1
        }
        guard let index else { return }
        group.enter()
        AsyncTransactionQueue.shared.schedule(priority: priority, queue: queue) { [self] in
            autoreleasepool {
                if state != .canceled {
                    let value = block()
                    storage.withLock { $0.operations[index].value = value }
                }
            }
            operationDidFinish()
        }
    }

    private func operationDidFinish() {
        let shouldComplete = storage.withLock { storage -> Bool in
            storage.pendingCount -= 1
            guard storage.pendingCount == 0, storage.completionRequested else { return false }
            storage.completionRequested = false
            return true
        }
        group.leave()
        if shouldComplete {
            scheduleCompletion()
        }
    }

    /// Commits the transaction; completion fires once every operation finishes (immediately if empty).
    package func commit() {
        assertMainThread()
        enum CommitAction { case completeNow, schedule, wait }
        let action = storage.withLock { storage -> CommitAction in
            assert(storage.state == .open, "You cannot double-commit a transaction")
            storage.state = .committed
            if storage.operations.isEmpty {
                return .completeNow
            }
            if storage.pendingCount == 0 {
                return .schedule
            }
            storage.completionRequested = true
            return .wait
        }
        switch action {
        case .completeNow: MainThread.perform { self.completeTransaction() }
        case .schedule: scheduleCompletion()
        case .wait: break
        }
    }

    private func scheduleCompletion() {
        MainRunLoop.perform { self.completeTransaction() }
    }

    /// Cancels unstarted operations and delivers `canceled = true` to all completions.
    package func cancel() {
        storage.withLock { storage in
            assert(storage.state != .open, "You can only cancel a committed or already-canceled transaction")
            if storage.state != .complete {
                storage.state = .canceled
            }
        }
    }

    /// Blocks the main thread until every operation finishes, then completes.
    @MainActor package func waitUntilComplete() {
        guard state != .complete else { return }
        group.wait()
        if state == .open {
            AsyncTransactionGroup.main.commit()
            assert(state != .open, "Transaction should not be open after committing group")
        }
        completeTransaction()
    }

    /// Suspends until the transaction completes or is cancelled.
    package func completed() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let done = storage.withLock { storage -> Bool in
                if storage.state == .complete {
                    return true
                }
                storage.waiters.append(continuation)
                return false
            }
            if done {
                continuation.resume()
            }
        }
    }

    @MainActor private func completeTransaction() {
        let taken = storage.withLock { storage -> (operations: [Operation], canceled: Bool)? in
            guard storage.state != .complete else { return nil }
            let canceled = storage.state == .canceled
            let operations = storage.operations
            storage.operations = []
            storage.state = .complete
            return (operations, canceled)
        }
        guard let taken else { return }
        for operation in taken.operations {
            operation.completion?(operation.value, taken.canceled)
        }
        completion?(self, taken.canceled)
        let waiters = storage.withLock { storage in
            let waiters = storage.waiters
            storage.waiters = []
            return waiters
        }
        for waiter in waiters {
            waiter.resume()
        }
    }
}

/// Runs blocks on the main run loop in common modes (including inside nested run loops).
enum MainRunLoop {
    static func perform(_ body: @escaping @MainActor @Sendable () -> Void) {
        let mainRunLoop = CFRunLoopGetMain()
        CFRunLoopPerformBlock(mainRunLoop, CFRunLoopMode.commonModes.rawValue) {
            MainActor.assumeIsolated(body)
        }
        CFRunLoopWakeUp(mainRunLoop)
    }
}

/// Per-queue operation scheduler limiting concurrency and prioritizing higher-priority operations.
final class AsyncTransactionQueue: Sendable {
    static let shared = AsyncTransactionQueue()

    private struct ScheduledOperation {
        let priority: Int
        let block: @Sendable () -> Void
    }

    private struct Entry {
        let queue: DispatchQueue
        var operations: [ScheduledOperation] = []
        var threadCount = 0

        mutating func popNextOperation(respectPriority: Bool) -> ScheduledOperation {
            var index = 0
            if respectPriority {
                for candidate in operations.indices.dropFirst()
                    where operations[candidate].priority > operations[index].priority {
                    index = candidate
                }
            }
            return operations.remove(at: index)
        }
    }

    private let entries = Mutex<[ObjectIdentifier: Entry]>([:])
    private static let defaultMaxThreads = ProcessInfo.processInfo.activeProcessorCount * 2

    func schedule(priority: Int, queue: DispatchQueue, block: @escaping @Sendable () -> Void) {
        var maxThreads = Self.defaultMaxThreads
        if MainThread.isCurrent, RunLoop.main.currentMode == .tracking {
            maxThreads -= 1
        }
        let key = ObjectIdentifier(queue)
        let respectPriority = entries.withLock { entries -> Bool? in
            entries[key, default: Entry(queue: queue)].operations.append(
                ScheduledOperation(priority: priority, block: block)
            )
            let threadCount = entries[key]?.threadCount ?? 0
            guard threadCount < maxThreads else { return nil }
            entries[key]?.threadCount += 1
            return threadCount > 0
        }
        guard let respectPriority else { return }
        let drain: @Sendable () -> Void = { [self] in
            drainOperations(of: key, respectPriority: respectPriority)
        }
        if queue === DispatchQueue.main {
            MainRunLoop.perform { drain() }
        } else {
            queue.asyncWithoutFlags(execute: drain)
        }
    }

    private func drainOperations(of key: ObjectIdentifier, respectPriority: Bool) {
        while true {
            let operation = entries.withLock { entries -> ScheduledOperation? in
                guard let isEmpty = entries[key]?.operations.isEmpty else { return nil }
                if isEmpty {
                    entries[key]?.threadCount -= 1
                    if entries[key]?.threadCount == 0 {
                        entries[key] = nil
                    }
                    return nil
                }
                return entries[key]?.popNextOperation(respectPriority: respectPriority)
            }
            guard let operation else { return }
            operation.block()
        }
    }
}
