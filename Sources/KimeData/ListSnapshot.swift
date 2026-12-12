import Foundation

/// Why a list snapshot could not be built (`ListSnapshot.init(validating:)`).
public enum ListSnapshotError: Error, Sendable, Equatable, CustomStringConvertible {
    case duplicateSection(index: Int)
    case duplicateItem(section: Int, item: Int)

    public var description: String {
        switch self {
        case .duplicateSection(let index): "Section \(index) repeats an earlier section identifier"
        case .duplicateItem(let section, let item): "Item \(item) of section \(section) repeats an earlier item identifier"
        }
    }
}

/// The identifiers of a sectioned list's sections and items at one point in time, modelled on
/// `NSDiffableDataSourceSnapshot`.
public struct ListSnapshot<SectionID: Hashable & Sendable, ItemID: Hashable & Sendable>: Sendable, Equatable {
    @usableFromInline var _sectionIdentifiers: [SectionID] = []
    @usableFromInline var items: [[ItemID]] = []
    @usableFromInline var sectionIndexes: [SectionID: Int] = [:]
    @usableFromInline var itemSections: [ItemID: SectionID] = [:]
    @usableFromInline var _reloadedItemIdentifiers: Set<ItemID> = []
    @usableFromInline var _reconfiguredItemIdentifiers: Set<ItemID> = []
    @usableFromInline var _reloadedSectionIdentifiers: Set<SectionID> = []

    @inlinable public var sectionIdentifiers: [SectionID] {
        _sectionIdentifiers
    }

    @inlinable public var reloadedItemIdentifiers: Set<ItemID> {
        _reloadedItemIdentifiers
    }

    @inlinable public var reconfiguredItemIdentifiers: Set<ItemID> {
        _reconfiguredItemIdentifiers
    }

    @inlinable public var reloadedSectionIdentifiers: Set<SectionID> {
        _reloadedSectionIdentifiers
    }

    @inlinable public init() {}

    /// Builds a snapshot of `sections` in order, throwing on any duplicate identifier.
    @inlinable public init(sections: [(section: SectionID, items: [ItemID])]) throws(ListSnapshotError) {
        _sectionIdentifiers.reserveCapacity(sections.count)
        items.reserveCapacity(sections.count)
        sectionIndexes.reserveCapacity(sections.count)
        itemSections.reserveCapacity(sections.reduce(0) { $0 + $1.items.count })
        for (sectionIndex, entry) in sections.enumerated() {
            guard sectionIndexes.updateValue(sectionIndex, forKey: entry.section) == nil else {
                throw .duplicateSection(index: sectionIndex)
            }
            for (itemIndex, item) in entry.items.enumerated() {
                guard itemSections.updateValue(entry.section, forKey: item) == nil else {
                    throw .duplicateItem(section: sectionIndex, item: itemIndex)
                }
            }
            _sectionIdentifiers.append(entry.section)
            items.append(entry.items)
        }
    }

    @inlinable public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs._sectionIdentifiers == rhs._sectionIdentifiers && lhs.items == rhs.items
            && lhs._reloadedItemIdentifiers == rhs._reloadedItemIdentifiers
            && lhs._reconfiguredItemIdentifiers == rhs._reconfiguredItemIdentifiers
            && lhs._reloadedSectionIdentifiers == rhs._reloadedSectionIdentifiers
    }

    // MARK: Queries

    @inlinable public var sectionCount: Int {
        _sectionIdentifiers.count
    }

    @inlinable public var itemCount: Int {
        itemSections.count
    }

    public var itemIdentifiers: [ItemID] {
        items.flatMap(\.self)
    }

    @inlinable public func itemCount(section: SectionID) -> Int {
        items[requireIndex(of: section)].count
    }

    @inlinable public func itemIdentifiers(section: SectionID) -> [ItemID] {
        items[requireIndex(of: section)]
    }

    @inlinable public func itemIdentifiers(sectionIndex: Int) -> [ItemID] {
        items[sectionIndex]
    }

    @inlinable package func numberOfItems(inSectionAt index: Int) -> Int {
        items[index].count
    }

    @inlinable package var itemIdentifiersBySection: [[ItemID]] {
        items
    }

    @inlinable package func itemIdentifier(section: Int, item: Int) -> ItemID? {
        guard section >= 0, section < items.count, item >= 0, item < items[section].count else { return nil }
        return items[section][item]
    }

    @inlinable public func sectionIdentifier(item: ItemID) -> SectionID? {
        itemSections[item]
    }

    @inlinable public func index(section: SectionID) -> Int? {
        sectionIndexes[section]
    }

    public func index(item: ItemID) -> Int? {
        guard let section = itemSections[item], let sectionIndex = sectionIndexes[section] else { return nil }
        return items[sectionIndex].firstIndex(of: item)
    }

    public func indexPath(item: ItemID) -> IndexPath? {
        guard let section = itemSections[item], let sectionIndex = sectionIndexes[section],
              let itemIndex = items[sectionIndex].firstIndex(of: item) else { return nil }
        return IndexPath(section: sectionIndex, item: itemIndex)
    }

    @inlinable public func itemIdentifier(indexPath: IndexPath) -> ItemID? {
        guard indexPath.count == 2 else { return nil }
        return itemIdentifier(section: indexPath[0], item: indexPath[1])
    }

    @inlinable public func contains(item: ItemID) -> Bool {
        itemSections[item] != nil
    }

    @inlinable public func contains(section: SectionID) -> Bool {
        sectionIndexes[section] != nil
    }

    // MARK: Items

    @inlinable public mutating func append(items: [ItemID], section: SectionID? = nil) {
        guard let sectionID = section ?? _sectionIdentifiers.last else {
            preconditionFailure("There are no sections to append items to")
        }
        let index = requireIndex(of: sectionID)
        register(items, in: sectionID)
        self.items[index].append(contentsOf: items)
    }

    public mutating func insert(items: [ItemID], before: ItemID) {
        insertItems(items, relativeTo: before, offset: 0)
    }

    public mutating func insert(items: [ItemID], after: ItemID) {
        insertItems(items, relativeTo: after, offset: 1)
    }

    public mutating func delete(items: [ItemID]) {
        var removedBySection: [Int: Set<ItemID>] = [:]
        for item in items {
            guard let section = itemSections.removeValue(forKey: item),
                  let index = sectionIndexes[section] else { continue }
            removedBySection[index, default: []].insert(item)
            _reloadedItemIdentifiers.remove(item)
            _reconfiguredItemIdentifiers.remove(item)
        }
        for (index, removed) in removedBySection {
            self.items[index].removeAll { removed.contains($0) }
        }
    }

    public mutating func deleteAllItems() {
        self = ListSnapshot()
    }

    public mutating func move(item: ItemID, before: ItemID) {
        moveItem(item, relativeTo: before, after: false)
    }

    public mutating func move(item: ItemID, after: ItemID) {
        moveItem(item, relativeTo: after, after: true)
    }

    public mutating func reload(items: [ItemID]) {
        markItems(items, verb: "reload", into: \._reloadedItemIdentifiers)
    }

    public mutating func reconfigure(items: [ItemID]) {
        markItems(items, verb: "reconfigure", into: \._reconfiguredItemIdentifiers)
    }

    // MARK: Sections

    @inlinable public mutating func append(sections: [SectionID]) {
        let start = _sectionIdentifiers.count
        for (offset, section) in sections.enumerated() {
            precondition(
                sectionIndexes.updateValue(start + offset, forKey: section) == nil,
                "Section identifiers must be unique: \(section) is already in the snapshot"
            )
        }
        _sectionIdentifiers.append(contentsOf: sections)
        items.append(contentsOf: repeatElement([], count: sections.count))
    }

    public mutating func insert(sections: [SectionID], before: SectionID) {
        insertSections(sections, at: requireIndex(of: before))
    }

    public mutating func insert(sections: [SectionID], after: SectionID) {
        insertSections(sections, at: requireIndex(of: after) + 1)
    }

    public mutating func delete(sections: [SectionID]) {
        let removed = Set(sections)
        guard _sectionIdentifiers.contains(where: removed.contains) else { return }
        var keptSections: [SectionID] = []
        var keptItems: [[ItemID]] = []
        for (index, section) in _sectionIdentifiers.enumerated() {
            if removed.contains(section) {
                for item in items[index] {
                    itemSections.removeValue(forKey: item)
                    _reloadedItemIdentifiers.remove(item)
                    _reconfiguredItemIdentifiers.remove(item)
                }
                _reloadedSectionIdentifiers.remove(section)
            } else {
                keptSections.append(section)
                keptItems.append(items[index])
            }
        }
        _sectionIdentifiers = keptSections
        items = keptItems
        rebuildSectionIndexes()
    }

    public mutating func move(section: SectionID, before: SectionID) {
        moveSection(section, relativeTo: before, after: false)
    }

    public mutating func move(section: SectionID, after: SectionID) {
        moveSection(section, relativeTo: after, after: true)
    }

    public mutating func reload(sections: [SectionID]) {
        for section in sections {
            _ = requireIndex(of: section)
            _reloadedSectionIdentifiers.insert(section)
        }
    }

    @inlinable public var withoutMarks: ListSnapshot {
        guard hasMarks else { return self }
        var copy = self
        copy._reloadedItemIdentifiers = []
        copy._reconfiguredItemIdentifiers = []
        copy._reloadedSectionIdentifiers = []
        return copy
    }

    @inlinable package var hasMarks: Bool {
        !_reloadedItemIdentifiers.isEmpty || !_reconfiguredItemIdentifiers.isEmpty || !_reloadedSectionIdentifiers
            .isEmpty
    }

    // MARK: Internal

    @inlinable func requireIndex(of section: SectionID) -> Int {
        guard let index = sectionIndexes[section] else {
            preconditionFailure("Invalid section identifier, not in the snapshot: \(section)")
        }
        return index
    }

    private func requirePosition(of item: ItemID) -> (SectionID, Int, Int) {
        guard let section = itemSections[item], let sectionIndex = sectionIndexes[section],
              let itemIndex = items[sectionIndex].firstIndex(of: item) else {
            preconditionFailure("Invalid item identifier, not in the snapshot: \(item)")
        }
        return (section, sectionIndex, itemIndex)
    }

    @inlinable mutating func register(_ newItems: [ItemID], in section: SectionID) {
        let needed = itemSections.count + newItems.count
        if newItems.count > 1, needed > itemSections.capacity {
            itemSections.reserveCapacity(Swift.max(needed, 2 * itemSections.count))
        }
        for item in newItems {
            precondition(
                itemSections.updateValue(section, forKey: item) == nil,
                "Item identifiers must be unique: \(item) is already in the snapshot"
            )
        }
    }

    private mutating func insertItems(_ newItems: [ItemID], relativeTo item: ItemID, offset: Int) {
        let (sectionID, sectionIndex, itemIndex) = requirePosition(of: item)
        register(newItems, in: sectionID)
        items[sectionIndex].insert(contentsOf: newItems, at: itemIndex + offset)
    }

    private mutating func markItems(
        _ targets: [ItemID],
        verb: String,
        into keyPath: WritableKeyPath<Self, Set<ItemID>>
    ) {
        for item in targets {
            precondition(
                itemSections[item] != nil,
                "Attempted to \(verb) item identifier that does not exist in the snapshot: \(item)"
            )
            self[keyPath: keyPath].insert(item)
        }
    }

    private mutating func insertSections(_ newSections: [SectionID], at index: Int) {
        for section in newSections {
            precondition(
                sectionIndexes[section] == nil,
                "Section identifiers must be unique: \(section) is already in the snapshot"
            )
        }
        precondition(Set(newSections).count == newSections.count, "Section identifiers must be unique")
        _sectionIdentifiers.insert(contentsOf: newSections, at: index)
        items.insert(contentsOf: Array(repeating: [], count: newSections.count), at: index)
        rebuildSectionIndexes()
    }

    private mutating func rebuildSectionIndexes() {
        sectionIndexes.removeAll(keepingCapacity: true)
        for (index, section) in _sectionIdentifiers.enumerated() {
            sectionIndexes[section] = index
        }
    }

    private mutating func moveItem(_ item: ItemID, relativeTo otherItem: ItemID, after: Bool) {
        precondition(item != otherItem, "Cannot move an item relative to itself")
        let (_, fromSection, fromIndex) = requirePosition(of: item)
        items[fromSection].remove(at: fromIndex)
        let (otherSectionID, toSection, otherIndex) = requirePosition(of: otherItem)
        items[toSection].insert(item, at: after ? otherIndex + 1 : otherIndex)
        itemSections[item] = otherSectionID
    }

    private mutating func moveSection(_ section: SectionID, relativeTo otherSection: SectionID, after: Bool) {
        precondition(section != otherSection, "Cannot move a section relative to itself")
        let from = requireIndex(of: section)
        let otherIndex = requireIndex(of: otherSection)
        let movedItems = items.remove(at: from)
        _sectionIdentifiers.remove(at: from)
        let other = otherIndex > from ? otherIndex - 1 : otherIndex
        let to = after ? other + 1 : other
        _sectionIdentifiers.insert(section, at: to)
        items.insert(movedItems, at: to)
        rebuildSectionIndexes()
    }
}

public extension ListSnapshot {
    mutating func appendSections(_ sections: [SectionID]) {
        append(sections: sections)
    }

    mutating func appendItems(_ items: [ItemID], to section: SectionID? = nil) {
        append(items: items, section: section)
    }

    mutating func deleteItems(_ items: [ItemID]) {
        delete(items: items)
    }

    mutating func deleteSections(_ sections: [SectionID]) {
        delete(sections: sections)
    }

    mutating func reloadItems(_ items: [ItemID]) {
        reload(items: items)
    }

    mutating func reloadSections(_ sections: [SectionID]) {
        reload(sections: sections)
    }

    mutating func reconfigureItems(_ items: [ItemID]) {
        reconfigure(items: items)
    }

    mutating func moveItem(_ item: ItemID, before other: ItemID) {
        move(item: item, before: other)
    }

    mutating func moveItem(_ item: ItemID, after other: ItemID) {
        move(item: item, after: other)
    }

    mutating func moveSection(_ section: SectionID, before other: SectionID) {
        move(section: section, before: other)
    }

    mutating func moveSection(_ section: SectionID, after other: SectionID) {
        move(section: section, after: other)
    }

    mutating func insertItems(_ items: [ItemID], before item: ItemID) {
        insert(items: items, before: item)
    }

    mutating func insertItems(_ items: [ItemID], after item: ItemID) {
        insert(items: items, after: item)
    }

    mutating func insertSections(_ sections: [SectionID], before section: SectionID) {
        insert(
            sections: sections,
            before: section
        )
    }

    mutating func insertSections(_ sections: [SectionID], after section: SectionID) {
        insert(
            sections: sections,
            after: section
        )
    }

    func itemIdentifiers(in section: SectionID) -> [ItemID] {
        itemIdentifiers(section: section)
    }

    func itemIdentifier(at indexPath: IndexPath) -> ItemID? {
        itemIdentifier(indexPath: indexPath)
    }

    func indexPath(for item: ItemID) -> IndexPath? {
        indexPath(item: item)
    }
}
