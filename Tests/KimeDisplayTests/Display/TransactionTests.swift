import Foundation
@testable import KimeDisplay
import KimeUITestSupport
import QuartzCore
import Testing

// Upstream: Tests/ASTransactionTests.mm.
//
// Group: D (display).

@Suite @MainActor struct TransactionTests {
    // upstream: ASTransactionTests.testWeak
    @Test func weakTransaction() {
        weak var weakTransaction: AsyncTransaction?
        autoreleasepool {
            var layer: CALayer? = CALayer()
            let transaction = layer!.asyncTransaction
            weakTransaction = transaction
            layer = nil
            _ = layer
        }

        // held by main transaction group
        #expect(weakTransaction != nil)

        // run so that transaction group drains.
        runRunLoop(for: 0.1)

        #expect(weakTransaction == nil)
    }

    // upstream: ASTransactionTests.testWeakWhenCancelled
    @Test func weakTransactionWhenCancelled() {
        weak var weakTransaction: AsyncTransaction?
        autoreleasepool {
            var layer: CALayer? = CALayer()
            let transaction = layer!.asyncTransaction
            weakTransaction = transaction
            layer!.cancelAsyncTransactions()
            layer = nil
            _ = layer
        }

        #expect(weakTransaction == nil)
    }

    // upstream: ASTransactionTests.testWeakWithSingleOperation
    @Test func weakTransactionWithSingleOperation() {
        weak var weakTransaction: AsyncTransaction?
        autoreleasepool {
            var layer: CALayer? = CALayer()
            let transaction = layer!.asyncTransaction
            transaction.addOperation(priority: 1, queue: .main, block: { nil }, completion: { _, _ in })
            weakTransaction = transaction
            layer = nil
            _ = layer
        }

        // held by main transaction group
        #expect(weakTransaction != nil)

        // run so that transaction group drains.
        runRunLoop(for: 0.1)

        #expect(weakTransaction == nil)
    }
}
