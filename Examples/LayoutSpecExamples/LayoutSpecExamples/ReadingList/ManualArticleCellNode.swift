import Kime

final class ManualArticleCellNode: CellNode, HasLayoutBody {
    private let content: ArticleContent

    nonisolated init(article: Article) {
        content = ArticleContent(article: article)
        super.init()
        managesSubnodes = true
    }

    nonisolated var body: LayoutBody {
        content.body
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        bodyContainer
    }
}
