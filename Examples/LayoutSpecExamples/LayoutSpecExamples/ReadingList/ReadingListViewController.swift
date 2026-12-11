import Kime
import UIKit

final class ReadingListViewController: NodeViewController<TableNode> {
    private enum Section: Hashable, Sendable {
        case saved
    }

    private let dataSource: TableDiffableDataSource<Section, Article.ID>

    init(syntax: LayoutSyntax) {
        let tableNode = TableNode()
        let articles = Dictionary(uniqueKeysWithValues: Article.readingList.map { ($0.id, $0) })
        dataSource = TableDiffableDataSource(tableNode: tableNode) { _, _, id in
            guard let article = articles[id] else {
                preconditionFailure("Missing article for snapshot identifier \(id)")
            }
            return {
                switch syntax {
                case .manual: ManualArticleCellNode(article: article)
                case .builder: MacroArticleCellNode(article: article)
                }
            }
        }
        super.init(node: tableNode)
        title = "Reading list"
        let implementation = syntax == .builder ? "Macro" : "Manual"
        navigationItem.subtitle = "\(implementation) · Tap a row to move it to the top."
        tableNode.onSelectRow = { [weak self] indexPath in
            self?.selectRow(at: indexPath)
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        var snapshot = ListSnapshot<Section, Article.ID>()
        snapshot.append(sections: [.saved])
        snapshot.append(items: Article.readingList.map(\.id), section: .saved)
        dataSource.apply(snapshot: snapshot, animatingDifferences: false, completion: nil)
    }

    private func selectRow(at indexPath: IndexPath) {
        node.deselect(row: indexPath, animated: true)
        var snapshot = dataSource.snapshot()
        guard let selected = dataSource.itemIdentifier(indexPath: indexPath),
              let first = snapshot.itemIdentifiers.first, selected != first else { return }
        snapshot.move(item: selected, before: first)
        dataSource.apply(snapshot: snapshot, completion: nil)
    }
}
