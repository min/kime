import UIKit

/// The Markdown screens of the gallery, listed after the reading list.
enum MarkdownExample: CaseIterable {
    case document
    case chat
    case highlighting

    var title: String {
        switch self {
        case .document: "Markdown: document"
        case .chat: "Markdown: chat"
        case .highlighting: "Markdown: highlighter & math"
        }
    }

    var detail: String {
        switch self {
        case .document: "Every element, link taps, a style switcher and a custom block"
        case .chat: "A reply streaming into a list cell with append(markdown:)"
        case .highlighting: "A custom highlighter with fallback, and a math renderer"
        }
    }

    @MainActor func makeViewController() -> UIViewController {
        switch self {
        case .document: MarkdownDocumentViewController()
        case .chat: MarkdownChatViewController()
        case .highlighting: MarkdownHighlightingViewController()
        }
    }
}
