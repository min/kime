import Foundation
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import Testing

/// Rough timings for building and measuring large documents (printed; the bounds are loose so the test
/// only catches pathological regressions).
@Suite(.serialized) struct MarkdownPerformanceTests {
    /// 200 blocks: the showcase's ~40 blocks repeated with fresh identifiers.
    static func largeDocument(blockCount: Int = 200) -> MarkdownDocument {
        var blocks: [MarkdownBlock] = []
        var round: UInt64 = 0
        while blocks.count < blockCount {
            for block in Showcase.document().blocks where blocks.count < blockCount {
                blocks.append(MarkdownBlock(
                    id: MarkdownBlockID(round * 10000 + block.id.rawValue),
                    content: block.content,
                    sourceRange: block.sourceRange
                ))
            }
            round += 1
        }
        return MarkdownDocument(blocks: blocks)
    }

    // new: building and measuring 200 blocks off the main thread, then one streamed update
    @Test func buildAndMeasure200Blocks() async {
        let document = Self.largeDocument()
        let result = await Task.detached { () -> (build: Double, measure: Double, update: Double, height: CGFloat) in
            let clock = ContinuousClock()
            var node: MarkdownNode!
            let build = clock.measure {
                node = MarkdownNode(document: document)
            }
            var height: CGFloat = 0
            let measure = clock.measure {
                height = layOut(node, width: 390).height
            }
            var blocks = document.blocks
            blocks[blocks.count - 1] = paragraph(
                blocks[blocks.count - 1].id.rawValue,
                "A streamed last paragraph with a few more words."
            )
            let update = clock.measure {
                node.document = MarkdownDocument(blocks: blocks)
                layOut(node, width: 390)
            }
            func ms(_ duration: Duration) -> Double {
                Double(duration.components.seconds) * 1000 + Double(duration.components.attoseconds) / 1e15
            }
            return (ms(build), ms(measure), ms(update), height)
        }.value
        print(String(
            format: "MarkdownPerformance: 200 blocks build %.1f ms, measure %.1f ms, streamed update %.1f ms (height %.0f)",
            result.build,
            result.measure,
            result.update,
            result.height
        ))
        #expect(result.height > 0)
        #expect(result.build + result.measure < 5000)
        #expect(result.update < result.build + result.measure)
    }
}
