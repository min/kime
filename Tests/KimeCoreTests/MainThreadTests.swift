import Foundation
@testable import KimeCore
import Testing

@MainActor private final class Flag {
    var value = false
}

/// Main-thread helpers (upstream ASInternalHelpers / ASDisplayNodeExtras), untested upstream.
@Suite struct MainThreadTests {
    // new: isCurrent distinguishes the main thread from others
    @Test @MainActor func isCurrent() {
        #expect(MainThread.isCurrent)
        runOnNewThread {
            #expect(!MainThread.isCurrent)
        }
    }

    // new: perform on main runs synchronously
    @Test @MainActor func performOnMainIsSynchronous() {
        let flag = Flag()
        MainThread.perform { flag.value = true }
        #expect(flag.value)
    }

    // new: perform off main runs the body later, on the main thread
    @Test(.timeLimit(.minutes(1))) func performFromBackgroundRunsOnMain() async {
        let ranOnMain = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            Thread.detachNewThread {
                MainThread.perform {
                    continuation.resume(returning: MainThread.isCurrent)
                }
            }
        }
        #expect(ranOnMain)
    }

    // new: performInBackground off main runs synchronously on the calling thread
    @Test func performInBackgroundOffMainIsSynchronous() {
        runOnNewThread {
            let caller = currentThreadID()
            let ran = Recorder<UInt>()
            MainThread.performInBackground { ran.append(currentThreadID()) }
            #expect(ran.values == [caller])
        }
    }

    // new: performInBackground on main runs the body later, off the main thread
    @Test(.timeLimit(.minutes(1))) @MainActor func performInBackgroundFromMainRunsOffMain() async {
        let ranOffMain = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            MainThread.performInBackground {
                continuation.resume(returning: !MainThread.isCurrent)
            }
        }
        #expect(ranOffMain)
    }

    // new: releaseOnMain deallocates an object released from a background thread on the main thread
    @Test @MainActor func releaseOnMainDeallocatesOnMain() {
        let result = Recorder<Bool>()
        runOnNewThread {
            let probe = DeallocationProbe { onMain in result.append(onMain) }
            MainThread.releaseOnMain(probe)
        }
        #expect(runMainRunLoop(until: { result.count == 1 }))
        #expect(result.values == [true])
    }
}
