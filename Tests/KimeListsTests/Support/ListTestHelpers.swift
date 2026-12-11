import Foundation
@testable import KimeDisplay
@testable import KimeLayout
@testable import KimeLists
import KimeUITestSupport
import UIKit

// Shared support for all three groups (D, C, T); contains no suites.
//
// Upstream tests used `ASTextCellNode`, which needs KimeNodes' text node (deferred, see the ledger).
// `TestTextCellNode` stands in for it: a cell node with a text string whose size is computed
// without text layout (one line of `lineHeight` per `\n`-separated line, width of the constraint or
// `characterWidth` per character), so tests that only need "a cell with some content and a
// deterministic size" translate directly.

/// Stand-in for upstream `ASTextCellNode` (KimeNodes' text node does not exist yet).
class TestTextCellNode: CellNode {
    /// Height of one line of text.
    nonisolated static let lineHeight: CGFloat = 20
    /// Width of one character when the width is unconstrained.
    nonisolated static let characterWidth: CGFloat = 8

    nonisolated let text: String

    nonisolated init(text: String) {
        self.text = text
        super.init()
    }

    nonisolated override init() {
        text = ""
        super.init()
    }

    nonisolated override func size(fitting constrainedSize: CGSize) -> CGSize {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        let longest = lines.map(\.count).max() ?? 0
        let width = constrainedSize.width.isFinite ? constrainedSize.width : CGFloat(longest) * Self.characterWidth
        return CGSize(width: width, height: CGFloat(max(lines.count, 1)) * Self.lineHeight)
    }
}

/// A cell node with a fixed preferred size (upstream tests used `style.preferredSize` on plain cells).
final class FixedSizeCellNode: CellNode {
    nonisolated let size: CGSize

    nonisolated init(size: CGSize) {
        self.size = size
        super.init()
    }

    nonisolated override func size(fitting constrainedSize: CGSize) -> CGSize {
        size
    }
}

/// A view controller hosting a list node full screen in a test window, as upstream's
/// `ASCollectionViewTestController` / `ATableViewTestController` / `ASPagerNodeTestController` did.
@MainActor final class ListHostViewController: UIViewController {
    let node: Node

    init(node: Node) {
        self.node = node
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable) required init?(coder: NSCoder) {
        fatalError("unused")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.addSubview(node.view)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        node.frame = view.bounds
    }
}

/// Puts `node` full screen in a new key window of `frame` and runs one layout pass.
@MainActor func hostInWindow(
    _ node: Node,
    frame: CGRect = CGRect(x: 0, y: 0, width: 320, height: 480)
) -> (UIWindow, ListHostViewController) {
    let window = makeTestWindow(frame: frame)
    let controller = ListHostViewController(node: node)
    window.rootViewController = controller
    window.makeKeyAndVisible()
    controller.view.layoutIfNeeded()
    return (window, controller)
}
