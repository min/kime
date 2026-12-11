import CoreGraphics
import Foundation
import KimeCore
import KimeData
import KimeLayout
import Synchronization

public typealias CellElement = CollectionElement<CellElementPayload>
public typealias CellElementMap = ElementMap<CellElementPayload>
public typealias CellLayoutContext = CollectionLayoutContext<CellElementPayload>
public typealias CellLayoutState = CollectionLayoutState<CellElementPayload>

/// The thread-safe node-related state of a `CellElement`.
public final class CellElementPayload: Sendable {
    private struct State {
        var cellFactory: CellFactory?
        var node: CellNode?
        var constrainedSize: SizeRange
        var traitCollection: TraitCollection
        weak var owningNode: (any RangeManagingNode)?
    }

    public let elementID: ElementID
    public let supplementaryElementKind: String?
    public let nodeModel: (any Sendable)?

    private let state: Mutex<State>

    public init(
        elementID: ElementID,
        supplementaryElementKind: String?,
        nodeModel: (any Sendable)?,
        cellFactory: @escaping CellFactory,
        constrainedSize: SizeRange,
        owningNode: (any RangeManagingNode)?,
        traitCollection: TraitCollection
    ) {
        self.elementID = elementID
        self.supplementaryElementKind = supplementaryElementKind
        self.nodeModel = nodeModel
        state = Mutex(State(
            cellFactory: cellFactory,
            node: nil,
            constrainedSize: constrainedSize,
            traitCollection: traitCollection,
            owningNode: owningNode
        ))
    }

    /// The element's node, allocated once from the cell factory on first access.
    public var node: CellNode {
        state.withLock { state -> CellNode in
            if let node = state.node {
                return node
            }
            guard let factory = state.cellFactory else {
                fatalError("CellElementPayload missing cellFactory before allocation")
            }
            state.cellFactory = nil
            let node = factory()
            node.setCollectionElement(CellElementReference(payload: self))
            node.propagateTraitCollection(state.traitCollection)
            node.nodeModel = nodeModel
            state.node = node
            return node
        }
    }

    public var nodeIfAllocated: CellNode? {
        state.withLock { $0.node }
    }

    public var constrainedSize: SizeRange {
        get { state.withLock { $0.constrainedSize } }
        set { state.withLock { $0.constrainedSize = newValue } }
    }

    public var traitCollection: TraitCollection {
        get { state.withLock { $0.traitCollection } }
        set {
            let node = state.withLock { state -> CellNode? in
                guard state.traitCollection != newValue else { return nil }
                state.traitCollection = newValue
                return state.node
            }
            node?.propagateTraitCollection(newValue)
        }
    }

    public var owningNode: (any RangeManagingNode)? {
        state.withLock { $0.owningNode }
    }
}

public extension CollectionElement where Payload == CellElementPayload {
    static func make(
        nodeModel: (any Sendable)?,
        cellFactory: @escaping CellFactory,
        supplementaryElementKind: String?,
        constrainedSize: SizeRange,
        owningNode: (any RangeManagingNode)?,
        traitCollection: TraitCollection
    ) -> CellElement {
        let id = ElementID()
        let payload = CellElementPayload(
            elementID: id,
            supplementaryElementKind: supplementaryElementKind,
            nodeModel: nodeModel,
            cellFactory: cellFactory,
            constrainedSize: constrainedSize,
            owningNode: owningNode,
            traitCollection: traitCollection
        )
        return CellElement(id: id, supplementaryElementKind: supplementaryElementKind, payload: payload)
    }

    var node: CellNode {
        payload.node
    }

    var nodeIfAllocated: CellNode? {
        payload.nodeIfAllocated
    }
}

/// A cell node's weak back-reference to its element.
package struct CellElementReference: Sendable {
    package let elementID: ElementID
    package let supplementaryElementKind: String?
    package weak var payload: CellElementPayload?

    package init(payload: CellElementPayload) {
        elementID = payload.elementID
        supplementaryElementKind = payload.supplementaryElementKind
        self.payload = payload
    }

    package var element: CellElement? {
        payload.map { CellElement(id: elementID, supplementaryElementKind: supplementaryElementKind, payload: $0) }
    }
}

/// Context available to node blocks while the data controller allocates nodes.
public enum CellNodeAllocation {
    @TaskLocal public static var maxConstrainedSize: CGSize?
}
