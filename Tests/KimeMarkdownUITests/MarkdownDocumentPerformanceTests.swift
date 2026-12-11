import Foundation
import KimeDisplay
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeUITestSupport
import Testing
import UIKit

/// Rough numbers for `MarkdownDocumentNode` against `MarkdownNode` (printed with the prefix
/// `MarkdownDocumentPerformance:`; the bounds are loose so only pathological regressions fail).
@Suite(.serialized) @MainActor struct MarkdownDocumentPerformanceTests {
    static func milliseconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
    }

    static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }

    static func megabytes(_ bytes: Int64) -> Double {
        Double(bytes) / 1_048_576
    }

    static func parsed(blocks: Int) -> MarkdownDocument {
        MarkdownParser().parse(longMarkdown(blocks: blocks))
    }

    // new: time to first content and to the whole list for 5,000 blocks, against MarkdownNode
    @Test func timeToFirstContent5000Blocks() async {
        let document = Self.parsed(blocks: 5000)
        #expect(document.blocks.count == 5000)
        let clock = ContinuousClock()

        let memoryBefore = Int64(Self.footprint())
        let start = clock.now
        let node = MarkdownDocumentNode()
        let host = DocumentHost(node, size: CGSize(width: 390, height: 844))
        node.document = document
        let shown = await waitUntil(timeout: 60) {
            host.settle()
            return !node.visibleBlockIDs.isEmpty
        }
        let firstContent = clock.now - start
        await host.update()
        let all = clock.now - start
        #expect(shown)
        #expect(host.view.numberOfItems(inSection: 0) == 5000)
        await host.renderCells()
        let documentMemory = Int64(Self.footprint()) - memoryBefore
        // A rotation re-measures every cell at the new width (on the main thread, in KimeLists).
        let rotationStart = clock.now
        host.resize(to: CGSize(width: 844, height: 390))
        let rotation = clock.now - rotationStart

        // MarkdownNode: build and measure on this thread, then load views for every block.
        let markdownMemoryBefore = Int64(Self.footprint())
        let markdownStart = clock.now
        let markdownNode = MarkdownNode(document: document)
        let size = layOut(markdownNode, width: 390)
        let built = clock.now - markdownStart
        let builtMemory = Int64(Self.footprint()) - markdownMemoryBefore
        markdownNode.frame = CGRect(origin: .zero, size: size)
        host.window.addSubview(markdownNode.view)
        markdownNode.layoutIfNeeded()
        let loaded = clock.now - markdownStart
        let loadedMemory = Int64(Self.footprint()) - markdownMemoryBefore
        markdownNode.view.removeFromSuperview()

        print(String(
            format: "MarkdownDocumentPerformance: 5000 blocks, document node first content %.0f ms, all cells %.0f ms, "
                + "memory %.1f MB, rotation %.0f ms; MarkdownNode build+measure %.0f ms (%.1f MB), with views for every block %.0f ms "
                + "(%.1f MB, not drawn)",
            Self.milliseconds(firstContent), Self.milliseconds(all), Self.megabytes(documentMemory),
            Self.milliseconds(rotation),
            Self.milliseconds(built), Self.megabytes(builtMemory), Self.milliseconds(loaded),
            Self.megabytes(loadedMemory)
        ))
        #expect(firstContent < all + .seconds(1))
        withExtendedLifetime(markdownNode) {}
    }

    // new: async load parses a ~1 MB document off the main thread
    @Test func loadOneMegabyte() async {
        var source = ""
        var blocks = 0
        while source.utf8.count < 1_000_000 {
            source += longMarkdown(blocks: 100)
            blocks += 100
        }
        let node = MarkdownDocumentNode()
        let host = DocumentHost(node, size: CGSize(width: 390, height: 844))
        let clock = ContinuousClock()
        // A main-actor ticker counts how often the main thread got to run while loading.
        let ticks = Counter()
        let ticker = Task { @MainActor in
            while !Task.isCancelled {
                ticks.increment()
                try? await Task.sleep(for: .milliseconds(5))
            }
        }
        let start = clock.now
        await node.load(markdown: source)
        let elapsed = clock.now - start
        ticker.cancel()
        host.settle()
        print(String(
            format: "MarkdownDocumentPerformance: load(markdown:) of %.2f MB (%d blocks) %.0f ms, main thread ran %d times meanwhile",
            Double(source.utf8.count) / 1_000_000, node.document.blocks.count, Self.milliseconds(elapsed), ticks.count
        ))
        #expect(node.document.blocks.count >= blocks - 100)
        #expect(ticks.count >= 2, "the main thread was blocked while parsing")
    }

    // new: main-thread time of one streamed append with 2,000 blocks in the list, against MarkdownNode
    @Test func streamedAppendWith2000Blocks() async {
        let source = longMarkdown(blocks: 2000)
        let node = MarkdownDocumentNode()
        node.followsTail = true
        let host = DocumentHost(node, size: CGSize(width: 390, height: 844))
        await node.load(markdown: source)
        host.settle()
        node.append(markdown: "A streamed paragraph")
        await host.update()

        let clock = ContinuousClock()
        var appendTimes: [Double] = []
        var passTimes: [Double] = []
        var layoutTimes: [Double] = []
        for step in 0..<20 {
            let appendStart = clock.now
            node.append(markdown: " grows by a few words \(step)")
            appendTimes.append(Self.milliseconds(clock.now - appendStart))
            await node.waitForUpdates()
            passTimes.append(Self.milliseconds(node.lastUpdateMainThreadTime))
            let layoutStart = clock.now
            host.settle()
            layoutTimes.append(Self.milliseconds(clock.now - layoutStart))
        }
        func median(_ values: [Double]) -> Double {
            values.sorted()[values.count / 2]
        }

        // MarkdownNode with the same 2,000 blocks: append on main, then its layout pass.
        let markdownNode = MarkdownNode(markdown: source)
        let size = layOut(markdownNode, width: 390)
        markdownNode.frame = CGRect(origin: .zero, size: size)
        markdownNode.append(markdown: "A streamed paragraph")
        _ = layOut(markdownNode, width: 390)
        var markdownTimes: [Double] = []
        for step in 0..<20 {
            let start = clock.now
            markdownNode.append(markdown: " grows by a few words \(step)")
            _ = layOut(markdownNode, width: 390)
            markdownTimes.append(Self.milliseconds(clock.now - start))
        }
        print(String(
            format: "MarkdownDocumentPerformance: streamed append with 2000 blocks, main thread median: append (parse) "
                + "%.2f ms + update pass %.2f ms + list layout %.2f ms; MarkdownNode append + measure %.2f ms",
            median(appendTimes), median(passTimes), median(layoutTimes), median(markdownTimes)
        ))
        #expect(median(appendTimes) + median(passTimes) + median(layoutTimes) < 100)
    }
}
