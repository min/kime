import KimeCore
import UIKit

/// Whether a container has outstanding transactions.
public enum AsyncTransactionContainerState: Sendable, Equatable {
    case noTransactions
    case pendingTransactions
}

extension CALayer {
    /// Whether this layer groups the transactions of its sublayer tree. Default false.
    @MainActor public var isAsyncTransactionContainer: Bool {
        get { NodeLookup.existingRecord(for: self)?.isAsyncTransactionContainer ?? false }
        set { NodeLookup.withRecord(for: self) { $0.isAsyncTransactionContainer = newValue } }
    }

    /// Whether the container has pending asynchronous display transactions.
    @MainActor public var asyncTransactionContainerState: AsyncTransactionContainerState {
        (NodeLookup.existingRecord(for: self)?.pendingTransactions.isEmpty ?? true)
            ? .noTransactions
            : .pendingTransactions
    }

    /// Cancels every pending transaction of this container.
    @MainActor public func cancelAsyncTransactions() {
        currentAsyncTransaction?.commit()
        currentAsyncTransaction = nil
        for transaction in NodeLookup.existingRecord(for: self)?.pendingTransactions ?? [] {
            transaction.cancel()
        }
    }

    /// The open transaction for this layer, created on demand and registered with `AsyncTransactionGroup.main`.
    @MainActor package var asyncTransaction: AsyncTransaction {
        let transaction: AsyncTransaction
        if let current = currentAsyncTransaction {
            transaction = current
        } else {
            let weakLayer = WeakLayerBox(self)
            let layerID = ObjectIdentifier(self)
            transaction = AsyncTransaction { completedTransaction, _ in
                guard let self = weakLayer.layer else {
                    NodeLookup.discardRecordIfLayerGone(withIdentifier: layerID)
                    return
                }
                NodeLookup.withRecord(for: self) { record in
                    record.pendingTransactions.removeAll { $0 === completedTransaction }
                }
                self.asyncTransactionContainerDidComplete(completedTransaction)
            }
            NodeLookup.withRecord(for: self) { record in
                record.pendingTransactions.append(transaction)
                record.currentTransaction = transaction
            }
            asyncTransactionContainerWillBegin(transaction)
        }
        AsyncTransactionGroup.main.addTransactionContainer(self)
        return transaction
    }

    /// The nearest container among this layer and its superlayers.
    @MainActor package var parentTransactionContainer: CALayer? {
        var containerLayer: CALayer? = self
        while let candidate = containerLayer, !candidate.isAsyncTransactionContainer {
            containerLayer = candidate.superlayer
        }
        return containerLayer
    }

    /// The current asynchronous display transaction, if one exists.
    @MainActor package var currentAsyncTransaction: AsyncTransaction? {
        get { NodeLookup.existingRecord(for: self)?.currentTransaction }
        set {
            guard newValue != nil || NodeLookup.existingRecord(for: self) != nil else { return }
            NodeLookup.withRecord(for: self) { $0.currentTransaction = newValue }
        }
    }

    @MainActor package func asyncTransactionContainerWillBegin(_ transaction: AsyncTransaction) {}
    @MainActor package func asyncTransactionContainerDidComplete(_ transaction: AsyncTransaction) {}
}

@MainActor private final class WeakLayerBox {
    weak var layer: CALayer?
    init(_ layer: CALayer) {
        self.layer = layer
    }
}

public extension UIView {
    /// Forwards to the layer.
    var isAsyncTransactionContainer: Bool {
        get { layer.isAsyncTransactionContainer }
        set { layer.isAsyncTransactionContainer = newValue }
    }

    /// Forwards to the layer.
    var asyncTransactionContainerState: AsyncTransactionContainerState {
        layer.asyncTransactionContainerState
    }

    /// Forwards to the layer.
    func cancelAsyncTransactions() {
        layer.cancelAsyncTransactions()
    }
}
