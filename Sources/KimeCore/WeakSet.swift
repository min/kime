/// A set that holds its members weakly and compares them by identity.
///
/// Upstream `ASWeakSet` (an `NSHashTable` with weak memory and object-pointer personality).
/// Deallocated members disappear from ``count``, ``isEmpty``, ``allObjects`` and iteration.
/// A value type: copies are independent, and it is not internally synchronised.
///
/// The members are `@inlinable` so that other modules get code specialised for their element
/// type (the display path inserts and checks a node set per drawn node).
package struct WeakSet<Element: AnyObject> {
    /// One entry in the flat storage array. Stored inline rather than in a `Dictionary` so small
    /// sets (pending display subnodes, active range controllers) avoid hash-table allocation and
    /// SipHash on every insert/remove.
    @usableFromInline struct Entry {
        @usableFromInline let id: ObjectIdentifier
        @usableFromInline var ref: WeakReference<Element>

        @inlinable init(_ object: Element) {
            id = ObjectIdentifier(object)
            ref = WeakReference(object)
        }
    }

    @usableFromInline var entries: [Entry] = []
    /// Storage size at which ``insert(_:)`` next drops dead slots, keeping pruning amortised O(1).
    @usableFromInline var pruneThreshold = 16

    @inlinable package init() {}

    /// Whether the set has no live members. O(1) when empty, O(n) worst case.
    @inlinable package var isEmpty: Bool {
        if entries.isEmpty {
            return true
        }
        for entry in entries where entry.ref.object != nil {
            return false
        }
        return true
    }

    /// Number of live members. O(n).
    @inlinable package var count: Int {
        entries.reduce(0) { $1.ref.object != nil ? $0 + 1 : $0 }
    }

    /// Whether `object` (by identity) is a member.
    @inlinable package func contains(_ object: Element) -> Bool {
        let id = ObjectIdentifier(object)
        for entry in entries where entry.id == id {
            return entry.ref.object === object
        }
        return false
    }

    /// Adds `object`, holding it weakly.
    @inlinable package mutating func insert(_ object: Element) {
        let id = ObjectIdentifier(object)
        for index in entries.indices where entries[index].id == id {
            entries[index].ref = WeakReference(object)
            return
        }
        entries.append(Entry(object))
        if entries.count >= pruneThreshold {
            entries.removeAll { $0.ref.object == nil }
            pruneThreshold = Swift.max(16, entries.count * 2)
        }
    }

    /// Removes `object` if it is a member.
    @inlinable package mutating func remove(_ object: Element) {
        guard !entries.isEmpty else { return }
        let id = ObjectIdentifier(object)
        for index in entries.indices where entries[index].id == id {
            let last = entries.count - 1
            if index != last {
                entries.swapAt(index, last)
            }
            entries.removeLast()
            return
        }
    }

    /// Removes every member.
    @inlinable package mutating func removeAll() {
        entries.removeAll(keepingCapacity: true)
        pruneThreshold = 16
    }

    /// The live members, in no particular order.
    @inlinable package var allObjects: [Element] {
        entries.compactMap(\.ref.object)
    }
}

extension WeakSet.Entry: Sendable where Element: Sendable {}

extension WeakSet: Sequence {
    /// Iterates a snapshot of the live members.
    @inlinable package func makeIterator() -> IndexingIterator<[Element]> {
        allObjects.makeIterator()
    }
}

extension WeakSet: Sendable where Element: Sendable {}
