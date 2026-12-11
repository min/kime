import CoreText
import Foundation

/// Carries an immutable CoreText/CoreGraphics object (`CTLine`, `CTFrame`, `CTRunDelegate`, `CGPath`,
/// constant `CFString` attribute keys) across isolation boundaries.
///
/// These CF types are not marked `Sendable`, but once created they are immutable and Apple documents
/// them as safe to use from any thread. Only wrap objects that are never mutated after creation
/// (never a `CGMutablePath` or `CFMutable*`).
package struct CoreTextBox<Value: AnyObject>: @unchecked Sendable {
    package let value: Value

    package init(_ value: Value) {
        self.value = value
    }
}

package extension CoreTextBox where Value == CFString {
    /// An immutable CFString copy of an attribute key, for dictionary lookups that should not bridge
    /// the Swift key on every call (static key tables in the layout code).
    static func attributeKey(_ key: NSAttributedString.Key) -> Self {
        CoreTextBox(CFStringCreateCopy(nil, key.rawValue as CFString))
    }
}
