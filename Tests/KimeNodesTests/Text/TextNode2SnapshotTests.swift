import Foundation
import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeTestSupport
import KimeText
import KimeUITestSupport
import Testing
import UIKit

// Group: T (text). Upstream: Tests/ASTextNode2SnapshotTests.mm, compared against
// Fixtures/ReferenceImages_64/ASTextNode2SnapshotTests.
//
// Upstream turned on `ASExperimentalTextNode` in setUp so `[ASTextNode alloc]` returned ASTextNode2;
// Kime creates its CoreText `TextNode` directly. Reference images keep upstream's test names
// (most end in `_ASTextNode2`).
//
// testShadowing_ASTextNode2: as in TextNodeSnapshotTests, the node overrides the four shadow
// properties and draws the shadow into its bitmap.

private let snapshotSuite = "ASTextNode2SnapshotTests"

/// Upstream `LineBreakConfig`.
private struct TextNode2LineBreakConfig: CustomStringConvertible {
    let numberOfLines: Int
    let lineBreakMode: NSLineBreakMode

    /// Upstream `+configs`: 0...3 lines × every break mode from word wrapping to truncating middle,
    /// except clipping.
    static let configs: [TextNode2LineBreakConfig] = {
        var setup: [TextNode2LineBreakConfig] = []
        for lines in 0...3 {
            for rawMode in NSLineBreakMode.byWordWrapping.rawValue...NSLineBreakMode.byTruncatingMiddle.rawValue {
                guard let mode = NSLineBreakMode(rawValue: rawMode), mode != .byClipping else { continue }
                setup.append(TextNode2LineBreakConfig(numberOfLines: lines, lineBreakMode: mode))
            }
        }
        return setup
    }()

    /// Upstream `breakModeDescription`.
    var breakModeDescription: String {
        switch lineBreakMode {
        case .byTruncatingHead: "NSLineBreakByTruncatingHead"
        case .byCharWrapping: "NSLineBreakByCharWrapping"
        case .byClipping: "NSLineBreakByClipping"
        case .byWordWrapping: "NSLineBreakByWordWrapping"
        case .byTruncatingTail: "NSLineBreakByTruncatingTail"
        case .byTruncatingMiddle: "NSLineBreakByTruncatingMiddle"
        @unknown default: "Unknown?"
        }
    }

    var description: String {
        "numberOfLines: \(numberOfLines)\nlineBreakMode: \(breakModeDescription)"
    }
}

@Suite @MainActor struct TextNode2SnapshotTests {
    private let unconstrained = textTestRange(.greatestFiniteMagnitude, .greatestFiniteMagnitude)
    private let infinite = textTestRange(.infinity, .infinity)

    // upstream: ASTextNode2SnapshotTests.testTextContainerInset_ASTextNode2
    @Test func textContainerInset() {
        let textNode = TextNode()
        textNode.attributedText = AttributedText(
            string: "judar",
            attributes: [.font: UIFont.italicSystemFont(ofSize: 24)]
        )
        textNode.textContainerInset = UIEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)
        sizeToFit(textNode, unconstrained)

        expectTextSnapshot(textNode, suite: snapshotSuite, test: "testTextContainerInset_ASTextNode2")
    }

    // upstream: ASTextNode2SnapshotTests.testTextTruncationModes_ASTextNode2
    @Test func textTruncationModes() {
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 375, height: 667))

        let textNodeLabel = UILabel()
        let uiLabelLabel = UILabel()
        let description = UILabel()
        textNodeLabel.text = "ASTextNode2:"
        textNodeLabel.font = .boldSystemFont(ofSize: 16)
        textNodeLabel.textColor = UIColor(red: 0, green: 0.7, blue: 0, alpha: 1)
        uiLabelLabel.text = "UILabel:"
        uiLabelLabel.font = .boldSystemFont(ofSize: 16)
        uiLabelLabel.textColor = UIColor(red: 0, green: 0.7, blue: 0, alpha: 1)

        description.text = "<Description>"
        description.font = .italicSystemFont(ofSize: 16)
        description.numberOfLines = 0

        let reference = UILabel()
        let textNode = TextNode()

        let refString = NSAttributedString(
            string: "Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua. Lorem ipsum dolor sit amet, consectetur adipiscing elit, sed do eiusmod tempor incididunt ut labore et dolore magna aliqua.",
            attributes: [.font: UIFont.systemFont(ofSize: 18)]
        )
        reference.attributedText = refString
        textNode.attributedText = AttributedText(attributedString: refString)

        let size = CGSize(width: container.bounds.width, height: 120)
        var origin = CGPoint(
            x: container.bounds.width / 2 - size.width / 2,
            y: container.bounds.height / 2 - size.height / 2
        ) // centre

        textNode.frame = CGRect(origin: origin, size: size)
        reference.frame = textNode.frame.offsetBy(dx: 0, dy: -160)

        textNodeLabel.bounds = CGRect(x: 0, y: 0, width: container.bounds.width, height: textNodeLabel.font.lineHeight)
        origin = CGPoint(x: textNode.frame.minX, y: textNode.frame.minY - textNodeLabel.bounds.height)
        textNodeLabel.frame = CGRect(origin: origin, size: textNodeLabel.bounds.size)

        // Upstream positioned uiLabelLabel three times (alternating above the reference and above the
        // text node); the last assignment wins: above the reference.
        uiLabelLabel.bounds = CGRect(x: 0, y: 0, width: container.bounds.width, height: uiLabelLabel.font.lineHeight)
        origin = CGPoint(x: reference.frame.minX, y: reference.frame.minY - uiLabelLabel.bounds.height)
        uiLabelLabel.frame = CGRect(origin: origin, size: uiLabelLabel.bounds.size)

        description.bounds = textNode.bounds
        description.frame = CGRect(
            origin: CGPoint(x: 0, y: container.bounds.height * 0.8),
            size: description.bounds.size
        )

        container.addSubview(reference)
        container.addSubview(textNode.view)
        container.addSubview(textNodeLabel)
        container.addSubview(uiLabelLabel)
        container.addSubview(description)

        for config in TextNode2LineBreakConfig.configs {
            reference.lineBreakMode = config.lineBreakMode
            textNode.truncationMode = config.lineBreakMode
            reference.numberOfLines = config.numberOfLines
            textNode.lineLimit = config.numberOfLines
            description.text = config.description
            container.setNeedsLayout()
            let identifier = "\(config.breakModeDescription)_\(config.numberOfLines)Lines"
            SnapshotSupport.renderSynchronously(textNode)
            // Upstream `ASSnapshotVerifyViewWithTolerance(container, identifier, 0.01)`: overall
            // tolerance 0.01, FBSnapshotTestCase's default per-pixel tolerance 0.
            let result = SnapshotSupport.compare(
                SnapshotSupport.image(of: container),
                with: SnapshotReference(
                    suite: snapshotSuite,
                    test: "testTextTruncationModes_ASTextNode2",
                    identifier: identifier
                ),
                perPixelTolerance: 0,
                overallTolerance: 0.01
            )
            expectTextSnapshot(result)
        }
    }

    // upstream: ASTextNode2SnapshotTests.testTextContainerInsetIsIncludedWithSmallerConstrainedSize_ASTextNode2
    @Test func textContainerInsetIsIncludedWithSmallerConstrainedSize() {
        let backgroundView = TextTestHighlightHostView(frame: .zero)

        let textNode = TextNode()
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
            SnapshotReference(
                suite: snapshotSuite,
                test: "testTextContainerInsetIsIncludedWithSmallerConstrainedSize_ASTextNode2"
            )
        ))
    }

    // upstream: ASTextNode2SnapshotTests.testTextContainerInsetHighlight_ASTextNode2
    @Test func textContainerInsetHighlight() {
        let backgroundView = TextTestHighlightHostView(frame: .zero)

        let textNode = TextNode()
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
            SnapshotReference(suite: snapshotSuite, test: "testTextContainerInsetHighlight_ASTextNode2")
        ))
    }

    // upstream: ASTextNode2SnapshotTests.DISABLED_testThatFastPathTruncationWorks_ASTextNode2
    @Test(.disabled("upstream disabled: the fast path is disabled (no reference image)"))
    func thatFastPathTruncationWorks() {
        let textNode = TextNode()
        textNode.attributedText = AttributedText(
            string: "Quality is Important",
            attributes: [.foregroundColor: UIColor.blue, .font: UIFont.italicSystemFont(ofSize: 24)]
        )
        _ = textNode.measure(sizeRange: textTestRange(100, 50))
        expectTextSnapshot(textNode, suite: snapshotSuite, test: "testThatFastPathTruncationWorks_ASTextNode2")
    }

    // upstream: ASTextNode2SnapshotTests.testThatSlowPathTruncationWorks_ASTextNode2
    @Test func thatSlowPathTruncationWorks() {
        let textNode = TextNode()
        textNode.attributedText = AttributedText(
            string: "Quality is Important",
            attributes: [.foregroundColor: UIColor.blue, .font: UIFont.italicSystemFont(ofSize: 24)]
        )
        // Set exclusion paths to trigger the slow path.
        textNode.exclusionPaths = [TextPath(bezierPath: UIBezierPath())]
        sizeToFit(textNode, textTestRange(100, 50))
        expectTextSnapshot(textNode, suite: snapshotSuite, test: "testThatSlowPathTruncationWorks_ASTextNode2")
    }

    // upstream: ASTextNode2SnapshotTests.testShadowing_ASTextNode2
    @Test func shadowing() {
        let textNode = TextNode()
        textNode.attributedText = AttributedText(string: "Quality is Important")
        textNode.shadowColor = UIColor.black.cgColor
        textNode.shadowOpacity = 0.3
        textNode.shadowRadius = 3
        textNode.shadowOffset = CGSize(width: 0, height: 1)
        sizeToFit(textNode, infinite)
        expectTextSnapshot(textNode, suite: snapshotSuite, test: "testShadowing_ASTextNode2")
    }

    // upstream: ASTextNode2SnapshotTests.DISABLED_testThatTruncationTokenAttributesPrecedeThoseInheritedFromTextWhenTruncateTailMode_ASTextNode2
    @Test(.disabled("upstream disabled: https://github.com/TextureGroup/Texture/issues/822 (no reference image)"))
    func thatTruncationTokenAttributesPrecedeThoseInheritedFromTextWhenTruncateTailMode() {
        let textNode = TextNode()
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
            test: "testThatTruncationTokenAttributesPrecedeThoseInheritedFromTextWhenTruncateTailMode_ASTextNode2"
        )
    }

    // upstream: ASTextNode2SnapshotTests.testThatDefaultTruncationTokenAttributesAreInheritedFromTextWhenTruncated_ASTextNode2
    @Test func thatDefaultTruncationTokenAttributesAreInheritedFromTextWhenTruncated() {
        let textNode = TextNode()
        textNode.style.maxSize = CGSize(width: 20, height: 80)

        // Initial text.
        textNode.attributedText = AttributedText(
            string: "Quality is an important thing",
            attributes: [.foregroundColor: UIColor.green]
        )

        // Sizing creates the internal composed truncation text.
        sizeToFit(textNode, infinite)

        // New text with a different foreground colour.
        textNode.attributedText = AttributedText(
            string: "Quality is an important thing",
            attributes: [.foregroundColor: UIColor.gray]
        )

        sizeToFit(textNode, infinite)
        expectTextSnapshot(
            textNode,
            suite: snapshotSuite,
            test: "testThatDefaultTruncationTokenAttributesAreInheritedFromTextWhenTruncated_ASTextNode2"
        )
    }

    // upstream: ASTextNode2SnapshotTests.testTextTintColor_ASTextNode2
    @Test func textTintColor() {
        let textNode = TextNode()
        textNode.attributedText = AttributedText(
            string: "judar",
            attributes: [.font: UIFont.italicSystemFont(ofSize: 24)]
        )
        textNode.textColorFollowsTintColor = true
        textNode.textContainerInset = UIEdgeInsets(top: 0, left: 2, bottom: 0, right: 2)
        textNode.tintColor = .red
        sizeToFit(textNode, unconstrained)

        expectTextSnapshot(textNode, suite: snapshotSuite, test: "testTextTintColor_ASTextNode2")
    }

    // upstream: ASTextNode2SnapshotTests.testTintColorHierarchyChange
    @Test func tintColorHierarchyChange() {
        let containerNode = Node()
        containerNode.tintColor = .green

        let node = TextNode()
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
}
