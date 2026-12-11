// Copied from Tests/KimeDataTests/ThrashModel.swift (test targets cannot import each other): the
// upstream ASThrashUtility model used by the view halves of the thrash tests
// (ASCollectionViewThrashTests, ASTableViewThrashTests). Shared support for groups C and T; contains
// no suites. Keep in sync with the KimeData copy.
import Foundation
@testable import KimeData
@testable import KimeLists

// The data-model half of upstream Tests/ASThrashUtility.{h,m}: seeded random generation of
// section/item insert/delete/reload batches against a model, and replaying them into a
// HierarchyChangeSet. The UIKit half (data sources, table/collection views) belongs to KimeLists.

enum ThrashConstants {
    static let initialSectionCount = 10 // kInitialSectionCount
    static let initialItemCount = 10 // kInitialItemCount
    static let minimumItemCount = 5 // kMinimumItemCount
    static let minimumSectionCount = 3 // kMinimumSectionCount
    static let fickleness: Float = 0.1 // kFickleness
    static let thrashingIterationCount = 10 // kThrashingIterationCount
}

struct ThrashItem: Hashable, CustomStringConvertible {
    let itemID: Int
    var description: String {
        "<Item \(itemID)>"
    }
}

/// Upstream `ASThrashTestSection`; equal by `sectionID` there, compared by content here.
struct ThrashSection: Hashable, CustomStringConvertible {
    let sectionID: Int
    var items: [ThrashItem]
    var description: String {
        "<Section \(sectionID): \(items.map(\.itemID))>"
    }
}

/// Hands out item and section IDs (upstream used process-wide atomic counters).
struct ThrashIDs {
    private var nextItemID = 1
    private var nextSectionID = 1

    mutating func items(count: Int) -> [ThrashItem] {
        (0..<count).map { _ in
            defer { nextItemID += 1 }
            return ThrashItem(itemID: nextItemID)
        }
    }

    mutating func sections(count: Int) -> [ThrashSection] {
        (0..<count).map { _ in
            defer { nextSectionID += 1 }
            return ThrashSection(sectionID: nextSectionID, items: items(count: ThrashConstants.initialItemCount))
        }
    }
}

/// Upstream `+[NSIndexSet randomIndexesLessThan:probability:insertMode:]`. In insert mode every hit
/// extends the range by one, since an insertion makes the array longer.
func randomIndexes(
    lessThan max: Int,
    probability: Float,
    insertMode: Bool,
    using rng: inout SeededGenerator
) -> IndexSet {
    var indexes = IndexSet()
    let cutoff = UInt32(probability * 100)
    var max = max
    var i = 0
    while i < max {
        if UInt32.random(in: 0..<100, using: &rng) < cutoff {
            indexes.insert(i)
            if insertMode {
                max += 1
            }
        }
        i += 1
    }
    return indexes
}

/// Upstream `ASThrashUpdate`.
struct ThrashUpdate: CustomStringConvertible {
    var oldData: [ThrashSection]
    var data: [ThrashSection]
    var deletedSectionIndexes = IndexSet()
    var replacedSectionIndexes = IndexSet()
    var insertedSectionIndexes = IndexSet()
    /// Indexed by old section.
    var deletedItemIndexes: [IndexSet] = []
    /// Indexed by old section.
    var replacedItemIndexes: [IndexSet] = []
    /// Indexed by new section.
    var insertedItemIndexes: [IndexSet] = []

    /// Upstream `-initWithData:`, step for step.
    init(data oldData: [ThrashSection], ids: inout ThrashIDs, rng: inout SeededGenerator) {
        self.oldData = oldData
        var data = oldData

        // Randomly reload some items
        for s in data.indices {
            let indexes = randomIndexes(
                lessThan: data[s].items.count,
                probability: ThrashConstants.fickleness,
                insertMode: false,
                using: &rng
            )
            let newItems = ids.items(count: indexes.count)
            for (index, item) in zip(indexes, newItems) {
                data[s].items[index] = item
            }
            replacedItemIndexes.append(indexes)
        }

        // Randomly replace some sections
        replacedSectionIndexes = randomIndexes(
            lessThan: data.count,
            probability: ThrashConstants.fickleness,
            insertMode: false,
            using: &rng
        )
        let replacingSections = ids.sections(count: replacedSectionIndexes.count)
        for (index, section) in zip(replacedSectionIndexes, replacingSections) {
            data[index] = section
        }

        // Randomly delete some items
        for s in data.indices {
            if data[s].items.count >= ThrashConstants.minimumItemCount {
                var indexes = randomIndexes(
                    lessThan: data[s].items.count,
                    probability: ThrashConstants.fickleness,
                    insertMode: false,
                    using: &rng
                )
                // Cannot reload & delete the same item.
                indexes.subtract(replacedItemIndexes[s])
                for index in indexes.reversed() {
                    data[s].items.remove(at: index)
                }
                deletedItemIndexes.append(indexes)
            } else {
                deletedItemIndexes.append(IndexSet())
            }
        }

        // Randomly delete some sections
        if data.count >= ThrashConstants.minimumSectionCount {
            deletedSectionIndexes = randomIndexes(
                lessThan: data.count,
                probability: ThrashConstants.fickleness,
                insertMode: false,
                using: &rng
            )
        }
        // Cannot replace & delete the same section.
        deletedSectionIndexes.subtract(replacedSectionIndexes)
        // Cannot delete/replace item in deleted/replaced section
        for s in deletedSectionIndexes.union(replacedSectionIndexes) {
            replacedItemIndexes[s] = IndexSet()
            deletedItemIndexes[s] = IndexSet()
        }
        for index in deletedSectionIndexes.reversed() {
            data.remove(at: index)
        }

        // Randomly insert some sections
        insertedSectionIndexes = randomIndexes(
            lessThan: data.count + 1,
            probability: ThrashConstants.fickleness,
            insertMode: true,
            using: &rng
        )
        let insertedSections = ids.sections(count: insertedSectionIndexes.count)
        for (index, section) in zip(insertedSectionIndexes, insertedSections) {
            data.insert(section, at: index)
        }

        // Randomly insert some items, only into old sections (not replaced/inserted ones).
        let oldSectionIDs = Set(oldData.map(\.sectionID))
        for s in data.indices {
            if oldSectionIDs.contains(data[s].sectionID) {
                let indexes = randomIndexes(
                    lessThan: data[s].items.count + 1,
                    probability: ThrashConstants.fickleness,
                    insertMode: true,
                    using: &rng
                )
                let newItems = ids.items(count: indexes.count)
                for (index, item) in zip(indexes, newItems) {
                    data[s].items.insert(item, at: index)
                }
                insertedItemIndexes.append(indexes)
            } else {
                insertedItemIndexes.append(IndexSet())
            }
        }

        self.data = data
    }

    init(
        oldData: [ThrashSection],
        data: [ThrashSection],
        deletedSectionIndexes: IndexSet,
        replacedSectionIndexes: IndexSet,
        insertedSectionIndexes: IndexSet,
        deletedItemIndexes: [IndexSet],
        replacedItemIndexes: [IndexSet],
        insertedItemIndexes: [IndexSet]
    ) {
        self.oldData = oldData
        self.data = data
        self.deletedSectionIndexes = deletedSectionIndexes
        self.replacedSectionIndexes = replacedSectionIndexes
        self.insertedSectionIndexes = insertedSectionIndexes
        self.deletedItemIndexes = deletedItemIndexes
        self.replacedItemIndexes = replacedItemIndexes
        self.insertedItemIndexes = insertedItemIndexes
    }

    var description: String {
        """
        ThrashUpdate:
        Old data: \(oldData)
        Deleted items: \(deletedItemIndexes.map { Array($0) })
        Deleted sections: \(Array(deletedSectionIndexes))
        Replaced items: \(replacedItemIndexes.map { Array($0) })
        Replaced sections: \(Array(replacedSectionIndexes))
        Inserted items: \(insertedItemIndexes.map { Array($0) })
        Inserted sections: \(Array(insertedSectionIndexes))
        New data: \(data)
        """
    }

    /// Records the update the way upstream's `-applyUpdateUsingBatchUpdates:…` / `-applyUpdate:toDataSource:`
    /// submit it to the view: section inserts, deletes, reloads, then item inserts, deletes, reloads.
    /// Empty submissions are skipped, as `ASCollectionView` / `ASTableView` do.
    func record(into changeSet: inout HierarchyChangeSet) {
        if !insertedSectionIndexes.isEmpty {
            changeSet.insertSections(insertedSectionIndexes)
        }
        if !deletedSectionIndexes.isEmpty {
            changeSet.deleteSections(deletedSectionIndexes)
        }
        if !replacedSectionIndexes.isEmpty {
            changeSet.reloadSections(replacedSectionIndexes)
        }
        for (section, indexes) in insertedItemIndexes.enumerated() where !indexes.isEmpty {
            changeSet.insertItems(at: indexes.map { ip(section, $0) })
        }
        for (section, indexes) in deletedItemIndexes.enumerated() where !indexes.isEmpty {
            changeSet.deleteItems(at: indexes.map { ip(section, $0) })
        }
        for (section, indexes) in replacedItemIndexes.enumerated() where !indexes.isEmpty {
            changeSet.reloadItems(at: indexes.map { ip(section, $0) })
        }
    }

    var oldItemCounts: [Int] {
        oldData.map(\.items.count)
    }

    var newItemCounts: [Int] {
        data.map(\.items.count)
    }
}

/// Applies a completed change set's final changes to `old` the way a data controller does — item
/// deletes, section deletes, section inserts, item inserts — taking inserted content from `new`.
/// For a correct change set the result equals `new`.
func applyFinalChanges(
    of changeSet: HierarchyChangeSet,
    to old: [ThrashSection],
    new: [ThrashSection]
) -> [ThrashSection] {
    var model = old
    for change in changeSet.itemChanges(ofType: .delete) {
        for indexPath in change.indexPaths {
            model[indexPath.sectionIndex].items.remove(at: indexPath.itemIndex)
        }
    }
    for change in changeSet.sectionChanges(ofType: .delete) {
        for section in change.indexSet.reversed() {
            model.remove(at: section)
        }
    }
    for change in changeSet.sectionChanges(ofType: .insert) {
        for section in change.indexSet {
            model.insert(new[section], at: section)
        }
    }
    for change in changeSet.itemChanges(ofType: .insert) {
        for indexPath in change.indexPaths {
            model[indexPath.sectionIndex].items.insert(
                new[indexPath.sectionIndex].items[indexPath.itemIndex],
                at: indexPath.itemIndex
            )
        }
    }
    return model
}

// MARK: Recorded case

// Upstream's recorded case is an NSKeyedArchiver archive of ASThrashUpdate / ASThrashTestSection /
// ASThrashTestItem. These test-only classes read it without KVC.

@objc(KimeArchivedThrashItem) final class ArchivedThrashItem: NSObject, NSCoding {
    let itemID: Int

    init?(coder: NSCoder) {
        itemID = coder.decodeInteger(forKey: "itemID")
    }

    func encode(with coder: NSCoder) {}
}

@objc(KimeArchivedThrashSection) final class ArchivedThrashSection: NSObject, NSCoding {
    let sectionID: Int
    let items: [ArchivedThrashItem]

    init?(coder: NSCoder) {
        sectionID = coder.decodeInteger(forKey: "sectionID")
        guard let items = coder.decodeObject(forKey: "items") as? [ArchivedThrashItem] else { return nil }
        self.items = items
    }

    func encode(with coder: NSCoder) {}

    var model: ThrashSection {
        ThrashSection(sectionID: sectionID, items: items.map { ThrashItem(itemID: $0.itemID) })
    }
}

@objc(KimeArchivedThrashUpdate) final class ArchivedThrashUpdate: NSObject, NSCoding {
    let version: Int
    let dictionary: NSDictionary

    init?(coder: NSCoder) {
        version = coder.decodeInteger(forKey: "_version")
        guard let dictionary = coder.decodeObject(forKey: "_dict") as? NSDictionary else { return nil }
        self.dictionary = dictionary
    }

    func encode(with coder: NSCoder) {}
}

enum RecordedThrashCaseError: Error {
    case unreadable(String)
}

/// Upstream `+[ASThrashUpdate thrashUpdateWithBase64String:]` (serialisation version 1).
func decodeRecordedThrashUpdate(base64: String) throws -> ThrashUpdate {
    let trimmed = base64.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let data = Data(base64Encoded: trimmed) else { throw RecordedThrashCaseError.unreadable("base64") }
    let unarchiver = try NSKeyedUnarchiver(forReadingFrom: data)
    unarchiver.requiresSecureCoding = false
    unarchiver.setClass(ArchivedThrashUpdate.self, forClassName: "ASThrashUpdate")
    unarchiver.setClass(ArchivedThrashSection.self, forClassName: "ASThrashTestSection")
    unarchiver.setClass(ArchivedThrashItem.self, forClassName: "ASThrashTestItem")
    guard let archived = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? ArchivedThrashUpdate else {
        throw RecordedThrashCaseError.unreadable("root object")
    }
    guard archived.version == 1 else { throw RecordedThrashCaseError.unreadable("version \(archived.version)") }
    let dict = archived.dictionary

    func sections(_ key: String) throws -> [ThrashSection] {
        guard let value = dict[key] as? [ArchivedThrashSection] else { throw RecordedThrashCaseError.unreadable(key) }
        return value.map(\.model)
    }
    func indexSet(_ key: String) throws -> IndexSet {
        guard let value = dict[key] as? NSIndexSet else { throw RecordedThrashCaseError.unreadable(key) }
        return value as IndexSet
    }
    func indexSets(_ key: String) throws -> [IndexSet] {
        guard let value = dict[key] as? [NSIndexSet] else { throw RecordedThrashCaseError.unreadable(key) }
        return value.map { $0 as IndexSet }
    }

    return try ThrashUpdate(
        oldData: sections("oldData"),
        data: sections("data"),
        deletedSectionIndexes: indexSet("deletedSectionIndexes"),
        replacedSectionIndexes: indexSet("replacedSectionIndexes"),
        insertedSectionIndexes: indexSet("insertedSectionIndexes"),
        deletedItemIndexes: indexSets("deletedItemIndexes"),
        replacedItemIndexes: indexSets("replacedItemIndexes"),
        insertedItemIndexes: indexSets("insertedItemIndexes")
    )
}

// MARK: - Helpers copied from Tests/KimeDataTests/TestHelpers.swift

/// `[section, item]`.
func ip(_ section: Int, _ item: Int) -> IndexPath {
    IndexPath(indexes: [section, item])
}

/// A small deterministic generator (SplitMix64) so property tests are reproducible.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
