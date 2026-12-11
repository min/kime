import KimeDisplay
import KimeLayout
import KimeLists
import KimeMarkdown
import KimeMarkdownUI
import KimeNodes
@testable import KimeSwiftUI
import KimeText
import KimeUITestSupport
import SwiftUI
import Synchronization
import Testing
import UIKit

@Suite("KimePerformanceTests")
@MainActor struct KimePerformanceTests {
    @Test func hostViewCachesIdenticalProposalsAndSkipsProbeTraitPropagation() {
        let node = TextNode(text: "Cached measurement", font: .systemFont(ofSize: 16))
        let hostView = KimeHostView(node: node, sizing: .fillWidth)
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        window.addSubview(hostView)
        window.makeKeyAndVisible()
        defer {
            hostView.removeFromSuperview()
            window.isHidden = true
        }

        let propagationsBeforeProbes = hostView.traitPropagationCount
        let proposal = ProposedViewSize(width: 280, height: nil)

        let first = hostView.measure(proposal: proposal)
        let second = hostView.measure(proposal: proposal)
        let third = hostView.measure(proposal: proposal)

        #expect(first == second)
        #expect(second == third)
        #expect(hostView.measureCallCount == 1)

        // Speculative SwiftUI probes with different proposals should not re-propagate traits down the subtree.
        _ = hostView.measure(proposal: .unspecified)
        _ = hostView.measure(proposal: ProposedViewSize(width: 280, height: 400))
        #expect(hostView.traitPropagationCount == propagationsBeforeProbes)
    }

    @Test func valueGatedKimeViewSkipsUnrelatedParentRerenders() async {
        let model = ValueGatedModel(title: "Initial", unrelatedTick: 0)
        let updateCount = CounterBox()
        let hostingController = UIHostingController(
            rootView: ValueGatedScreen(model: model, updateCount: updateCount)
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        guard let hostView = findHostView(of: TextNode.self, in: hostingController.view) else {
            Issue.record("Expected KimeHostView<TextNode> in hierarchy")
            return
        }

        let initialUpdates = updateCount.value
        let initialVersion = hostView.hostedNode.layoutVersion.load(ordering: .relaxed)
        let initialInvalidations = hostView.intrinsicSizeInvalidationCount
        #expect(initialUpdates == 1)

        for tick in 1...5 {
            model.unrelatedTick = tick
            runRunLoop(for: 0.02)
            window.layoutIfNeeded()
        }

        #expect(updateCount.value == initialUpdates)
        #expect(hostView.hostedNode.layoutVersion.load(ordering: .relaxed) == initialVersion)
        #expect(hostView.intrinsicSizeInvalidationCount == initialInvalidations)

        model.title = "Updated headline"
        let didUpdate = await waitUntil(timeout: 2) {
            window.layoutIfNeeded()
            return updateCount.value == initialUpdates + 1
        }
        #expect(didUpdate)
    }

    @Test func valueGatedLayoutBuilderSkipsUnrelatedParentRerenders() async {
        let model = ValueGatedModel(title: "Stable", unrelatedTick: 0)
        let hostingController = UIHostingController(
            rootView: ValueGatedBuilderScreen(model: model)
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        guard let hostView = findHostView(of: Node.self, in: hostingController.view) else {
            Issue.record("Expected KimeHostView<Node> in hierarchy")
            return
        }

        let initialVersion = hostView.hostedNode.layoutVersion.load(ordering: .relaxed)
        let initialInvalidations = hostView.intrinsicSizeInvalidationCount

        for tick in 1...5 {
            model.unrelatedTick = tick
            runRunLoop(for: 0.02)
            window.layoutIfNeeded()
        }

        #expect(hostView.hostedNode.layoutVersion.load(ordering: .relaxed) == initialVersion)
        #expect(hostView.intrinsicSizeInvalidationCount == initialInvalidations)

        model.title = "Changed"
        let didBumpVersion = await waitUntil(timeout: 2) {
            window.layoutIfNeeded()
            return hostView.hostedNode.layoutVersion.load(ordering: .relaxed) > initialVersion
        }
        #expect(didBumpVersion)
    }

    @Test func collectionViewSkipsRedundantAppliesOnUnrelatedParentRerenders() async {
        let model = CollectionPerfModel(
            items: [
                PerfItem(id: 1, title: "One"),
                PerfItem(id: 2, title: "Two"),
                PerfItem(id: 3, title: "Three"),
            ],
            unrelatedTick: 0
        )
        let cellBuilds = CounterBox()
        let configureCalls = CounterBox()

        let hostingController = UIHostingController(
            rootView: CollectionPerfScreen(
                model: model,
                cellBuilds: cellBuilds,
                configureCalls: configureCalls
            )
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        guard let hostView = findHostView(of: CollectionNode.self, in: hostingController.view) else {
            Issue.record("Expected KimeHostView<CollectionNode> in hierarchy")
            return
        }
        let collectionNode = hostView.hostedNode

        let loaded = await waitUntil(timeout: 2) {
            collectionNode.waitForUpdates()
            return collectionNode.itemCount(section: 0) == 3
        }
        #expect(loaded)
        #expect(configureCalls.value == 1)

        let buildsBefore = cellBuilds.value
        for tick in 1...5 {
            model.unrelatedTick = tick
            runRunLoop(for: 0.02)
            window.layoutIfNeeded()
            collectionNode.waitForUpdates()
        }

        #expect(cellBuilds.value == buildsBefore)
    }

    @Test func markdownViewSkipsLayoutInvalidationOnUnrelatedParentRerenders() {
        let model = MarkdownPerfModel(
            markdown: "# Heading\n\n```swift\nlet x = 1\n```\n\nBody paragraph.",
            unrelatedTick: 0
        )
        let hostingController = UIHostingController(
            rootView: MarkdownPerfScreen(model: model)
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        guard let hostView = findHostView(of: MarkdownNode.self, in: hostingController.view) else {
            Issue.record("Expected KimeHostView<MarkdownNode> in hierarchy")
            return
        }

        let initialVersion = hostView.hostedNode.layoutVersion.load(ordering: .relaxed)
        let initialInvalidations = hostView.intrinsicSizeInvalidationCount

        for tick in 1...5 {
            model.unrelatedTick = tick
            runRunLoop(for: 0.02)
            window.layoutIfNeeded()
        }

        #expect(hostView.hostedNode.layoutVersion.load(ordering: .relaxed) == initialVersion)
        #expect(hostView.intrinsicSizeInvalidationCount == initialInvalidations)
    }

    private func findHostView<T: Node>(of type: T.Type, in root: UIView) -> KimeHostView<T>? {
        if let hostView = root as? KimeHostView<T> {
            return hostView
        }
        for subview in root.subviews {
            if let found = findHostView(of: type, in: subview) {
                return found
            }
        }
        return nil
    }
}

private final class CounterBox: Sendable {
    private let count = Atomic<Int>(0)

    var value: Int {
        count.load(ordering: .acquiring)
    }

    func increment() {
        count.add(1, ordering: .releasing)
    }
}

@Observable
@MainActor private final class ValueGatedModel {
    var title: String
    var unrelatedTick: Int

    init(title: String, unrelatedTick: Int) {
        self.title = title
        self.unrelatedTick = unrelatedTick
    }
}

private struct ValueGatedScreen: View {
    let model: ValueGatedModel
    let updateCount: CounterBox

    var body: some View {
        VStack {
            Text("Tick \(model.unrelatedTick)")
            KimeView(
                value: model.title,
                sizing: .fillWidth,
                make: { TextNode(text: "") },
                update: { node, title in
                    updateCount.increment()
                    node.attributedText = AttributedText(string: title)
                }
            )
            Spacer()
        }
        .frame(width: 240)
    }
}

private struct ValueGatedBuilderScreen: View {
    let model: ValueGatedModel

    var body: some View {
        VStack {
            Text("Tick \(model.unrelatedTick)")
            KimeView(value: model.title, sizing: .fillWidth) { title in
                Row {
                    TextNode(text: title).flex(shrink: 1)
                }
                .padding(length: 8)
            }
            Spacer()
        }
        .frame(width: 240)
    }
}

private struct PerfItem: Identifiable, Equatable, Sendable {
    let id: Int
    let title: String
}

private final class PerfItemCellNode: CellNode {
    private let titleNode: TextNode

    nonisolated init(title: String) {
        titleNode = TextNode(text: title, font: .systemFont(ofSize: 15))
        super.init()
        managesSubnodes = true
    }

    nonisolated override func layout(sizeRange: SizeRange) -> (any LayoutContainer)? {
        Row {
            titleNode.flex(shrink: 1)
        }
        .padding(length: 12)
    }
}

@Observable
@MainActor private final class CollectionPerfModel {
    var items: [PerfItem]
    var unrelatedTick: Int

    init(items: [PerfItem], unrelatedTick: Int) {
        self.items = items
        self.unrelatedTick = unrelatedTick
    }
}

private struct CollectionPerfScreen: View {
    let model: CollectionPerfModel
    let cellBuilds: CounterBox
    let configureCalls: CounterBox

    var body: some View {
        VStack {
            Text("Tick \(model.unrelatedTick)")
            KimeCollectionView(model.items, animatingDifferences: false) { item in
                cellBuilds.increment()
                return PerfItemCellNode(title: item.title)
            }
            .configure { _ in
                configureCalls.increment()
            }
        }
    }
}

@Observable
@MainActor private final class MarkdownPerfModel {
    var markdown: String
    var unrelatedTick: Int

    init(markdown: String, unrelatedTick: Int) {
        self.markdown = markdown
        self.unrelatedTick = unrelatedTick
    }
}

private struct MarkdownPerfScreen: View {
    let model: MarkdownPerfModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Tick \(model.unrelatedTick)")
            KimeMarkdownView(model.markdown)
                .imageRequestModifier { _ in }
                .blockNodeProvider { _ in nil }
                .onLinkTap { _ in }
                .onCopyCode { _, _ in }
            Spacer()
        }
        .frame(width: 260)
    }
}
