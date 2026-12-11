import Foundation

/// A map from integers to integers, with special identity and empty maps.
///
/// Upstream `ASIntegerMap`, used to translate item indexes across a batch update.
/// Missing keys read as `nil` (upstream `NSNotFound`).
package struct IntegerMap: Sendable, Equatable {
    private enum Storage: Sendable, Equatable {
        case identity
        case empty
        case mapped([Int: Int])
    }

    private var storage: Storage

    /// Creates an empty, mutable map.
    package init() {
        storage = .mapped([:])
    }

    /// Maps every integer to itself. Its inverse is itself. Cannot be mutated.
    package static let identity = IntegerMap(storage: .identity)

    /// Maps every integer to `nil`. Its inverse is itself. Cannot be mutated.
    package static let empty = IntegerMap(storage: .empty)

    private init(storage: Storage) {
        self.storage = storage
    }

    /// The map from old to new indexes for an update of an array with `oldCount` items that
    /// deletes `deleted` (old indexes) and inserts `inserted` (new indexes).
    ///
    /// Returns ``empty`` if `oldCount` is 0, and ``identity`` if nothing was deleted or inserted.
    package static func forUpdate(oldCount: Int, deleted: IndexSet = [], inserted: IndexSet = []) -> IntegerMap {
        if oldCount == 0 {
            return .empty
        }
        if deleted.isEmpty, inserted.isEmpty {
            return .identity
        }

        // Start with the old indexes.
        var indexes = IndexSet(integersIn: 0..<oldCount)
        // Descending order, shift deleted ranges left.
        for range in deleted.rangeView.reversed() {
            indexes.shift(startingAt: range.upperBound, by: -range.count)
        }
        // Ascending order, shift inserted ranges right.
        for range in inserted.rangeView {
            indexes.shift(startingAt: range.lowerBound, by: range.count)
        }

        var map: [Int: Int] = [:]
        var oldIndex = 0
        for range in indexes.rangeView {
            // Advance oldIndex unconditionally, newIndex only for surviving items.
            var newIndex = range.lowerBound
            while newIndex < range.upperBound {
                if !deleted.contains(oldIndex) {
                    map[oldIndex] = newIndex
                    newIndex += 1
                }
                oldIndex += 1
            }
        }
        return IntegerMap(storage: .mapped(map))
    }

    /// The value for `key`, or `nil`.
    package subscript(key: Int) -> Int? {
        switch storage {
        case .identity: key
        case .empty: nil
        case .mapped(let map): map[key]
        }
    }

    /// Sets the value for `key`. Mutating ``identity`` or ``empty`` is a programmer error: it fails
    /// a debug assertion and is ignored.
    package mutating func set(_ value: Int, forKey key: Int) {
        guard case .mapped(var map) = storage else {
            assertionFailure("Cannot mutate special integer map: \(self)")
            return
        }
        storage = .empty // Drop the reference so `map` is mutated in place.
        map[key] = value
        storage = .mapped(map)
    }

    /// A map with every key/value pair reversed.
    package var inverse: IntegerMap {
        guard case .mapped(let map) = storage else { return self }
        var inverse: [Int: Int] = [:]
        for (key, value) in map {
            inverse[value] = key
        }
        return IntegerMap(storage: .mapped(inverse))
    }
}

extension IntegerMap: CustomStringConvertible {
    /// `{ map = <identity> }`, `{ map = <empty> }` or `{ map = 0->1 2->3 }` (keys ascending).
    package var description: String {
        let map = switch storage {
        case .identity: "<identity>"
        case .empty: "<empty>"
        case .mapped(let map): map.sorted { $0.key < $1.key }.map { "\($0.key)->\($0.value)" }.joined(separator: " ")
        }
        return ObjectDescription.makeWithoutObject([DescriptionProperty("map", map)])
    }
}
