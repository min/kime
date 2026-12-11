import Foundation

/// The value of `.textKitEntity`: an app-defined entity (link target, mention…) embedded in text.
///
/// Equality and hash come from the entity, which matters for performance: NSAttributedString
/// coalesces attribute runs by comparing values (rdar://19352367).
public final class TextKitEntityAttribute: NSObject, Sendable {
    /// The embedded entity.
    public let entity: any Hashable & Sendable

    public init(entity: any Hashable & Sendable) {
        self.entity = entity
    }

    public override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? TextKitEntityAttribute else { return false }
        return other === self || AnyHashable(other.entity) == AnyHashable(entity)
    }

    public override var hash: Int {
        AnyHashable(entity).hashValue
    }
}
