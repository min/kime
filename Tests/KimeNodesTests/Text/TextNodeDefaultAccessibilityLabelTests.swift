import Foundation
import KimeDisplay
@testable import KimeNodes
import KimeText
import KimeUITestSupport
import Testing
import UIKit

// Group: T (text). New (perf4-scroll): a text change makes the accessibility label the node's
// default label (its text), computed when the label is read through the node, its view or the
// element standing in for a layer-backed node, instead of writing it into the pending state and the
// view (`Node.useDefaultAccessibilityLabel()`). The values read must be the ones upstream's
// synchronous label write gives, in every state.

private func offMain<R: Sendable>(_ body: @escaping @Sendable () -> R) async -> R {
    await withCheckedContinuation { continuation in
        DispatchQueue.global(qos: .userInitiated).async {
            continuation.resume(returning: body())
        }
    }
}

private func makeNodes() -> [any TextDisplaying] {
    [TextNode(), TextKitNode()]
}

@Suite struct TextNodeDefaultAccessibilityLabelTests {
    /// The gap closed: before load, the attributed label read right after an off-main text change
    /// (with nothing reading `accessibilityLabel` or `isAccessibilityElement` first) was the old one
    /// until the deferred update was applied.
    @Test func attributedLabelReadFirstAfterAnOffMainChangeIsTheNewText() async {
        for node in makeNodes() {
            let (first, second) = await offMain { () -> (String?, String?) in
                node.attributedText = AttributedText(string: "Old")
                _ = node.accessibilityLabel
                node.attributedText = AttributedText(string: "New")
                let first = node.accessibilityAttributedLabel?.string
                node.accessibilityLabel = "Custom"
                node.attributedText = AttributedText(string: "Newer")
                return (first, node.accessibilityAttributedLabel?.string)
            }
            #expect(first == "New")
            #expect(second == "Newer")
        }
    }

    @Test @MainActor func nodeAndViewAgreeInEveryState() {
        for node in makeNodes() {
            // No text yet: no label.
            #expect(node.accessibilityLabel == nil)
            #expect(node.accessibilityAttributedLabel == nil)

            node.attributedText = AttributedText(string: "Before load")
            #expect(node.accessibilityLabel == "Before load")
            #expect(node.accessibilityAttributedLabel?.string == "Before load")

            let view = node.view
            #expect(view.accessibilityLabel == "Before load")
            #expect(view.accessibilityAttributedLabel?.string == "Before load")
            #expect(view.isAccessibilityElement)

            node.attributedText = AttributedText(string: "Loaded")
            #expect(node.accessibilityLabel == "Loaded")
            #expect(view.accessibilityLabel == "Loaded")
            #expect(view.accessibilityAttributedLabel?.string == "Loaded")

            // An explicit label wins until the next text change.
            node.accessibilityAttributedLabel = NSAttributedString(string: "Custom")
            #expect(node.accessibilityLabel == "Custom")
            #expect(view.accessibilityLabel == "Custom")
            #expect(view.accessibilityAttributedLabel?.string == "Custom")
            #expect(node.accessibilityAttributedLabel?.string == "Custom")

            node.attributedText = AttributedText(string: "Replaced")
            #expect(node.accessibilityLabel == "Replaced")
            #expect(view.accessibilityAttributedLabel?.string == "Replaced")

            // A write to the view is mirrored into the node, as before.
            view.accessibilityLabel = "From the view"
            #expect(node.accessibilityLabel == "From the view")
            #expect(view.accessibilityAttributedLabel?.string == "From the view")
        }
    }

    @Test func offMainChangesOfALoadedNodeAreReadOnMainWithoutAFlush() async {
        for node in makeNodes() {
            await MainActor.run {
                node.attributedText = AttributedText(string: "Hello")
                _ = node.view
            }
            await offMain {
                node.attributedText = AttributedText(string: "Changed")
            }
            await MainActor.run {
                #expect(node.view.accessibilityLabel == "Changed")
                #expect(node.view.accessibilityAttributedLabel?.string == "Changed")
                #expect(node.accessibilityAttributedLabel?.string == "Changed")
            }
        }
    }

    /// An explicit label recorded for the view before a later text change is not applied at load.
    @Test func olderExplicitLabelIsNotAppliedAtLoad() async {
        for node in makeNodes() {
            await offMain {
                node.accessibilityLabel = "Custom"
                node.attributedText = AttributedText(string: "Text")
            }
            await MainActor.run {
                let view = node.view
                #expect(view.accessibilityLabel == "Text")
                #expect(view.accessibilityAttributedLabel?.string == "Text")
                #expect(node.accessibilityLabel == "Text")
            }
        }
    }

    @Test @MainActor func layerBackedTextNodeInAContainerExposesItsText() throws {
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        defer { window.isHidden = true }
        let container = Node()
        window.add(subnode: container)
        window.makeKeyAndVisible()
        container.frame = CGRect(x: 0, y: 0, width: 300, height: 300)

        let text = TextNode()
        text.isLayerBacked = true
        text.attributedText = AttributedText(string: "Layer text")
        text.frame = CGRect(x: 0, y: 0, width: 200, height: 20)
        container.add(subnode: text)

        let element = try #require(container.view.accessibilityElements?.first as? NSObject)
        #expect(element.accessibilityLabel == "Layer text")
        #expect(element.accessibilityAttributedLabel?.string == "Layer text")

        text.attributedText = AttributedText(string: "Changed")
        let changed = try #require(container.view.accessibilityElements?.first as? NSObject)
        #expect(changed.accessibilityLabel == "Changed")

        // Inside an accessibility container, the aggregated label uses the text too.
        container.isAccessibilityContainer = true
        let aggregated = try #require(container.view.accessibilityElements?.first as? NSObject)
        #expect(aggregated.accessibilityLabel == "Changed")
    }

    /// A container names the custom action for an interactive text node after its label; a text
    /// change renames it in place, as a label write does.
    @Test @MainActor func textChangeRenamesTheCustomActionOfAnInteractiveTextNode() throws {
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        defer { window.isHidden = true }
        let container = Node()
        window.add(subnode: container)
        window.makeKeyAndVisible()
        container.frame = CGRect(x: 0, y: 0, width: 300, height: 300)
        container.isAccessibilityContainer = true

        let text = TextNode()
        text.attributedText = AttributedText(string: "Open")
        text.accessibilityTraits = .button
        text.frame = CGRect(x: 0, y: 0, width: 200, height: 20)
        container.add(subnode: text)

        let element = try #require(container.view.accessibilityElements?.first as? NSObject)
        let action = try #require(element.accessibilityCustomActions?.first)
        #expect(action.name == "Open")

        text.attributedText = AttributedText(string: "Close")
        #expect(action.name == "Close")
    }
}
