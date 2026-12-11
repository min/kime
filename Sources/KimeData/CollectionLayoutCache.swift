import Synchronization

/// Calculated layouts by context (upstream `ASCollectionLayoutCache`).
///
/// Entries are grouped by element map version. Upstream held its element maps weakly, so entries
/// vanished with their map; value-type maps cannot be held weakly, so owners evict explicitly with
/// `removeLayouts(forElementsVersion:)` or `removeAllLayouts()`.
package final class CollectionLayoutCache<Payload: Sendable>: Sendable {
    private let layouts =
        Mutex<[ElementMapVersion: [CollectionLayoutContext<Payload>: CollectionLayoutState<Payload>]]>([:])

    package init() {}

    /// The layout stored for a context equal to `context`.
    package func layout(for context: CollectionLayoutContext<Payload>) -> CollectionLayoutState<Payload>? {
        layouts.withLock { $0[context.elements.version]?[context] }
    }

    package func setLayout(_ layout: CollectionLayoutState<Payload>, for context: CollectionLayoutContext<Payload>) {
        layouts.withLock { $0[context.elements.version, default: [:]][context] = layout }
    }

    package func removeLayout(for context: CollectionLayoutContext<Payload>) {
        layouts.withLock { layouts in
            let version = context.elements.version
            layouts[version]?.removeValue(forKey: context)
            if layouts[version]?.isEmpty == true {
                layouts.removeValue(forKey: version)
            }
        }
    }

    /// Removes every layout calculated for element map `version`.
    package func removeLayouts(forElementsVersion version: ElementMapVersion) {
        _ = layouts.withLock { $0.removeValue(forKey: version) }
    }

    package func removeAllLayouts() {
        layouts.withLock { $0.removeAll() }
    }
}
