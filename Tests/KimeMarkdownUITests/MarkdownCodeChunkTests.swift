import Foundation
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeUITestSupport
import Testing
import UIKit

/// Long code blocks in chunks of lines: a streamed append costs the lines it adds (one or two chunks
/// highlighted, typeset and drawn), and the block reads, selects, copies and scrolls as one text.
@Suite @MainActor struct MarkdownCodeChunkTests {
    static let linesPerChunk = MarkdownCodeLinesNode.linesPerChunk

    /// `count` lines of Swift, each different, some long enough to scroll.
    static func swiftLines(_ count: Int) -> [String] {
        (0..<count).map { index in
            switch index % 4 {
            case 0: "let value\(index) = compute(\(index)) // step \(index)"
            case 1: "if value\(index - 1) > \(index) { print(\"large \(index)\") }"
            case 2: "    total += value\(index - 2) * \(index) + offset(for: \"key-\(index)\", scale: 1.5)"
            default: "}"
            }
        }
    }

    static func codeBlock(_ node: MarkdownNode) throws -> MarkdownCodeBlockNode {
        try #require(node.blockNodes.last as? MarkdownCodeBlockNode)
    }

    static let unbounded = SizeRange(
        min: .zero,
        max: CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
    )

    @Test func chunkBoundaries() {
        let code = Self.swiftLines(40).joined(separator: "\n")
        let chunks = MarkdownCodeChunks(code: code, linesPerChunk: Self.linesPerChunk)
        #expect(chunks.count == 3)
        let texts = (0..<chunks.count).map { MarkdownCodeBlockNode.substring(code, chunks.range($0)) }
        #expect(texts.joined(separator: "\n") == code)
        #expect(texts.map { $0.components(separatedBy: "\n").count } == [16, 16, 8])

        // Grown code reuses the starts before the unchanged prefix and finds the same ones as a fresh scan.
        let grown = code + "\n" + Self.swiftLines(30).joined(separator: "\n")
        let reused = MarkdownCodeChunks(
            code: grown,
            linesPerChunk: Self.linesPerChunk,
            previous: chunks,
            unchangedPrefix: code.utf16.count
        )
        #expect(reused == MarkdownCodeChunks(code: grown, linesPerChunk: Self.linesPerChunk))

        // A line break at the very end does not make an empty chunk.
        let exact = Self.swiftLines(16).joined(separator: "\n") + "\n"
        #expect(MarkdownCodeChunks(code: exact, linesPerChunk: Self.linesPerChunk).count == 1)
    }

    @Test func aLongBlockShowsChunksThatReadAsOneText() throws {
        let code = Self.swiftLines(40).joined(separator: "\n")
        let node = MarkdownNode(document: doc(
            paragraph(1, "Before"),
            KimeMarkdownUITests.code(2, code + "\n", language: "swift")
        ))
        let block = try Self.codeBlock(node)
        let chunks = block.codeLines.chunks
        #expect(chunks.count == 3)
        #expect(chunks.compactMap { $0.attributedText?.string }.joined(separator: "\n") == code)
        #expect(block.codeNode === chunks[0])

        // One text in the selection index: the chunks are separated by the line break between them, so the
        // selectable string and the copied text are the code itself.
        let index = MarkdownSelectionIndex(blocks: node.selectionBlocks())
        #expect(index.copyText(in: NSRange(location: 0, length: index.length)) == "Before\n\n" + code)
        let from = (index.string as NSString).range(of: "compute(12)").location
        let to = NSMaxRange((index.string as NSString).range(of: "compute(20)"))
        let expected = (code as NSString).substring(with: NSRange(
            location: (code as NSString).range(of: "compute(12)").location,
            length: to - from
        ))
        #expect(index.copyText(in: NSRange(location: from, length: to - from)) == expected)

        // One accessibility element reading the whole code; the chunks are hidden behind it.
        #expect(block.codeLines.isAccessibilityElement)
        #expect(block.codeLines.accessibilityLabel == code)
        #expect(chunks.allSatisfy { !$0.isAccessibilityElement })

        // The same height as one text node, and as wide as the widest line of all chunks.
        let single = MarkdownTextNode(environment: node.environment, isAlwaysLeftToRight: true)
        single.set(text: MarkdownCodeBlockNode.text(
            code: code,
            tokens: [],
            resolved: node.environment.resolvedStyle,
            environment: node.environment
        ))
        let singleSize = single.measure(sizeRange: Self.unbounded).size
        let chunkedSize = block.codeLines.measure(sizeRange: Self.unbounded).size
        #expect(abs(singleSize.height - chunkedSize.height) < 0.5, "\(singleSize) \(chunkedSize)")
        #expect(abs(singleSize.width - chunkedSize.width) < 0.5, "\(singleSize) \(chunkedSize)")
    }

    @Test func aShortBlockIsOneNodeAsBefore() throws {
        let node = MarkdownNode(document: doc(KimeMarkdownUITests.code(1, "let x = 1\n", language: "swift")))
        let block = try Self.codeBlock(node)
        #expect(block.codeLines.chunks.count == 1)
        #expect(!block.codeLines.isAccessibilityElement)
        #expect(block.codeNode.isAccessibilityElement)
        #expect(block.textSegments.map(\.role) == [.codeHeader, .content])
    }

    @Test func streamingCostsTheAppendedLinesOnly() throws {
        let lines = Self.swiftLines(200)
        let node = MarkdownNode()
        node.append(markdown: "```swift\n")
        var measuredChunks: [Int] = []
        var highlighted: [Int] = []
        for (number, line) in lines.enumerated() {
            let block = try? Self.codeBlock(node)
            let measuredBefore = block?.codeLines.chunks.map { $0.measurements.load(ordering: .relaxed) } ?? []
            let highlightedBefore = block?.work.withLock { $0.highlightedLength } ?? 0
            // Half a line, then the rest: an open line is part of every piece.
            let half = line.index(line.startIndex, offsetBy: line.count / 2)
            node.append(markdown: String(line[..<half]))
            node.append(markdown: String(line[half...]) + "\n")
            layOut(node, width: 320)
            guard number >= 3 * Self.linesPerChunk, let block else { continue }
            let chunks = block.codeLines.chunks
            let measured = chunks.enumerated().filter { index, chunk in
                chunk.measurements.load(ordering: .relaxed) > (index < measuredBefore.count ? measuredBefore[index] : 0)
            }
            measuredChunks.append(measured.count)
            highlighted.append(block.work.withLock { $0.highlightedLength } - highlightedBefore)
        }
        let block = try Self.codeBlock(node)
        let work = block.work.withLock { $0 }
        // Two pieces per line, every one highlighted from the second-to-last chunk: never the whole block.
        #expect(work.fullHighlightFallbacks == 0)
        let longestLine = lines.map(\.utf16.count).max() ?? 0
        let bound = 2 * 2 * Self.linesPerChunk * (longestLine + 1)
        #expect(highlighted.allSatisfy { $0 <= bound }, "\(highlighted.max() ?? 0) > \(bound)")
        // Only the open chunk is typeset again (two when a line starts a new chunk).
        #expect(measuredChunks.allSatisfy { $0 <= 2 }, "\(measuredChunks)")
        #expect(block.codeLines.chunks.count == (200 + Self.linesPerChunk - 1) / Self.linesPerChunk)
    }

    /// On screen, a piece costs one typesetting of the open chunk: the layout pass reuses the measurement
    /// (the scroll node lays its content out at the size it measured), and closed chunks are not typeset.
    @Test func onScreenEachPieceTypesetsTheOpenChunkOnce() throws {
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 4000))
        defer { window.isHidden = true }
        let node = MarkdownNode()
        window.addSubview(node.view)
        window.makeKeyAndVisible()
        node.append(markdown: "```swift\n")
        var typesettings: [Int] = []
        for (number, line) in Self.swiftLines(80).enumerated() {
            let before = (try? Self.codeBlock(node))?.codeLines.chunks
                .reduce(0) { $0 + $1.measurements.load(ordering: .relaxed) } ?? 0
            node.append(markdown: line + "\n")
            node.frame = CGRect(origin: .zero, size: layOut(node, width: 320))
            node.view.setNeedsLayout()
            node.view.layoutIfNeeded()
            let after = try Self.codeBlock(node).codeLines.chunks
                .reduce(0) { $0 + $1.measurements.load(ordering: .relaxed) }
            if number >= 2 * Self.linesPerChunk {
                typesettings.append(after - before)
            }
        }
        // One for the open chunk; two when a line starts a new chunk (the closed one is cut at its last
        // line break, the new one typeset).
        #expect(typesettings.allSatisfy { $0 <= 2 }, "\(typesettings)")
        #expect(typesettings.count(where: { $0 == 2 }) <= 80 / Self.linesPerChunk)
    }

    /// The kinds of Swift line in the benchmarks' long reply (`BenchMarkdown.codeLine`): doc and line
    /// comments, interpolated strings, closures, hex literals. None leaves the highlighter inside a
    /// construct at a line end, so a stream of them never needs the whole block highlighted.
    @Test func benchmarkLikeSwiftNeverFallsBack() throws {
        let templates = [
            "    let count = items.map { $0 * 12 } // keeps the cache warm",
            #"func value(_ node: Int, label: String = "value \(node)") -> [String: Double] {"#,
            "    guard let index = range as? Int, index > 0x1f2 else { return nil }",
            "@MainActor final class LayoutController: NodeViewController {",
            "    /// Measures every row once and caches the result per width.",
            "}",
        ]
        let lines = (0..<200).map { number in templates[(number * 7 + number / 3) % templates.count] }
        let source = lines.joined(separator: "\n") + "\n"
        let node = MarkdownNode()
        node.append(markdown: "```swift\n")
        var start = source.startIndex
        var step = 0
        while start < source.endIndex {
            let length = [3, 11, 24, 7, 40][step % 5]
            step += 1
            let end = source.index(start, offsetBy: length, limitedBy: source.endIndex) ?? source.endIndex
            node.append(markdown: String(source[start..<end]))
            start = end
        }
        let work = try Self.codeBlock(node).work.withLock { $0 }
        #expect(work.fullHighlightFallbacks == 0)
        #expect(work.incrementalHighlights > 0)
    }

    @Test func aBlockCommentFallsBackToHighlightingTheWholeBlock() throws {
        let node = MarkdownNode()
        node.append(markdown: "```swift\n")
        for line in Self.swiftLines(40) {
            node.append(markdown: line + "\n")
        }
        let block = try Self.codeBlock(node)
        #expect(block.work.withLock { $0.fullHighlightFallbacks } == 0)
        node.append(markdown: "/* a comment that stays open\n")
        for line in Self.swiftLines(40) {
            node.append(markdown: line + "\n")
        }
        // Inside the open comment there is no safe restart point.
        #expect(block.work.withLock { $0.fullHighlightFallbacks } > 0)
    }

    @Test func streamedAndSetAtOnceShowTheSameChunks() async throws {
        let environment = MarkdownEnvironment()
        let source = "```swift\n" + Self.swiftLines(70).joined(separator: "\n") + "\n/* closed */\nlet end = 1\n```\n"
        let streamed = MarkdownNode(document: MarkdownDocument(), environment: environment)
        for character in source {
            streamed.append(markdown: String(character))
        }
        let whole = MarkdownNode(document: MarkdownDocument(), environment: environment)
        whole.set(markdown: source)
        await environment.waitForPendingWork()
        let streamedBlock = try Self.codeBlock(streamed)
        let wholeBlock = try Self.codeBlock(whole)
        let streamedChunks = streamedBlock.codeLines.chunks
        let wholeChunks = wholeBlock.codeLines.chunks
        #expect(streamedChunks.count == wholeChunks.count)
        for (left, right) in zip(streamedChunks, wholeChunks) {
            // The same text and colours.
            #expect(left.attributedText == right.attributedText)
        }
        let streamedFrames = streamedBlock.codeLines.measure(sizeRange: Self.unbounded).sublayouts.map(\.frame)
        let wholeFrames = wholeBlock.codeLines.measure(sizeRange: Self.unbounded).sublayouts.map(\.frame)
        #expect(streamedFrames == wholeFrames)
        #expect(streamedFrames.count == streamedChunks.count)
    }

    // MARK: Selection on a chunked block

    @Test func selectionAcrossChunksIsSelectionInOneText() throws {
        let code = Self.swiftLines(40).joined(separator: "\n")
        let source = "Intro\n\n```swift\n\(code)\n```\n\nOutro\n"
        let harness = SelectionHarness(MarkdownDocument(parsing: source))
        defer { harness.tearDown() }
        let block = try #require(firstBlock(MarkdownCodeBlockNode.self, in: harness.node))
        let chunks = block.codeLines.chunks
        #expect(chunks.count == 3)

        // Every chunk is hit-tested to its own text, and a point in a chunk gives an offset in it.
        let input = harness.input
        for entry in harness.controller.index.entries {
            guard case .node(let textNode) = entry.target, chunks.contains(where: { $0 === textNode }) else { continue }
            let frame = harness.frame(of: textNode)
            let offset = try #require(harness.offset(input.closestPosition(to: CGPoint(
                x: frame.minX + 2,
                y: frame.midY
            ))))
            #expect(entry.start <= offset && offset <= entry.end)
        }

        // A selection from chunk 0 into chunk 1 copies the code between, line break included, and its
        // rects lie on both chunks, the lines one pitch apart as in one text.
        let lower = harness.offset(of: "compute(12)")
        let upper = harness.range(of: "compute(20)").upperBound
        harness.node.selectedRange = lower..<upper
        let start = (code as NSString).range(of: "compute(12)").location
        let end = NSMaxRange((code as NSString).range(of: "compute(20)"))
        #expect(harness.node.selectedText == (code as NSString).substring(with: NSRange(
            location: start,
            length: end - start
        )))
        let rects = input.selectionRects(for: harness.range(lower, upper)).map(\.rect)
        let first = harness.frame(of: chunks[0])
        let second = harness.frame(of: chunks[1])
        #expect(rects.contains { first.insetBy(dx: -1, dy: -1).contains(CGPoint(x: $0.midX, y: $0.midY)) })
        #expect(rects.contains { second.insetBy(dx: -1, dy: -1).contains(CGPoint(x: $0.midX, y: $0.midY)) })
        let pitch = try #require(MarkdownCodeLinesNode.linePitch(
            font: harness.node.environment.resolvedStyle.code,
            lineSpacing: harness.node.environment.resolvedStyle.style.codeBlock.lineSpacing
        ))
        #expect(abs(second.minY - first.minY - CGFloat(Self.linesPerChunk) * pitch) < 0.01)

        // The whole block selected copies its Markdown source.
        let blockStart = harness.offset(of: "let value0")
        let blockEnd = blockStart + (code as NSString).length
        harness.node.selectedRange = blockStart..<blockEnd
        #expect(harness.node.selectedText == code)
        #expect(harness.node.selectedMarkdown(source: source)?.contains("```swift\n\(code)\n```") == true)

        // The horizontal scroll width is that of the widest line, in whichever chunk it is.
        let scrollView = block.scrollNode.scrollView
        let widest = chunks.map { $0.measure(sizeRange: Self.unbounded).size.width }.max() ?? 0
        let padding = harness.node.environment.resolvedStyle.style.codeBlock.padding
        #expect(abs(scrollView.contentSize.width - (widest + padding.left + padding.right)) < 0.5)
    }
}
