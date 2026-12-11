import Foundation

package extension IndexSet {
    func mappingIndexes(_ transform: (Int) -> Int?) -> IndexSet {
        var result = IndexSet()
        for index in self {
            if let newIndex = transform(index) {
                result.insert(newIndex)
            }
        }
        return result
    }

    init(itemsOf indexPaths: [IndexPath], inSection section: Int) {
        var builder = IndexSetBuilder()
        for indexPath in indexPaths where indexPath.sectionIndex == section {
            builder.insert(indexPath.itemIndex)
        }
        self = builder.build()
    }

    init(sectionsOf indexPaths: [IndexPath]) {
        var builder = IndexSetBuilder()
        for indexPath in indexPaths {
            builder.insert(indexPath.sectionIndex)
        }
        self = builder.build()
    }

    func indexChange(byInsertingItemsBelow index: Int) -> Int {
        var newIndex = index
        for inserted in self {
            guard inserted <= newIndex else { break }
            newIndex += 1
        }
        return newIndex - index
    }

    var smallDescription: String {
        var result = "{ "
        for range in rangeView {
            result += range.count == 1 ? "\(range.lowerBound) " : "\(range.lowerBound)-\(range.upperBound - 1) "
        }
        return result + "}"
    }
}

package struct IndexSetBuilder {
    private var result = IndexSet()
    private var run: Range<Int>?

    package init() {}

    package mutating func insert(_ index: Int) {
        if let current = run {
            if index == current.upperBound {
                run = current.lowerBound..<(index + 1)
                return
            }
            if current.contains(index) {
                return
            }
            result.insert(integersIn: current)
        }
        run = index..<(index + 1)
    }

    package func build() -> IndexSet {
        guard let run else { return result }
        var result = result
        result.insert(integersIn: run)
        return result
    }
}

package extension [IndexPath] {
    func isSorted(descending: Bool) -> Bool {
        guard count > 1 else { return true }
        var previous = self[startIndex]
        for indexPath in self[(startIndex + 1)...] {
            if descending ? previous.precedes(indexPath) : indexPath.precedes(previous) {
                return false
            }
            previous = indexPath
        }
        return true
    }
}

package extension IndexPath {
    @inlinable func precedes(_ other: IndexPath) -> Bool {
        guard count == 2, other.count == 2 else { return self < other }
        let section = self[0]
        let otherSection = other[0]
        return section != otherSection ? section < otherSection : self[1] < other[1]
    }

    @inlinable init(section: Int, item: Int) {
        self.init(indexes: [section, item])
    }

    @inlinable var sectionIndex: Int {
        self[0]
    }

    @inlinable var itemIndex: Int {
        self[1]
    }

    func inverseCompare(_ other: IndexPath) -> ComparisonResult {
        other.compare(self)
    }
}
