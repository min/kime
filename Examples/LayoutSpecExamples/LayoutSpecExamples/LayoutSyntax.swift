import Foundation
import Synchronization

/// Each screen captures the selected syntax at creation so its layout stays consistent across measurements.
enum LayoutSyntax: Int, Sendable, CaseIterable {
    case manual
    case builder

    /// The title shown in the gallery menu and on the example screen.
    var title: String {
        switch self {
        case .manual: "Manual"
        case .builder: "Builder"
        }
    }

    /// The syntax new example nodes use. Read off the main actor, in node initialisers.
    static var current: LayoutSyntax {
        get { LayoutSyntax(rawValue: storage.load(ordering: .relaxed)) ?? .manual }
        set { storage.store(newValue.rawValue, ordering: .relaxed) }
    }

    private static let storage = Atomic<Int>(
        UserDefaults.standard.string(forKey: "syntax") == "builder" ? LayoutSyntax.builder.rawValue : LayoutSyntax
            .manual
            .rawValue
    )
}
