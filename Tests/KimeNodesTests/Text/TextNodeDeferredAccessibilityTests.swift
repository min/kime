import Foundation
import KimeDisplay
@testable import KimeNodes
import KimeText
import Testing
import UIKit

// Group: T (text). New: an off-main `attributedText` change records the accessibility update and
// applies it when accessibility is read or written through the node, or when the node loads
// (`TextNodeCommon.swift`), instead of queueing a main-queue block per change. The observable values
// must be the ones upstream's synchronous update gives.

/// Runs `body` on a background thread and waits for it.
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

@Suite struct TextNodeDeferredAccessibilityTests {
    @Test func offMainChangeIsVisibleToReadsOffMain() async {
        for node in makeNodes() {
            let (label, isElement) = await offMain {
                node.attributedText = AttributedText(string: "Hello")
                return (node.accessibilityLabel, node.isAccessibilityElement)
            }
            #expect(label == "Hello")
            #expect(isElement)
            #expect(node.accessibilityAttributedLabel?.string == "Hello")
        }
    }

    @Test func offMainChangeIsVisibleToReadsOnMain() async {
        for node in makeNodes() {
            await offMain { node.attributedText = AttributedText(string: "Hello") }
            await MainActor.run {
                #expect(node.accessibilityLabel == "Hello")
                #expect(node.isAccessibilityElement)
            }
        }
    }

    @Test func emptyingTheTextOffMainClearsTheElementFlag() async {
        for node in makeNodes() {
            let isElement = await offMain {
                node.attributedText = AttributedText(string: "Hello")
                node.attributedText = nil
                return node.isAccessibilityElement
            }
            #expect(!isElement)
            #expect(node.accessibilityLabel?.isEmpty == true)
        }
    }

    @Test func severalOffMainChangesCollapseToTheLastText() async {
        for node in makeNodes() {
            let (label, isElement) = await offMain {
                node.attributedText = AttributedText(string: "a")
                node.attributedText = nil
                node.attributedText = AttributedText(string: "b")
                node.attributedText = AttributedText(string: "c")
                return (node.accessibilityLabel, node.isAccessibilityElement)
            }
            #expect(label == "c")
            #expect(isElement)
        }
    }

    // upstream: ASTextNodeTests.testRespectingAccessibilitySetting, off main
    @Test func explicitElementFlagSurvivesLaterNonEmptyChanges() async {
        for node in makeNodes() {
            let isElement = await offMain {
                node.attributedText = AttributedText(string: "Hello")
                node.isAccessibilityElement = false
                node.attributedText = AttributedText(string: "new string")
                return node.isAccessibilityElement
            }
            #expect(!isElement)
            #expect(node.accessibilityLabel == "new string")
        }
    }

    @Test func labelWrittenAfterAnOffMainChangeWins() async {
        for node in makeNodes() {
            await offMain {
                node.attributedText = AttributedText(string: "Hello")
                node.accessibilityLabel = "Custom"
            }
            #expect(node.accessibilityLabel == "Custom")

            await offMain {
                node.attributedText = AttributedText(string: "Again")
                node.accessibilityAttributedLabel = NSAttributedString(string: "Attributed")
            }
            #expect(node.accessibilityLabel == "Attributed")
            #expect(node.accessibilityAttributedLabel?.string == "Attributed")
        }
    }

    @Test func labelWrittenBeforeAnOffMainChangeIsReplaced() async {
        for node in makeNodes() {
            await offMain {
                node.accessibilityLabel = "Custom"
                node.attributedText = AttributedText(string: "Hello")
            }
            #expect(node.accessibilityLabel == "Hello")
        }
    }

    @Test func loadingTheNodeAppliesTheOffMainChange() async {
        for node in makeNodes() {
            await offMain { node.attributedText = AttributedText(string: "Hello") }
            await MainActor.run {
                let view = node.view
                #expect(view.accessibilityLabel == "Hello")
                #expect(view.isAccessibilityElement)
                #expect(view.accessibilityAttributedLabel?.string == "Hello")
            }
        }
    }

    @Test func offMainChangeOfALoadedNodeAppliesOnMain() async {
        for node in makeNodes() {
            await MainActor.run {
                node.attributedText = AttributedText(string: "Hello")
                _ = node.view
            }
            await offMain {
                node.attributedText = AttributedText(string: "Changed")
                node.attributedText = AttributedText(string: "Changed twice")
            }
            // The main-queue flush runs before this block.
            await MainActor.run {
                #expect(node.view.accessibilityLabel == "Changed twice")
                #expect(node.accessibilityLabel == "Changed twice")
            }
        }
    }

    /// The reported leak: off-main changes no longer queue main-queue blocks that keep the node alive.
    @Test func offMainChangeDoesNotRetainTheNode() async {
        let released = await offMain { () -> Bool in
            weak var weakNode: TextNode?
            do {
                let node = TextNode()
                node.attributedText = AttributedText(string: "Hello")
                weakNode = node
            }
            return weakNode == nil
        }
        #expect(released)
    }
}
