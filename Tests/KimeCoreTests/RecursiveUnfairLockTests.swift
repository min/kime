@testable import KimeCore
import Testing

/// A deliberately non-atomic counter. Every access in these tests happens under the lock being
/// tested, so a broken lock shows up as a non-zero result (or a Thread Sanitizer report).
private final class UnguardedCounter: @unchecked Sendable {
    var value = 0
}

@Suite struct RecursiveUnfairLockTests {
    let lock = RecursiveUnfairLock()

    // upstream: ASRecursiveUnfairLockTests.testRelockingFromSameThread
    @Test func relockingFromSameThread() {
        let lock = lock
        lock.lock()
        lock.lock()
        lock.unlock()
        // Still held once: another thread cannot take it.
        runOnNewThread {
            #expect(!lock.tryLock())
        }
        lock.unlock()
        // Fully released: another thread can take it.
        runOnNewThread {
            #expect(lock.tryLock())
            lock.unlock()
        }
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // upstream: ASRecursiveUnfairLockTests.testThatUnlockingWithoutHoldingMakesAssertion
        @Test func unlockingWithoutHoldingTraps() async {
            await #expect(processExitsWith: .failure) {
                func run() {
                    let lock = RecursiveUnfairLock()
                    lock.lock()
                    runOnNewThread {
                        lock.unlock()
                    }
                }
                run()
            }
        }
    #endif

    // upstream: ASRecursiveUnfairLockTests.testRecursiveUnfairLockContested
    @Test func contested() {
        let lock = lock
        let counter = UnguardedCounter()
        runOnNewThreads(16) { _ in
            for _ in 0..<20000 {
                lock.lock()
                counter.value += 150
                counter.value -= 150
                lock.unlock()
            }
        }
        #expect(counter.value == 0)
    }

    // upstream: ASRecursiveUnfairLockTests.testRecursiveUnfairLockUncontested
    @Test func uncontested() {
        let lock = lock
        let counter = UnguardedCounter()
        runOnNewThreads(2) { _ in
            for _ in 0..<20000 {
                lock.lock()
                counter.value += 150
                counter.value -= 150
                lock.unlock()
            }
        }
        #expect(counter.value == 0)
    }

    // new: withLock is recursive and balances the lock count even when the body throws
    @Test func withLockIsRecursiveAndBalancedOnThrow() {
        struct Failure: Error {}
        let lock = lock
        #expect(throws: Failure.self) {
            try lock.withLock {
                lock.withLock {
                    #expect(lock.isHeldByCurrentThread)
                }
                throw Failure()
            }
        }
        #expect(!lock.isHeldByCurrentThread)
        runOnNewThread {
            #expect(lock.tryLock())
            lock.unlock()
        }
    }

    // new: tryLock succeeds recursively on the owning thread
    @Test func tryLockIsRecursiveOnOwner() {
        let lock = lock
        lock.lock()
        #expect(lock.tryLock())
        lock.unlock()
        #expect(lock.isHeldByCurrentThread)
        lock.unlock()
        #expect(!lock.isHeldByCurrentThread)
    }
}
