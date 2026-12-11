import Kime
import UIKit

struct ArticleContent: Sendable {
    let thumbnail = AsyncImageNode()
    let headline: TextNode
    let byline: TextNode

    init(article: Article) {
        headline = TextNode(text: article.headline, font: .preferredFont(forTextStyle: .headline), color: .label)
        byline = TextNode(
            text: article.byline,
            font: .preferredFont(forTextStyle: .subheadline),
            color: .secondaryLabel
        )
        thumbnail.style.preferredSize = CGSize(width: 64, height: 64)
        thumbnail.contentMode = .scaleAspectFill
        thumbnail.url = article.thumbnailURL
    }
}

extension ArticleContent {
    var body: LayoutBody {
        Row(spacing: 12) {
            thumbnail
            Column(alignment: .leading, spacing: 4) {
                headline
                byline
            }
            .flex(shrink: 1)
        }
        .padding(length: 12)
    }
}
