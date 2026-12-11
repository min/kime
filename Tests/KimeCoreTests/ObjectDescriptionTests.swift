import CoreGraphics
import Foundation
@testable import KimeCore
import Testing

private final class Widget: Sendable {}

/// ObjectDescription (upstream ASObjectDescriptionHelpers), untested upstream.
/// Expected strings follow the formats in ASObjectDescriptionHelpers.mm.
@Suite struct ObjectDescriptionTests {
    private func address(_ object: AnyObject) -> String {
        "0x" + String(UInt(bitPattern: Unmanaged.passUnretained(object).toOpaque()), radix: 16)
    }

    // new: <Type: 0x…; key = value; value>
    @Test func make() {
        let widget = Widget()
        let properties = [DescriptionProperty("width", 3), DescriptionProperty(nil, "bare")]
        #expect(ObjectDescription.make(widget, properties) == "<Widget: \(address(widget)); width = 3; bare>")
        #expect(ObjectDescription.make(widget, []) == "<Widget: \(address(widget))>")
        #expect(ObjectDescription.make(nil, properties) == "(null)")
    }

    // new: { key = value; value }
    @Test func makeWithoutObject() {
        let properties = [DescriptionProperty("a", 1), DescriptionProperty("b", "x")]
        #expect(ObjectDescription.makeWithoutObject(properties) == "{ a = 1; b = x }")
        #expect(ObjectDescription.makeWithoutObject([]) == "{  }")
    }

    // new: <Type: 0x…>
    @Test func tiny() {
        let widget = Widget()
        #expect(ObjectDescription.tiny(widget) == "<Widget: \(address(widget))>")
    }

    // new: short value strings for geometry, index paths and arrays
    @Test func valueStrings() {
        #expect(ObjectDescription.valueString(CGRect(x: 1, y: 2, width: 3.5, height: 4)) == "(1 2; 3.5 4)")
        #expect(ObjectDescription.valueString(CGSize(width: 3, height: 4.25)) == "{3, 4.25}")
        #expect(ObjectDescription.valueString(CGPoint(x: 1, y: 2)) == "{1, 2}")
        #expect(ObjectDescription.valueString(IndexPath(indexes: [0, 7])) == "(0, 7)")
        #expect(ObjectDescription.valueString(["a", "b"]) == "[ a b ]")
        #expect(ObjectDescription.valueString(42) == "42")
    }

    // new: quotes only multi-word strings
    @Test func quotedIfMultiword() {
        #expect(ObjectDescription.quotedIfMultiword("one") == "one")
        #expect(ObjectDescription.quotedIfMultiword("two words") == "\"two words\"")
        #expect(ObjectDescription.quotedIfMultiword("tab\tseparated") == "\"tab\tseparated\"")
        #expect(ObjectDescription.quotedIfMultiword(nil) == nil)
    }
}
