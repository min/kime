import Synchronization

/// A cache that holds neither its keys nor its values; callers keep entries alive.
///
/// Upstream `ASWeakMap`. Getting or setting returns an ``Entry`` that owns the key and the value;
/// the pair stays in the map exactly as long as someone retains the entry. Keys are compared with
/// `==`, so a caller asking with an equal key receives the existing entry (and the key stored in
/// it). Thread-safe.
package final class WeakMap<Key: Hashable & Sendable, Value: Sendable>: Sendable {
    /// Owns one key/value pair of a ``WeakMap``.
    package final class Entry: Sendable {
        package let key: Key
        private let storage: Mutex<Value>

        init(key: Key, value: Value) {
            self.key = key
            storage = Mutex(value)
        }

        /// The current value. Updated in place by ``WeakMap/set(_:forKey:)``.
        package var value: Value {
            storage.withLock { $0 }
        }

        func update(_ value: Value) {
            storage.withLock { $0 = value }
        }
    }

    /// Entries bucketed by key hash, held weakly so that the map never retains a key.
    private let buckets = Mutex<[Int: [WeakReference<Entry>]]>([:])

    package init() {}

    /// The live entry whose key equals `key`, if any.
    package func entry(forKey key: Key) -> Entry? {
        lookUp(key, inserting: nil)
    }

    /// Stores `value` for `key`. If an entry with an equal key exists, its value is updated and
    /// that entry is returned; otherwise a new entry is created.
    package func set(_ value: Value, forKey key: Key) -> Entry {
        if let existing = lookUp(key, inserting: nil) {
            existing.update(value)
            return existing
        }
        let candidate = Entry(key: key, value: value)
        // Another thread may have inserted an equal key meanwhile; then that entry wins.
        let entry = lookUp(key, inserting: candidate)!
        if entry !== candidate {
            entry.update(value)
        }
        return entry
    }

    /// Returns the live entry equal to `key`; if there is none, inserts `newEntry` and returns it.
    /// Prunes dead entries of the bucket on the way.
    private func lookUp(_ key: Key, inserting newEntry: Entry?) -> Entry? {
        let hash = key.hashValue
        let (found, loaded) = buckets.withLock { buckets -> (Entry?, [Entry]) in
            // Strong references loaded under the lock are returned and released after it, so an
            // entry whose last owner let go meanwhile is never deinitialised inside the lock.
            var loaded: [Entry] = []
            var bucket: [WeakReference<Entry>] = []
            var found: Entry?
            for reference in buckets[hash] ?? [] {
                guard let entry = reference.object else { continue }
                loaded.append(entry)
                bucket.append(reference)
                if found == nil, entry.key == key {
                    found = entry
                }
            }
            if found == nil, let newEntry {
                bucket.append(WeakReference(newEntry))
                found = newEntry
            }
            buckets[hash] = bucket.isEmpty ? nil : bucket
            return (found, loaded)
        }
        withExtendedLifetime(loaded) {}
        return found
    }
}
