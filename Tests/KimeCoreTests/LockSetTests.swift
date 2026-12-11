import Foundation
@testable import KimeCore
import Synchronization
import Testing

private final class UnguardedCounter: @unchecked Sendable {
    var value = 0
}

/// LockSet.withLocks (upstream ASLockSequence / ASLockSet), which upstream did not test.
@Suite struct LockSetTests {
    // new: every lock is held inside the body and released after it
    @Test func holdsAllLocksDuringBody() {
        let locks = (0..<4).map { _ in RecursiveUnfairLock() }
        let result = LockSet.withLocks(locks) {
            for lock in locks {
                #expect(lock.isHeldByCurrentThread)
            }
            return 42
        }
        #expect(result == 42)
        for lock in locks {
            #expect(!lock.isHeldByCurrentThread)
        }
    }

    // new: locks are released when the body throws
    @Test func releasesLocksWhenBodyThrows() {
        struct Failure: Error {}
        let locks = [RecursiveUnfairLock(), RecursiveUnfairLock()]
        #expect(throws: Failure.self) {
            try LockSet.withLocks(locks) { throw Failure() }
        }
        for lock in locks {
            #expect(!lock.isHeldByCurrentThread)
        }
    }

    // new: an empty lock list just runs the body
    @Test func emptyLockList() {
        #expect(LockSet.withLocks([]) { 7 } == 7)
    }

    // new: a lock already held recursively by the caller is taken again and stays held after
    @Test func lockAlreadyHeldByCaller() {
        let held = RecursiveUnfairLock()
        let other = RecursiveUnfairLock()
        held.lock()
        LockSet.withLocks([other, held]) {
            #expect(held.isHeldByCurrentThread)
            #expect(other.isHeldByCurrentThread)
        }
        #expect(held.isHeldByCurrentThread)
        #expect(!other.isHeldByCurrentThread)
        held.unlock()
    }

    // new: tryLockAll takes nothing when one lock is held by another thread
    @Test func tryLockAllBacksOffCompletely() {
        let a = RecursiveUnfairLock()
        let b = RecursiveUnfairLock()
        b.lock()
        runOnNewThread {
            #expect(!LockSet.tryLockAll([a, b]))
            #expect(!a.isHeldByCurrentThread)
        }
        // `a` was released by the failed attempt, so this thread can take it.
        runOnNewThread {
            #expect(a.tryLock())
            a.unlock()
        }
        b.unlock()
        runOnNewThread {
            #expect(LockSet.tryLockAll([a, b]))
            a.unlock()
            b.unlock()
        }
    }

    // new: while waiting for a busy lock, withLocks does not keep holding the free ones
    @Test func waitingDoesNotHoldOtherLocks() {
        let a = RecursiveUnfairLock()
        let b = RecursiveUnfairLock()
        let entered = DispatchSemaphore(value: 0)
        let finished = DispatchGroup()
        b.lock()
        finished.enter()
        Thread.detachNewThread {
            LockSet.withLocks([a, b]) { _ = entered.signal() }
            finished.leave()
        }
        // The waiter cannot get in while `b` is held...
        #expect(entered.wait(timeout: .now() + 0.05) == .timedOut)
        // ...and it must not be sitting on `a` meanwhile (eventually `a` is observed free).
        var sawAFree = false
        for _ in 0..<1000 where !sawAFree {
            if a.tryLock() {
                sawAFree = true
                a.unlock()
            }
        }
        #expect(sawAFree)
        b.unlock()
        finished.wait()
        #expect(entered.wait(timeout: .now()) == .success)
    }

    // new: opposite lock orders on two threads complete; naive nested locking would deadlock
    @Test(.timeLimit(.minutes(1))) func oppositeOrdersDoNotDeadlock() {
        let a = RecursiveUnfairLock()
        let b = RecursiveUnfairLock()
        let counter = UnguardedCounter()
        runOnNewThreads(4) { index in
            let order: [any Locking] = index.isMultiple(of: 2) ? [a, b] : [b, a]
            for _ in 0..<10000 {
                LockSet.withLocks(order) {
                    counter.value += 1
                }
            }
        }
        #expect(counter.value == 40000)
    }
}
