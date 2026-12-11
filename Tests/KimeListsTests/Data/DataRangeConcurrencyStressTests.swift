import Dispatch
import Foundation
@testable import KimeCore
@testable import KimeData
@testable import KimeDisplay
@testable import KimeLayout
@testable import KimeLists
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// New suite (no upstream test file), added by the group D impl pass: the data-and-ranges half of
// `ListConcurrencyStressTests`, which needs the collection and table nodes (groups C and T). A
// `DataController` wired to a `RangeController` through fakes takes a stream of inserts, deletes and
// moves from main without waiting, while background threads read both maps, the allocated nodes'
// frames and interface states, and flip selection and highlight on the nodes. Run under Thread
// Sanitizer by the gate; a data race fails it even when every expectation holds.

/// A cell node measured off main; returns a fixed size.
private final class DataRangeStressCellNode: CellNode {
    nonisolated override func size(fitting constrainedSize: CGSize) -> CGSize {
        CGSize(width: constrainedSize.width, height: 44)
    }
}

/// Counts in section order, node blocks that build `DataRangeStressCellNode`s.
@MainActor private final class DataRangeStressSource: DataControllerSource {
    var itemCounts: [Int] = []

    func dataController(
        _ dataController: DataController,
        nodeBlockAt indexPath: IndexPath
    ) -> (block: CellFactory, shouldAsyncLayout: Bool) {
        ({ DataRangeStressCellNode() }, true)
    }

    func dataController(_ dataController: DataController, rowsInSection section: Int) -> Int {
        itemCounts[section]
    }

    func numberOfSections(in dataController: DataController) -> Int {
        itemCounts.count
    }

    func dataController(
        _ dataController: DataController,
        presentedSizeFor element: CellElement,
        matches size: CGSize
    ) -> Bool {
        true
    }

    func dataController(
        _ dataController: DataController,
        nodeModelForItemAt indexPath: IndexPath
    ) -> (any Sendable)? {
        nil
    }

    func dataController(
        _ dataController: DataController,
        shouldSynchronouslyProcess changeSet: HierarchyChangeSet
    ) -> Bool {
        false
    }

    var dataControllerShouldEagerlyLayoutNodes: Bool {
        true
    }

    var dataControllerShouldSerializeNodeCreation: Bool {
        false
    }

    func dataController(_ dataController: DataController, constrainedSizeForNodeAt indexPath: IndexPath) -> SizeRange {
        SizeRange(min: CGSize(width: 320, height: 0), max: CGSize(width: 320, height: CGFloat.greatestFiniteMagnitude))
    }
}

/// Plays the list view for the range controller: the first `visibleCount` items of the visible map
/// are "on screen", the next ones are in the ranges.
@MainActor
private final class DataRangeStressView: RangeControllerDataSource, RangeControllerDelegate, RangeLayoutSource {
    weak var dataController: DataController?
    var tuningParameters = RangeTuningTable.default
    var visibleCount = 4
    var direction: ScrollDirection = .down
    var applied = 0

    private var map: CellElementMap {
        dataController?.visibleMap ?? CellElementMap()
    }

    private func items(_ range: Range<Int>, in map: CellElementMap) -> Set<CellElement> {
        let items = map.itemElements
        return Set(items[min(range.lowerBound, items.count)..<min(range.upperBound, items.count)])
    }

    func visibleElements(for rangeController: RangeController) -> Set<CellElement> {
        items(0..<visibleCount, in: map)
    }

    func scrollDirection(for rangeController: RangeController) -> ScrollDirection {
        direction
    }

    func interfaceState(for rangeController: RangeController) -> InterfaceState {
        .inHierarchy
    }

    func elementMap(for rangeController: RangeController) -> CellElementMap {
        map
    }

    var nameForRangeControllerDataSource: String {
        "DataRangeStressView"
    }

    func rangeController(
        _ rangeController: RangeController,
        update changeSet: HierarchyChangeSet,
        updates: @escaping @MainActor () -> Void
    ) {
        updates()
        applied += 1
        var changeSet = changeSet
        changeSet.executeCompletionHandler(finished: true)
    }

    func rangeControllerShouldUpdateRanges(_ rangeController: RangeController) -> Bool {
        true
    }

    func elements(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        rangeType: LayoutRangeType,
        map: CellElementMap
    ) -> Set<CellElement> {
        items(0..<(rangeType == .display ? visibleCount + 4 : visibleCount + 8), in: map)
    }

    func allElements(
        forScrolling scrollDirection: ScrollDirection,
        rangeMode: LayoutRangeMode,
        map: CellElementMap
    ) -> RangeElements<CellElementPayload> {
        RangeElements(
            display: elements(forScrolling: scrollDirection, rangeMode: rangeMode, rangeType: .display, map: map),
            preload: elements(forScrolling: scrollDirection, rangeMode: rangeMode, rangeType: .preload, map: map)
        )
    }
}

@Suite @MainActor struct DataRangeConcurrencyStressTests {
    // new: concurrent submission, off-main allocation and measurement, range updates and background
    // reads end in a consistent state: the visible map matches the data source, every item has an
    // allocated, measured node, and the visible items are Visible.
    @Test func updatesWhileReadingFromBackgroundThreads() async throws {
        let source = DataRangeStressSource()
        source.itemCounts = [20, 10]
        let view = DataRangeStressView()
        let dataController = DataController(dataSource: source, node: nil)
        let rangeController = RangeController()
        view.dataController = dataController
        dataController.delegate = rangeController
        rangeController.dataSource = view
        rangeController.delegate = view
        rangeController.layoutSource = view

        func submit(_ edit: (inout HierarchyChangeSet) -> Void) throws {
            let map = dataController.pendingMap
            var changeSet = HierarchyChangeSet(oldItemCounts: (0..<map.sectionCount)
                .map { map.itemCount(section: $0) })
            edit(&changeSet)
            try dataController.update(with: changeSet)
        }

        try submit { $0.reloadData() }

        // Background readers run until `stop` is set.
        let stop = Atomic<Bool>(false)
        let reads = Atomic<Int>(0)
        let readers = (0..<3).map { reader in
            Thread {
                while !stop.load(ordering: .relaxed) {
                    let map = reader.isMultiple(of: 2) ? dataController.visibleMap : dataController.pendingMap
                    for element in map {
                        if let node = element.nodeIfAllocated {
                            _ = node.frame
                            _ = node.interfaceState
                            if reader == 1 {
                                node.isSelected.toggle()
                                node.isHighlighted = !node.isSelected
                            }
                        }
                        _ = element.payload.constrainedSize
                    }
                    _ = dataController.isProcessingUpdates
                    reads.add(1, ordering: .relaxed)
                }
            }
        }
        readers.forEach { $0.start() }

        var generator = SystemRandomNumberGenerator()
        for round in 0..<300 {
            let section = Int.random(in: 0..<2, using: &generator)
            let count = source.itemCounts[section]
            switch round % 3 {
            case 0:
                let item = Int.random(in: 0...count, using: &generator)
                source.itemCounts[section] += 1
                try submit { $0.insertItems(at: [ip(section, item)]) }
            case 1 where count > 1:
                let item = Int.random(in: 0..<count, using: &generator)
                source.itemCounts[section] -= 1
                try submit { $0.deleteItems(at: [ip(section, item)]) }
            default:
                try submit { $0.reloadItems(at: [ip(section, 0)]) }
            }
            view.direction = round.isMultiple(of: 2) ? .down : .up
            rangeController.visibleNodeIndexPathsDidChange(scrollDirection: view.direction)
            if round.isMultiple(of: 25) {
                // Let range updates and main-serial-queue deliveries interleave with submissions.
                await Task.yield()
            }
        }

        dataController.waitUntilAllUpdatesAreProcessed()
        #expect(await waitUntil { !dataController.isProcessingUpdates && !rangeController.needsRangeUpdate })
        stop.store(true, ordering: .relaxed)
        #expect(await waitUntil { readers.allSatisfy(\.isFinished) })
        #expect(reads.load(ordering: .relaxed) > 0)

        let visibleMap = dataController.visibleMap
        #expect((0..<visibleMap.sectionCount).map { visibleMap.itemCount(section: $0) } == source.itemCounts)
        for element in visibleMap {
            let node = try #require(element.nodeIfAllocated)
            #expect(node.frame.size == CGSize(width: 320, height: 44))
        }
        rangeController.updateRanges()
        for element in visibleMap.itemElements.prefix(view.visibleCount) {
            #expect(element.nodeIfAllocated?.isVisible == true)
        }
        withExtendedLifetime((source, view, dataController, rangeController)) {}
    }
}
