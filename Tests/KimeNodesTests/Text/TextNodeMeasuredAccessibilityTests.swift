import Foundation
import KimeDisplay
@testable import KimeNodes
import KimeText
import Testing
import UIKit

// Group: T (text). New: an accessibility update deferred by an off-main text change is also applied
// when the node is measured before it loads (perf2-text, round 2), so loading usually has nothing
// left to apply. Whether measured or not, reads after load see the values upstream's synchronous
// update gives.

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

@Suite struct TextNodeMeasuredAccessibilityTests {
    // new: ASTextNode setAttributedText: accessibility, read after load through the attributed label
    @Test(arguments: [false, true]) func attributedLabelAfterLoad(measured: Bool) async {
        for node in makeNodes() {
            await offMain {
                node.attributedText = AttributedText(string: "Hello")
                if measured {
                    _ = node.measure(sizeRange: textTestRange(200, 200))
                }
            }
            await MainActor.run {
                _ = node.view
                #expect(node.accessibilityAttributedLabel?.string == "Hello")
                #expect(node.view.accessibilityAttributedLabel?.string == "Hello")
                #expect(node.view.isAccessibilityElement)
            }
        }
    }

    // new: the same, then a later off-main change of the loaded node
    @Test(arguments: [false, true]) func laterChangeOfALoadedNode(measured: Bool) async {
        for node in makeNodes() {
            await offMain {
                node.attributedText = AttributedText(string: "Hello")
                if measured {
                    _ = node.measure(sizeRange: textTestRange(200, 200))
                }
            }
            await MainActor.run {
                _ = node.view
                #expect(node.accessibilityLabel == "Hello")
                #expect(node.isAccessibilityElement)
            }

            await offMain { node.attributedText = nil }
            await MainActor.run {
                #expect(node.accessibilityLabel?.isEmpty == true)
                #expect(!node.isAccessibilityElement)
                #expect(node.view.accessibilityAttributedLabel?.string.isEmpty == true)
            }
        }
    }

    // new: a label written before measuring, after the off-main change, is kept
    @Test func labelWrittenBeforeMeasuringWins() async {
        for node in makeNodes() {
            await offMain {
                node.attributedText = AttributedText(string: "Hello")
                node.accessibilityAttributedLabel = NSAttributedString(string: "Custom")
                _ = node.measure(sizeRange: textTestRange(200, 200))
            }
            await MainActor.run {
                #expect(node.view.accessibilityLabel == "Custom")
                #expect(node.accessibilityAttributedLabel?.string == "Custom")
            }
        }
    }
}
