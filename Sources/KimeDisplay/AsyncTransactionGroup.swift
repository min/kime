import KimeCore
import Synchronization
import UIKit

/// Collects transaction containers whose current transactions must be committed at the end of the current
/// main run-loop turn (before Core Animation commits), so all display results of one turn appear together.
@MainActor package final class AsyncTransactionGroup {
    /// The group committed by a main run-loop observer (`.beforeWaiting` / `.exit`, order after CA).
    package static let main = AsyncTransactionGroup(registeringRunLoopObserver: true)

    private var containers: [ObjectIdentifier: CALayer] = [:]

    /// Whether `containers` is non-empty, readable without main-actor isolation. The run-loop
    /// observer fires on every main run-loop turn and nearly always finds nothing to commit; it
    /// checks this flag before entering the main actor (`MainActor.assumeIsolated` is a dynamic
    /// executor check). Written on the main thread only, next to every change of `containers`.
    private let hasContainers = AtomicFlag()

    /// A Boolean the observer can capture (`Atomic` itself cannot be copied into a closure).
    private final class AtomicFlag: Sendable {
        private let value = Atomic<Bool>(false)
        var isSet: Bool {
            value.load(ordering: .relaxed)
        }

        func set(_ newValue: Bool) {
            value.store(newValue, ordering: .relaxed)
        }
    }

    /// Creates a group and optionally installs its run-loop observer.
    package init(registeringRunLoopObserver: Bool) {
        if registeringRunLoopObserver {
            registerRunLoopObserver()
        }
    }

    /// Commits before the main run loop waits or exits, ordered after Core Animation's own observer (order
    /// `INT_MAX`).
    private func registerRunLoopObserver() {
        let activities = CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue
        // The observer is never removed, so it holds the group strongly: a registering group lives
        // as long as the main run loop (only `main` registers). A weak capture cost a side-table
        // load on every run-loop turn.
        let hasContainers = hasContainers
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, CFIndex(Int32.max)) { _, _ in
            guard hasContainers.isSet else { return }
            MainActor.assumeIsolated { self.commit() }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }

    /// Adds `layer` (a transaction container) to be committed at the next commit.
    package func addTransactionContainer(_ layer: CALayer) {
        containers[ObjectIdentifier(layer)] = layer
        hasContainers.set(true)
    }

    /// Commits each container's current transaction and clears it.
    package func commit() {
        guard !containers.isEmpty else { return }
        let containersToCommit = containers
        containers = [:]
        hasContainers.set(false)
        for container in containersToCommit.values {
            // Note that the act of committing a transaction may open a new transaction, so we must
            // nil out the transaction we're committing first.
            let transaction = container.currentAsyncTransaction
            container.currentAsyncTransaction = nil
            transaction?.commit()
        }
    }
}
