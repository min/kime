import Foundation
import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeText
import KimeUITestSupport
import Testing
import UIKit

// Group: T (text). Upstream: Tests/ASTextNodeTests.mm.
//
// Upstream's setUp reset the experimental features to nil, so these tests ran against the TextKit
// ASTextNode only, never ASTextNode2. In Kime that is `TextKitNode` (Kime's `TextNode` is
// upstream ASTextNode2 and has its own suite, TextNode2Tests).
//
// The three `ASExperimentalTextNode` tests checked that allocating ASTextNode (or a subclass) with the
// experiment on returned ASTextNode2 by swizzling the class. Kime has no allocation-time class swap:
// `testThatTheExperimentWorksCorrectly` is dropped; the two multithreaded ones keep their remaining
// meaning (subclasses of the text node can be created from many threads at once) and are adapted to
// a `TextNode` subclass hierarchy.

/// Upstream `ASTextNodeSubclass` (now of the CoreText `TextNode`, which the experiment selected).
private class TextNodeTestsSubclass: TextNode {}
/// Upstream `ASTextNodeSecondSubclass`.
private final class TextNodeTestsSecondSubclass: TextNodeTestsSubclass {}

@Suite @MainActor struct TextNodeTests {
    let textNode: TextKitNode
    let attributedText: AttributedText

    init() {
        attributedText = textTestLoremIpsum(didotSmallCaps: true)
        textNode = TextKitNode()
        textNode.attributedText = attributedText
    }

    // upstream: ASTextNodeTests.testAllocASTextNode
    @Test func allocTextKitTextNode() {
        let node = TextKitNode()
        #expect(type(of: node) == TextKitNode.self)
    }

    // upstream: ASTextNodeTests.testTruncation
    @Test func truncation() {
        #expect(textNode.shouldTruncate(sizeRange: SizeRange(size: CGSize(width: 100, height: 100))))

        textNode.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        #expect(textNode.isTruncated, "Text Node should be truncated")
    }

    // upstream: ASTextNodeTests.testSettingTruncationMessage
    @Test func settingTruncationMessage() {
        let truncation = AttributedText(string: "...")
        textNode.truncationAttributedText = truncation
        #expect(textNode.truncationAttributedText == truncation, "Failed to set truncation message")
    }

    // upstream: ASTextNodeTests.testSettingAdditionalTruncationMessage
    @Test func settingAdditionalTruncationMessage() {
        let message = AttributedText(string: "read more")
        textNode.additionalTruncationMessage = message
        #expect(textNode.additionalTruncationMessage == message, "Failed to set additionalTruncationMessage message")
    }

    // upstream: ASTextNodeTests.testCalculatedSizeIsGreaterThanOrEqualToConstrainedSize
    @Test func calculatedSizeIsLessThanOrEqualToConstrainedSize() {
        for i in stride(from: 10, to: 500, by: 50) {
            let constrainedSize = CGSize(width: i, height: i)
            let calculatedSize = textNode.measure(sizeRange: SizeRange(min: .zero, max: constrainedSize)).size
            #expect(calculatedSize.width <= constrainedSize.width)
            #expect(calculatedSize.height <= constrainedSize.height)
        }
    }

    // upstream: ASTextNodeTests.testRecalculationOfSizeIsSameAsOriginallyCalculatedSize
    @Test func recalculationOfSizeIsSameAsOriginallyCalculatedSize() {
        for i in stride(from: 10, to: 500, by: 50) {
            let range = SizeRange(min: .zero, max: CGSize(width: i, height: i))
            let calculatedSize = textNode.measure(sizeRange: range).size
            let recalculatedSize = textNode.measure(sizeRange: range).size
            #expect(
                textTestSizesEqual(calculatedSize, recalculatedSize, within: 4),
                "Recalculated size \(recalculatedSize) should be same as original size \(calculatedSize)"
            )
        }
    }

    // upstream: ASTextNodeTests.testRecalculationOfSizeIsSameAsOriginallyCalculatedFloatingPointSize
    @Test func recalculationOfSizeIsSameAsOriginallyCalculatedFloatingPointSize() {
        var i: CGFloat = 10
        while i < 500 {
            let range = SizeRange(min: .zero, max: CGSize(width: i, height: i))
            let calculatedSize = textNode.measure(sizeRange: range).size
            let recalculatedSize = textNode.measure(sizeRange: range).size
            #expect(
                textTestSizesEqual(calculatedSize, recalculatedSize, within: 11),
                "Recalculated size \(recalculatedSize) should be same as original size \(calculatedSize)"
            )
            i *= 1.3
        }
    }

    // upstream: ASTextNodeTests.testMeasureWithZeroSizeAndPlaceholder
    @Test func measureWithZeroSizeAndPlaceholder() {
        textNode.placeholderEnabled = true

        // XCTAssertNoThrow: measuring must not trap.
        _ = textNode.measure(sizeRange: textTestRange(0, 0))
        _ = textNode.measure(sizeRange: textTestRange(0, 100))
        _ = textNode.measure(sizeRange: textTestRange(100, 0))
    }

    // upstream: ASTextNodeTests.testAccessibility
    @Test func accessibility() {
        textNode.attributedText = attributedText
        #expect(textNode.isAccessibilityElement, "Should be an accessibility element")
        #expect(textNode.accessibilityTraits == .staticText, "Should have static text accessibility trait")
        #expect(textNode.accessibilityLabel == attributedText.string)
    }

    // upstream: ASTextNodeTests.testRespectingAccessibilitySetting
    @Test func respectingAccessibilitySetting() {
        let node = TextKitNode()
        node.attributedText = attributedText
        node.isAccessibilityElement = false

        node.attributedText = AttributedText(string: "new string")
        #expect(!node.isAccessibilityElement)

        // Removing the string of an accessible text node updates the setting.
        let accessibleNode = TextKitNode()
        accessibleNode.attributedText = attributedText
        accessibleNode.attributedText = nil
        #expect(!accessibleNode.isAccessibilityElement)
    }

    // upstream: ASTextNodeTests.testLinkAttribute
    @Test func linkAttribute() {
        let linkAttributeName = NSAttributedString.Key("MockLinkAttributeName")
        let linkAttributeValue = "MockLinkAttributeValue"
        let linkString = "Link"
        let linkRange = NSRange(location: 0, length: (linkString as NSString).length)
        textNode.attributedText = AttributedText(
            string: linkString,
            attributes: [linkAttributeName: linkAttributeValue]
        )
        textNode.linkAttributeNames = [linkAttributeName]

        let delegate = TextTestLinkDelegate()
        delegate.attach(to: textNode)

        let layout = textNode.measure(sizeRange: textTestRange(100, 100))
        textNode.frame = CGRect(origin: .zero, size: layout.size)

        let hit = textNode.linkAttribute(point: CGPoint(x: 3, y: 3))
        #expect(hit?.attributeName == linkAttributeName)
        #expect(hit?.value as? String == linkAttributeValue)
        #expect(hit?.range == linkRange)
        withExtendedLifetime(delegate) {}
    }

    // upstream: ASTextNodeTests.testTapNotOnALinkAttribute
    @Test func tapNotOnALinkAttribute() {
        let linkAttributeName = NSAttributedString.Key("MockLinkAttributeName")
        let linkAttributeValue = "MockLinkAttributeValue"
        let text = NSMutableAttributedString(string: "Link notalink")
        text.addAttribute(linkAttributeName, value: linkAttributeValue, range: NSRange(location: 0, length: 4))
        textNode.attributedText = AttributedText(attributedString: text)
        textNode.linkAttributeNames = [linkAttributeName]

        let delegate = TextTestLinkDelegate()
        delegate.attach(to: textNode)

        let calculatedSize = textNode.measure(sizeRange: textTestRange(100, 100)).size
        let pointNearEndOfString = CGPoint(x: calculatedSize.width - 3, y: calculatedSize.height / 2)
        // Upstream returned nil name and value and left the range at {NSNotFound, 0}; Kime returns no hit.
        #expect(textNode.linkAttribute(point: pointNearEndOfString) == nil)

        #expect(delegate.tappedLinkAttribute == nil)
        #expect(delegate.tappedLinkValue == nil)
    }

    // upstream: ASTextNodeTests.testSettingExclusionPaths
    @Test func settingExclusionPaths() {
        let exclusionPaths = [TextPath(bezierPath: UIBezierPath(rect: CGRect(x: 10, y: 20, width: 30, height: 40)))]
        textNode.exclusionPaths = exclusionPaths
        #expect(textNode.exclusionPaths == exclusionPaths, "Failed to set exclusion paths")
    }

    // upstream: ASTextNodeTests.testAddingExclusionPathsShouldInvalidateAndIncreaseTheSize
    @Test func addingExclusionPathsShouldInvalidateAndIncreaseTheSize() {
        let range = textTestRange(100, .greatestFiniteMagnitude)
        let sizeWithoutExclusionPaths = textNode.measure(sizeRange: range).size
        textNode.exclusionPaths = [TextPath(bezierPath: UIBezierPath(rect: CGRect(
            x: 50,
            y: 20,
            width: 30,
            height: 40
        )))]
        let sizeWithExclusionPaths = textNode.measure(sizeRange: range).size

        #expect(
            sizeWithExclusionPaths.height > sizeWithoutExclusionPaths.height,
            "Setting exclusions paths should invalidate the calculated size and return a greater size"
        )
    }

    // upstream: ASTextNodeTests.testEmptyStringSize
    @Test func emptyStringSize() {
        textNode.attributedText = AttributedText(string: "")
        let sizeWithEmptyString = textNode.measure(sizeRange: textTestRange(100, .greatestFiniteMagnitude)).size
        #expect(textTestIsValidForSize(sizeWithEmptyString))
        #expect(sizeWithEmptyString.width == 0)
    }

    // upstream: ASTextNodeTests.testTextNodeSwitchWorksInMultiThreadEnvironment
    @Test func textNodeSubclassesCanBeCreatedConcurrently() async {
        // Upstream: 20 blocks on a concurrent queue, collected under @synchronized.
        let nodes = await withTaskGroup(of: Node.self) { group in
            for _ in 0..<20 {
                group.addTask { @Sendable () -> Node in TextNodeTestsSecondSubclass() }
            }
            var bucket: [Node] = []
            for await node in group {
                bucket.append(node)
            }
            return bucket
        }
        #expect(nodes.count == 20)
        for node in nodes {
            #expect(node is TextNode)
            #expect(node is TextNodeTestsSubclass)
        }
    }

    // upstream: ASTextNodeTests.testTextNodeSwitchWorksInMultiThreadEnvironment2
    @Test func textNodeSubclassesCanBeCreatedOnManyThreads() {
        // Upstream: the same with an NSLock-guarded bucket.
        let bucket = CallRecorder<Node>()
        let kindMismatches = Counter()
        runOnNewThreads(20) { _ in
            let node: Node = TextNodeTestsSecondSubclass()
            if !(node is TextNode) {
                kindMismatches.increment()
            }
            bucket.append(node)
        }
        #expect(bucket.count == 20)
        #expect(kindMismatches.count == 0)
    }
}
