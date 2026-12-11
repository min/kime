import KimeCore
import Synchronization
import UIKit

/// Finds the node backing a view or layer without associated objects.
package enum NodeLookup {
    /// The node backing `layer`.
    @MainActor package static func node(for layer: CALayer) -> Node? {
        if let displayLayer = layer as? NodeLayer {
            return displayLayer.associatedNode
        }
        guard let record = records[ObjectIdentifier(layer)], record.layer === layer else { return nil }
        return record.node
    }

    /// The node backing `view`.
    @MainActor package static func node(for view: UIView) -> Node? {
        if let displayView = view as? NodeView {
            return displayView.resolvedNode
        }
        return node(for: view.layer)
    }

    /// Links a loaded view/layer to its node (or unlinks when `node` is nil).
    @MainActor package static func setNode(_ node: Node?, for layer: CALayer, view: UIView?) {
        if let displayView = view as? NodeView {
            displayView.associatedNode = node
            if node == nil {
                displayView.keepaliveNode = nil
            }
        }
        if let displayLayer = layer as? NodeLayer {
            displayLayer.associatedNode = node
        } else if node != nil || records[ObjectIdentifier(layer)] != nil {
            withRecord(for: layer) { $0.node = node }
        }
    }

    @MainActor private static var records: [ObjectIdentifier: LayerRecord] = [:]
    @MainActor private static var purgeThreshold = 64

    /// Per-layer side-table state (main thread only).
    package struct LayerRecord {
        package weak var layer: CALayer?
        package weak var node: Node?
        package var currentTransaction: AsyncTransaction?
        package var pendingTransactions: [AsyncTransaction] = []
        package var isAsyncTransactionContainer = false
        package var delegateProxy: LayerDelegateProxy?
    }

    /// The record for `layer` if one exists (`NodeLayer` stores its own inline).
    @MainActor package static func existingRecord(for layer: CALayer) -> LayerRecord? {
        if let displayLayer = layer as? NodeLayer {
            return displayLayer.lookupRecord
        }
        guard let record = records[ObjectIdentifier(layer)], record.layer === layer else { return nil }
        return record
    }

    /// Removes a side-table record whose layer has deallocated.
    @MainActor package static func discardRecordIfLayerGone(withIdentifier id: ObjectIdentifier) {
        if let record = records[id], record.layer == nil {
            records[id] = nil
        }
    }

    /// Main-thread access to the record for `layer`, created on demand.
    @MainActor package static func withRecord<R>(for layer: CALayer, _ body: (inout LayerRecord) -> R) -> R {
        if let displayLayer = layer as? NodeLayer {
            return body(&displayLayer.lookupRecord)
        }
        let key = ObjectIdentifier(layer)
        var record: LayerRecord
        if let existing = records[key], existing.layer === layer {
            record = existing
        } else {
            if records.count >= purgeThreshold {
                records = records.filter { $0.value.layer != nil }
                purgeThreshold = max(64, records.count * 2)
            }
            record = LayerRecord(layer: layer)
        }
        let result = body(&record)
        records[key] = record
        return result
    }
}
