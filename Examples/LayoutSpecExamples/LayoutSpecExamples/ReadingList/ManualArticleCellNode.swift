import Kime

final class ManualArticleCellNode: LayoutCellNode {
    private let content: ArticleContent

    nonisolated init(article: Article) {
        content = ArticleContent(article: article)
        super.init()
    }

    nonisolated override var body: LayoutBody {
        content.body
    }
}
