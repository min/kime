import Foundation

/// Main-thread helpers (upstream `ASInternalHelpers` / `ASDisplayNodeExtras`).
package enum MainThread {
    /// Whether the caller is running on the main thread (`ASDisplayNodeThreadIsMain`).
    package static var isCurrent: Bool {
        pthread_main_np() != 0
    }

    /// Runs `body` on the main thread: synchronously if already there, otherwise asynchronously on
    /// the main queue (`ASPerformBlockOnMainThread`).
    package static func perform(_ body: @escaping @MainActor @Sendable () -> Void) {
        if isCurrent {
            MainActor.assumeIsolated(body)
        } else {
            DispatchQueue.main.asyncWithoutFlags {
                MainActor.assumeIsolated(body)
            }
        }
    }

    /// Runs `body` off the main thread: asynchronously on a default-QoS global queue if called on
    /// the main thread, otherwise synchronously (`ASPerformBlockOnBackgroundThread`).
    package static func performInBackground(_ body: @escaping @Sendable () -> Void) {
        if isCurrent {
            DispatchQueue.global(qos: .default).async(execute: body)
        } else {
            body()
        }
    }

    /// The queue behind ``releaseOnMain(_:)``.
    private static let deallocationQueue: RunLoopQueue<AnyObject> = {
        let queue = RunLoopQueue<AnyObject>(retainsObjects: true, handler: nil)
        queue.batchSize = 10
        return queue
    }()

    /// Releases `object` on the main thread, gradually across turns of the main run loop
    /// (`ASPerformMainThreadDeallocation`). Use for objects that must be deallocated on main,
    /// such as views and layers. The caller must not keep another strong reference.
    ///
    /// Backed by a shared strong ``RunLoopQueue`` with no handler and a batch size of 10.
    package static func releaseOnMain(_ object: consuming sending AnyObject) {
        deallocationQueue.enqueueTransferringOwnership(consume object)
    }
}

package extension DispatchQueue {
    /// `async(execute:)` without evaluating the overlay's default arguments: the default `flags: []`
    /// goes through the unspecialised `SetAlgebra.init(arrayLiteral:)` (generic metadata and a
    /// conformance lookup) on every call. With no group, `.unspecified` QoS and no flags the overlay
    /// calls `dispatch_async` directly, as before. Interface-state changes, range updates and display
    /// scheduling dispatch per node in the scrolling benchmark (about 0.7 ms of main-thread time per
    /// pass).
    @inlinable func asyncWithoutFlags(execute work: @escaping @Sendable @convention(block) () -> Void) {
        async(group: nil, qos: .unspecified, flags: DispatchWorkItemFlags(rawValue: 0), execute: work)
    }
}
