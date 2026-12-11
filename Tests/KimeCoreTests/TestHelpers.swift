import Foundation
import Synchronization

/// Whether the test process runs under Thread Sanitizer. Exit-test child processes abort with
/// SIGABRT before running their body there, so an exit test expecting success cannot pass (and
/// one expecting failure passes without testing anything).
let isRunningUnderThreadSanitizer = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") != nil

/// Identifier of the calling thread.
func currentThreadID() -> UInt {
    UInt(bitPattern: pthread_self())
}

/// Runs `body(index)` on `count` new threads at once and returns when all have finished.
func runOnNewThreads(_ count: Int, _ body: @escaping @Sendable (Int) -> Void) {
    let group = DispatchGroup()
    for index in 0..<count {
        group.enter()
        Thread.detachNewThread {
            body(index)
            group.leave()
        }
    }
    group.wait()
}

/// Runs `body` on one new thread and waits for it.
func runOnNewThread(_ body: @escaping @Sendable () -> Void) {
    runOnNewThreads(1) { _ in body() }
}

/// Runs the main run loop for `seconds` (upstream `-[NSRunLoop runUntilDate:]`).
@MainActor func runMainRunLoop(for seconds: TimeInterval) {
    RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds))
}

/// Runs the main run loop in short slices until `condition` holds or `timeout` passes.
/// Returns whether the condition held (upstream `ASCATransactionQueueWait`).
@MainActor
@discardableResult func runMainRunLoop(until condition: () -> Bool, timeout: TimeInterval = 1) -> Bool {
    let deadline = Date(timeIntervalSinceNow: timeout)
    while !condition() {
        if Date() > deadline {
            return false
        }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
    }
    return true
}

/// A plain object for queues and weak collections.
final class Item: Sendable {}

/// An object that reports, when deallocated, whether that happened on the main thread.
final class DeallocationProbe: Sendable {
    let onDeinit: @Sendable (_ onMainThread: Bool) -> Void
    init(_ onDeinit: @escaping @Sendable (_ onMainThread: Bool) -> Void) {
        self.onDeinit = onDeinit
    }

    deinit { onDeinit(pthread_main_np() != 0) }
}

/// Shared state for threading tests, guarded by a Synchronization.Mutex.
final class Recorder<Value: Sendable>: Sendable {
    private let storage = Mutex<[Value]>([])
    func append(_ value: Value) {
        storage.withLock { $0.append(value) }
    }

    var values: [Value] {
        storage.withLock { $0 }
    }

    var count: Int {
        storage.withLock { $0.count }
    }
}
