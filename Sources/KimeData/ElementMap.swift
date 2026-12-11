import Foundation
import KimeCore
import Synchronization

/// Identifies an element-map snapshot.
@usableFromInline package struct ElementMapVersion: Hashable, Sendable {
    package let rawValue: UInt64

    @usableFromInline package init() {
        rawValue = nextElementMapVersion.add(1, ordering: .relaxed).oldValue
    }
}

private let nextElementMapVersion = Atomic<UInt64>(1)

/// A two-index item position as plain integers, cheaper to hash and compare than `IndexPath`.
@usableFromInline package struct ItemPosition: Hashable, Comparable, Sendable {
    @usableFromInline package var section: Int
    @usableFromInline package var item: Int

    @inlinable package init(section: Int, item: Int) {
        self.section = section
        self.item = item
    }

    @inlinable package init(_ indexPath: IndexPath) {
        self.init(section: indexPath.sectionIndex, item: indexPath.itemIndex)
    }

    @inlinable package var indexPath: IndexPath {
        IndexPath(section: section, item: item)
    }

    @inlinable package static func < (lhs: ItemPosition, rhs: ItemPosition) -> Bool {
        lhs.section != rhs.section ? lhs.section < rhs.section : lhs.item < rhs.item
    }

    @inlinable package static func == (lhs: ItemPosition, rhs: ItemPosition) -> Bool {
        lhs.section == rhs.section && lhs.item == rhs.item
    }

    @inlinable package func hash(into hasher: inout Hasher) {
        hasher.combine(section)
        hasher.combine(item)
    }
}

/// An immutable snapshot of a collection's items and supplementary elements.
public struct ElementMap<Payload: Sendable>: Sendable, Sequence {
    public typealias Element = CollectionElement<Payload>
    public typealias SupplementaryElements = [String: [IndexPath: Element]]

    @usableFromInline let storage: Storage

    @usableFromInline final class Storage: Sendable {
        @usableFromInline let sections: [Section]
        @usableFromInline let sectionsOfItems: [[Element]]
        @usableFromInline let supplementaryElements: SupplementaryElements
        @usableFromInline let itemLocations: [ElementID: ItemPosition]
        @usableFromInline let supplementaryLocations: [ElementID: IndexPath]
        @usableFromInline let storesDuplicates: Bool
        @usableFromInline let version: ElementMapVersion

        @inlinable init(
            sections: [Section],
            sectionsOfItems: [[Element]],
            supplementaryElements: SupplementaryElements,
            itemLocations: [ElementID: ItemPosition],
            supplementaryLocations: [ElementID: IndexPath],
            storesDuplicates: Bool
        ) {
            self.sections = sections
            self.sectionsOfItems = sectionsOfItems
            self.supplementaryElements = supplementaryElements
            self.itemLocations = itemLocations
            self.supplementaryLocations = supplementaryLocations
            self.storesDuplicates = storesDuplicates
            version = ElementMapVersion()
        }
    }

    @inlinable package var sections: [Section] {
        storage.sections
    }

    @inlinable package var sectionsOfItems: [[Element]] {
        storage.sectionsOfItems
    }

    @inlinable package var supplementaryElements: SupplementaryElements {
        storage.supplementaryElements
    }

    @inlinable var itemLocations: [ElementID: ItemPosition] {
        storage.itemLocations
    }

    @inlinable var supplementaryLocations: [ElementID: IndexPath] {
        storage.supplementaryLocations
    }

    @inlinable var storesDuplicates: Bool {
        storage.storesDuplicates
    }

    @inlinable package var version: ElementMapVersion {
        storage.version
    }

    public init() {
        self.init(sections: [], items: [], supplementaryElements: [:])
    }

    @inlinable package init(sections: [Section], items: [[Element]], supplementaryElements: SupplementaryElements) {
        precondition(
            items.count == sections.count,
            "items.count (\(items.count)) must equal sections.count (\(sections.count))"
        )
        let itemCount = items.reduce(0) { $0 + $1.count }
        var itemLocations: [ElementID: ItemPosition] = [:]
        itemLocations.reserveCapacity(itemCount)
        for section in items.indices {
            let elements = items[section]
            for item in elements.indices {
                itemLocations[elements[item].id] = ItemPosition(section: section, item: item)
            }
        }
        var supplementaryLocations: [ElementID: IndexPath] = [:]
        var supplementaryCount = 0
        for elementsOfKind in supplementaryElements.values {
            supplementaryCount += elementsOfKind.count
            for (indexPath, element) in elementsOfKind {
                supplementaryLocations[element.id] = indexPath
            }
        }
        for id in supplementaryLocations.keys {
            itemLocations.removeValue(forKey: id)
        }
        storage = Storage(
            sections: sections,
            sectionsOfItems: items,
            supplementaryElements: supplementaryElements,
            itemLocations: itemLocations,
            supplementaryLocations: supplementaryLocations,
            storesDuplicates: itemCount + supplementaryCount != itemLocations.count + supplementaryLocations.count
        )
    }

    @inlinable public var count: Int {
        itemLocations.count + supplementaryLocations.count
    }

    @inlinable public var sectionCount: Int {
        sectionsOfItems.count
    }

    public var supplementaryElementKinds: [String] {
        Array(supplementaryElements.keys)
    }

    @inlinable public var itemIndexPaths: [IndexPath] {
        TwoDimensionalArray.indexPaths(of: sectionsOfItems)
    }

    @inlinable public var itemElements: [Element] {
        TwoDimensionalArray.elements(of: sectionsOfItems)
    }

    @inlinable public func itemCount(section: Int) -> Int {
        sectionsOfItems.indices.contains(section) ? sectionsOfItems[section].count : 0
    }

    public func sectionContext(section: Int) -> (any SectionContext)? {
        guard sectionsOfItems.indices.contains(section), sections.indices.contains(section) else { return nil }
        return sections[section].context
    }

    @inlinable public func convert(indexPath: IndexPath, source: ElementMap) -> IndexPath? {
        if indexPath.count == 1 {
            return convert(section: indexPath[0], source: source).map { IndexPath(index: $0) }
        }
        guard indexPath.count == 2, let element = source.element(indexPath: indexPath) else { return nil }
        return self.indexPath(element: element)
    }

    @inlinable public func convert(section: Int, source: ElementMap) -> Int? {
        guard source.sectionsOfItems.indices.contains(section),
              source.sections.indices.contains(section) else { return nil }
        return sections.firstIndex(of: source.sections[section])
    }

    @inlinable public func indexPath(element: Element) -> IndexPath? {
        if !supplementaryLocations.isEmpty, let indexPath = supplementaryLocations[element.id] {
            return indexPath
        }
        return itemLocations[element.id].map { IndexPath(section: $0.section, item: $0.item) }
    }

    @inlinable public func indexPath(cell: Element) -> IndexPath? {
        cell.isCell ? indexPath(element: cell) : nil
    }

    @inlinable package func itemPosition(forCell element: Element) -> ItemPosition? {
        guard element.isCell else { return nil }
        if !supplementaryLocations.isEmpty, let indexPath = supplementaryLocations[element.id] {
            return indexPath.count == 2 ? ItemPosition(section: indexPath.sectionIndex, item: indexPath.itemIndex) : nil
        }
        return itemLocations[element.id]
    }

    @inlinable public func element(indexPath: IndexPath) -> Element? {
        guard indexPath.count == 2 else { return nil }
        return element(section: indexPath.sectionIndex, item: indexPath.itemIndex)
    }

    @inlinable package func element(section: Int, item: Int) -> Element? {
        guard sectionsOfItems.indices.contains(section),
              sectionsOfItems[section].indices.contains(item) else { return nil }
        return sectionsOfItems[section][item]
    }

    @inlinable public func supplementaryElement(kind: String, indexPath: IndexPath) -> Element? {
        supplementaryElements[kind]?[indexPath]
    }

    @inlinable public func element(attributes: LayoutAttributes) -> Element? {
        switch attributes.category {
        case .cell: element(indexPath: attributes.indexPath)
        case .supplementaryView: attributes.representedElementKind.flatMap { supplementaryElement(
                kind: $0,
                indexPath: attributes.indexPath
            ) }
        case .decorationView: nil
        }
    }

    public var smallDescription: String {
        let sectionDescriptions = sectionsOfItems.enumerated().map { "<S\($0): \($1.count)>" }
        return ObjectDescription.makeWithoutObject([DescriptionProperty("itemCounts", sectionDescriptions)])
    }

    @inlinable package func mutableCopy() -> MutableElementMap<Payload> {
        MutableElementMap(sections: sections, items: sectionsOfItems, supplementaryElements: supplementaryElements)
    }

    @inlinable public func makeIterator() -> Iterator {
        storesDuplicates ? distinctElementsIterator() : Iterator(
            items: sectionsOfItems,
            supplementaryElements: supplementaryElements
        )
    }

    @usableFromInline func distinctElementsIterator() -> Iterator {
        var seen = Set<ElementID>()
        var distinct: [Element] = []
        var all = Iterator(items: sectionsOfItems, supplementaryElements: supplementaryElements)
        while let element = all.next() {
            if seen.insert(element.id).inserted {
                distinct.append(element)
            }
        }
        return Iterator(items: [distinct], supplementaryElements: [:])
    }

    public struct Iterator: IteratorProtocol {
        @usableFromInline let items: [[Element]]
        @usableFromInline var section = 0
        @usableFromInline var item = 0
        @usableFromInline var kinds: SupplementaryElements.Values.Iterator
        @usableFromInline var elementsOfKind: [IndexPath: Element].Values.Iterator?

        @inlinable init(items: [[Element]], supplementaryElements: SupplementaryElements) {
            self.items = items
            kinds = supplementaryElements.values.makeIterator()
        }

        @inlinable public mutating func next() -> Element? {
            while section < items.count {
                let elements = items[section]
                if item < elements.count {
                    defer { item += 1 }
                    return elements[item]
                }
                section += 1
                item = 0
            }
            while true {
                if let element = elementsOfKind?.next() {
                    return element
                }
                guard let nextKind = kinds.next() else { return nil }
                elementsOfKind = nextKind.values.makeIterator()
            }
        }
    }
}
