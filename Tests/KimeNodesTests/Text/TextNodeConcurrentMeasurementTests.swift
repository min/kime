import Foundation
import KimeDisplay
import KimeLayout
@testable import KimeNodes
import KimeText
import Testing
import UIKit

// Group: T (text). New tests: text nodes are measured and given new text from several tasks while
// the main actor loads their views and displays them (Kime's text nodes keep their state in a
// leaf lock and measure off main; upstream had no such test). Expected: no crash, and the same text
// in the same constraint measures to the same size whichever task measures it.

private let concurrentTexts: [AttributedText] = [
    AttributedText(string: "Short", attributes: [.font: UIFont.systemFont(ofSize: 15)]),
    AttributedText(
        string: "A somewhat longer line of text that wraps in a narrow node.",
        attributes: [.font: UIFont.systemFont(ofSize: 15)]
    ),
    AttributedText(
        string: "Bold text, also long enough to need two or three lines at this width.",
        attributes: [.font: UIFont.boldSystemFont(ofSize: 17)]
    ),
    textTestLoremIpsum(didotSmallCaps: true),
]

private let concurrentRange = SizeRange(min: .zero, max: CGSize(width: 200, height: CGFloat.infinity))

/// One measurement: which text, and the size it measured to.
private struct ConcurrentMeasurement: Sendable {
    let textIndex: Int
    let size: CGSize
}

@Suite @MainActor struct TextNodeConcurrentMeasurementTests {
    /// Loads, lays out and displays `nodes` on main, yielding between nodes so the measuring tasks
    /// interleave.
    private func displayOnMain(_ nodes: [any TextDisplaying], rounds: Int) async {
        for _ in 0..<rounds {
            for node in nodes {
                _ = node.view
                let size = node.measure(sizeRange: concurrentRange).size
                node.frame = CGRect(origin: .zero, size: size)
                node.ensureDisplay(synchronously: true)
                await Task.yield()
            }
        }
    }

    // new: each task owns a node and cycles its text while main displays every node; equal texts measure equally
    @Test(arguments: TextTestEngine.allCases) func concurrentMeasurementWhileDisplaying(engine: TextTestEngine) async {
        let nodeCount = 6
        let iterations = 40
        let nodes = (0..<nodeCount).map { _ in engine.makeNode() }
        for node in nodes {
            node.attributedText = concurrentTexts[0]
        }

        let tasks = nodes.enumerated().map { offset, node in
            Task.detached { () -> [ConcurrentMeasurement] in
                var measurements: [ConcurrentMeasurement] = []
                for iteration in 0..<iterations {
                    let textIndex = (iteration + offset) % concurrentTexts.count
                    node.attributedText = concurrentTexts[textIndex]
                    let size = node.measure(sizeRange: concurrentRange).size
                    measurements.append(ConcurrentMeasurement(textIndex: textIndex, size: size))
                }
                return measurements
            }
        }

        await displayOnMain(nodes, rounds: 5)

        var sizesByText: [Int: Set<String>] = [:]
        for task in tasks {
            for measurement in await task.value {
                sizesByText[measurement.textIndex, default: []].insert(NSCoder.string(for: measurement.size))
            }
        }
        #expect(sizesByText.count == concurrentTexts.count)
        for (textIndex, sizes) in sizesByText {
            #expect(sizes.count == 1, "text \(textIndex) measured to different sizes: \(sizes)")
        }

        // A fresh node measured on main agrees with the tasks.
        for (textIndex, sizes) in sizesByText {
            let reference = engine.makeNode()
            reference.attributedText = concurrentTexts[textIndex]
            let size = reference.measure(sizeRange: concurrentRange).size
            #expect(sizes == [NSCoder.string(for: size)], "text \(textIndex)")
        }
    }

    // new: many tasks measure one shared node with fixed text while main displays it; all agree
    @Test(arguments: TextTestEngine.allCases) func concurrentMeasurementOfSharedNode(engine: TextTestEngine) async {
        let node = engine.makeNode()
        node.attributedText = concurrentTexts[3]

        let tasks = (0..<8).map { _ in
            Task.detached { () -> Set<String> in
                var sizes: Set<String> = []
                for _ in 0..<40 {
                    sizes.insert(NSCoder.string(for: node.measure(sizeRange: concurrentRange).size))
                    _ = node.lineCount
                    _ = node.isTruncated
                }
                return sizes
            }
        }

        await displayOnMain([node], rounds: 10)

        var allSizes: Set<String> = []
        for task in tasks {
            await allSizes.formUnion(task.value)
        }
        #expect(allSizes.count == 1, "\(allSizes)")
        #expect(allSizes == [NSCoder.string(for: node.measure(sizeRange: concurrentRange).size)])
    }

    // new: setting text from one task while others measure and main displays does not crash; the last text wins
    @Test(arguments: TextTestEngine.allCases) func settingTextWhileMeasuringConcurrently(engine: TextTestEngine) async {
        let node = engine.makeNode()
        node.attributedText = concurrentTexts[0]

        let writer = Task.detached {
            for iteration in 0..<200 {
                node.attributedText = concurrentTexts[iteration % concurrentTexts.count]
            }
            node.attributedText = concurrentTexts[1]
        }
        let readers = (0..<4).map { _ in
            Task.detached {
                for _ in 0..<50 {
                    let size = node.measure(sizeRange: concurrentRange).size
                    #expect(size.width <= concurrentRange.max.width)
                    _ = node.rects(range: NSRange(location: 0, length: 1))
                }
            }
        }

        await displayOnMain([node], rounds: 10)
        await writer.value
        for reader in readers {
            await reader.value
        }

        #expect(node.attributedText == concurrentTexts[1])
        let reference = engine.makeNode()
        reference.attributedText = concurrentTexts[1]
        #expect(node.measure(sizeRange: concurrentRange).size == reference.measure(sizeRange: concurrentRange).size)
    }
}
