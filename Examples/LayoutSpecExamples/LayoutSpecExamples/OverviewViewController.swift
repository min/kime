import Kime
import UIKit

/// Shows the layout gallery and opens the selected example.
final class OverviewViewController: NodeViewController<TableNode>, TableDataSource {
    let layoutExamples: [LayoutExampleNode.Type] = [
        HeaderWithRightAndLeftItems.self,
        PhotoWithInsetTextOverlay.self,
        PhotoWithOutsetIconOverlay.self,
        FlexibleSeparatorSurroundingContent.self,
        CornerLayoutSample.self,
        UserProfileSample.self,
        GridLayoutSample.self,
    ]

    var tableNode: TableNode {
        node
    }

    init() {
        super.init(node: TableNode())
        title = "Layout Examples"
        navigationItem.backButtonDisplayMode = .minimal
        let choices = LayoutSyntax.allCases.map { syntax in
            UIAction(title: syntax.title, state: syntax == LayoutSyntax.current ? .on : .off) { _ in
                LayoutSyntax.current = syntax
            }
        }
        let syntaxButton = UIBarButtonItem(
            title: LayoutSyntax.current.title,
            menu: UIMenu(title: "Layout syntax", options: .singleSelection, children: choices)
        )
        syntaxButton.changesSelectionAsPrimaryAction = true
        syntaxButton.accessibilityHint = "Choose how the examples build their layouts."
        navigationItem.rightBarButtonItem = syntaxButton
        tableNode.dataSource = self
        tableNode.onSelectRow = { [weak self] indexPath in
            self?.showExample(at: indexPath.row, animated: true)
        }
    }

    @available(*, unavailable) required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if let indexPath = tableNode.indexPathForSelectedRow {
            tableNode.deselect(row: indexPath, animated: true)
        }
    }

    /// Pushes the example at `index` (used by the `-example <index>` launch argument).
    func showExample(at index: Int, animated: Bool) {
        let markdownIndex = index - layoutExamples.count - 1
        if MarkdownExample.allCases.indices.contains(markdownIndex) {
            let detail = MarkdownExample.allCases[markdownIndex].makeViewController()
            navigationController?.pushViewController(detail, animated: animated)
        } else if index == layoutExamples.count {
            let detail = ReadingListViewController(syntax: LayoutSyntax.current)
            navigationController?.pushViewController(detail, animated: animated)
        } else if layoutExamples.indices.contains(index) {
            let detail = LayoutExampleViewController(layoutExampleType: layoutExamples[index])
            navigationController?.pushViewController(detail, animated: animated)
        }
    }

    // MARK: TableDataSource

    func rowCount(table: TableNode, section: Int) -> Int {
        layoutExamples.count + 1 + MarkdownExample.allCases.count
    }

    func cellFactory(table: TableNode, indexPath: IndexPath) -> CellFactory? {
        if indexPath.row == layoutExamples.count {
            return { OverviewCellNode(title: "Reading list", detail: "Article thumbnails, snapshots, and @NodeLayout") }
        }
        let markdownIndex = indexPath.row - layoutExamples.count - 1
        if MarkdownExample.allCases.indices.contains(markdownIndex) {
            let example = MarkdownExample.allCases[markdownIndex]
            return { OverviewCellNode(title: example.title, detail: example.detail) }
        }
        let example = layoutExamples[indexPath.row]
        return { OverviewCellNode(title: example.title, detail: example.descriptionTitle) }
    }
}
