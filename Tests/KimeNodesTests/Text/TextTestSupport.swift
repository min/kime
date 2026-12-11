import CoreText
import Foundation
import KimeCore
import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeTestSupport
import KimeText
import KimeUITestSupport
import Testing
import UIKit

// Group: T (text). Helpers shared by the text suites (upstream fixtures of ASTextNodeTests.mm,
// ASTextNode2Tests.mm, ASEditableTextNodeTests.mm and ASTestCase's `CGSizeEqualToSizeWithIn`).

/// The two text engines. Kime has two classes where upstream swapped one class at allocation time
/// (`ASExperimentalTextNode`): `TextNode` (CoreText, upstream ASTextNode2) and `TextKitNode`
/// (TextKit, upstream ASTextNode).
enum TextTestEngine: String, CaseIterable, Sendable, CustomTestStringConvertible {
    case coreText
    case textKit

    var testDescription: String {
        switch self {
        case .coreText: "TextNode"
        case .textKit: "TextKitNode"
        }
    }

    /// A new node of this engine. Callable from any task.
    nonisolated func makeNode() -> any TextDisplaying {
        switch self {
        case .coreText: TextNode()
        case .textKit: TextKitNode()
        }
    }
}

/// The Lorem ipsum text of upstream's `setUp`: centred, line spacing 1 (5 on the last character),
/// in an 18 pt Didot with small caps when `didotSmallCaps` (ASTextNodeTests / ASTextNode2Tests) or
/// without a font (ASEditableTextNodeTests).
func textTestLoremIpsum(didotSmallCaps: Bool) -> AttributedText {
    var attributes: [NSAttributedString.Key: Any] = [:]
    if didotSmallCaps {
        let settings: [[UIFontDescriptor.FeatureKey: Int]] = [[
            .type: kLetterCaseType,
            .selector: kSmallCapsSelector,
        ]]
        let descriptor = UIFontDescriptor(name: "Didot", size: 18)
            .addingAttributes([.featureSettings: settings])
        attributes[.font] = UIFont(descriptor: descriptor, size: 0)
    }
    let text = NSMutableAttributedString(
        string: "Lorem ipsum dolor sit amet, consectetur adipisicing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Ut enim ad minim veniam, quis nostrud exercitation ullamco laboris nisi ut aliquip ex ea commodo consequat. Duis aute irure dolor in reprehenderit in voluptate velit esse cillum dolore eu fugiat nulla pariatur. Excepteur sint occaecat cupidatat non proident, sunt in culpa qui officia deserunt mollit anim id est laborum.",
        attributes: attributes
    )
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    paragraph.lineSpacing = 1
    text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length - 1))

    // Vary the line spacing on the last line.
    let lastLineParagraph = NSMutableParagraphStyle()
    lastLineParagraph.alignment = paragraph.alignment
    lastLineParagraph.lineSpacing = 5
    text.addAttribute(.paragraphStyle, value: lastLineParagraph, range: NSRange(location: text.length - 1, length: 1))
    return AttributedText(attributedString: text)
}

/// Upstream `CGSizeEqualToSizeWithIn`: both dimensions differ by less than `delta`.
func textTestSizesEqual(_ size1: CGSize, _ size2: CGSize, within delta: CGFloat) -> Bool {
    abs(size1.width - size2.width) < delta && abs(size1.height - size2.height) < delta
}

/// Upstream `ASIsCGSizeValidForSize`.
func textTestIsValidForSize(_ size: CGSize) -> Bool {
    size.isValidForSize
}

/// `SizeRange(min: .zero, max: max)` (upstream `ASSizeRangeMake(CGSizeZero, max)`).
func textTestRange(_ width: CGFloat, _ height: CGFloat) -> SizeRange {
    SizeRange(min: .zero, max: CGSize(width: width, height: height))
}

// MARK: - Highlight host

/// A layer that accepts highlight overlays (upstream `layer.as_allowsHighlightDrawing = YES` on a
/// plain `UIView`'s layer).
final class TextTestHighlightHostLayer: CALayer, HighlightOverlayHost {
    var allowsHighlightDrawing: Bool {
        true
    }
}

/// A plain view whose layer accepts highlight overlays.
final class TextTestHighlightHostView: UIView {
    override class var layerClass: AnyClass {
        TextTestHighlightHostLayer.self
    }
}

// MARK: - Touches and delegates

/// A touch at a fixed location in any view (UIKit offers no public way to synthesise touches).
final class TextTestTouch: UITouch {
    let point: CGPoint

    init(at point: CGPoint) {
        self.point = point
        super.init()
    }

    override func location(in view: UIView?) -> CGPoint {
        point
    }

    override func previousLocation(in view: UIView?) -> CGPoint {
        point
    }
}

/// Records the link/truncation closure callbacks of a text node (upstream `ASTextNodeTestDelegate`, extended).
@MainActor final class TextTestLinkDelegate {
    struct Tap {
        let attribute: NSAttributedString.Key
        let value: Any
        let point: CGPoint
        let textRange: NSRange
    }

    /// What `shouldHighlightLink` returns. Upstream's test delegate returned YES.
    var shouldHighlight = true
    private(set) var taps: [Tap] = []
    private(set) var truncationTokenTaps = 0
    private(set) var highlightQueries = 0

    /// The attribute of the last tap (upstream `tappedLinkAttribute`).
    var tappedLinkAttribute: NSAttributedString.Key? {
        taps.last?.attribute
    }

    /// The value of the last tap (upstream `tappedLinkValue`).
    var tappedLinkValue: Any? {
        taps.last?.value
    }

    func attach(to textNode: any TextDisplaying) {
        textNode.onLinkTap = { [weak self] hit, point in
            self?.taps.append(Tap(
                attribute: hit.attributeName,
                value: hit.value,
                point: point,
                textRange: hit.range
            ))
        }
        textNode.onTruncationTap = { [weak self] in
            self?.truncationTokenTaps += 1
        }
        textNode.shouldHighlightLink = { [weak self] _, _ in
            guard let self else { return true }
            highlightQueries += 1
            return shouldHighlight
        }
    }
}

// MARK: - Snapshots

/// Checks a snapshot comparison, recording its description on failure.
@MainActor func expectTextSnapshot(_ result: SnapshotComparison, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(
        result.reference.imageURL != nil,
        "missing reference image \(result.reference)",
        sourceLocation: sourceLocation
    )
    #expect(result.matches, "\(result)", sourceLocation: sourceLocation)
}

/// Upstream `ASSnapshotVerifyNode(node, identifier)`.
@MainActor func expectTextSnapshot(
    _ node: Node,
    suite: String,
    test: String,
    identifier: String? = nil,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    expectTextSnapshot(
        SnapshotSupport.verify(node, SnapshotReference(suite: suite, test: test, identifier: identifier)),
        sourceLocation: sourceLocation
    )
}

/// Upstream `ASSnapshotVerifyNode` inside `-[UITraitCollection performAsCurrentTraitCollection:]`.
@MainActor func expectTextSnapshot(
    _ node: Node,
    suite: String,
    test: String,
    identifier: String?,
    style: UIUserInterfaceStyle,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    var result: SnapshotComparison?
    UITraitCollection(userInterfaceStyle: style).performAsCurrent {
        result = SnapshotSupport.verify(node, SnapshotReference(suite: suite, test: test, identifier: identifier))
    }
    guard let result else {
        Issue.record("snapshot was not taken", sourceLocation: sourceLocation)
        return
    }
    expectTextSnapshot(result, sourceLocation: sourceLocation)
}
