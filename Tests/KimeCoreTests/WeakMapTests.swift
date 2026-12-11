@testable import KimeCore
import Testing

/// A key with value equality but its own identity, so tests can watch its lifetime.
private final class Key: Hashable, Sendable {
    let id: Int
    init(_ id: Int) {
        self.id = id
    }

    static func == (lhs: Key, rhs: Key) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

@Suite struct WeakMapTests {
    // upstream: ASWeakMapTests.testKeyAndValueAreReleasedWhenEntryIsReleased
    @Test func keyAndValueAreReleasedWhenEntryIsReleased() {
        let weakMap = WeakMap<Key, Item>()
        weak var weakKey: Key?
        weak var weakValue: Item?
        do {
            let key = Key(1)
            let value = Item()
            let entry = weakMap.set(value, forKey: key)
            #expect(weakMap.entry(forKey: key) === entry)
            weakKey = key
            weakValue = value
        }
        #expect(weakKey == nil)
        #expect(weakValue == nil)
        #expect(weakMap.entry(forKey: Key(1)) == nil)
    }

    // upstream: ASWeakMapTests.testKeyEquality
    @Test func keyEquality() {
        let weakMap = WeakMap<Key, Item>()
        let keyA = Key(7)
        let keyB = Key(7) // `==` but not identical
        let value = Item()
        let entryA = weakMap.set(value, forKey: keyA)
        let entryB = weakMap.entry(forKey: keyB)
        #expect(entryA === entryB)
        #expect(entryB?.key === keyA)
    }

    // new: setting an equal key updates the existing entry's value in place
    @Test func setUpdatesExistingEntry() {
        let weakMap = WeakMap<Key, Item>()
        let first = Item()
        let second = Item()
        let entry = weakMap.set(first, forKey: Key(3))
        let again = weakMap.set(second, forKey: Key(3))
        #expect(entry === again)
        #expect(entry.value === second)
        #expect(weakMap.entry(forKey: Key(4)) == nil)
    }

    // new: keys with colliding hashes are told apart by ==
    @Test func hashCollisions() {
        final class CollidingKey: Hashable, Sendable {
            let id: Int
            init(_ id: Int) {
                self.id = id
            }

            static func == (lhs: CollidingKey, rhs: CollidingKey) -> Bool {
                lhs.id == rhs.id
            }

            func hash(into hasher: inout Hasher) {
                hasher.combine(0)
            }
        }
        let weakMap = WeakMap<CollidingKey, Item>()
        let a = weakMap.set(Item(), forKey: CollidingKey(1))
        let b = weakMap.set(Item(), forKey: CollidingKey(2))
        #expect(a !== b)
        #expect(weakMap.entry(forKey: CollidingKey(1)) === a)
        #expect(weakMap.entry(forKey: CollidingKey(2)) === b)
    }
}
