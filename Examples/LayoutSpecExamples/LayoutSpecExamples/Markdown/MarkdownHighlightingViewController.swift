import Kime
import UIKit

/// "Markdown: highlighter and math": a custom `CodeHighlighter` chained in front of the built-in one,
/// and a `MarkdownMathRenderer`, each switchable from the menu.
final class MarkdownHighlightingViewController: NodeViewController<ScrollNode> {
    private let markdownNode = MarkdownNode()
    private var usesCustomHighlighter = true
    private var rendersMath = true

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
        title = "Highlighter & math"
        navigationItem.largeTitleDisplayMode = .never
        if LaunchOptions.markdownMathOff {
            rendersMath = false
        }
        applySettings()
        markdownNode.set(markdown: MarkdownSamples.highlighting)
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: UIImage(systemName: "slider.horizontal.3"),
            menu: makeMenu()
        )
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        node.scrollView.scroll(toLaunchOffset: LaunchOptions.markdownScroll)
    }

    private func applySettings() {
        markdownNode.highlighter = usesCustomHighlighter
            ? LogHighlighter().fallingBack(to: BuiltInCodeHighlighter(aliases: ["swiftui": "swift"]))
            : BuiltInCodeHighlighter()
        markdownNode.mathRenderer = rendersMath ? ItalicMathRenderer() : nil
    }

    private func makeMenu() -> UIMenu {
        UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in
                guard let self else { return completion([]) }
                let highlighter = UIAction(
                    title: "Custom highlighter + fallback",
                    state: usesCustomHighlighter ? .on : .off
                ) { [weak self] _ in
                    guard let self else { return }
                    usesCustomHighlighter.toggle()
                    applySettings()
                }
                let math = UIAction(title: "Math renderer", state: rendersMath ? .on : .off) { [weak self] _ in
                    guard let self else { return }
                    rendersMath.toggle()
                    applySettings()
                }
                completion([highlighter, math])
            },
        ])
    }
}
