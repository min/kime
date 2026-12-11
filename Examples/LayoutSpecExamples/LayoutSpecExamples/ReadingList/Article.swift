import Foundation

struct Article: Identifiable, Sendable {
    let id: Int
    let headline: String
    let byline: String
    let thumbnailURL: URL?
}

extension Article {
    static let readingList = [
        Article(
            id: 12, headline: "A field guide to the coast", byline: "Mika Sato",
            thumbnailURL: URL(
                string: "https://texturegroup.org/static/images/layout-examples-photo-with-outset-icon-overlay-photo.png"
            )
        ),
        Article(
            id: 35, headline: "Walking the ridge in autumn", byline: "Robin Lee",
            thumbnailURL: URL(
                string: "https://texturegroup.org/static/images/layout-examples-photo-with-inset-text-overlay-photo.png"
            )
        ),
    ]
}
