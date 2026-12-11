@testable import KimeDisplay
import KimeLayout
import KimeTestSupport
import KimeUITestSupport
import Synchronization
import Testing
import UIKit

// Upstream: Tests/ASDisplayNodeSnapshotTests.mm.
//
// Group: D (display). Compared against upstream's reference images. Upstream used ASTextNode and
// ASImageNode, which live in KimeNodes (not a dependency of this target); they are replaced by
// fileprivate nodes that draw the same content through the generic display machinery:
// - `SnapshotTestImageNode`: `+displayWithParameters:`-style (`.image`) node returning its image
//   unchanged, which is what ASImageNode produced for an image already the size of its bounds.
//   Corner rounding (precomposited / clipping) is Node behaviour, so the rounding under test
//   is unchanged.
// - `SnapshotTestTextNode`: draws its attributed string over its background colour (as ASTextNode
//   does) and measures it with `boundingRect`.

private let snapshotSuite = "ASDisplayNodeSnapshotTests"

/// A stand-in for ASImageNode: displays `image` as the node's contents.
private final class SnapshotTestImageNode: Node {
    nonisolated private let imageStorage = Mutex<UIImage?>(nil)

    nonisolated var image: UIImage? {
        get { imageStorage.withLock { $0 } }
        set {
            imageStorage.withLock { $0 = newValue }
            setNeedsDisplay()
        }
    }

    override class var displayFunction: DisplayFunction? {
        .image { parameters, _ in parameters as? UIImage }
    }

    override func drawParameters() -> (any Sendable)? {
        image
    }
}

/// A stand-in for ASTextNode with plain (default-attributed) text.
private final class SnapshotTestTextNode: Node {
    struct Parameters: Sendable {
        let text: String
        let backgroundColor: UIColor?
    }

    nonisolated private let textStorage = Mutex("")

    nonisolated var text: String {
        get { textStorage.withLock { $0 } }
        set {
            textStorage.withLock { $0 = newValue }
            setNeedsLayout()
            setNeedsDisplay()
        }
    }

    override func size(fitting: CGSize) -> CGSize {
        let size = NSAttributedString(string: text)
            .boundingRect(with: fitting, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
            .size
        let scale: CGFloat = 3 // SnapshotSupport.scale (main-actor isolated); the references are @3x
        return CGSize(
            width: (size.width * scale).rounded(.up) / scale,
            height: (size.height * scale).rounded(.up) / scale
        )
    }

    override class var displayFunction: DisplayFunction? {
        .draw { context in
            guard let parameters = context.parameters as? Parameters else { return }
            if let backgroundColor = parameters.backgroundColor, !context.isRasterizing {
                context.cgContext.setFillColor(backgroundColor.cgColor)
                context.cgContext.fill(context.bounds)
            }
            NSAttributedString(string: parameters.text)
                .draw(with: context.bounds, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
    }

    override func drawParameters() -> (any Sendable)? {
        Parameters(text: text, backgroundColor: backgroundColor)
    }
}

/// Upstream `BlueImageMake`.
@MainActor private func blueImage(_ bounds: CGRect) -> UIImage {
    let format = UIGraphicsImageRendererFormat.preferred()
    format.opaque = true
    return UIGraphicsImageRenderer(size: bounds.size, format: format).image { context in
        UIColor.blue.setFill()
        context.fill(bounds)
    }
}

/// The corner masks upstream iterated: `for (c = 1; c <= kASCACornerAllCorners; c |= (c << 1))` → 1, 3, 7, 15.
private let cornerMaskSequence: [CACornerMask] = {
    var masks: [CACornerMask] = []
    var c: UInt = 1
    while c <= CornerRoundingType.allCorners.rawValue {
        masks.append(CACornerMask(rawValue: c))
        c |= c << 1
    }
    return masks
}()

@Suite @MainActor struct DisplayNodeSnapshotTests {
    private func verify(
        _ node: Node,
        test: String,
        identifier: String? = nil,
        style: UIUserInterfaceStyle? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let reference = SnapshotReference(suite: snapshotSuite, test: test, identifier: identifier)
        var result: SnapshotComparison?
        if let style {
            UITraitCollection(userInterfaceStyle: style).performAsCurrent {
                result = SnapshotSupport.verify(node, reference)
            }
        } else {
            result = SnapshotSupport.verify(node, reference)
        }
        guard let result else {
            Issue.record("snapshot was not taken", sourceLocation: sourceLocation)
            return
        }
        #expect(result.matches, "\(result)", sourceLocation: sourceLocation)
    }

    // upstream: ASDisplayNodeSnapshotTests.testBasicHierarchySnapshotTesting
    @Test func basicHierarchySnapshotTesting() {
        let node = Node()
        node.backgroundColor = .blue

        let subnode = SnapshotTestTextNode()
        subnode.backgroundColor = .white

        subnode.text = "Hello"
        node.managesSubnodes = true
        node.layoutProvider = { _, _ in
            InsetLayout(insets: LayoutInsets(top: 5, left: 5, bottom: 5, right: 5), child: subnode)
        }

        sizeToFit(node, SizeRange(min: .zero, max: CGSize(width: CGFloat.infinity, height: .infinity)))
        verify(node, test: "testBasicHierarchySnapshotTesting")
    }

    // upstream: ASDisplayNodeSnapshotTests.testPrecompositedCornerRounding
    @Test func precompositedCornerRounding() {
        for c in cornerMaskSequence {
            let node = SnapshotTestImageNode()
            let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
            node.image = blueImage(bounds)
            node.frame = bounds
            node.cornerRoundingType = .precomposited
            node.backgroundColor = .green
            node.maskedCorners = c
            node.cornerRadius = 15
            verify(node, test: "testPrecompositedCornerRounding", identifier: "\(c.rawValue)")
        }
    }

    // upstream: ASDisplayNodeSnapshotTests.testClippingCornerRounding
    @Test func clippingCornerRounding() {
        for c in cornerMaskSequence {
            let node = SnapshotTestImageNode()
            let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
            node.image = blueImage(bounds)
            node.frame = bounds
            node.cornerRoundingType = .clipping
            node.backgroundColor = .systemBackground
            node.maskedCorners = c
            node.cornerRadius = 15
            // A layout pass is required, because that's where we lay out the clip layers.
            node.layer.layoutIfNeeded()

            verify(node, test: "testClippingCornerRounding", identifier: "\(c.rawValue)_light", style: .light)
            verify(node, test: "testClippingCornerRounding", identifier: "\(c.rawValue)_dark", style: .dark)
        }
    }

    // upstream: ASDisplayNodeSnapshotTests.testUserInterfaceStyleSnapshotTesting
    @Test func userInterfaceStyleSnapshotTesting() {
        let node = Node()
        node.isLayerBacked = true

        node.backgroundColor = .systemBackground

        node.style.preferredSize = CGSize(width: 100, height: 100)
        sizeToFit(node, SizeRange(min: .zero, max: CGSize(width: CGFloat.infinity, height: .infinity)))

        verify(
            node,
            test: "testUserInterfaceStyleSnapshotTesting",
            identifier: "user_interface_style_light",
            style: .light
        )
        verify(
            node,
            test: "testUserInterfaceStyleSnapshotTesting",
            identifier: "user_interface_style_dark",
            style: .dark
        )
    }

    // upstream: ASDisplayNodeSnapshotTests.testBackgroundDynamicColor
    @Test func backgroundDynamicColor() {
        let node = SnapshotTestImageNode()
        node.backgroundColor = .systemGray6
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        node.frame = bounds

        verify(node, test: "testBackgroundDynamicColor", identifier: "light", style: .light)
        verify(node, test: "testBackgroundDynamicColor", identifier: "dark", style: .dark)
    }

    // upstream: ASDisplayNodeSnapshotTests.testBackgroundDynamicColorLayerBacked
    @Test func backgroundDynamicColorLayerBacked() {
        let node = SnapshotTestImageNode()
        node.backgroundColor = .systemGray6
        node.isLayerBacked = true
        let bounds = CGRect(x: 0, y: 0, width: 100, height: 100)
        node.frame = bounds

        verify(node, test: "testBackgroundDynamicColorLayerBacked", identifier: "light", style: .light)
        verify(node, test: "testBackgroundDynamicColorLayerBacked", identifier: "dark", style: .dark)
    }
}
