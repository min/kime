import Foundation

/// A section of identifiable items for `KimeCollectionView(sections:...)`.
public struct KimeSection<ID: Hashable & Sendable, Item: Identifiable & Sendable>: Identifiable, Sendable
    where Item.ID: Sendable {
    /// Stable identifier for this section.
    public let id: ID
    /// Ordered items belonging to this section.
    public var items: [Item]

    /// Creates a section with an identifier and its items.
    public init(_ id: ID, items: [Item]) {
        self.id = id
        self.items = items
    }
}

extension KimeSection: Equatable where Item: Equatable {}
