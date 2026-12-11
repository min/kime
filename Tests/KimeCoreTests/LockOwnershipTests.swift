@testable import KimeCore
import Testing

/// Ownership tracking of RecursiveUnfairLock (upstream AS::Mutex::AssertHeld / AssertNotHeld),
/// which upstream did not test.
@Suite struct LockOwnershipTests {
    // new: isHeldByCurrentThread follows lock depth on the owning thread
    @Test func heldStateFollowsLockDepth() {
        let lock = RecursiveUnfairLock()
        #expect(!lock.isHeldByCurrentThread)
        lock.lock()
        #expect(lock.isHeldByCurrentThread)
        lock.lock()
        lock.unlock()
        #expect(lock.isHeldByCurrentThread)
        lock.unlock()
        #expect(!lock.isHeldByCurrentThread)
    }

    // new: a lock held by one thread is not reported as held by another
    @Test func notHeldByOtherThreads() {
        let lock = RecursiveUnfairLock()
        lock.lock()
        runOnNewThread {
            #expect(!lock.isHeldByCurrentThread)
            lock.assertNotHeld()
        }
        lock.assertHeld()
        lock.unlock()
        lock.assertNotHeld()
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: assertHeld traps when the current thread does not hold the lock
        @Test func assertHeldTrapsWhenNotHeld() async {
            await #expect(processExitsWith: .failure) {
                RecursiveUnfairLock().assertHeld()
            }
        }
    #endif

    #if os(macOS) // exit tests are unavailable on iOS
        // new: assertHeld traps when another thread holds the lock
        @Test func assertHeldTrapsWhenHeldElsewhere() async {
            await #expect(processExitsWith: .failure) {
                func run() {
                    let lock = RecursiveUnfairLock()
                    runOnNewThread { lock.lock() } // the thread exits still owning the lock
                    lock.assertHeld()
                }
                run()
            }
        }
    #endif

    #if os(macOS) // exit tests are unavailable on iOS
        // new: assertNotHeld traps when the current thread holds the lock
        @Test func assertNotHeldTrapsWhenHeld() async {
            await #expect(processExitsWith: .failure) {
                func run() {
                    let lock = RecursiveUnfairLock()
                    lock.lock()
                    lock.assertNotHeld()
                }
                run()
            }
        }
    #endif
}
