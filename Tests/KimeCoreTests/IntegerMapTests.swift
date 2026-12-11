import Foundation
@testable import KimeCore
import Testing

@Suite struct IntegerMapTests {
    // upstream: ASIntegerMapTests.testIsEqual
    @Test func isEqual() {
        var map = IntegerMap()
        map.set(1, forKey: 0)
        var alsoMap = IntegerMap()
        alsoMap.set(1, forKey: 0)
        var notMap = IntegerMap()
        notMap.set(2, forKey: 0)
        #expect(map == alsoMap)
        #expect(map != notMap)
    }

    // MARK: - Changeset mapping

    // upstream: ASIntegerMapTests.testEmptyChange
    @Test func emptyChange() {
        #expect(IntegerMap.forUpdate(oldCount: 1) == .identity)
    }

    // upstream: ASIntegerMapTests.testChangeOnNoData
    @Test func changeOnNoData() {
        #expect(IntegerMap.forUpdate(oldCount: 0) == .empty)
    }

    // upstream: ASIntegerMapTests.testBasicChange1
    @Test func basicChange1() {
        let map = IntegerMap.forUpdate(oldCount: 2, deleted: [0])
        #expect(map[0] == nil)
        #expect(map[1] == 0)
        #expect(map[2] == nil)
    }

    // upstream: ASIntegerMapTests.testBasicChange2
    @Test func basicChange2() {
        let map = IntegerMap.forUpdate(oldCount: 2, inserted: [0])
        #expect(map[0] == 1)
        #expect(map[1] == 2)
        #expect(map[2] == nil)
    }

    // upstream: ASIntegerMapTests.testChange1
    @Test func change1() {
        let map = IntegerMap.forUpdate(oldCount: 2, deleted: [0], inserted: [0])
        #expect(map[0] == nil)
        #expect(map[1] == 1)
        #expect(map[2] == nil)
    }

    // upstream: ASIntegerMapTests.testChange2
    @Test func change2() {
        let map = IntegerMap.forUpdate(oldCount: 4, inserted: [0, 1, 3])
        #expect(map[0] == 2)
        #expect(map[1] == 4)
        #expect(map[2] == 5)
        #expect(map[3] == 6)
    }

    // upstream: ASIntegerMapTests.testChange3
    @Test func change3() {
        let map = IntegerMap.forUpdate(oldCount: 4, deleted: [0, 1, 3])
        #expect(map[0] == nil)
        #expect(map[1] == nil)
        #expect(map[2] == 0)
        #expect(map[3] == nil)
    }

    // upstream: ASIntegerMapTests.testChange4
    @Test func change4() {
        let map = IntegerMap.forUpdate(oldCount: 5, deleted: [0, 1, 3], inserted: [1, 2, 4])
        #expect(map[0] == nil)
        #expect(map[1] == nil)
        #expect(map[2] == 0)
        #expect(map[3] == nil)
        #expect(map[4] == 3)
        #expect(map[5] == nil)
    }

    // new: identity and empty maps answer every key, and are their own inverses
    @Test func specialMaps() {
        #expect(IntegerMap.identity[7] == 7)
        #expect(IntegerMap.identity[-3] == -3)
        #expect(IntegerMap.empty[7] == nil)
        #expect(IntegerMap.identity.inverse == .identity)
        #expect(IntegerMap.empty.inverse == .empty)
    }

    // new: inverse swaps keys and values
    @Test func inverse() {
        let inverse = IntegerMap.forUpdate(oldCount: 5, deleted: [0, 1, 3], inserted: [1, 2, 4]).inverse
        #expect(inverse[0] == 2)
        #expect(inverse[3] == 4)
        #expect(inverse[1] == nil)
        #expect(inverse[4] == nil)
    }

    // new: a fresh map is empty-valued but mutable, and copies are independent
    @Test func valueSemantics() {
        var map = IntegerMap()
        #expect(map[0] == nil)
        map.set(5, forKey: 0)
        var copy = map
        copy.set(6, forKey: 0)
        #expect(map[0] == 5)
        #expect(copy[0] == 6)
    }

    #if os(macOS) // exit tests are unavailable on iOS
        // new: mutating the identity map fails a debug assertion
        @Test func mutatingIdentityTraps() async {
            await #expect(processExitsWith: .failure) {
                var map = IntegerMap.identity
                map.set(1, forKey: 0)
            }
        }
    #endif

    // new: description format (upstream propertiesForDescription + ASObjectDescriptionMakeWithoutObject)
    @Test func description() {
        #expect(IntegerMap.identity.description == "{ map = <identity> }")
        #expect(IntegerMap.empty.description == "{ map = <empty> }")
        var map = IntegerMap()
        map.set(3, forKey: 2)
        map.set(1, forKey: 0)
        #expect(map.description == "{ map = 0->1 2->3 }")
        #expect(IntegerMap().description == "{ map =  }")
    }
}
