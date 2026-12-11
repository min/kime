import Foundation
@testable import KimeData
import Testing

private struct FetchFailed: Error {}

/// Upstream has no tests for ASBatchContext; expected values follow Source/Details/ASBatchContext.mm.
@Suite struct BatchContextTests {
    // new: -init starts in ASBatchContextStateCompleted
    @Test func startsCompleted() {
        let context = BatchContext()
        #expect(context.state == .completed)
        #expect(!context.isFetching)
        #expect(!context.isCancelled)
    }

    // new: -beginBatchFetching / -completeBatchFetching:
    @Test func beginAndComplete() {
        let context = BatchContext()
        context.begin()
        #expect(context.state == .fetching)
        #expect(context.isFetching)
        context.complete(didComplete: true)
        #expect(context.state == .completed)
        #expect(!context.isFetching)
    }

    // new: -completeBatchFetching:NO leaves the state alone
    @Test func completeWithoutCompletionDoesNothing() {
        let context = BatchContext()
        context.begin()
        context.complete(didComplete: false)
        #expect(context.state == .fetching)

        let idle = BatchContext()
        idle.complete(didComplete: false)
        #expect(idle.state == .completed)
    }

    // new: -cancelBatchFetching, then begin and complete again
    @Test func cancelAndRestart() {
        let context = BatchContext()
        context.begin()
        context.cancel()
        #expect(context.state == .cancelled)
        #expect(context.isCancelled)
        #expect(!context.isFetching)

        context.begin()
        #expect(context.isFetching)
        #expect(!context.isCancelled)

        context.cancel()
        context.complete(didComplete: true)
        #expect(context.state == .completed)
    }

    // new: performBatchFetch completes with the operation's result
    @Test func performBatchFetchCompletes() async {
        let context = BatchContext()
        await context.perform {
            #expect(context.isFetching)
            return true
        }
        #expect(context.state == .completed)
    }

    // new: performBatchFetch returning false leaves the context fetching (as -completeBatchFetching:NO)
    @Test func performBatchFetchNotCompleted() async {
        let context = BatchContext()
        await context.perform { false }
        #expect(context.state == .fetching)
    }

    // new: performBatchFetch cancels the context when the operation throws
    @Test func performBatchFetchThrowing() async {
        let context = BatchContext()
        await #expect(throws: FetchFailed.self) {
            try await context.perform { throw FetchFailed() }
        }
        #expect(context.state == .cancelled)
    }

    // new: performBatchFetch cancels the context when the task is cancelled during the operation
    @Test func performBatchFetchTaskCancelled() async {
        let context = BatchContext()
        let (started, startedContinuation) = AsyncStream<Void>.makeStream()
        let task = Task {
            try await context.perform {
                startedContinuation.yield()
                try await Task.sleep(for: .seconds(60))
                return true
            }
        }
        for await _ in started {
            break
        }
        task.cancel()
        _ = await task.result
        #expect(context.state == .cancelled)
    }

    // new: waitUntilNotFetching returns at once when not fetching
    @Test func waitWhenIdleReturnsImmediately() async {
        let context = BatchContext()
        await context.waitUntilNotFetching()
        context.begin()
        context.cancel()
        await context.waitUntilNotFetching()
    }

    // new: waitUntilNotFetching resumes on completion and on cancellation
    @Test func waitResumesOnCompleteAndCancel() async {
        for finish in [true, false] {
            let context = BatchContext()
            context.begin()
            async let waited: Void = context.waitUntilNotFetching()
            if finish {
                context.complete(didComplete: true)
            } else {
                context.cancel()
            }
            await waited
            #expect(!context.isFetching)
        }
    }

    // new: a cancelled waiter returns even though the context is still fetching
    @Test func cancelledWaiterReturns() async {
        let context = BatchContext()
        context.begin()
        let waiter = Task { await context.waitUntilNotFetching() }
        waiter.cancel()
        await waiter.value
        #expect(context.isFetching)
    }

    // new: the context is safe to drive from many tasks at once (run under TSan in the impl pass)
    @Test func concurrentUse() async {
        let context = BatchContext()
        await withTaskGroup(of: Void.self) { group in
            for i in 0..<200 {
                group.addTask {
                    switch i % 3 {
                    case 0: context.begin()
                    case 1: context.complete(didComplete: true)
                    default: context.cancel()
                    }
                    _ = context.isFetching
                }
            }
        }
        context.complete(didComplete: true)
        #expect(context.state == .completed)
    }
}
