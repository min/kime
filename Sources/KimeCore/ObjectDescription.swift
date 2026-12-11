import Foundation

/// One `key = value` pair of a description. A `nil` key prints the value alone.
package struct DescriptionProperty: Sendable {
    package var key: String?
    package var value: any Sendable

    package init(_ key: String?, _ value: any Sendable) {
        self.key = key
        self.value = value
    }
}

/// A type that names itself in descriptions (upstream `ASDebugNameProvider`).
package protocol DebugNameProvider: AnyObject {
    var debugName: String? { get }
}

/// A base class conforms and builds `description` from ``propertiesForDescription``; subclasses
/// override that property, call super and add entries (upstream `ASDescriptionProvider`).
package protocol DescriptionProvider {
    var propertiesForDescription: [DescriptionProperty] { get }
}

/// The debug-description counterpart of ``DescriptionProvider`` (upstream `ASDebugDescriptionProvider`).
package protocol DebugDescriptionProvider {
    var propertiesForDebugDescription: [DescriptionProperty] { get }
}

/// Uniform object descriptions (upstream `ASObjectDescriptionHelpers`).
package enum ObjectDescription {
    /// `<TypeName: 0x…; key = value; value>`, or `<TypeName: 0x…>` with no properties, or `(null)`
    /// for `nil` (`ASObjectDescriptionMake`). The address is formatted like `%p`.
    package static func make(_ object: AnyObject?, _ properties: [DescriptionProperty]) -> String {
        guard let object else { return "(null)" }
        let propertyList = makePropertyList(properties)
        let suffix = propertyList.isEmpty ? "" : "; " + propertyList
        return "<\(typeName(object)): \(address(object))\(suffix)>"
    }

    /// `{ key = value; value }` (`ASObjectDescriptionMakeWithoutObject`).
    package static func makeWithoutObject(_ properties: [DescriptionProperty]) -> String {
        "{ \(makePropertyList(properties)) }"
    }

    /// `<TypeName: 0x…>` (`ASObjectDescriptionMakeTiny`). `nil` gives `<nil: 0x0>`.
    package static func tiny(_ object: AnyObject?) -> String {
        guard let object else { return "<nil: 0x0>" }
        return "<\(typeName(object)): \(address(object))>"
    }

    /// `key = value; value` (`_ASObjectDescriptionMakePropertyList`).
    private static func makePropertyList(_ properties: [DescriptionProperty]) -> String {
        properties.map { property in
            let value = valueString(property.value)
            return property.key.map { "\($0) = \(value)" } ?? value
        }.joined(separator: "; ")
    }

    private static func typeName(_ object: AnyObject) -> String {
        String(describing: type(of: object))
    }

    /// The address formatted like `%p`.
    private static func address(_ object: AnyObject) -> String {
        "0x" + String(UInt(bitPattern: Unmanaged.passUnretained(object).toOpaque()), radix: 16)
    }

    /// `%g`.
    private static func number(_ value: CGFloat) -> String {
        String(format: "%g", Double(value))
    }

    /// A short description of a property value (`ASGetDescriptionValueString`):
    /// `CGRect` → `(x y; w h)`, `CGSize` → `{w, h}`, `CGPoint` → `{x, y}` (numbers as `%g`),
    /// `IndexPath` → `(0, 7)`, arrays → `[ a b ]`, anything else → `String(describing:)`.
    package static func valueString(_ value: any Sendable) -> String {
        switch value {
        case let rect as CGRect:
            "(\(number(rect.origin.x)) \(number(rect.origin.y)); \(number(rect.width)) \(number(rect.height)))"
        case let size as CGSize:
            "{\(number(size.width)), \(number(size.height))}"
        case let point as CGPoint:
            "{\(number(point.x)), \(number(point.y))}"
        case let indexPath as IndexPath:
            "(" + indexPath.map(String.init).joined(separator: ", ") + ")"
        case let array as [Any]:
            "[ " + array.map { String(describing: $0) }.joined(separator: " ") + " ]"
        default:
            String(describing: value)
        }
    }

    /// `string` wrapped in double quotes if it contains whitespace (`ASStringWithQuotesIfMultiword`).
    package static func quotedIfMultiword(_ string: String?) -> String? {
        guard let string else { return nil }
        return string.rangeOfCharacter(from: .whitespaces) != nil ? "\"\(string)\"" : string
    }
}
