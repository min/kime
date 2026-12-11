import KimeCore
import KimeData
import KimeDisplay
import KimeLayout
import KimeLists
import KimeNodes
@testable import KimeSwiftUI
import KimeText
import KimeUITestSupport
import SwiftUI
import Synchronization
import Testing
import UIKit

@Suite("KimeViewTests")
@MainActor struct KimeViewTests {
    @Test func hostsSelfSizingTextNodeInSwiftUI() {
        let textNode = TextNode(
            text: "Kime renders asynchronously off the main thread while SwiftUI sizes it accurately.",
            font: .systemFont(ofSize: 17)
        )
        let hostingController = UIHostingController(
            rootView: VStack(spacing: 0) {
                KimeView(textNode, sizing: .fillWidth)
                Spacer()
            }
            .frame(width: 240)
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        let expected = textNode.measure(
            sizeRange: SizeRange(min: CGSize(width: 240, height: 0), max: CGSize(width: 240, height: CGFloat.infinity))
        ).size
        #expect(textNode.isLoaded)
        #expect(textNode.isInHierarchy)
        #expect(abs(textNode.frame.width - 240) <= 1)
        #expect(abs(textNode.frame.height - expected.height) <= 1)
        #expect(textNode.frame.height > 30)
    }

    @Test func layoutBuilderInitializerManagesSubnodesAndMeasures() {
        let leading = TextNode(text: "Leading", font: .systemFont(ofSize: 16))
        let trailing = TextNode(text: "Trailing", font: .systemFont(ofSize: 16))
        let hostingController = UIHostingController(
            rootView: VStack {
                KimeView(sizing: .fillWidth) {
                    Row(spacing: 12) {
                        leading
                        Space()
                        trailing
                    }
                    .padding(length: 16)
                }
                Spacer()
            }
            .frame(width: 300)
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        #expect(leading.isLoaded)
        #expect(trailing.isLoaded)
        #expect(leading.frame.minX == 16)
        #expect(abs(trailing.frame.maxX - (300 - 16)) <= 1)
    }

    @Test func dynamicSizeInvalidationResizesSwiftUILayout() async {
        let textNode = TextNode(text: "Short", font: .systemFont(ofSize: 17))
        let hostingController = UIHostingController(
            rootView: VStack(alignment: .leading, spacing: 0) {
                KimeView(textNode, sizing: .fillWidth)
                Spacer()
            }
            .frame(width: 200)
        )
        let window = host(hostingController)
        defer { tearDown(window) }
        window.layoutIfNeeded()

        let initialHeight = textNode.frame.height
        #expect(initialHeight > 0)

        let longText = String(repeating: "SwiftUI automatically updates when a hosted Kime node grows. ", count: 6)
        textNode.attributedText = AttributedText(
            string: longText,
            attributes: [.font: UIFont.systemFont(ofSize: 17)]
        )
        textNode.setNeedsLayout()

        let resized = await waitUntil(timeout: 2) {
            window.layoutIfNeeded()
            return textNode.frame.height > initialHeight + 40
        }
        #expect(resized)
    }

    @Test func backgroundThreadInvalidationNotifiesHostViewOnMainActor() async {
        let node = ResizableTestNode(preferredHeight: 40)
        let hostView = KimeHostView(node: node, sizing: .fillWidth)
        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        window.addSubview(hostView)
        window.makeKeyAndVisible()
        defer {
            hostView.removeFromSuperview()
            window.isHidden = true
        }

        let initialSize = hostView.measure(proposal: ProposedViewSize(width: 300, height: nil))
        #expect(initialSize == CGSize(width: 300, height: 40))
        let invalidationsBefore = hostView.intrinsicSizeInvalidationCount

        await Task.detached {
            node.setPreferredHeight(120)
            node.setNeedsLayout()
        }.value

        let invalidated = await waitUntil(timeout: 2) {
            hostView.intrinsicSizeInvalidationCount > invalidationsBefore
        }
        #expect(invalidated)

        let updatedSize = hostView.measure(proposal: ProposedViewSize(width: 300, height: nil))
        #expect(updatedSize == CGSize(width: 300, height: 120))
    }

    @Test func propagatesTraitsAndCustomTraitOverrides() {
        let node = Node()
        let hostView = KimeHostView(node: node, sizing: .fill)
        hostView.overrideDisplayTraits = { uiTraits in
            var traits = TraitCollection(uiTraitCollection: uiTraits)
            traits.userInterfaceStyle = .dark
            return traits
        }

        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 200))
        window.addSubview(hostView)
        hostView.frame = CGRect(x: 0, y: 0, width: 320, height: 200)
        window.makeKeyAndVisible()
        defer {
            hostView.removeFromSuperview()
            window.isHidden = true
        }
        window.layoutIfNeeded()

        #expect(node.traitCollection.userInterfaceStyle == .dark)
        #expect(node.traitCollection.containerSize == CGSize(width: 320, height: 200))
    }

    @Test func updatesRangeModeOnWindowEnterAndExit() {
        let rangeNode = RangeTrackingNode()
        let hostView = KimeHostView(node: rangeNode, sizing: .fill)

        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 320, height: 480))
        window.addSubview(hostView)
        window.makeKeyAndVisible()

        #expect(rangeNode.recordedRangeModes.last == .full)

        hostView.removeFromSuperview()
        #expect(rangeNode.recordedRangeModes.last == .lowMemory)

        window.isHidden = true
    }

    @Test func replacingNodeDetachesPreviousObserverAndView() {
        let first = ResizableTestNode(preferredHeight: 30)
        let second = ResizableTestNode(preferredHeight: 90)
        let hostView = KimeHostView(node: first, sizing: .fillWidth)

        #expect(first.layoutInvalidationObserver === hostView)
        #expect(first.view.superview === hostView)

        hostView.replace(node: second)

        #expect(first.layoutInvalidationObserver == nil)
        #expect(first.view.superview == nil)
        #expect(second.layoutInvalidationObserver === hostView)
        #expect(second.view.superview === hostView)

        let measured = hostView.measure(proposal: ProposedViewSize(width: 200, height: nil))
        #expect(measured == CGSize(width: 200, height: 90))
    }

    @Test func hidesPlaceholdersDisplaysSynchronouslyOnFirstLayout() {
        let tracker = DisplayTracker()
        let node = SyncDisplayTrackingNode(tracker: tracker)
        let hostView = KimeHostView(node: node, sizing: .fill)
        hostView.hidesPlaceholders = true

        let window = makeTestWindow(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        hostView.frame = window.bounds
        window.addSubview(hostView)
        window.makeKeyAndVisible()
        defer {
            hostView.removeFromSuperview()
            window.isHidden = true
        }
        window.layoutIfNeeded()

        #expect(tracker.didDraw)
    }
}

private final class ResizableTestNode: Node {
    private let heightStorage: Mutex<CGFloat>

    nonisolated init(preferredHeight: CGFloat) {
        heightStorage = Mutex(preferredHeight)
        super.init()
    }

    nonisolated func setPreferredHeight(_ newHeight: CGFloat) {
        heightStorage.withLock { $0 = newHeight }
    }

    nonisolated override func size(fitting: CGSize) -> CGSize {
        let width = fitting.width.isFinite ? fitting.width : 100
        return CGSize(width: width, height: heightStorage.withLock { $0 })
    }
}

private final class RangeTrackingNode: Node, RangeModeUpdating {
    var recordedRangeModes: [LayoutRangeMode] = []

    func update(rangeMode: LayoutRangeMode) {
        recordedRangeModes.append(rangeMode)
    }
}

private final class DisplayTracker: Sendable {
    private let flag = Atomic<Bool>(false)

    var didDraw: Bool {
        flag.load(ordering: .acquiring)
    }

    func markDrawn() {
        flag.store(true, ordering: .releasing)
    }
}

private final class SyncDisplayTrackingNode: Node {
    private let tracker: DisplayTracker

    nonisolated init(tracker: DisplayTracker) {
        self.tracker = tracker
        super.init()
    }

    nonisolated override class var displayFunction: DisplayFunction? {
        .draw { context in
            if let tracker = context.parameters as? DisplayTracker {
                tracker.markDrawn()
            }
        }
    }

    nonisolated override func drawParameters() -> (any Sendable)? {
        tracker
    }
}
