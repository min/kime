import Synchronization

/// Runs closures on the main thread in the order they were submitted, from any thread.
///
/// Upstream `ASMainSerialQueue`. Submitting on the main thread drains the queue synchronously,
/// including the new closure, before ``perform(_:)`` returns. A closure submitted from inside a
/// running closure on main runs before the outer closure resumes (upstream's re-entrant drain).
package final class MainSerialQueue: Sendable {
    package typealias Block = @MainActor @Sendable () -> Void

    private let blocks = Mutex<[Block]>([])

    package init() {}

    /// Number of closures submitted but not yet started.
    package var numberOfScheduledBlocks: Int {
        blocks.withLock { $0.count }
    }

    /// Queues `block` and drains the queue on the main thread (immediately if already on main).
    package func perform(_ block: @escaping Block) {
        blocks.withLock { $0.append(block) }
        MainThread.perform { self.runBlocks() }
    }

    /// Runs queued closures one by one until the queue is empty. The lock is not held while a
    /// closure runs, so a closure may submit more (they run before this drain returns).
    @MainActor private func runBlocks() {
        while let block = blocks.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) {
            block()
        }
    }
}
