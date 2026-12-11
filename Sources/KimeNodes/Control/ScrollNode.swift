import KimeCore
import KimeDisplay
import KimeLayout
import Synchronization
import UIKit

/// A node backed by a `UIScrollView` that can size its content from its layout.
open class ScrollNode: Node {
    public struct Directions: OptionSet, Sendable, Hashable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) {
            self.rawValue = rawValue
        }

        public static let right = Directions(rawValue: 1 << 0)
        public static let left = Directions(rawValue: 1 << 1)
        public static let up = Directions(rawValue: 1 << 2)
        public static let down = Directions(rawValue: 1 << 3)
        public static let horizontal: Directions = [.left, .right]
        public static let vertical: Directions = [.up, .down]

        public var containsVerticalDirection: Bool {
            !intersection(.vertical).isEmpty
        }

        public var containsHorizontalDirection: Bool {
            !intersection(.horizontal).isEmpty
        }
    }

    struct State: Sendable {
        var scrollableDirections: Directions = []
        var managesContentSize = false
        var contentMeasuredSizeFromLayout: CGSize = .zero
    }

    nonisolated let scrollStorage = Mutex(State())

    nonisolated public override init() {
        super.init()
        set(viewProvider: { ScrollNodeView() })
    }

    @MainActor public var scrollView: UIScrollView {
        guard let scrollView = view as? UIScrollView else {
            preconditionFailure("ScrollNode's view must be a UIScrollView")
        }
        return scrollView
    }

    nonisolated public var managesContentSize: Bool {
        get { scrollStorage.withLock { $0.managesContentSize } }
        set {
            scrollStorage.withLock { state in
                state.managesContentSize = newValue
                if newValue, !state.scrollableDirections.containsVerticalDirection,
                   !state.scrollableDirections.containsHorizontalDirection {
                    state.scrollableDirections = .vertical
                }
            }
        }
    }

    nonisolated public var scrollableDirections: Directions {
        get { scrollStorage.withLock { $0.scrollableDirections } }
        set {
            let changed = scrollStorage.withLock { state in
                guard state.scrollableDirections != newValue else { return false }
                state.scrollableDirections = newValue
                return true
            }
            if changed {
                setNeedsLayout()
            }
        }
    }

    nonisolated open override func computeLayout(
        sizeRange: SizeRange,
        size: ElementSize,
        parentSize: CGSize
    ) -> ComputedLayout {
        let (directions, managesContentSize) = scrollStorage.withLock {
            ($0.scrollableDirections, $0.managesContentSize)
        }
        var contentSizeRange = sizeRange
        if directions.containsVerticalDirection {
            contentSizeRange.max.height = .greatestFiniteMagnitude
        }
        if directions.containsHorizontalDirection {
            contentSizeRange.max.width = .greatestFiniteMagnitude
        }

        var layout = super.computeLayout(
            sizeRange: contentSizeRange,
            size: size,
            parentSize: parentSize
        )
        guard managesContentSize else { return layout }

        let contentSize = layout.size
        scrollStorage.withLock { $0.contentMeasuredSizeFromLayout = contentSize }
        var selfSize = sizeRange.clamp(size: parentSize)
        if !selfSize.width.isValidForLayout {
            selfSize.width = contentSize.width
        }
        if !selfSize.height.isValidForLayout {
            selfSize.height = contentSize.height
        }

        if (directions.containsVerticalDirection && contentSize.height < selfSize.height)
            || (directions.containsHorizontalDirection && contentSize.width < selfSize.width) {
            layout = super.computeLayout(
                sizeRange: sizeRange,
                size: size,
                parentSize: parentSize
            )
        }
        return ComputedLayout(element: self, size: selfSize, sublayouts: layout.sublayouts)
    }

    @MainActor open override func layout() {
        super.layout()
        let (managesContentSize, recordedSize) = scrollStorage.withLock {
            ($0.managesContentSize, $0.contentMeasuredSizeFromLayout)
        }
        guard managesContentSize else { return }
        scrollView.contentSize = recordedSize.isValidForLayout ? recordedSize : measuredSize
    }
}

/// The scroll view backing a `ScrollNode`, driving hierarchy state from window membership.
public final class ScrollNodeView: UIScrollView {
    public override class var layerClass: AnyClass {
        NodeLayer.self
    }

    var scrollNode: ScrollNode? {
        NodeLookup.node(for: self) as? ScrollNode
    }

    public override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow != nil, let node = scrollNode, !node.isInHierarchy {
            node.enterHierarchy()
        }
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil, let node = scrollNode, node.isInHierarchy {
            node.exitHierarchy()
        }
    }

    public override var accessibilityElements: [Any]? {
        get { NodeLookup.node(for: self)?.accessibilityElements }
        set { super.accessibilityElements = newValue }
    }
}
