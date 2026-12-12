import KimeMarkdown
@testable import KimeMarkdownUI
import KimeUITestSupport
import Testing

@Suite struct MarkdownSequenceTests {
    @Test func batchesAndFinalizes() async throws {
        let node = MarkdownNode(markdown: "old")
        let chunks = AsyncStream<String> { continuation in
            for part in ["# He", "ading", "\n\nLast"] {
                continuation.yield(part)
            }
            continuation.finish()
        }
        try await node.stream(chunks, batchSize: 2)
        #expect(node.document == MarkdownParser().parse("# Heading\n\nLast"))
        #expect(!node.state.withLock { $0.isStreaming })
    }

    @Test @MainActor func replacementSupersedesStream() async throws {
        let node = MarkdownDocumentNode()
        let (chunks, continuation) = AsyncStream<String>.makeStream()
        let task = Task { try await node.stream(chunks) }
        continuation.yield("First")
        let displayed = await waitUntil { !node.document.blocks.isEmpty }
        #expect(displayed)
        node.set(markdown: "Replacement")
        continuation.yield("Stale")
        continuation.finish()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(node.document == MarkdownParser().parse("Replacement"))
    }

    @Test @MainActor func cancellationPreservesInstalledDocument() async throws {
        let node = MarkdownDocumentNode(markdown: "Keep")
        let task = Task { try await node.load("Cancelled") }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(node.document == MarkdownParser().parse("Keep"))
    }
}
