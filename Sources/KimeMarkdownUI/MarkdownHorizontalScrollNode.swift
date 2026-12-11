import KimeCore
import KimeDisplay
import KimeLayout
import KimeNodes
import Synchronization
import UIKit

/// Horizontally scrolls `content` only when wider than the available width.
final class MarkdownHorizontalScrollNode: Node, MarkdownBackedNode {
    private struct State {
        var insets: UIEdgeInsets = .zero
        var size: CGSize = .zero
        var scroller: MarkdownScrollerNode?
        var scrolls = false
        var isRightToLeft = false
    }

    nonisolated static let contentRange = SizeRange(
        uncheckedMin: .zero,
        max: CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
    )

    nonisolated let content: Node
    nonisolated private let state = Mutex(State())

    nonisolated init(content: Node) {
        self.content = content
        super.init()
        managesSubnodes = true
        clipsToBounds = true
    }

    nonisolated var needsOwnView: Bool {
        true
    }

    nonisolated var backedChildren: [Node] {
        [content]
    }

    nonisolated var contentInsets: UIEdgeInsets {
        get { state.withLock { $0.insets } }
        set { state.withLock { $0.insets = newValue } }
    }

    nonisolated var contentSize: CGSize {
        state.withLock { $0.size }
    }

    nonisolated var scrollableDirections: ScrollNode.Directions {
        .horizontal
    }

    nonisolated var scrolls: Bool {
        state.withLock { $0.scrolls }
    }

    nonisolated var scroller: MarkdownScrollerNode? {
        state.withLock { $0.scroller }
    }

    @MainActor var scrollView: UIScrollView {
        makeScroller().scrollView
    }

    nonisolated func setLayoutDirection(rightToLeft: Bool) {
        let scroller = state.withLock { state -> MarkdownScrollerNode? in
            state.isRightToLeft = rightToLeft
            return state.scroller
        }
        updateLayoutDirection(rightToLeft: rightToLeft)
        scroller?.updateLayoutDirection(rightToLeft: rightToLeft)
    }

    nonisolated static func measureContent(
        _ content: Node,
        insets: UIEdgeInsets,
        sizeRange: SizeRange
    ) -> (contentLayout: ComputedLayout, fullSize: CGSize, layoutSize: CGSize) {
        let contentLayout = content.measure(sizeRange: contentRange)
        let fullSize = CGSize(
            width: contentLayout.size.width + insets.left + insets.right,
            height: contentLayout.size.height + insets.top + insets.bottom
        )
        let layoutSize = CGSize(
            width: min(max(fullSize.width, sizeRange.min.width), sizeRange.max.width),
            height: min(max(fullSize.height, sizeRange.min.height), sizeRange.max.height)
        )
        return (contentLayout, fullSize, layoutSize)
    }

    nonisolated override func computeLayout(
        sizeRange: SizeRange,
        size: ElementSize,
        parentSize: CGSize
    ) -> ComputedLayout {
        let (insets, isRightToLeft) = state.withLock { ($0.insets, $0.isRightToLeft) }
        var (contentLayout, fullSize, layoutSize) = Self.measureContent(content, insets: insets, sizeRange: sizeRange)
        let scrolls = fullSize.width > layoutSize.width
        state.withLock { $0.size = fullSize; $0.scrolls = scrolls }
        guard scrolls else {
            let x = isRightToLeft && fullSize.width < layoutSize.width
                ? layoutSize.width - fullSize.width + insets.left : insets.left
            contentLayout.position = CGPoint(x: x, y: insets.top)
            return ComputedLayout(element: self, size: layoutSize, sublayouts: [contentLayout])
        }
        let scroller = makeScroller()
        scroller.updateLayoutDirection(rightToLeft: isRightToLeft)
        scroller.contentInsets = insets
        scroller.invalidateLayout()
        var scrollerLayout = scroller.measure(sizeRange: SizeRange(uncheckedMin: layoutSize, max: layoutSize))
        scrollerLayout.position = .zero
        return ComputedLayout(element: self, size: layoutSize, sublayouts: [scrollerLayout])
    }

    @MainActor override func pendingLayoutTransitionDidComplete() {
        super.pendingLayoutTransitionDidComplete()
        let (isScrolling, scroller) = state.withLock { ($0.scrolls, $0.scroller) }
        guard isScrolling, let scroller, content.supernode !== scroller else { return }
        scroller.add(subnode: content)
    }

    nonisolated private func makeScroller() -> MarkdownScrollerNode {
        state.withLock { state in
            if let scroller = state.scroller {
                return scroller
            }
            let scroller = MarkdownScrollerNode(content: content)
            state.scroller = scroller
            return scroller
        }
    }
}

/// Backing `ScrollNode` with a small pre-warmed spare `ScrollNodeView` pool to avoid main-thread init spikes.
final class MarkdownScrollerNode: ScrollNode {
    private struct ContentState {
        var insets: UIEdgeInsets = .zero
        var size: CGSize = .zero
    }

    @MainActor private static let maxSpareCount = 6
    nonisolated private static let spareCount = Atomic<Int>(0)
    @MainActor private static var spareScrollViews: [ScrollNodeView] = []
    @MainActor private static var warmScheduled = false
    @MainActor private static var registeredMemoryWarning = false

    @MainActor static func scheduleWarmIfNeeded() {
        guard spareScrollViews.count < maxSpareCount, !warmScheduled else { return }
        if !registeredMemoryWarning {
            registeredMemoryWarning = true
            NotificationCenter.default.addObserver(
                forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
            ) { _ in
                MainActor.assumeIsolated {
                    spareScrollViews.removeAll()
                    spareCount.store(0, ordering: .relaxed)
                }
            }
        }
        warmScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(8)) {
            MainActor.assumeIsolated {
                warmScheduled = false
                if spareScrollViews.count < maxSpareCount {
                    spareScrollViews.append(ScrollNodeView())
                    spareCount.store(spareScrollViews.count, ordering: .relaxed)
                    if spareScrollViews.count < maxSpareCount {
                        scheduleWarmIfNeeded()
                    }
                }
            }
        }
    }

    @MainActor private static func dequeueScrollView() -> ScrollNodeView {
        defer { scheduleWarmIfNeeded() }
        if let spare = spareScrollViews.popLast() {
            spareCount.store(spareScrollViews.count, ordering: .relaxed)
            return spare
        }
        return ScrollNodeView()
    }

    nonisolated let content: Node
    nonisolated private let contentState = Mutex(ContentState())
    @MainActor private var scrollObserver: MarkdownScrollObserver?

    nonisolated init(content: Node) {
        self.content = content
        super.init()
        set(viewProvider: { Self.dequeueScrollView() })
        scrollableDirections = .horizontal
        if Self.spareCount.load(ordering: .relaxed) < 6 {
            MainThread.perform { Self.scheduleWarmIfNeeded() }
        }
    }

    nonisolated var contentInsets: UIEdgeInsets {
        get { contentState.withLock { $0.insets } }
        set { contentState.withLock { $0.insets = newValue } }
    }

    nonisolated var contentSize: CGSize {
        contentState.withLock { $0.size }
    }

    nonisolated override func computeLayout(
        sizeRange: SizeRange,
        size: ElementSize,
        parentSize: CGSize
    ) -> ComputedLayout {
        let insets = contentInsets
        var (contentLayout, fullSize, layoutSize) = MarkdownHorizontalScrollNode.measureContent(
            content, insets: insets, sizeRange: sizeRange
        )
        contentState.withLock { $0.size = fullSize }
        contentLayout.position = CGPoint(x: insets.left, y: insets.top)
        return ComputedLayout(element: self, size: layoutSize, sublayouts: [contentLayout])
    }

    @MainActor override func didLoad() {
        super.didLoad()
        let scrollView = scrollView
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceVertical = false
        scrollView.alwaysBounceHorizontal = false
        #if !os(tvOS)
            scrollView.scrollsToTop = false
        #endif
        scrollView.clipsToBounds = true
        let observer = MarkdownScrollObserver()
        scrollObserver = observer
        scrollView.delegate = observer
    }

    @MainActor override func layout() {
        super.layout()
        let size = contentSize
        if scrollView.contentSize != size {
            scrollView.contentSize = size
        }
    }
}

@MainActor final class MarkdownScrollObserver: NSObject, UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        var ancestor = scrollView.superview
        while let view = ancestor {
            if let host = view.node as? any MarkdownSelectionHost {
                if host.selectionController.isActive {
                    host.selectionController.geometryDidChange()
                }
                return
            }
            ancestor = view.superview
        }
    }
}
