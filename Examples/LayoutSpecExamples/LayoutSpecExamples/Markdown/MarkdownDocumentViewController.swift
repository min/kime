import Kime
import UIKit

/// "Markdown: document": a long static document in a `MarkdownNode` inside a scroll node, with a link
/// handler, a style switcher and a custom block from `blockNodeProvider`.
final class MarkdownDocumentViewController: NodeViewController<ScrollNode> {
    private enum StyleChoice: String, CaseIterable {
        case standard = "Default"
        case reading = "Reading"

        var style: MarkdownStyle {
            switch self {
            case .standard: .default
            case .reading: .reading
            }
        }
    }

    private let markdownNode = MarkdownNode()
    /// The source shown; the app owns it (see `toggleTask`).
    private var currentSource = MarkdownSamples.document

    init() {
        let scrollNode = ScrollNode()
        scrollNode.managesContentSize = true
        scrollNode.managesSubnodes = true
        scrollNode.backgroundColor = .systemBackground
        super.init(node: scrollNode)

        let markdownNode = markdownNode
        scrollNode.layoutProvider = { _, _ in
            InsetLayout(insets: LayoutInsets(top: 12, left: 16, bottom: 32, right: 16), child: markdownNode)
        }
        title = "Document"
        navigationItem.largeTitleDisplayMode = .never

        // Configure before setting the source, so the blocks are built once.
        markdownNode.imagePolicy = .schemes(["sample"])
        markdownNode.imageLoader = SampleImageLoader(fallback: ImageLoading.loader)
        markdownNode.imageCache = nil
        markdownNode.baseURL = URL(string: "https://example.com/kime/")
        markdownNode.blockNodeProvider = { block in
            // Called off the main thread for every top-level block; `nil` keeps the built-in rendering.
            guard case .codeBlock(let code) = block.content, code.language == "chart" else { return nil }
            return ChartBlockNode(source: code.code)
        }
        markdownNode.onLinkTap = { [weak self] url in
            self?.showLink(url)
        }
        markdownNode.onImageTap = { [weak self] image, url in
            self?.showAlert(title: "Image", message: "\(image.alternative.plainText)\n\(url?.absoluteString ?? "")")
        }
        markdownNode.onTaskToggle = { [weak self] id, isChecked in
            self?.toggleTask(id: id, isChecked: isChecked)
        }
        markdownNode.set(markdown: MarkdownSamples.document)

        navigationItem.rightBarButtonItem = makeStyleButton()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        node.scrollView.scroll(toLaunchOffset: LaunchOptions.markdownScroll)
    }

    private func makeStyleButton() -> UIBarButtonItem {
        let choices = StyleChoice.allCases.map { choice in
            UIAction(title: choice.rawValue, state: choice == .standard ? .on : .off) { [weak self] _ in
                self?.markdownNode.markdownStyle = choice.style
            }
        }
        let button = UIBarButtonItem(
            title: "Style",
            menu: UIMenu(title: "Markdown style", options: .singleSelection, children: choices)
        )
        button.accessibilityHint = "Switches between the default and a custom MarkdownStyle."
        if let index = LaunchOptions.markdownStyleIndex, StyleChoice.allCases.indices.contains(index) {
            let choice = StyleChoice.allCases[index]
            markdownNode.markdownStyle = choice.style
            for (offset, action) in choices.enumerated() {
                action.state = offset == index ? .on : .off
            }
        }
        return button
    }

    private func showLink(_ url: URL) {
        let alert = UIAlertController(title: "Link", message: url.absoluteString, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Open in Safari", style: .default) { _ in
            UIApplication.shared.open(url)
        })
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(alert, animated: true)
    }

    private func showAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }

    /// The node shows checkboxes as buttons once `onTaskToggle` is set, but it does not edit the
    /// document: the app owns the source. Rewrite the marker in the item's source range and set the
    /// source again; unchanged blocks keep their nodes.
    private func toggleTask(id: MarkdownBlockID, isChecked: Bool) {
        guard let range = Self.sourceRange(of: id, in: markdownNode.document) else { return }
        var bytes = Array(currentSource.utf8)
        guard range.upperBound <= bytes.count else { return }
        // The task marker follows the list marker: the first "[" of the item.
        guard let open = bytes[range].firstIndex(of: UInt8(ascii: "[")), open + 3 <= range.upperBound else { return }
        bytes.replaceSubrange(open..<open + 3, with: Array((isChecked ? "[x]" : "[ ]").utf8))
        guard let source = String(bytes: bytes, encoding: .utf8) else { return }
        currentSource = source
        markdownNode.set(markdown: currentSource)
    }

    private static func sourceRange(of id: MarkdownBlockID, in document: MarkdownDocument) -> Range<Int>? {
        func search(_ blocks: [MarkdownBlock]) -> Range<Int>? {
            for block in blocks {
                switch block.content {
                case .list(let list):
                    for item in list.items {
                        if item.id == id {
                            return item.sourceRange
                        }
                        if let found = search(item.blocks) {
                            return found
                        }
                    }
                case .blockQuote(let children):
                    if let found = search(children) {
                        return found
                    }
                case .details(let details):
                    if let found = search(details.blocks) {
                        return found
                    }
                default:
                    break
                }
            }
            return nil
        }
        return search(document.blocks)
    }
}
