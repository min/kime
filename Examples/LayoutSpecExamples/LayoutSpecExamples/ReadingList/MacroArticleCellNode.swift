import Kime
import KimeMacros

@NodeLayout final class MacroArticleCellNode: CellNode {
    private let content: ArticleContent

    nonisolated init(article: Article) {
        content = ArticleContent(article: article)
        super.init()
    }

    nonisolated var body: LayoutBody {
        content.body
    }
}
