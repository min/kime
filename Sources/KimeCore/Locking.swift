/// A lock that can be taken, released and tried without blocking.
///
/// Upstream `ASLocking` (an `NSLocking` with `-tryLock`). Classes whose instance lock should be
/// lockable from outside (nodes, node controllers) conform by forwarding to their lock, replacing
/// upstream's `ASSynthesizeLockingMethodsWithMutex` / `...WithObject` macros.
package protocol Locking: AnyObject, Sendable {
    /// Takes the lock, blocking until it is available.
    @available(*, noasync, message: "use withLock or LockSet.withLocks from async code") func lock()

    /// Releases the lock. Must be called by the thread that took it.
    @available(*, noasync, message: "use withLock or LockSet.withLocks from async code") func unlock()

    /// Takes the lock if it is available without blocking; returns whether it was taken.
    @available(*, noasync, message: "use withLock or LockSet.withLocks from async code") func tryLock() -> Bool
}

/// Taking several locks "simultaneously" without lock-ordering deadlocks.
///
/// Upstream `ASLockSequence` / `ASLockSet` / `ASScopedLockSet`: every lock is tried in order; if any
/// is unavailable, all locks taken so far are released, the thread waits until that lock is free
/// (holding nothing), and the whole sequence is retried. Two threads that take the same locks in opposite orders
/// therefore cannot deadlock.
///
/// A lock already held by the current thread (recursively) is not protected against ordering
/// deadlocks; only locks first taken inside the sequence are.
package enum LockSet {
    /// Takes all `locks` with back-off, runs `body`, then releases them in reverse order.
    ///
    /// The same lock may appear more than once only if it is recursive.
    package static func withLocks<R, E: Error>(
        _ locks: [any Locking],
        _ body: () throws(E) -> R
    ) throws(E) -> R {
        while let contended = tryLockAllReportingContention(locks) {
            // Back off: nothing taken by the failed attempt is held now. Instead of upstream's
            // `sched_yield` spin, wait for the contended lock by blocking on it (so its owner
            // receives our priority), release it at once, and retry the whole sequence.
            locks[contended].lock()
            locks[contended].unlock()
        }
        defer {
            for lock in locks.reversed() {
                lock.unlock()
            }
        }
        return try body()
    }

    /// One attempt of the back-off loop: tries every lock in order. On success all locks are held
    /// and `true` is returned; on failure every lock taken by this call has been released again.
    @available(*, noasync) package static func tryLockAll(_ locks: [any Locking]) -> Bool {
        tryLockAllReportingContention(locks) == nil
    }

    /// ``tryLockAll(_:)``, returning `nil` on success or the index of the unavailable lock.
    @available(*, noasync) private static func tryLockAllReportingContention(_ locks: [any Locking]) -> Int? {
        for (index, lock) in locks.enumerated() where !lock.tryLock() {
            for taken in locks[..<index].reversed() {
                taken.unlock()
            }
            return index
        }
        return nil
    }
}
