import KimeDisplay
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeUITestSupport
import Testing
import UIKit

/// Streaming a long list or table costs the item or row that changed, not the whole block: unchanged items
/// and cells keep their text, their measurement and their column widths.
@Suite @MainActor struct MarkdownStreamingWorkTests {
    /// Text nodes typeset per piece while `markdown` streams in on screen, in pieces of whole lines, after
    /// the first `warmUp` lines.
    static func typesettingsPerPiece(_ markdown: String, warmUp: Int) -> [Int] {
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 4000))
        defer { window.isHidden = true }
        let node = MarkdownNode()
        window.addSubview(node.view)
        window.makeKeyAndVisible()
        var counts: [Int] = []
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: false)
        for (number, line) in lines.enumerated() {
            let before = measurements(node)
            node.append(markdown: line + "\n")
            node.frame = CGRect(origin: .zero, size: layOut(node, width: 390))
            node.view.setNeedsLayout()
            node.view.layoutIfNeeded()
            if number >= warmUp {
                counts.append(measurements(node) - before)
            }
        }
        return counts
    }

    static func measurements(_ node: MarkdownNode) -> Int {
        node.textSegments.reduce(0) { total, segment in
            guard case .node(let textNode) = segment.target else { return total }
            return total + ((textNode as? MarkdownTextNode)?.measurements.load(ordering: .relaxed) ?? 0)
        }
    }

    @Test func aLongListTypesetsTheChangedItemPerPiece() {
        let items = (1...60).map { number in "- Item \(number) keeps a short line of text about \(number * 7) things" }
        let counts = Self.typesettingsPerPiece(items.joined(separator: "\n"), warmUp: 10)
        // The new item's marker and text; the item before it when it stops being the open tail.
        #expect(counts.allSatisfy { $0 <= 4 }, "\(counts)")
    }

    @Test func aLongTableTypesetsTheChangedRowPerPiece() {
        let rows = (1...40).map { number in "| Row \(number) | \(number * 3) units | note \(number) |" }
        let table = (["| Name | Amount | Note |", "| --- | ---: | --- |"] + rows).joined(separator: "\n")
        let counts = Self.typesettingsPerPiece(table, warmUp: 10)
        // The new row's three cells, measured for their column and stretched to the row (twice each).
        #expect(counts.allSatisfy { $0 <= 6 }, "\(counts)")
    }

    /// One-line cell text measured at its own width still sits where its column's alignment puts it.
    @Test func oneLineCellTextFollowsTheColumnAlignment() throws {
        let node = MarkdownNode()
        // swiftlint:disable:next line_length
        node
            .set(
                markdown: "| Left | Middle | Right |\n| :--- | :---: | ---: |\n| a | b | c |\n| a much longer cell | b b b b b | c c c c c c |"
            )
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 800))
        defer { window.isHidden = true }
        window.addSubview(node.view)
        window.makeKeyAndVisible()
        node.frame = CGRect(origin: .zero, size: layOut(node, width: 390))
        node.view.layoutIfNeeded()
        let table = try #require(node.blockNodes.first as? MarkdownTableBlockNode)
        let group = try #require(table.gridNode.backedChildren.first as? MarkdownTableRowGroupNode)
        let row = table.gridNode.cells[1]
        for (column, cell) in row.enumerated() {
            let cellRect = try #require(group.cellFrame(row: 1, col: column))
            let textRect = try #require(group.cellTextFrame(row: 1, col: column))
            let width = cellRect.width
            let padding = cell.environment.style.table.cellPadding
            let localMinX = textRect.minX - cellRect.minX
            let localMaxX = textRect.maxX - cellRect.minX
            let free = width - padding.left - padding.right - textRect.width
            #expect(free > 0)
            switch column {
            case 0: #expect(abs(localMinX - padding.left) < 0.01)
            case 1: #expect(abs(localMinX - padding.left - (free / 2).rounded(.down)) < 0.01)
            default: #expect(abs(localMaxX - (width - padding.right)) < 0.01)
            }
        }
    }
}
