import Foundation
import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeTestSupport
import KimeText
import KimeUITestSupport
import Testing
import UIKit

// Group: T (text). Upstream: Tests/ASTextNodeSnapshotTests.mm, compared against
// Fixtures/ReferenceImages_64/ASTextNodeSnapshotTests.
//
// Upstream ran these with the default configuration, so `ASTextNode` was the TextKit
// implementation: Kime's `TextKitNode`. The CoreText duplicates are TextNode2SnapshotTests.
//
// Upstream's background views set `layer.as_allowsHighlightDrawing = YES` on a plain UIView; Kime
// uses `TextTestHighlightHostView`, whose layer adopts `HighlightOverlayHost`.
//
// testShadowing sets the four shadow properties, which the text node overrides (as upstream) to draw
// the shadow into its bitmap.

private let snapshotSuite = "ASTextNodeSnapshotTests"

@Suite @MainActor struct TextNodeSnapshotTests {
    private let unconstrained = textTestRange(.greatestFiniteMagnitude, .greatestFiniteMagnitude)
    private let infinite = textTestRange(.infinity, .infinity)

    // upstream: ASTextNodeSnapshotTests.testTextContainerInset
    @Test func textContainerInset() {
        let textNode = TextKitNode()
        textNode.attributedText = AttributedText(
            string: "judar",
            attributes: [.font: UIFont.italicSystemFont(ofSize: 24)]
        )
        textNode.textContainerInset = UIEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)
        sizeToFit(textNode, unconstrained)

        expectTextSnapshot(textNode, suite: snapshotSuite, test: "testTextContainerInset")
    }

    // upstream: ASTextNodeSnapshotTests.testTextContainerInsetIsIncludedWithSmallerConstrainedSize
    @Test func textContainerInsetIsIncludedWithSmallerConstrainedSize() {
        let backgroundView = TextTestHighlightHostView(frame: .zero)

        let textNode = TextKitNode()
        textNode.attributedText = AttributedText(
            string: "judar judar judar judar judar judar",
            attributes: [.font: UIFont.systemFont(ofSize: 30)]
        )
        textNode.textContainerInset = UIEdgeInsets(top: 10, left: 10, bottom: 10, right: 10)

        let layout = textNode.measure(sizeRange: textTestRange(100, 80))
        textNode.frame = CGRect(x: 50, y: 50, width: layout.size.width, height: layout.size.height)

        backgroundView.addSubview(textNode.view)
        backgroundView.frame = textNode.bounds.inset(by: UIEdgeInsets(top: -50, left: -50, bottom: -50, right: -50))

        textNode.highlightRange = NSRange(location: 0, length: textNode.attributedText?.length ?? 0)

        SnapshotSupport.renderSynchronously(textNode)
        expectTextSnapshot(SnapshotSupport.verify(
            backgroundView.layer,
            SnapshotReference(suite: snapshotSuite, test: "testTextContainerInsetIsIncludedWithSmallerConstrainedSize")
        ))
    }

    // upstream: ASTextNodeSnapshotTests.testTextContainerInsetHighlight
    @Test func textContainerInsetHighlight() {
        let backgroundView = TextTestHighlightHostView(frame: .zero)

        let textNode = TextKitNode()
        textNode.attributedText = AttributedText(string: "yolo", attributes: [.font: UIFont.systemFont(ofSize: 30)])
        textNode.textContainerInset = UIEdgeInsets(top: 5, left: 10, bottom: 10, right: 5)
        let layout = textNode.measure(sizeRange: infinite)
        textNode.frame = CGRect(x: 50, y: 50, width: layout.size.width, height: layout.size.height)

        backgroundView.addSubview(textNode.view)
        backgroundView.frame = textNode.bounds.inset(by: UIEdgeInsets(top: -50, left: -50, bottom: -50, right: -50))

        textNode.highlightRange = NSRange(location: 0, length: textNode.attributedText?.length ?? 0)

        SnapshotSupport.renderSynchronously(textNode)
        expectTextSnapshot(SnapshotSupport.verify(
            backgroundView,
            SnapshotReference(suite: snapshotSuite, test: "testTextContainerInsetHighlight")
        ))
    }

    // upstream: ASTextNodeSnapshotTests.DISABLED_testThatFastPathTruncationWorks
    @Test(.disabled("upstream disabled: the fast path is disabled (no reference image)"))
    func thatFastPathTruncationWorks() {
        let textNode = TextKitNode()
        textNode.attributedText = AttributedText(
            string: "Quality is Important",
            attributes: [.foregroundColor: UIColor.blue, .font: UIFont.italicSystemFont(ofSize: 24)]
        )
        _ = textNode.measure(sizeRange: textTestRange(100, 50))
        expectTextSnapshot(textNode, suite: snapshotSuite, test: "testThatFastPathTruncationWorks")
    }

    // upstream: ASTextNodeSnapshotTests.testThatSlowPathTruncationWorks
    @Test func thatSlowPathTruncationWorks() {
        let textNode = TextKitNode()
        textNode.attributedText = AttributedText(
            string: "Quality is Important",
            attributes: [.foregroundColor: UIColor.blue, .font: UIFont.italicSystemFont(ofSize: 24)]
        )
        // Set exclusion paths to trigger the slow path.
        textNode.exclusionPaths = [TextPath(bezierPath: UIBezierPath())]
        sizeToFit(textNode, textTestRange(100, 50))
        expectTextSnapshot(textNode, suite: snapshotSuite, test: "testThatSlowPathTruncationWorks")
    }

    // upstream: ASTextNodeSnapshotTests.testShadowing
    @Test func shadowing() {
        let textNode = TextKitNode()
        textNode.attributedText = AttributedText(string: "Quality is Important")
        textNode.shadowColor = UIColor.black.cgColor
        textNode.shadowOpacity = 0.3
        textNode.shadowRadius = 3
        textNode.shadowOffset = CGSize(width: 0, height: 1)
        sizeToFit(textNode, infinite)
        expectTextSnapshot(textNode, suite: snapshotSuite, test: "testShadowing")
    }

    // upstream: ASTextNodeSnapshotTests.DISABLED_testThatTruncationTokenAttributesPrecedeThoseInheritedFromTextWhenTruncateTailMode
    @Test(.disabled("upstream disabled: https://github.com/TextureGroup/Texture/issues/822 (no reference image)"))
    func thatTruncationTokenAttributesPrecedeThoseInheritedFromTextWhenTruncateTailMode() {
        let textNode = TextKitNode()
        textNode.style.maxSize = CGSize(width: 20, height: 80)
        let text = NSMutableAttributedString(string: "Quality is an important ")
        text.append(NSAttributedString(string: "thing", attributes: [.backgroundColor: UIColor.yellow]))
        textNode.attributedText = AttributedText(attributedString: text)
        textNode.truncationMode = .byTruncatingTail

        textNode.truncationAttributedText = AttributedText(
            string: "\u{2026}",
            attributes: [.backgroundColor: UIColor.green]
        )
        sizeToFit(textNode, infinite)
        expectTextSnapshot(
            textNode,
            suite: snapshotSuite,
            test: "testThatTruncationTokenAttributesPrecedeThoseInheritedFromTextWhenTruncateTailMode"
        )
    }

    // upstream: ASTextNodeSnapshotTests.testFontPointSizeScaling
    @Test func fontPointSizeScaling() {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineHeightMultiple = 0.5
        paragraphStyle.lineSpacing = 2

        let textNode = TextKitNode()
        textNode.style.maxSize = CGSize(width: 60, height: 80)
        textNode.pointSizeScaleFactors = [0.5]
        textNode.attributedText = AttributedText(
            string: "Quality is an important thing",
            attributes: [.paragraphStyle: paragraphStyle]
        )

        sizeToFit(textNode, infinite)
        expectTextSnapshot(textNode, suite: snapshotSuite, test: "testFontPointSizeScaling")
    }

    // upstream: ASTextNodeSnapshotTests.testUIGraphicsRendererDrawingExperiment
    @Test func uiGraphicsRendererDrawingExperiment() {
        // Upstream turned on `ASExperimentalDrawingGlobal` first. Kime always draws through
        // UIGraphicsImageRenderer, so the switch is gone and the body is testTextContainerInset's.
        let textNode = TextKitNode()
        textNode.attributedText = AttributedText(
            string: "judar",
            attributes: [.font: UIFont.italicSystemFont(ofSize: 24)]
        )
        textNode.textContainerInset = UIEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)
        sizeToFit(textNode, unconstrained)

        expectTextSnapshot(textNode, suite: snapshotSuite, test: "testUIGraphicsRendererDrawingExperiment")
    }

    // upstream: ASTextNodeSnapshotTests.testTintColorHierarchyChange
    @Test func tintColorHierarchyChange() {
        let containerNode = Node()
        containerNode.tintColor = .green

        let node = TextKitNode()
        containerNode.add(subnode: node)
        node.isLayerBacked = true
        node.textColorFollowsTintColor = true
        node.attributedText = AttributedText(string: "Hello", attributes: [:])
        sizeToFit(node, infinite)
        containerNode.style.preferredSize = node.bounds.size
        expectTextSnapshot(
            node,
            suite: snapshotSuite,
            test: "testTintColorHierarchyChange",
            identifier: "green_tint_from_parent"
        )

        let containerNode2 = Node()
        containerNode2.tintColor = .red
        containerNode2.add(subnode: node)
        containerNode2.style.preferredSize = node.bounds.size
        expectTextSnapshot(
            node,
            suite: snapshotSuite,
            test: "testTintColorHierarchyChange",
            identifier: "red_tint_from_parent"
        )
    }

    // upstream: ASTextNodeSnapshotTests.testUserInterfaceStyleSnapshotTesting
    @Test func userInterfaceStyleSnapshotTesting() {
        let previousTraits = UITraitCollection.current
        defer { UITraitCollection.current = previousTraits }
        UITraitCollection.current = UITraitCollection(userInterfaceStyle: .light)

        let node = TextKitNode()
        node.isLayerBacked = true
        node.traitCollection = TraitCollection(uiTraitCollection: UITraitCollection.current)

        let labelColor = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
        let backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? .black : .white }
        node.attributedText = AttributedText(
            string: "Hello",
            attributes: [.foregroundColor: labelColor, .backgroundColor: backgroundColor]
        )
        sizeToFit(node, infinite)

        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            node.traitCollection = TraitCollection(uiTraitCollection: UITraitCollection.current)
        }
        expectTextSnapshot(
            node,
            suite: snapshotSuite,
            test: "testUserInterfaceStyleSnapshotTesting",
            identifier: "user_interface_style_light",
            style: .light
        )
        expectTextSnapshot(
            node,
            suite: snapshotSuite,
            test: "testUserInterfaceStyleSnapshotTesting",
            identifier: "user_interface_style_dark",
            style: .dark
        )
    }

    // upstream: ASTextNodeSnapshotTests.testUserInterfaceStyleSnapshotTestingTintColor
    @Test func userInterfaceStyleSnapshotTestingTintColor() {
        let previousTraits = UITraitCollection.current
        defer { UITraitCollection.current = previousTraits }
        UITraitCollection.current = UITraitCollection(userInterfaceStyle: .light)

        let node = TextKitNode()
        node.isLayerBacked = true
        node.traitCollection = TraitCollection(uiTraitCollection: UITraitCollection.current)

        let tintColor = UIColor { $0.userInterfaceStyle == .dark ? .white : .black }
        let backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? .black : .white }
        node.tintColor = tintColor
        node.textColorFollowsTintColor = true
        node.attributedText = AttributedText(string: "Hello", attributes: [.backgroundColor: backgroundColor])
        sizeToFit(node, infinite)

        expectTextSnapshot(
            node,
            suite: snapshotSuite,
            test: "testUserInterfaceStyleSnapshotTestingTintColor",
            identifier: "user_interface_style_light",
            style: .light
        )
        expectTextSnapshot(
            node,
            suite: snapshotSuite,
            test: "testUserInterfaceStyleSnapshotTestingTintColor",
            identifier: "user_interface_style_dark",
            style: .dark
        )
    }
}
