import Kime
import KimeMacros
import Testing
import UIKit

/// A leaf with a fixed size.
final class Box: Node {
    nonisolated let size: CGSize
    nonisolated init(_ width: CGFloat, _ height: CGFloat) {
        size = CGSize(width: width, height: height)
        super.init()
    }

    nonisolated override func size(fitting: CGSize) -> CGSize {
        size
    }
}

/// The QuickLayout spelling: `var body`, no `nonisolated`, no initialiser.
@NodeLayout final class QuickLayoutStyleNode: Node {
    let icon = Box(20, 20)
    let label = Box(60, 10)

    var body: LayoutBody {
        Row(spacing: 4) {
            icon
            label.flex(shrink: 1)
        }
        .padding(length: 2)
    }
}

/// A cell created off the main actor, with a `nonisolated` body and its own initialiser.
@NodeLayout final class FeedRowNode: CellNode {
    let avatar = Box(40, 40)
    let lines: [Box]
    nonisolated let showsBadge: Bool
    let badge = Box(8, 8)

    nonisolated init(lineCount: Int, showsBadge: Bool) {
        lines = (0..<lineCount).map { _ in Box(100, 12) }
        self.showsBadge = showsBadge
        super.init()
        selectionStyle = .none
    }

    nonisolated var body: LayoutBody {
        Row(alignment: .top, spacing: 8) {
            avatar
            Column(alignment: .leading, spacing: 2) {
                for line in lines {
                    line
                }
            }
            .flex(grow: 1)
            if showsBadge {
                badge
            }
        }
    }
}

/// A body that depends on the constrained size.
@NodeLayout final class AdaptiveNode: Node {
    let a = Box(50, 10)
    let b = Box(50, 10)

    nonisolated func body(_ sizeRange: SizeRange) -> LayoutBody {
        if sizeRange.max.width >= 100 {
            Row { a; b }
        } else {
            Column { a; b }
        }
    }
}

/// The grid and aligned layers through the macro: a badged avatar beside a label/value grid.
@NodeLayout final class StatsGridNode: Node {
    let avatar = Box(40, 40)
    let badge = Box(10, 10)
    let labels = [Box(30, 10), Box(30, 10)]
    let values = [Box(50, 10), Box(50, 10)]

    var body: LayoutBody {
        Row(alignment: .top, spacing: 10) {
            Layers(alignment: .bottomTrailing) { avatar; badge }
            GridLayout(columns: [.fixed(points: 40), .flexible()], spacing: 4, alignment: .topLeading) {
                for (label, value) in zip(labels, values) {
                    CellRow { label; value }
                }
            }
            .flex(grow: 1)
            Space()
        }
    }
}

@Suite @MainActor struct NodeLayoutUsageTests {
    // new: GridLayout, CellRow, Layers(alignment:) and Space in a @NodeLayout body.
    @Test func gridAndLayers() {
        let node = StatsGridNode()
        #expect(node.managesSubnodes)
        let layout = node.measure(sizeRange: SizeRange(
            min: CGSize(width: 320, height: 0),
            max: CGSize(width: 320, height: 1000)
        ))
        #expect(layout.size == CGSize(width: 320, height: 40))
        node.frame = CGRect(origin: .zero, size: layout.size)
        node.layoutIfNeeded()
        #expect(node.subnodes.count == 6)
        // The badge sits in the avatar's bottom-right corner; the grid starts at x 50 with a 40-point
        // label column and 4 points of spacing, so the values are at x 94, rows 10 tall, 4 apart.
        #expect(node.badge.frame == CGRect(x: 30, y: 30, width: 10, height: 10))
        #expect(node.labels[1].frame == CGRect(x: 50, y: 14, width: 30, height: 10))
        #expect(node.values[0].frame == CGRect(x: 94, y: 0, width: 50, height: 10))
        #expect(node.values[1].frame == CGRect(x: 94, y: 14, width: 50, height: 10))
    }

    private let range = SizeRange(min: .zero, max: CGSize(width: 320, height: 1000))

    @Test func quickLayoutSpelling() {
        let node = QuickLayoutStyleNode()
        #expect(node.managesSubnodes)
        let layout = node.measure(sizeRange: range)
        #expect(layout.size == CGSize(width: 88, height: 24))
        node.frame = CGRect(origin: .zero, size: layout.size)
        node.layoutIfNeeded()
        #expect(node.subnodes.count == 2)
        #expect(node.label.frame == CGRect(x: 26, y: 7, width: 60, height: 10))
    }

    @Test func offMainCellWithInitialiser() async {
        let size = await Task.detached {
            let row = FeedRowNode(lineCount: 3, showsBadge: true)
            return row.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: 320, height: 1000))).size
        }.value
        #expect(size.height == 40 && size.width <= 320)
        let row = FeedRowNode(lineCount: 2, showsBadge: false)
        #expect(row.managesSubnodes)
        #expect(row.selectionStyle == .none)
        row.frame = CGRect(origin: .zero, size: row.measure(sizeRange: range).size)
        row.layoutIfNeeded()
        #expect(row.subnodes.count == 3)
    }

    @Test func sizeDependentBody() {
        let node = AdaptiveNode()
        #expect(node.measure(sizeRange: range).size == CGSize(width: 100, height: 10))
        #expect(node.measure(sizeRange: SizeRange(min: .zero, max: CGSize(width: 80, height: 100))).size == CGSize(
            width: 50,
            height: 20
        ))
    }
}
