import KimeDisplay
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeNodes
import KimeUITestSupport
import Synchronization
import UIKit

/// A `MarkdownNode` laid out in a key window, for driving selection the way the system does.
@MainActor final class SelectionHarness {
    let node: MarkdownNode
    let window: UIWindow
    let width: CGFloat
    let pasteboard = FakePasteboard()

    init(_ document: MarkdownDocument, width: CGFloat = 320, environment: MarkdownEnvironment? = nil) {
        let environment = environment ?? MarkdownEnvironment(
            highlighter: WordHighlighter(),
            imageLoader: FakeImageLoader(),
            imageCache: nil
        )
        environment.copiesToPasteboard.store(false, ordering: .relaxed)
        node = MarkdownNode(document: document, environment: environment)
        node.backgroundColor = .systemBackground
        self.width = width
        window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: width, height: 2000))
        window.makeKeyAndVisible()
        let pasteboard = pasteboard
        node.selectionStorage.settings.withLock { settings in
            settings.onCopy = { text in pasteboard.strings.withLock { $0.append(text) } }
        }
        layOutInWindow()
        window.addSubview(node.view)
        layOutInWindow()
    }

    /// Measures the node at the harness width and applies the layout.
    func layOutInWindow() {
        let size = layOut(node, width: width)
        node.frame = CGRect(origin: .zero, size: size)
        node.setNeedsLayout()
        node.layoutIfNeeded()
    }

    var input: MarkdownTextInputView {
        guard let input = node.selectionStorage.inputView.withLock({ $0 }) else {
            preconditionFailure("the node has no text input (not loaded or not selectable)")
        }
        return input
    }

    var controller: MarkdownSelectionController {
        node.selectionController
    }

    func range(_ lower: Int, _ upper: Int) -> UITextRange {
        MarkdownTextRange(from: lower, to: upper)
    }

    func offset(_ position: UITextPosition?) -> Int? {
        (position as? MarkdownTextPosition)?.offset
    }

    /// The offset of the first occurrence of `substring` in the selectable text.
    func offset(of substring: String) -> Int {
        let found = (node.selectableText as NSString).range(of: substring)
        precondition(found.location != NSNotFound, "\(substring) is not in the document")
        return found.location
    }

    /// The range of `substring` in the selectable text.
    func range(of substring: String) -> Range<Int> {
        let start = offset(of: substring)
        return start..<(start + (substring as NSString).length)
    }

    /// The frame of `target` in the node's coordinates.
    func frame(of target: Node) -> CGRect {
        guard let geometry = node.selectionGeometry(of: target) else {
            preconditionFailure("\(target) is not laid out in the node")
        }
        return geometry.frame
    }

    /// The frame of `entry` in the node's coordinates.
    func frame(of entry: MarkdownSelectionIndex.Entry) -> CGRect {
        guard let geometry = controller.geometry(ofEntry: entry) else {
            preconditionFailure("selection entry is not laid out in the node")
        }
        return geometry.frame
    }

    func tearDown() {
        node.view.removeFromSuperview()
        window.isHidden = true
    }
}

/// The text node of the first block of type `T` in `node`.
func firstBlock<T: MarkdownBlockNode>(_ type: T.Type, in node: MarkdownNode) -> T? {
    node.blockNodes.lazy.compactMap { $0 as? T }.first
}
