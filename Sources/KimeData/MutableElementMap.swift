import Foundation
import KimeCore

@usableFromInline package struct MutableElementMap<Payload: Sendable>: Sendable {
    @usableFromInline package typealias Element = CollectionElement<Payload>

    @usableFromInline var storedSections: [Section]
    @usableFromInline var storedItems: [[Element]]
    @usableFromInline var storedSupplementaryElements: ElementMap<Payload>.SupplementaryElements

    package var sections: [Section] {
        storedSections
    }

    package var sectionsOfItems: [[Element]] {
        storedItems
    }

    package var supplementaryElements: ElementMap<Payload>.SupplementaryElements {
        storedSupplementaryElements
    }

    @inlinable package init(
        sections: [Section],
        items: [[Element]],
        supplementaryElements: ElementMap<Payload>.SupplementaryElements
    ) {
        storedSections = sections
        storedItems = items
        storedSupplementaryElements = supplementaryElements
    }

    @inlinable package func snapshot() -> ElementMap<Payload> {
        ElementMap(sections: storedSections, items: storedItems, supplementaryElements: storedSupplementaryElements)
    }

    @inlinable package mutating func insertSection(_ section: Section, at index: Int) {
        storedSections.insert(section, at: index)
    }

    @inlinable package mutating func removeAllSections() {
        storedSections.removeAll()
    }

    @inlinable package mutating func removeSections(at indexes: IndexSet) {
        for index in indexes.reversed() {
            storedSections.remove(at: index)
        }
    }

    @inlinable package mutating func removeAllElements() {
        storedItems.removeAll()
        storedSupplementaryElements.removeAll()
    }

    @inlinable package mutating func removeItems(at indexPaths: [IndexPath]) {
        TwoDimensionalArray.deleteElements(&storedItems, at: indexPaths)
    }

    @inlinable package mutating func removeSectionsOfItems(_ itemSections: IndexSet) {
        for index in itemSections.reversed() {
            storedItems.remove(at: index)
        }
    }

    @inlinable package mutating func removeSupplementaryElements(at indexPaths: [IndexPath], kind: String) {
        guard storedSupplementaryElements[kind] != nil else { return }
        for indexPath in indexPaths {
            storedSupplementaryElements[kind]?.removeValue(forKey: indexPath)
        }
    }

    @inlinable package mutating func insertEmptySectionsOfItems(at sections: IndexSet) {
        for index in sections {
            storedItems.insert([], at: index)
        }
    }

    @inlinable package mutating func insert(_ element: Element, at indexPath: IndexPath) {
        if let kind = element.supplementaryElementKind {
            storedSupplementaryElements[kind, default: [:]][indexPath] = element
        } else {
            let item = indexPath.itemIndex
            let section = indexPath.sectionIndex
            if item == storedItems[section].count {
                storedItems[section].append(element)
            } else {
                storedItems[section].insert(element, at: item)
            }
        }
    }

    package mutating func migrateSupplementaryElements(withSectionMapping mapping: IndexMap) {
        guard !mapping.isIdentity else { return }
        for (kind, elements) in storedSupplementaryElements {
            var migrated: [IndexPath: Element] = [:]
            for (oldIndexPath, element) in elements {
                guard let newSection = mapping[oldIndexPath[0]] else { continue }
                var newIndexPath = oldIndexPath
                newIndexPath[0] = newSection
                migrated[newIndexPath] = element
            }
            storedSupplementaryElements[kind] = migrated
        }
    }
}
