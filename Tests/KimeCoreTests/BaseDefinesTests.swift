@testable import KimeCore
import Testing

/// compareAssign (upstream ASCompareAssign* macros in ASBaseDefines), untested upstream.
@Suite struct BaseDefinesTests {
    // new: assigns and reports true only when the value changes
    @Test func compareAssignEquatable() {
        var value = 1
        #expect(!compareAssign(&value, 1))
        #expect(value == 1)
        #expect(compareAssign(&value, 2))
        #expect(value == 2)

        var optional: String?
        #expect(!compareAssign(&optional, nil)) // nil == nil, unlike -isEqual:
        #expect(compareAssign(&optional, "a"))
        #expect(optional == "a")
    }

    // new: custom equality decides whether to assign
    @Test func compareAssignCustom() {
        var value = "Hello"
        let caseInsensitive = { (a: String, b: String) in a.lowercased() == b.lowercased() }
        #expect(!compareAssign(&value, "HELLO", by: caseInsensitive))
        #expect(value == "Hello")
        #expect(compareAssign(&value, "Bye", by: caseInsensitive))
        #expect(value == "Bye")
    }
}
