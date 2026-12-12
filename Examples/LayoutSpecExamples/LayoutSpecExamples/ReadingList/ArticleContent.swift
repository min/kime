import Kime
import UIKit

struct ArticleContent: Sendable {
    let thumbnail: AsyncImageNode
    let headline: TextNode
    let byline: TextNode

    init(article: Article) {
        headline = TextNode(article.headline, font: .headline, color: .label)
        byline = TextNode(article.byline, font: .subheadline, color: .secondaryLabel)
        thumbnail = AsyncImageNode(url: article.thumbnailURL)
            .contentMode(.scaleAspectFill)
            .frame(width: 64, height: 64)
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
        .padding(12)
    }
}
