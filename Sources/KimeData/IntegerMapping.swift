import Foundation
import KimeCore

/// What KimeData needs from an integer map (upstream `ASIntegerMap`). KimeCore's `IntegerMap`
/// provides it; everything in KimeData uses the `IndexMap` alias.
package protocol IntegerMapping: Sendable {
    /// Maps every integer to itself. Its inverse is itself.
    static var identity: Self { get }

    /// Maps every integer to "not found". Its inverse is itself.
    static var empty: Self { get }

    /// The old-index → new-index map for an update to an array of `oldCount` elements.
    ///
    /// Returns `empty` if `oldCount` is 0 and `identity` if both sets are empty
    /// (upstream `+mapForUpdateWithOldCount:deleted:inserted:`).
    static func forUpdate(oldCount: Int, deleted: IndexSet, inserted: IndexSet) -> Self

    /// The value for `key`, or `nil` (upstream `NSNotFound`).
    subscript(key: Int) -> Int? { get }

    /// The map with keys and values swapped.
    var inverse: Self { get }

    /// Whether this is the identity map (used as a fast path, upstream `mapping == identityMap`).
    var isIdentity: Bool { get }
}

/// The integer map type used throughout KimeData.
package typealias IndexMap = IntegerMap

extension IntegerMap: IntegerMapping {
    /// Whether this is the special identity map (a table that happens to map keys to themselves is not).
    package var isIdentity: Bool {
        self == .identity
    }
}
