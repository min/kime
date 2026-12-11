@testable import KimeCore
import Testing

@Suite struct WeakSetTests {
    // upstream: ASWeakSetTests.testAddingACoupleRetainedObjects
    // Adapted: upstream used two equal string literals (the same interned object); Swift strings
    // are values, so the same object is inserted twice instead.
    @Test func addingACoupleRetainedObjects() {
        var weakSet = WeakSet<Item>()
        let hello = Item()
        let world = hello
        weakSet.insert(hello)
        weakSet.insert(world)
        #expect(weakSet.contains(hello))
        #expect(weakSet.contains(world))
        #expect(!weakSet.contains(Item()))
        #expect(weakSet.count == 1)
    }

    // upstream: ASWeakSetTests.testThatCountIncorporatesDeallocatedObjects
    @Test func countIncorporatesDeallocatedObjects() {
        var weakSet = WeakSet<Item>()
        #expect(weakSet.count == 0)
        let a = Item()
        let b = Item()
        weakSet.insert(a)
        weakSet.insert(b)
        #expect(weakSet.count == 2)

        do {
            let doomedObject = Item()
            weakSet.insert(doomedObject)
            withExtendedLifetime(doomedObject) {
                #expect(weakSet.count == 3)
            }
        }

        #expect(weakSet.count == 2)
        withExtendedLifetime((a, b)) {}
    }

    // upstream: ASWeakSetTests.testThatIsEmptyIncorporatesDeallocatedObjects
    @Test func isEmptyIncorporatesDeallocatedObjects() {
        var weakSet = WeakSet<Item>()
        #expect(weakSet.isEmpty)
        do {
            let doomedObject = Item()
            weakSet.insert(doomedObject)
            withExtendedLifetime(doomedObject) {
                #expect(!weakSet.isEmpty)
            }
        }
        #expect(weakSet.isEmpty)
    }

    // upstream: ASWeakSetTests.testThatContainsObjectWorks
    @Test func containsObjectWorks() {
        var weakSet = WeakSet<Item>()
        let a = Item()
        let b = Item()
        weakSet.insert(a)
        #expect(weakSet.contains(a))
        #expect(!weakSet.contains(b))
    }

    // upstream: ASWeakSetTests.testThatRemoveObjectWorks
    @Test func removeObjectWorks() {
        var weakSet = WeakSet<Item>()
        let a = Item()
        let b = Item()
        weakSet.insert(a)
        weakSet.insert(b)
        #expect(weakSet.contains(a))
        #expect(weakSet.contains(b))
        #expect(weakSet.count == 2)

        weakSet.remove(b)
        #expect(weakSet.contains(a))
        #expect(!weakSet.contains(b))
        #expect(weakSet.count == 1)
    }

    // upstream: ASWeakSetTests.testThatFastEnumerationWorks
    @Test func enumerationWorks() {
        var weakSet = WeakSet<Item>()
        let a = Item()
        let b = Item()
        weakSet.insert(a)
        weakSet.insert(b)

        do {
            let doomedObject = Item()
            weakSet.insert(doomedObject)
            withExtendedLifetime(doomedObject) {
                #expect(weakSet.count == 3)
            }
        }

        var i = 0
        var awaitingObjects: Set<ObjectIdentifier> = [ObjectIdentifier(a), ObjectIdentifier(b)]
        for object in weakSet {
            #expect(awaitingObjects.remove(ObjectIdentifier(object)) != nil)
            i += 1
        }
        #expect(i == 2)
        withExtendedLifetime((a, b)) {}
    }

    // upstream: ASWeakSetTests.testThatRemoveAllObjectsWorks
    @Test func removeAllObjectsWorks() {
        var weakSet = WeakSet<Item>()
        let a = Item()
        let b = Item()
        weakSet.insert(a)
        weakSet.insert(b)
        #expect(weakSet.count == 2)

        weakSet.removeAll()
        #expect(weakSet.count == 0)

        var i = 0
        for _ in weakSet {
            i += 1
        }
        #expect(i == 0)
        withExtendedLifetime((a, b)) {}
    }

    // new: membership is by identity, and a new object reusing a dead member's address is not a member
    @Test func identityNotReusedAfterDeallocation() {
        var weakSet = WeakSet<Item>()
        do {
            let doomed = Item()
            weakSet.insert(doomed)
        }
        // Allocate until (likely) reusing the freed address; none may be reported as members.
        for _ in 0..<100 {
            let candidate = Item()
            #expect(!weakSet.contains(candidate))
        }
        #expect(weakSet.allObjects.isEmpty)
    }
}
