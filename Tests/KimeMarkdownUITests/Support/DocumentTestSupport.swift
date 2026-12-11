import KimeData
import KimeDisplay
import KimeLayout
import KimeLists
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeNodes
import KimeUITestSupport
import UIKit

/// A `MarkdownDocumentNode` in a key window of `size`, without safe-area insets (so content offsets are
/// plain block positions), laid out once.
@MainActor final class DocumentHost {
    let node: MarkdownDocumentNode
    let window: UIWindow

    init(_ node: MarkdownDocumentNode, size: CGSize = CGSize(width: 320, height: 480)) {
        self.node = node
        window = makeTestWindow(frame: CGRect(origin: .zero, size: size))
        node.collectionNode.collectionView.contentInsetAdjustmentBehavior = .never
        node.frame = window.bounds
        window.addSubview(node.view)
        window.makeKeyAndVisible()
        settle()
    }

    var view: CollectionNodeView {
        node.collectionNode.collectionView
    }

    /// Lays everything out, as a frame does.
    func settle() {
        node.view.setNeedsLayout()
        window.layoutIfNeeded()
        node.collectionNode.waitForUpdates()
        view.layoutIfNeeded()
    }

    /// Applies every change so far and lays out.
    func update() async {
        await node.waitForUpdates()
        settle()
    }

    func resize(to size: CGSize) {
        window.frame = CGRect(origin: .zero, size: size)
        node.frame = window.bounds
        settle()
    }

    var maximumOffsetY: CGFloat {
        let inset = view.adjustedContentInset
        return max(-inset.top, view.contentSize.height + inset.bottom - view.bounds.height)
    }

    func scroll(toY y: CGFloat) {
        view.contentOffset.y = y
        settle()
    }

    /// The frame of block `id`'s cell in content coordinates.
    func cellFrame(_ id: MarkdownBlockID) -> CGRect? {
        guard let indexPath = indexPath(id) else { return nil }
        return view.layoutAttributesForItem(at: indexPath)?.frame
    }

    /// The frame of block `id`'s node in content coordinates: its cell below the space before it.
    func blockFrame(_ id: MarkdownBlockID) -> CGRect? {
        guard let cell = cellFrame(id), let spacing = node.store.entry(id: id)?.spacingBefore else { return nil }
        return CGRect(x: cell.minX, y: cell.minY + spacing, width: cell.width, height: cell.height - spacing)
    }

    /// The top of block `id` relative to the top of the visible area.
    func screenY(_ id: MarkdownBlockID) -> CGFloat? {
        blockFrame(id).map { $0.minY - view.contentOffset.y - view.adjustedContentInset.top }
    }

    func indexPath(_ id: MarkdownBlockID) -> IndexPath? {
        let ids = node.document.blocks.map(\.id)
        guard let item = ids.firstIndex(of: id), item < view.numberOfItems(inSection: 0) else { return nil }
        return IndexPath(item: item, section: 0)
    }

    func cell(_ id: MarkdownBlockID) -> MarkdownDocumentCellNode? {
        node.store.cell(id: id)
    }

    /// Every created cell, drawn synchronously, with its images redrawn (for snapshots).
    func renderCells() async {
        var imageNodes: [ImageNode] = []
        for cell in node.store.liveCells() {
            DisplayNodeExtras.performOnEveryNode(cell) { subnode in
                if let imageNode = subnode as? ImageNode {
                    imageNodes.append(imageNode)
                }
            }
        }
        for imageNode in imageNodes {
            _ = await imageNode.redisplay()
        }
        for cell in node.store.liveCells() where cell.isLoaded {
            SnapshotSupport.renderSynchronously(cell)
        }
    }
}

/// The node for `id` in a `MarkdownNode` laid out at `width`, in its coordinates.
func markdownNodeFrames(_ node: MarkdownNode, width: CGFloat) -> [MarkdownBlockID: CGRect] {
    let layout = node.measure(sizeRange: SizeRange(
        min: CGSize(width: width, height: 0),
        max: CGSize(width: width, height: .greatestFiniteMagnitude)
    ))
    var frames: [MarkdownBlockID: CGRect] = [:]
    for sublayout in layout.sublayouts {
        guard let blockNode = sublayout.element as? MarkdownBlockNode else { continue }
        frames[blockNode.block.id] = sublayout.frame
    }
    return frames
}

/// A Markdown source of `count` blocks: headings every eight blocks, paragraphs, lists, quotes, code.
func longMarkdown(blocks count: Int) -> String {
    var parts: [String] = []
    for index in 0..<count {
        switch index % 8 {
        case 0: parts.append("## Section \(index / 8 + 1)")
        case 3: parts.append("- First item of list \(index)\n- Second item, a little longer than the first")
        case 5: parts.append("> A quotation in block \(index), long enough to wrap onto a second line here.")
        case 6: parts.append("```swift\nlet value\(index) = \(index) // code\n```")
        default:
            parts.append(
                "Paragraph \(index) with *emphasis*, `code` and enough words to wrap across two or three lines at phone width."
            )
        }
    }
    return parts.joined(separator: "\n\n") + "\n"
}

/// `document` with every block's identifier offset, to tell copies apart.
func reidentified(_ document: MarkdownDocument, offset: UInt64) -> MarkdownDocument {
    MarkdownDocument(blocks: document.blocks.map {
        MarkdownBlock(id: MarkdownBlockID($0.id.rawValue + offset), content: $0.content, sourceRange: $0.sourceRange)
    })
}
