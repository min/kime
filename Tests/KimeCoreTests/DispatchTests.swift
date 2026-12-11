import Foundation
@testable import KimeCore
import Synchronization
import Testing

private struct Observed {
    var threads: Set<UInt> = []
    var indices = IndexSet()
    var duplicates = 0
}

private final class ObservedBox: Sendable {
    let state = Mutex(Observed())
    func withLock<R>(_ body: (inout Observed) -> R) -> R {
        state.withLock { body(&$0) }
    }
}

@Suite struct DispatchTests {
    static let iterations = 100_000
    static let expectedMaxThreadCount = ProcessInfo.processInfo.activeProcessorCount * 2

    // upstream: ASDispatchTests.testDispatchApply
    @Test func dispatchApply() {
        let observed = ObservedBox()
        ParallelDispatch.apply(iterations: Self.iterations, threadCount: 0) { i in
            observed.withLock {
                $0.threads.insert(currentThreadID())
                if $0.indices.contains(i) {
                    $0.duplicates += 1
                }
                $0.indices.insert(i)
            }
        }
        observed.withLock {
            #expect($0.duplicates == 0)
            #expect($0.threads.count <= Self.expectedMaxThreadCount)
            #expect($0.indices == IndexSet(integersIn: 0..<Self.iterations))
        }
    }

    // upstream: ASDispatchTests.testDispatchAsync
    @Test(.timeLimit(.minutes(1))) func dispatchAsync() async {
        let observed = ObservedBox()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            ParallelDispatch.async(iterations: Self.iterations, threadCount: 0) { i in
                let done = observed.withLock {
                    $0.threads.insert(currentThreadID())
                    if $0.indices.contains(i) {
                        $0.duplicates += 1
                    }
                    $0.indices.insert(i)
                    return $0.indices.count == Self.iterations
                }
                if done {
                    continuation.resume()
                }
            }
        }
        observed.withLock {
            #expect($0.duplicates == 0)
            #expect($0.threads.count <= Self.expectedMaxThreadCount)
            #expect($0.indices == IndexSet(integersIn: 0..<Self.iterations))
        }
    }

    // new: an explicit thread count bounds the number of distinct worker threads
    @Test func dispatchApplyHonoursThreadCount() {
        let observed = ObservedBox()
        ParallelDispatch.apply(iterations: 10000, threadCount: 2) { i in
            observed.withLock {
                $0.threads.insert(currentThreadID())
                $0.indices.insert(i)
            }
        }
        observed.withLock {
            #expect($0.threads.count <= 2)
            #expect($0.indices == IndexSet(integersIn: 0..<10000))
        }
    }

    // new: zero iterations runs nothing and returns
    @Test func dispatchApplyZeroIterations() {
        let calls = Atomic<Int>(0)
        ParallelDispatch.apply(iterations: 0, threadCount: 4) { _ in
            calls.add(1, ordering: .relaxed)
        }
        #expect(calls.load(ordering: .relaxed) == 0)
    }
}
