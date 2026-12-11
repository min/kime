import Foundation
import Synchronization

/// An identifier for a collection element, unique for the lifetime of the process.
public struct ElementID: Hashable, Sendable, CustomStringConvertible {
    @usableFromInline package let rawValue: UInt64

    /// A new, never-before-used ID.
    public init() {
        rawValue = nextElementID.add(1, ordering: .relaxed).oldValue
    }

    /// Inlinable (instead of synthesised) so that element sets and maps in KimeLists hash IDs
    /// without a cross-module call.
    @inlinable public static func == (lhs: ElementID, rhs: ElementID) -> Bool {
        lhs.rawValue == rhs.rawValue
    }

    @inlinable public func hash(into hasher: inout Hasher) {
        hasher.combine(rawValue)
    }

    public var description: String {
        "Element#\(rawValue)"
    }
}

private let nextElementID = Atomic<UInt64>(1)

/// An item or supplementary element of a collection.
///
/// Generic over its payload: KimeLists stores the cell node block, the lazily created node, the
/// constrained size and the trait collection there. Equality and hashing use `id` only.
public struct CollectionElement<Payload: Sendable>: Sendable, Identifiable, Hashable {
    public let id: ElementID

    /// The supplementary kind, or `nil` for an item (cell).
    public let supplementaryElementKind: String?

    public let payload: Payload

    /// Creates an element with a fresh `id`.
    @inlinable public init(supplementaryElementKind: String? = nil, payload: Payload) {
        self.init(id: ElementID(), supplementaryElementKind: supplementaryElementKind, payload: payload)
    }

    @inlinable public init(id: ElementID, supplementaryElementKind: String? = nil, payload: Payload) {
        self.id = id
        self.supplementaryElementKind = supplementaryElementKind
        self.payload = payload
    }

    /// Whether this element is an item rather than a supplementary element.
    @inlinable public var isCell: Bool {
        supplementaryElementKind == nil
    }

    @inlinable public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.id == rhs.id
    }

    @inlinable public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
