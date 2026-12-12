import KimeMarkdown
import KimeMarkdownUI
import KimeSwiftUI
import KimeUITestSupport
import SwiftUI
import Testing
import UIKit

@Suite("KimeMarkdownViewTests")
@MainActor struct KimeMarkdownViewTests {
    @Test func streamSurvivesUpdatesAndStopsOnReplacement() async throws {
        let (stream, continuation) = AsyncStream<String>.makeStream()
        let controller = UIHostingController(rootView: KimeMarkdownView(stream: stream))
        let window = host(controller)
        defer { tearDown(window) }
        window.layoutIfNeeded()
        let node = try #require(findMarkdownHostView(in: controller.view)?.hostedNode)
        continuation.yield("First")
        let first = await waitUntil { node.document == MarkdownParser().parse("First") }
        #expect(first)
        controller.rootView = KimeMarkdownView(stream: stream)
        window.layoutIfNeeded()
        continuation.yield(" second")
        let appended = await waitUntil { node.document == MarkdownParser().parse("First second") }
        #expect(appended)
        controller.rootView = KimeMarkdownView("New")
        let replaced = await waitUntil { node.document == MarkdownParser().parse("New") }
        #expect(replaced)
        if case .terminated = continuation.yield("Old") {} else { Issue.record("Stream still active") }
        #expect(node.document == MarkdownParser().parse("New"))
    }

    @Test func rendersStaticMarkdownAndSelfSizes() {
        let hostingController = UIHostingController(
            rootView: VStack(alignment: .leading, spacing: 0) {
                KimeMarkdownView("""
                # Heading

                A paragraph with **bold** text and [a link](https://example.com).
                """)
                Spacer()
            }
            .frame(width: 280)
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        let hostView = findMarkdownHostView(in: hostingController.view)
        #expect(hostView != nil)
        #expect(hostView?.hostedNode.blockNodes.count == 2)
        #expect((hostView?.frame.width ?? 0) >= 279)
        #expect((hostView?.frame.height ?? 0) > 40)
    }

    @Test func defaultsLinkTapsToSwiftUIOpenURLEnvironment() {
        var openedURLs: [URL] = []
        let expectedURL = URL(string: "https://example.com/docs")
        let hostingController = UIHostingController(
            rootView: KimeMarkdownView("[Docs](https://example.com/docs)")
                .environment(\.openURL, OpenURLAction { url in
                    openedURLs.append(url)
                    return .handled
                })
                .frame(width: 240)
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        guard let hostView = findMarkdownHostView(in: hostingController.view),
              let expectedURL else {
            Issue.record("Expected KimeHostView<MarkdownNode> and URL")
            return
        }
        hostView.hostedNode.onLinkTap?(expectedURL)
        #expect(openedURLs == [expectedURL])
    }

    @Test func streamsIncrementalMarkdownUpdatesAndGrowsHeight() async {
        let model = StreamingMarkdownModel(text: "# Title\n\nFirst line.", isStreaming: true)
        let hostingController = UIHostingController(
            rootView: StreamingMarkdownContainer(model: model)
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        guard let hostView = findMarkdownHostView(in: hostingController.view) else {
            Issue.record("Expected KimeHostView<MarkdownNode> in hierarchy")
            return
        }
        let initialHeight = hostView.frame.height
        #expect(initialHeight > 0)

        model.text += "\n\nSecond paragraph with enough words to wrap onto several lines inside the container.\n\n- Item one\n- Item two\n- Item three"
        let grew = await waitUntil(timeout: 2) {
            window.layoutIfNeeded()
            return hostView.frame.height > initialHeight + 50
        }
        #expect(grew)

        model.isStreaming = false
        let finalized = await waitUntil(timeout: 2) {
            window.layoutIfNeeded()
            return hostView.hostedNode.blockNodes.count >= 3
        }
        #expect(finalized)
    }

    @Test func rendersPreParsedMarkdownDocument() {
        let document = MarkdownParser(options: .gitHub).parse("## Parsed\n\n- [x] Done\n- [ ] Todo")
        let hostingController = UIHostingController(
            rootView: VStack(alignment: .leading, spacing: 0) {
                KimeMarkdownView(document)
                Spacer()
            }
            .frame(width: 260)
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        let hostView = findMarkdownHostView(in: hostingController.view)
        #expect(hostView?.hostedNode.document == document)
        #expect((hostView?.frame.height ?? 0) > 40)
    }

    @Test func explicitNilHighlighterDisablesBuiltInHighlighting() {
        let hostingController = UIHostingController(
            rootView: KimeMarkdownView("```swift\nlet x = 1\n```")
                .highlighter(nil)
                .frame(width: 240)
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        let hostView = findMarkdownHostView(in: hostingController.view)
        #expect(hostView != nil)
        #expect(hostView?.hostedNode.highlighter == nil)
    }

    private func findMarkdownHostView(in root: UIView) -> KimeHostView<MarkdownNode>? {
        if let hostView = root as? KimeHostView<MarkdownNode> {
            return hostView
        }
        for subview in root.subviews {
            if let found = findMarkdownHostView(in: subview) {
                return found
            }
        }
        return nil
    }
}

@Observable
@MainActor private final class StreamingMarkdownModel {
    var text: String
    var isStreaming: Bool

    init(text: String, isStreaming: Bool) {
        self.text = text
        self.isStreaming = isStreaming
    }
}

private struct StreamingMarkdownContainer: View {
    let model: StreamingMarkdownModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            KimeMarkdownView(model.text, isStreaming: model.isStreaming)
            Spacer()
        }
        .frame(width: 260)
    }
}
