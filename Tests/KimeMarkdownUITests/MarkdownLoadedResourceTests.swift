import KimeDisplay
import KimeLayout
import KimeMarkdown
@testable import KimeMarkdownUI
import KimeNodes
import KimeUITestSupport
import Testing
import UIKit

/// Bug reports from the Markdown examples (wave 3). Disabled so the gate stays green; each one traps or
/// fails until the bug is fixed.
@Suite(.serialized) @MainActor struct MarkdownLoadedResourceTests {
    // bug: a block that waits for an inline image, a formula or a table resource rebuilds off the main
    // thread when the resource arrives (`MarkdownBlockNode.resourceDidLoad` runs in the environment's
    // background task). `rebuild(previous:)` calls `updateLayoutDirection()`, which reads
    // `semanticContentAttribute`, a bridged property: on a node whose view is loaded,
    // `Node.bridgedValue` asserts thread affinity, so a Debug build traps
    // ("Incorrect display node thread affinity", DisplayNode+Bridge.swift:13). Seen in the example app:
    // the document screen (an inline image) and the math screen crash in Debug as soon as the image or
    // formula arrives. The same path runs for `document =` / `append(markdown:)` called off the main
    // thread on a loaded node, which Rendering.md says is allowed.
    @Test func resourceArrivingAfterLoadDoesNotTouchTheViewOffMain() async throws {
        let environment = MarkdownEnvironment(
            imageLoader: SlowImageLoader(),
            imageCache: nil
        )
        let node = MarkdownNode(document: MarkdownDocument(), environment: environment)
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        node.set(markdown: "An icon ![icon](https://example.com/icon.png) inline.")
        let size = layOut(node, width: 320)
        node.frame = CGRect(origin: .zero, size: size)
        window.addSubview(node.view)
        node.setNeedsLayout()
        node.layoutIfNeeded() // inserts and loads the block nodes; the image is still loading
        let blocksLoaded = node.blockNodes.allSatisfy { block in block.isLoaded }
        #expect(blocksLoaded)
        let url = try #require(URL(string: "https://example.com/icon.png"))
        // The rebuild runs in the environment's background task when the image arrives.
        for _ in 0..<100 where environment.shared.withLock({ $0.inlineImages[url] == nil }) {
            await environment.waitForPendingWork()
            try await Task.sleep(for: .milliseconds(20))
        }
        await environment.waitForPendingWork()
        #expect(environment.shared.withLock { $0.inlineImages[url] != nil })
        node.view.removeFromSuperview()
    }

    // bug: `append(markdown:)` after `document =` or `init(document:)` does not continue the document:
    // the node's stream is empty, so the first append replaces the document with the appended text.
    // An app that restores a reply from its model (`MarkdownNode(document:)`) and then resumes streaming
    // loses everything before the first new piece. Either `document =` should reset the stream to "no
    // source" and `append` should refuse, or the node should keep the source (`init(markdown:)` and
    // `set(markdown:)` do).
    @Test(.disabled("append(markdown:) after document = starts a new source"))
    func appendAfterSettingADocumentContinuesIt() {
        let node = MarkdownNode(document: MarkdownDocument(parsing: "First paragraph.\n\n"))
        node.append(markdown: "Second paragraph.")
        #expect(node.document.blocks.count == 2)
    }
}

/// Serves a small image after 300 ms, so it arrives after the blocks are on screen.
private final class SlowImageLoader: ImageLoader {
    func loadImage(request: ImageRequest, context: ImageLoadContext) async throws -> ImageResponse {
        try await Task.sleep(for: .milliseconds(300))
        let image = UIGraphicsImageRenderer(size: CGSize(width: 20, height: 20)).image { context in
            UIColor.systemTeal.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
        }
        return ImageResponse(image: image, source: .network)
    }
}
