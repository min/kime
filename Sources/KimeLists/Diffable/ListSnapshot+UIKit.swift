import Foundation
import KimeData
import UIKit

// Conversions between Kime's `ListSnapshot` and UIKit's `NSDiffableDataSourceSnapshot`, for code
// that already builds UIKit snapshots. Reload and reconfigure marks carry over in both directions.

public extension ListSnapshot {
    /// A snapshot with the sections, items and marks of a UIKit snapshot.
    init(diffableSnapshot: NSDiffableDataSourceSnapshot<SectionID, ItemID>) {
        self.init()
        append(sections: diffableSnapshot.sectionIdentifiers)
        for section in diffableSnapshot.sectionIdentifiers {
            append(items: diffableSnapshot.itemIdentifiers(inSection: section), section: section)
        }
        reload(items: diffableSnapshot.reloadedItemIdentifiers)
        reconfigure(items: diffableSnapshot.reconfiguredItemIdentifiers)
        reload(sections: diffableSnapshot.reloadedSectionIdentifiers)
    }

    /// The equivalent UIKit snapshot.
    var diffableDataSourceSnapshot: NSDiffableDataSourceSnapshot<SectionID, ItemID> {
        var snapshot = NSDiffableDataSourceSnapshot<SectionID, ItemID>()
        snapshot.appendSections(sectionIdentifiers)
        for index in sectionIdentifiers.indices {
            snapshot.appendItems(itemIdentifiers(sectionIndex: index), toSection: sectionIdentifiers[index])
        }
        snapshot.reloadItems(Array(reloadedItemIdentifiers))
        snapshot.reconfigureItems(Array(reconfiguredItemIdentifiers))
        snapshot.reloadSections(Array(reloadedSectionIdentifiers))
        return snapshot
    }
}

public extension CollectionDiffableDataSource {
    /// Shows a UIKit snapshot (converted to a `ListSnapshot`).
    func apply(
        diffableSnapshot: NSDiffableDataSourceSnapshot<SectionID, ItemID>,
        animatingDifferences: Bool = true
    ) async {
        await apply(
            snapshot: ListSnapshot(diffableSnapshot: diffableSnapshot),
            animatingDifferences: animatingDifferences
        )
    }
}

public extension TableDiffableDataSource {
    /// Shows a UIKit snapshot (converted to a `ListSnapshot`).
    func apply(
        diffableSnapshot: NSDiffableDataSourceSnapshot<SectionID, ItemID>,
        animatingDifferences: Bool = true
    ) async {
        await apply(
            snapshot: ListSnapshot(diffableSnapshot: diffableSnapshot),
            animatingDifferences: animatingDifferences
        )
    }
}
