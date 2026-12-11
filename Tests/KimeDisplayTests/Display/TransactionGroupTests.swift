import Foundation
@testable import KimeDisplay
import KimeUITestSupport
import QuartzCore
import Testing

// Group: D (display). New tests for `AsyncTransaction`, `AsyncTransactionGroup.main` and CALayer
// transaction containers (upstream _ASAsyncTransaction, _ASAsyncTransactionGroup,
// _ASAsyncTransactionContainer have no direct tests beyond ASTransactionTests' lifetime checks).

/// Completion records: (operation index, canceled, ran on main).
private struct CompletionRecord: Sendable, Equatable {
    let index: Int?
    let canceled: Bool
    let onMain: Bool
}

@Suite @MainActor struct TransactionGroupTests {
    // new: operations run off the main thread; their completions run on main, in the order the
    // operations were added (not the order they finished), after commit; then the transaction completes
    @Test func operationsRunOffMainAndCompletionsRunOnMainInAddOrder() {
        let operationThreads = CallRecorder<Bool>()
        let completions = CallRecorder<CompletionRecord>()
        let transactionCompletions = CallRecorder<Bool>()
        let transaction = AsyncTransaction { _, canceled in
            transactionCompletions.append(canceled)
        }

        let count = 4
        for index in 0..<count {
            transaction.addOperation(queue: .global(qos: .userInitiated), block: {
                operationThreads.append(Thread.isMainThread)
                // Earlier operations take longer, so they finish last.
                Thread.sleep(forTimeInterval: Double(count - index) * 0.01)
                return index
            }, completion: { value, canceled in
                completions.append(CompletionRecord(
                    index: value as? Int,
                    canceled: canceled,
                    onMain: Thread.isMainThread
                ))
            })
        }
        #expect(transaction.state == .open)
        transaction.commit()

        #expect(runRunLoop(until: { transaction.state == .complete }))
        #expect(operationThreads.values == Array(repeating: false, count: count))
        #expect(completions.values == (0..<count).map { CompletionRecord(index: $0, canceled: false, onMain: true) })
        #expect(transactionCompletions.values == [false])
    }

    // new: completions are not applied before commit, even when every operation has finished
    @Test func completionsWaitForCommit() {
        let finished = Counter()
        let completions = CallRecorder<Int?>()
        let transaction = AsyncTransaction()
        transaction.addOperation(queue: .global(), block: {
            finished.increment()
            return 1
        }, completion: { value, _ in
            completions.append(value as? Int)
        })

        #expect(runRunLoop(until: { finished.count == 1 }))
        runRunLoop(for: 0.05)
        #expect(completions.count == 0)
        #expect(transaction.state == .open)

        transaction.commit()
        #expect(runRunLoop(until: { transaction.state == .complete }))
        #expect(completions.values == [1])
    }

    // new: a committed transaction without operations completes
    @Test func emptyTransactionCompletesOnCommit() {
        let transactionCompletions = CallRecorder<Bool>()
        let transaction = AsyncTransaction { _, canceled in transactionCompletions.append(canceled) }
        transaction.commit()
        #expect(runRunLoop(until: { transaction.state == .complete }))
        #expect(transactionCompletions.values == [false])
    }

    // new: cancel() skips operations that have not started; every operation completion receives canceled = true
    @Test func cancelDeliversCanceledToCompletions() {
        let queue = DispatchQueue(label: "TransactionGroupTests.cancel")
        queue.suspend()
        let ran = Counter()
        let completions = CallRecorder<CompletionRecord>()
        let transactionCompletions = CallRecorder<Bool>()
        let transaction = AsyncTransaction { _, canceled in transactionCompletions.append(canceled) }

        for index in 0..<3 {
            transaction.addOperation(queue: queue, block: {
                ran.increment()
                return index
            }, completion: { value, canceled in
                completions.append(CompletionRecord(
                    index: value as? Int,
                    canceled: canceled,
                    onMain: Thread.isMainThread
                ))
            })
        }
        transaction.commit()
        transaction.cancel()
        #expect(transaction.state == .canceled)
        queue.resume()

        #expect(runRunLoop(until: { completions.count == 3 }))
        runRunLoop(for: 0.05)
        #expect(ran.count == 0)
        #expect(completions.values.allSatisfy { $0.canceled && $0.onMain })
        #expect(transactionCompletions.values.allSatisfy { $0 })
    }

    // new: waitUntilComplete() blocks the main thread until every operation finished and runs the completions
    @Test func waitUntilCompleteBlocksUntilDone() {
        let completions = CallRecorder<Int?>()
        let transactionCompletions = CallRecorder<Bool>()
        let transaction = AsyncTransaction { _, canceled in transactionCompletions.append(canceled) }
        transaction.addOperation(queue: .global(), block: {
            Thread.sleep(forTimeInterval: 0.1)
            return 7
        }, completion: { value, _ in
            completions.append(value as? Int)
        })
        transaction.commit()

        transaction.waitUntilComplete()

        #expect(transaction.state == .complete)
        #expect(completions.values == [7])
        #expect(transactionCompletions.values == [false])
    }

    // new: completed() resumes once the transaction completed
    @Test func completedResumesAfterCompletion() async {
        let transaction = AsyncTransaction()
        transaction.addOperation(queue: .global(), block: { nil }, completion: nil)
        transaction.commit()
        await transaction.completed()
        #expect(transaction.state == .complete)
    }

    // new: the main transaction group commits a container's transaction at the end of the main
    // run-loop turn: operations added in one turn share one transaction, nothing is applied before
    // the turn ends, and all results are applied together
    @Test func mainGroupCommitsContainerTransactionsAtEndOfRunLoopTurn() {
        let container = CALayer()
        container.isAsyncTransactionContainer = true
        let sublayer = CALayer()
        container.addSublayer(sublayer)
        #expect(sublayer.parentTransactionContainer === container)

        let transaction = container.asyncTransaction
        #expect(container.asyncTransaction === transaction, "one open transaction per container and turn")
        #expect(container.asyncTransactionContainerState == .pendingTransactions)

        let slowFinished = Counter()
        let applied = CallRecorder<String>()
        let fastSawSlowFinished = CallRecorder<Bool>()
        transaction.addOperation(queue: .global(), block: { "fast" }, completion: { value, _ in
            fastSawSlowFinished.append(slowFinished.count == 1)
            applied.append(value as? String ?? "")
        })
        transaction.addOperation(queue: .global(), block: {
            Thread.sleep(forTimeInterval: 0.05)
            slowFinished.increment()
            return "slow"
        }, completion: { value, _ in
            applied.append(value as? String ?? "")
        })

        // Still inside this run-loop turn: the operations may finish, but nothing is applied.
        Thread.sleep(forTimeInterval: 0.1)
        #expect(transaction.state == .open)
        #expect(applied.count == 0)

        #expect(runRunLoop(until: { transaction.state == .complete }))
        #expect(applied.values == ["fast", "slow"])
        #expect(fastSawSlowFinished.values == [true])
        #expect(container.asyncTransactionContainerState == .noTransactions)
    }

    // new: a container's state goes pendingTransactions → noTransactions as its transaction completes
    @Test func containerStateGoesFromPendingToNoTransactions() {
        let container = CALayer()
        container.isAsyncTransactionContainer = true
        #expect(container.isAsyncTransactionContainer)
        #expect(container.asyncTransactionContainerState == .noTransactions)

        let transaction = container.asyncTransaction
        transaction.addOperation(queue: .global(), block: { nil }, completion: nil)
        #expect(container.asyncTransactionContainerState == .pendingTransactions)

        #expect(runRunLoop(until: { container.asyncTransactionContainerState == .noTransactions }))
        #expect(transaction.state == .complete)
        #expect(container.currentAsyncTransaction == nil)
    }

    // new: cancelAsyncTransactions() cancels the container's committed and open transactions
    @Test func cancelAsyncTransactionsCancelsPendingTransactions() {
        let queue = DispatchQueue(label: "TransactionGroupTests.cancelAsyncTransactions")
        queue.suspend()
        let container = CALayer()
        container.isAsyncTransactionContainer = true

        let completions = CallRecorder<Bool>()
        let transaction = container.asyncTransaction
        transaction.addOperation(
            queue: queue,
            block: { 1 },
            completion: { _, canceled in completions.append(canceled) }
        )

        // Let the main group commit the transaction at the end of this turn.
        #expect(runRunLoop(until: { transaction.state == .committed }))
        #expect(container.asyncTransactionContainerState == .pendingTransactions)

        container.cancelAsyncTransactions()
        queue.resume()

        #expect(runRunLoop(until: { completions.count == 1 }))
        #expect(completions.values == [true])
        #expect(transaction.state == .canceled || transaction.state == .complete)
        #expect(runRunLoop(until: { container.asyncTransactionContainerState == .noTransactions }))
    }
}
