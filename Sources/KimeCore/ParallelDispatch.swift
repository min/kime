import Dispatch
import Foundation
import Synchronization

/// Parallel loops with a thread-count limit (upstream `ASDispatchApply` / `ASDispatchAsync`).
///
/// Iterations are handed out from a shared atomic counter to at most `threadCount` workers, so
/// every index in `0..<iterations` runs exactly once.
package enum ParallelDispatch {
    /// Twice the active processor count, read once (each read is a `sysctl` system call).
    private static let defaultThreadCount = ProcessInfo.processInfo.activeProcessorCount * 2

    /// Runs `work` for every index on global queues of `qos` and returns when all have finished.
    /// `threadCount == 0` lets `DispatchQueue.concurrentPerform` choose the width.
    ///
    /// With `threadCount == 0` the work runs at the calling thread's QoS (`concurrentPerform` has
    /// no queue parameter); `qos` applies to the explicit workers otherwise.
    package static func apply(
        iterations: Int,
        threadCount: Int = 0,
        qos: DispatchQoS.QoSClass = .default,
        _ work: @Sendable (Int) -> Void
    ) {
        guard iterations > 0 else { return }
        if threadCount == 0 {
            DispatchQueue.concurrentPerform(iterations: iterations, execute: work)
            return
        }
        withoutActuallyEscaping(work) { work in
            let counter = IterationCounter()
            let group = DispatchGroup()
            let queue = DispatchQueue.global(qos: qos)
            for _ in 0..<threadCount {
                queue.async(group: group) {
                    counter.run(iterations: iterations, work)
                }
            }
            group.wait()
        }
    }

    /// Starts `threadCount` workers that run `work` for every index, and returns immediately.
    /// `threadCount == 0` means twice the number of active processors.
    package static func async(
        iterations: Int,
        threadCount: Int = 0,
        qos: DispatchQoS.QoSClass = .default,
        _ work: @escaping @Sendable (Int) -> Void
    ) {
        let threadCount = threadCount == 0 ? defaultThreadCount : threadCount
        let counter = IterationCounter()
        let queue = DispatchQueue.global(qos: qos)
        for _ in 0..<threadCount {
            queue.async {
                counter.run(iterations: iterations, work)
            }
        }
    }
}

/// The shared index dispenser of one parallel loop.
private final class IterationCounter: Sendable {
    private let next = Atomic<Int>(0)

    /// Runs `work` for indexes taken from the counter until all `iterations` are handed out.
    func run(iterations: Int, _ work: (Int) -> Void) {
        while true {
            let index = next.wrappingAdd(1, ordering: .relaxed).oldValue
            guard index < iterations else { return }
            work(index)
        }
    }
}
