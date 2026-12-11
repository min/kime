import Foundation

/// Helpers for arrays of arrays addressed by index paths (upstream `ASTwoDimensionalArrayUtils`).
///
/// `ASTwoDimensionalArrayDeepMutableCopy` has no counterpart: Swift arrays are values.
@usableFromInline package enum TwoDimensionalArray {
    /// Removes the elements at `indexPaths`. Index paths that are out of bounds are skipped.
    ///
    /// - Precondition: `indexPaths` is sorted in descending order.
    @inlinable package static func deleteElements(_ array: inout [[some Any]], at indexPaths: [IndexPath]) {
        guard !indexPaths.isEmpty else { return }
        for (lower, higher) in zip(indexPaths.dropFirst(), indexPaths) {
            precondition(lower <= higher, "Expected array of index paths to be sorted in descending order.")
        }
        for indexPath in indexPaths {
            let section = indexPath.sectionIndex
            guard array.indices.contains(section) else { continue }
            let item = indexPath.itemIndex
            guard array[section].indices.contains(item) else { continue }
            array[section].remove(at: item)
        }
    }

    /// Every index path of `array`, in ascending order.
    @inlinable package static func indexPaths(of array: [[some Any]]) -> [IndexPath] {
        var result: [IndexPath] = []
        result.reserveCapacity(array.reduce(0) { $0 + $1.count })
        for (section, items) in array.enumerated() {
            for item in items.indices {
                result.append(IndexPath(section: section, item: item))
            }
        }
        return result
    }

    /// Every element of `array`, in ascending index path order.
    @inlinable package static func elements<T>(of array: [[T]]) -> [T] {
        Array(array.joined())
    }

    /// The element at `indexPath`, or `nil` if it is out of bounds.
    ///
    /// - Precondition: `indexPath` has two indexes.
    @inlinable package static func element<T>(of array: [[T]], at indexPath: IndexPath) -> T? {
        precondition(indexPath.count == 2, "Expected index path of length 2. Index path: \(indexPath)")
        let section = indexPath.sectionIndex
        guard array.indices.contains(section) else { return nil }
        let item = indexPath.itemIndex
        guard array[section].indices.contains(item) else { return nil }
        return array[section][item]
    }
}
