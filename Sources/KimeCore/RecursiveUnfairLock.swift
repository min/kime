import os
import Synchronization

/// A recursive unfair lock that tracks its owning thread, stored inline in its owner.
///
/// Upstream `ASRecursiveUnfairLock` plus the ownership assertions of `AS::RecursiveMutex`.
/// This is the instance lock of `DisplayNode`. The owning thread may lock again; it must unlock as
/// many times as it locked. Unlocking from a thread that does not own the lock is a programmer
/// error and traps.
///
/// A noncopyable value: store it in a `let` of the object it guards (as upstream's
/// `__instanceLock__` ivar), so taking it costs no allocation and no extra pointer hop. Use
/// ``RecursiveUnfairLock`` where a lock object is needed (`any Locking`, `LockSet`).
///
/// Ownership is tracked in every build configuration (upstream only tracked it with assertions
/// enabled), so ``isHeldByCurrentThread`` is always accurate.
@usableFromInline package struct RecursiveLock: ~Copyable, Sendable {
    /// The underlying non-recursive unfair lock, inline (`OSAllocatedUnfairLock` would be a
    /// separate heap object per lock).
    @usableFromInline let base = Mutex<Void>(())
    /// Identifier of the owning thread (`pthread_self()` bit pattern), 0 when unowned.
    /// Relaxed ordering is enough: `base` is the memory barrier, and only the owner ever stores its
    /// own identifier, which it clears before releasing `base`.
    @usableFromInline let owner = Atomic<UInt>(0)
    /// Recursion depth. Only read or written by the owning thread while it holds `base`.
    @usableFromInline let depth = Atomic<Int>(0)

    @inlinable package init() {}

    /// The calling thread's identifier. Never 0.
    @inlinable @inline(__always) static var currentThread: UInt {
        UInt(bitPattern: pthread_self())
    }

    /// Takes the lock, blocking unless the current thread already owns it.
    @available(*, noasync, message: "use withLock from async code")
    @inlinable @inline(__always) package borrowing func lock() {
        let thread = Self.currentThread
        if owner.load(ordering: .relaxed) == thread {
            // Re-entry. Only the owner can ever read its own identifier here.
            depth.wrappingAdd(1, ordering: .relaxed)
            return
        }
        base._unsafeLock()
        didAcquire(by: thread)
    }

    /// Releases one level of the lock. Traps if the current thread does not own it.
    @available(*, noasync, message: "use withLock from async code")
    @inlinable @inline(__always) package borrowing func unlock() {
        precondition(
            owner.load(ordering: .relaxed) == Self.currentThread,
            "RecursiveUnfairLock unlocked by a thread that does not hold it"
        )
        if depth.wrappingSubtract(1, ordering: .relaxed).newValue == 0 {
            owner.store(0, ordering: .relaxed)
            base._unsafeUnlock()
        }
    }

    /// Takes the lock if it is free or already owned by the current thread.
    @available(*, noasync, message: "use withLock from async code") package borrowing func tryLock() -> Bool {
        let thread = Self.currentThread
        if owner.load(ordering: .relaxed) == thread {
            depth.wrappingAdd(1, ordering: .relaxed)
            return true
        }
        guard base._unsafeTryLock() else { return false }
        didAcquire(by: thread)
        return true
    }

    /// Runs `body` while holding the lock.
    @inlinable @inline(__always) package borrowing func withLock<
        R,
        E: Error
    >(_ body: () throws(E) -> R) throws(E) -> R {
        lock()
        defer { unlock() }
        return try body()
    }

    /// Whether the current thread owns the lock.
    @inlinable package var isHeldByCurrentThread: Bool {
        owner.load(ordering: .relaxed) == Self.currentThread
    }

    /// Records ownership right after `base` was taken.
    @inlinable @inline(__always) borrowing func didAcquire(by thread: UInt) {
        assert(depth.load(ordering: .relaxed) == 0, "RecursiveUnfairLock depth corrupted")
        owner.store(thread, ordering: .relaxed)
        depth.store(1, ordering: .relaxed)
    }

    /// Debug-build check that the current thread owns the lock (`AS::Mutex::AssertHeld`).
    package func assertHeld(file: StaticString = #fileID, line: UInt = #line) {
        assert(isHeldByCurrentThread, "Thread should hold lock", file: file, line: line)
    }

    /// Debug-build check that the current thread does not own the lock (`AS::Mutex::AssertNotHeld`).
    package func assertNotHeld(file: StaticString = #fileID, line: UInt = #line) {
        assert(!isHeldByCurrentThread, "Thread should not hold lock", file: file, line: line)
    }
}

/// A recursive unfair lock object: a ``RecursiveLock`` that can be shared and used as `any Locking`
/// (for example in `LockSet.withLocks`).
package final class RecursiveUnfairLock: Locking {
    @usableFromInline let state = RecursiveLock()

    @inlinable package init() {}

    /// Takes the lock, blocking unless the current thread already owns it.
    @available(*, noasync, message: "use withLock from async code")
    @inlinable package func lock() {
        state.lock()
    }

    /// Releases one level of the lock. Traps if the current thread does not own it.
    @available(*, noasync, message: "use withLock from async code")
    @inlinable package func unlock() {
        state.unlock()
    }

    /// Takes the lock if it is free or already owned by the current thread.
    @available(*, noasync, message: "use withLock from async code")
    @inlinable package func tryLock() -> Bool {
        state.tryLock()
    }

    /// Runs `body` while holding the lock.
    @inlinable package func withLock<R, E: Error>(_ body: () throws(E) -> R) throws(E) -> R {
        try state.withLock(body)
    }

    /// Whether the current thread owns the lock.
    @inlinable package var isHeldByCurrentThread: Bool {
        state.isHeldByCurrentThread
    }

    /// Debug-build check that the current thread owns the lock (`AS::Mutex::AssertHeld`).
    package func assertHeld(file: StaticString = #fileID, line: UInt = #line) {
        state.assertHeld(file: file, line: line)
    }

    /// Debug-build check that the current thread does not own the lock (`AS::Mutex::AssertNotHeld`).
    package func assertNotHeld(file: StaticString = #fileID, line: UInt = #line) {
        state.assertNotHeld(file: file, line: line)
    }
}
