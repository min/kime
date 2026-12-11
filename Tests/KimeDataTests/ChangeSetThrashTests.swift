import Foundation
@testable import KimeData
import KimeTestSupport
import Testing

/// What kinds of change a run of thrash updates exercised (so a property test cannot silently degrade
/// into checking empty updates).
private struct ThrashCoverage {
    var sectionInserts = 0
    var sectionDeletes = 0
    var sectionReloads = 0
    var itemInserts = 0
    var itemDeletes = 0
    var itemReloads = 0

    mutating func record(_ update: ThrashUpdate) {
        if !update.insertedSectionIndexes.isEmpty {
            sectionInserts += 1
        }
        if !update.deletedSectionIndexes.isEmpty {
            sectionDeletes += 1
        }
        if !update.replacedSectionIndexes.isEmpty {
            sectionReloads += 1
        }
        if update.insertedItemIndexes.contains(where: { !$0.isEmpty }) {
            itemInserts += 1
        }
        if update.deletedItemIndexes.contains(where: { !$0.isEmpty }) {
            itemDeletes += 1
        }
        if update.replacedItemIndexes.contains(where: { !$0.isEmpty }) {
            itemReloads += 1
        }
    }

    var exercisedEveryKind: Bool {
        [sectionInserts, sectionDeletes, sectionReloads, itemInserts, itemDeletes, itemReloads].allSatisfy { $0 > 0 }
    }
}

/// The data-model half of upstream `ASCollectionViewThrashTests` / `ASTableViewThrashTests`: thrash
/// updates are replayed into a `HierarchyChangeSet` instead of a view, and checked against the model.
@Suite struct ChangeSetThrashTests {
    /// Completes a change set for `update` and checks every model property:
    /// - validation passes;
    /// - applying the final deletes then inserts to the old data yields the new data;
    /// - surviving sections and items map to where the same IDs are in the new data, and back;
    /// - deleted sections/items map to nil, inserted ones map back to nil.
    ///
    /// `context` (seed and step) prefixes every failure message so a failing case can be replayed.
    private func verify(
        _ update: ThrashUpdate,
        context: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        var changeSet = HierarchyChangeSet(oldItemCounts: update.oldItemCounts)
        update.record(into: &changeSet)
        do {
            try changeSet.markCompleted(newItemCounts: update.newItemCounts)
        } catch {
            Issue.record("\(context): validation failed: \(error)\n\(update)", sourceLocation: sourceLocation)
            throw error
        }

        let rebuilt = applyFinalChanges(of: changeSet, to: update.oldData, new: update.data)
        #expect(rebuilt == update.data, "\(context)\n\(update)", sourceLocation: sourceLocation)

        for (oldSection, section) in update.oldData.enumerated() {
            if update.deletedSectionIndexes.contains(oldSection) {
                #expect(
                    changeSet.newSection(forOldSection: oldSection) == nil,
                    "\(context): section \(oldSection)",
                    sourceLocation: sourceLocation
                )
                continue
            }
            let newSection = try #require(
                changeSet.newSection(forOldSection: oldSection),
                "\(context): section \(oldSection)",
                sourceLocation: sourceLocation
            )
            #expect(
                changeSet.oldSection(forNewSection: newSection) == oldSection,
                "\(context): section \(oldSection)",
                sourceLocation: sourceLocation
            )
            if update.replacedSectionIndexes.contains(oldSection) {
                continue // Reloaded: same position, new content.
            }
            #expect(
                update.data[newSection].sectionID == section.sectionID,
                "\(context): section \(oldSection)",
                sourceLocation: sourceLocation
            )

            for (oldItem, item) in section.items.enumerated() {
                let oldIndexPath = ip(oldSection, oldItem)
                let newIndexPath = changeSet.newIndexPath(forOldIndexPath: oldIndexPath)
                if update.deletedItemIndexes[oldSection].contains(oldItem) {
                    #expect(newIndexPath == nil, "\(context): \(oldIndexPath)", sourceLocation: sourceLocation)
                    continue
                }
                let mapped = try #require(newIndexPath, "\(context): \(oldIndexPath)", sourceLocation: sourceLocation)
                #expect(
                    changeSet.oldIndexPath(forNewIndexPath: mapped) == oldIndexPath,
                    "\(context): \(oldIndexPath)",
                    sourceLocation: sourceLocation
                )
                if !update.replacedItemIndexes[oldSection].contains(oldItem) {
                    #expect(
                        update.data[mapped.sectionIndex].items[mapped.itemIndex] == item,
                        "\(context): \(oldIndexPath)",
                        sourceLocation: sourceLocation
                    )
                }
            }
        }

        for newSection in update.insertedSectionIndexes {
            #expect(
                changeSet.oldSection(forNewSection: newSection) == nil,
                "\(context): new section \(newSection)",
                sourceLocation: sourceLocation
            )
        }
        for (newSection, indexes) in update.insertedItemIndexes.enumerated() {
            for item in indexes {
                #expect(
                    changeSet.oldIndexPath(forNewIndexPath: ip(newSection, item)) == nil,
                    "\(context): new \(ip(newSection, item))",
                    sourceLocation: sourceLocation
                )
            }
        }
    }

    /// Runs `steps` chained updates from `seed`, each starting from the previous update's new data.
    private func thrashChained(seed: UInt64, steps: Int, coverage: inout ThrashCoverage) throws {
        var rng = SeededGenerator(seed: seed)
        var ids = ThrashIDs()
        var data = ids.sections(count: ThrashConstants.initialSectionCount)
        for step in 0..<steps {
            let update = ThrashUpdate(data: data, ids: &ids, rng: &rng)
            coverage.record(update)
            try verify(update, context: "seed \(seed), step \(step)")
            data = update.data.isEmpty ? ids.sections(count: ThrashConstants.initialSectionCount) : update.data
        }
    }

    private func recordedUpdate() throws -> ThrashUpdate {
        let base64 = try String(contentsOf: Fixtures.resource("ASThrashTestRecordedCase"), encoding: .utf8)
        return try decodeRecordedThrashUpdate(base64: base64)
    }

    // new: the recorded fixture decodes into a self-consistent update (exercises only test helpers)
    @Test func recordedCaseDecodes() throws {
        let update = try recordedUpdate()
        #expect(!update.oldData.isEmpty)
        #expect(update.deletedItemIndexes.count == update.oldData.count)
        #expect(update.replacedItemIndexes.count == update.oldData.count)
        #expect(update.insertedItemIndexes.count == update.data.count)
        #expect(update.data.count == update.oldData.count + update.insertedSectionIndexes.count - update
            .deletedSectionIndexes.count)
    }

    // upstream: ASCollectionViewThrashTests.testRecordedThrashCase, ASTableViewThrashTests.testRecordedThrashCase
    @Test func recordedThrashCase() throws {
        try verify(recordedUpdate(), context: "recorded case")
    }

    // upstream: ASCollectionViewThrashTests.testThrashingWildly, ASTableViewThrashTests.testThrashingWildly
    @Test(arguments: 0..<ThrashConstants.thrashingIterationCount) func thrashingWildly(iteration: Int) throws {
        var rng = SeededGenerator(seed: UInt64(iteration))
        var ids = ThrashIDs()
        let sections = ids.sections(count: ThrashConstants.initialSectionCount)
        try verify(ThrashUpdate(data: sections, ids: &ids, rng: &rng), context: "seed \(iteration)")
    }

    // new: many seeded thrash updates, chained so later updates start from irregular data
    // (property test of HierarchyChangeSet against the thrash model)
    @Test func thrashingChainedUpdates() throws {
        var coverage = ThrashCoverage()
        try thrashChained(seed: 0xA5D1_7E57, steps: 300, coverage: &coverage)
        #expect(coverage.exercisedEveryKind, "\(coverage)")
    }

    // new: the same property over many independent seeds (100 seeds × 30 chained updates)
    @Test func thrashingManySeeds() throws {
        var coverage = ThrashCoverage()
        for seed in UInt64(1000)..<1100 {
            try thrashChained(seed: seed, steps: 30, coverage: &coverage)
        }
        #expect(coverage.exercisedEveryKind, "\(coverage)")
        // Each kind of change shows up in a good share of the 3,000 updates.
        #expect(coverage.sectionReloads > 300 && coverage.itemReloads > 300, "\(coverage)")
    }

    // new: the thrash generator itself honours upstream's constraints (exercises only test helpers)
    @Test func thrashGeneratorRespectsConstraints() {
        var rng = SeededGenerator(seed: 7)
        var ids = ThrashIDs()
        for _ in 0..<200 {
            let update = ThrashUpdate(
                data: ids.sections(count: ThrashConstants.initialSectionCount),
                ids: &ids,
                rng: &rng
            )
            #expect(update.deletedSectionIndexes.isDisjoint(with: update.replacedSectionIndexes))
            for s in update.oldData.indices {
                #expect(update.deletedItemIndexes[s].isDisjoint(with: update.replacedItemIndexes[s]))
                if update.deletedSectionIndexes.contains(s) || update.replacedSectionIndexes.contains(s) {
                    #expect(update.deletedItemIndexes[s].isEmpty)
                    #expect(update.replacedItemIndexes[s].isEmpty)
                }
            }
            #expect(update.data.count == update.oldData.count + update.insertedSectionIndexes.count - update
                .deletedSectionIndexes.count)
        }
    }
}
