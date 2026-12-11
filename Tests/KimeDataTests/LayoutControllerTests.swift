import CoreGraphics
import Foundation
@testable import KimeData
import Testing

/// A layout that returns the attributes intersecting the rect plus any `extras` (as flow layout
/// returns elements beyond the requested rect).
private struct FakeLayout: LayoutAttributesProvider {
    var attributes: [LayoutAttributes]
    var extras: [LayoutAttributes] = []

    func layoutAttributes(rect: CGRect) -> [LayoutAttributes] {
        attributes.filter { $0.frame.intersects(rect) } + extras
    }
}

/// A table of uniform rows (upstream UITableView -indexPathsForRowsInRect:).
private struct FakeRows: RowIndexPathProvider {
    var rowFrames: [IndexPath: CGRect]

    func indexPathsForRows(in rect: CGRect) -> [IndexPath] {
        rowFrames.filter { $0.value.intersects(rect) }.map(\.key)
    }
}

/// One section of 10 items, 80pt tall, every 100pt starting at y = 10; plus a header and a decoration.
private struct Column {
    let items = makeItems([10])
    let header = TestElement(supplementaryElementKind: "header", payload: "header")

    var map: TestMap {
        TestMap(sections: makeSections(1), items: items, supplementaryElements: ["header": [ip(0, 0): header]])
    }

    func frame(_ i: Int) -> CGRect {
        CGRect(x: 0, y: CGFloat(i) * 100 + 10, width: 100, height: 80)
    }

    var layout: FakeLayout {
        FakeLayout(attributes: (0..<10).map { .cell(indexPath: ip(0, $0), frame: frame($0)) })
    }

    func elements(_ indexes: [Int]) -> Set<TestElement> {
        Set(indexes.map { items[0][$0] })
    }
}

private let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)

/// Upstream has no tests for range selection; expected values follow ASCollectionViewLayoutController.mm,
/// ASTableLayoutController.mm and the default tuning table in ASAbstractLayoutController.mm.
@Suite struct LayoutControllerTests {
    // new: -rangeBoundsWithScrollDirection:rangeTuningParameters:
    @Test func rangeBounds() {
        let controller = CollectionLayoutController()
        let full = controller.tuningParameters(for: .full, rangeType: .display)
        #expect(controller.rangeBounds(
            viewBounds: bounds,
            scrollableDirections: .vertical,
            scrollDirection: .down,
            tuningParameters: full
        )
            == CGRect(x: 0, y: -50, width: 100, height: 250))
    }

    // new: -elementsForScrolling:rangeMode:rangeType:map: scrolling down, full mode
    @Test func collectionElementsScrollingDown() {
        let column = Column()
        let controller = CollectionLayoutController()
        // Display range y ∈ [-50, 200): items 0 and 1. Preload y ∈ [-150, 350): items 0–3.
        let display = controller.elements(
            forScrolling: .down,
            rangeMode: .full,
            rangeType: .display,
            viewBounds: bounds,
            scrollableDirections: .vertical,
            map: column.map,
            layout: column.layout
        )
        let preload = controller.elements(
            forScrolling: .down,
            rangeMode: .full,
            rangeType: .preload,
            viewBounds: bounds,
            scrollableDirections: .vertical,
            map: column.map,
            layout: column.layout
        )
        #expect(display == column.elements([0, 1]))
        #expect(preload == column.elements([0, 1, 2, 3]))
    }

    // new: -elementsForScrolling:… scrolling up puts the leading buffer above
    @Test func collectionElementsScrollingUp() {
        let column = Column()
        let controller = CollectionLayoutController()
        let scrolled = CGRect(x: 0, y: 500, width: 100, height: 100)
        // Display y ∈ [400, 650): items 4, 5, 6 (610–690 starts before 650). Preload y ∈ [250, 750): items 2–7.
        let display = controller.elements(
            forScrolling: .up,
            rangeMode: .full,
            rangeType: .display,
            viewBounds: scrolled,
            scrollableDirections: .vertical,
            map: column.map,
            layout: column.layout
        )
        let preload = controller.elements(
            forScrolling: .up,
            rangeMode: .full,
            rangeType: .preload,
            viewBounds: scrolled,
            scrollableDirections: .vertical,
            map: column.map,
            layout: column.layout
        )
        #expect(display == column.elements([4, 5, 6]))
        #expect(preload == column.elements([2, 3, 4, 5, 6, 7]))
    }

    // new: -elementsForScrolling:… in visible-only mode selects just the bounds
    @Test func collectionElementsVisibleOnly() {
        let column = Column()
        let controller = CollectionLayoutController()
        let display = controller.elements(
            forScrolling: .down,
            rangeMode: .visibleOnly,
            rangeType: .display,
            viewBounds: bounds,
            scrollableDirections: .vertical,
            map: column.map,
            layout: column.layout
        )
        #expect(display == column.elements([0]))
    }

    // new: -elementsWithinRangeBounds:map: drops attributes outside the range unless transformed
    @Test func collectionFiltersOutOfRangeAttributes() {
        let column = Column()
        var layout = column.layout
        layout.extras = [.cell(indexPath: ip(0, 9), frame: column.frame(9))]
        let controller = CollectionLayoutController()
        let display = controller.elements(
            forScrolling: .down,
            rangeMode: .visibleOnly,
            rangeType: .display,
            viewBounds: bounds,
            scrollableDirections: .vertical,
            map: column.map,
            layout: layout
        )
        #expect(display == column.elements([0]))

        var transformed = LayoutAttributes.cell(indexPath: ip(0, 9), frame: column.frame(9))
        transformed.isTransformIdentity = false
        layout.extras = [transformed]
        let withTransformed = controller.elements(
            forScrolling: .down,
            rangeMode: .visibleOnly,
            rangeType: .display,
            viewBounds: bounds,
            scrollableDirections: .vertical,
            map: column.map,
            layout: layout
        )
        #expect(withTransformed == column.elements([0, 9]))
    }

    // new: -[ASElementMap elementForLayoutAttributes:] maps supplementaries; decorations have no element
    @Test func collectionSupplementaryAndDecorationAttributes() {
        let column = Column()
        var layout = column.layout
        layout.attributes.append(.supplementary(
            kind: "header",
            indexPath: ip(0, 0),
            frame: CGRect(x: 0, y: 0, width: 100, height: 10)
        ))
        layout.attributes.append(LayoutAttributes(
            frame: CGRect(x: 0, y: 0, width: 100, height: 100),
            indexPath: ip(0, 0),
            category: .decorationView,
            representedElementKind: "background"
        ))
        let controller = CollectionLayoutController()
        let display = controller.elements(
            forScrolling: .down,
            rangeMode: .visibleOnly,
            rangeType: .display,
            viewBounds: bounds,
            scrollableDirections: .vertical,
            map: column.map,
            layout: layout
        )
        #expect(display == column.elements([0]).union([column.header]))
    }

    // new: custom tuning parameters drive the selection
    @Test func collectionCustomTuning() {
        let column = Column()
        var controller = CollectionLayoutController()
        controller.setTuningParameters(
            RangeTuningParameters(leadingBufferScreenfuls: 3, trailingBufferScreenfuls: 0),
            for: .full,
            rangeType: .display
        )
        let display = controller.elements(
            forScrolling: .down,
            rangeMode: .full,
            rangeType: .display,
            viewBounds: bounds,
            scrollableDirections: .vertical,
            map: column.map,
            layout: column.layout
        )
        #expect(display == column.elements([0, 1, 2, 3]))
    }

    // new: -allElementsForScrolling:rangeMode:displaySet:preloadSet:map: matches the per-range queries
    @Test func collectionAllElements() {
        let column = Column()
        var layout = column.layout
        layout.extras = [.cell(indexPath: ip(0, 9), frame: column.frame(9))]
        let controller = CollectionLayoutController()
        let all = controller.allElements(
            forScrolling: .down,
            rangeMode: .full,
            viewBounds: bounds,
            scrollableDirections: .vertical,
            map: column.map,
            layout: layout
        )
        #expect(all.display == column.elements([0, 1]))
        #expect(all.preload == column.elements([0, 1, 2, 3]))
    }

    // new: horizontal-only scrolling never expands vertically
    @Test func collectionHorizontalScrolling() {
        let items = makeItems([5])
        let map = TestMap(sections: makeSections(1), items: items, supplementaryElements: [:])
        let layout = FakeLayout(attributes: (0..<5).map { .cell(
            indexPath: ip(0, $0),
            frame: CGRect(x: CGFloat($0) * 100 + 10, y: 0, width: 80, height: 100)
        ) })
        let controller = CollectionLayoutController()
        // Display x ∈ [-50, 200) when scrolling right.
        let display = controller.elements(
            forScrolling: .right,
            rangeMode: .full,
            rangeType: .display,
            viewBounds: bounds,
            scrollableDirections: .horizontal,
            map: map,
            layout: layout
        )
        #expect(display == Set([items[0][0], items[0][1]]))
    }

    // new: ASTableLayoutController always expands vertically, whatever the bounds
    @Test func tableElements() {
        let column = Column()
        let rows = FakeRows(rowFrames: Dictionary(uniqueKeysWithValues: (0..<10).map { (ip(0, $0), column.frame($0)) }))
        let controller = TableLayoutController()
        let display = controller.elements(
            forScrolling: .down,
            rangeMode: .full,
            rangeType: .display,
            viewBounds: bounds,
            map: column.map,
            rows: rows
        )
        let preload = controller.elements(
            forScrolling: .down,
            rangeMode: .full,
            rangeType: .preload,
            viewBounds: bounds,
            map: column.map,
            rows: rows
        )
        #expect(display == column.elements([0, 1]))
        #expect(preload == column.elements([0, 1, 2, 3]))
        let all = controller.allElements(
            forScrolling: .down,
            rangeMode: .full,
            viewBounds: bounds,
            map: column.map,
            rows: rows
        )
        #expect(all.display == display)
        #expect(all.preload == preload)
    }

    // new: ASTableLayoutController skips index paths the map has no item for (ASPointerTableByFlatMapping)
    @Test func tableSkipsUnknownRows() {
        let column = Column()
        var frames = Dictionary(uniqueKeysWithValues: (0..<2).map { (ip(0, $0), column.frame($0)) })
        frames[ip(3, 0)] = column.frame(0)
        let controller = TableLayoutController()
        let display = controller.elements(
            forScrolling: .down,
            rangeMode: .visibleOnly,
            rangeType: .display,
            viewBounds: bounds,
            map: column.map,
            rows: FakeRows(rowFrames: frames)
        )
        #expect(display == column.elements([0]))
    }

    // new: the table range expands vertically even when bounds are wide
    @Test func tableIgnoresHorizontalDirection() {
        let items = makeItems([3])
        let map = TestMap(sections: makeSections(1), items: items, supplementaryElements: [:])
        // A row to the right of the bounds would only be found by a horizontal expansion.
        let rows = FakeRows(rowFrames: [
            ip(0, 0): CGRect(x: 0, y: 0, width: 100, height: 50),
            ip(0, 1): CGRect(x: 150, y: 0, width: 100, height: 50),
        ])
        let controller = TableLayoutController()
        let display = controller.elements(
            forScrolling: .right,
            rangeMode: .full,
            rangeType: .preload,
            viewBounds: bounds,
            map: map,
            rows: rows
        )
        #expect(display == Set([items[0][0]]))
    }
}
