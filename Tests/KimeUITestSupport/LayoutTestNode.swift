import Foundation
import KimeDisplay
import KimeLayout
import Synchronization
import UIKit

// Upstream: Tests/ASLayoutTestNode.h / .mm. The OCMock strict mock is replaced by an explicit
// call log the tests inspect.

/// A node with a settable leaf size that records the layout hooks it receives (upstream `ASLayoutTestNode`).
public final class LayoutTestNode: Node {
    /// A layout hook call.
    public enum Call: Sendable, Equatable {
        case calculateLayoutThatFits(SizeRange)
        case calculatedLayoutDidChange
        case animateLayoutTransition
        case didCompleteLayoutTransition
    }

    nonisolated private let state = Mutex<CGSize>(.zero)

    /// Every recorded call, in order.
    nonisolated public let calls = CallRecorder<Call>()

    public override init() {
        super.init()
    }

    /// The size returned from `calculateLayoutThatFits` when there is no layout spec block; zero
    /// means "use super". Changing it calls `setNeedsLayout()`.
    nonisolated public var testSize: CGSize {
        get { state.withLock { $0 } }
        set {
            let changed = state.withLock { old -> Bool in
                defer { old = newValue }
                return old != newValue
            }
            if changed {
                setNeedsLayout()
            }
        }
    }

    /// Number of recorded `calculateLayoutThatFits` calls.
    nonisolated public var calculateLayoutCount: Int {
        calls.values.count(where: {
            if case .calculateLayoutThatFits = $0 {
                true
            } else {
                false
            }
        })
    }

    public override func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        calls.append(.calculateLayoutThatFits(sizeRange))
        let size = testSize
        if layoutProvider != nil || size == .zero {
            return super.computeLayout(sizeRange: sizeRange)
        }
        return ComputedLayout(element: self, size: sizeRange.clamp(size: size))
    }

    public override func measuredLayoutDidChange() {
        calls.append(.calculatedLayoutDidChange)
        super.measuredLayoutDidChange()
    }

    public override func animateLayoutTransition(context: any ContextTransitioning) {
        calls.append(.animateLayoutTransition)
        super.animateLayoutTransition(context: context)
    }

    public override func didCompleteLayoutTransition(context: any ContextTransitioning) {
        calls.append(.didCompleteLayoutTransition)
        super.didCompleteLayoutTransition(context: context)
    }

    /// A layout built from the current frames of this node and its subtree; the root is
    /// unpositioned so it compares equal to `calculatedLayout` (upstream `currentLayoutBasedOnFrames`).
    @MainActor public func currentLayoutBasedOnFrames() -> ComputedLayout {
        currentLayoutBasedOnFrames(isRoot: true)
    }

    @MainActor private func currentLayoutBasedOnFrames(isRoot: Bool) -> ComputedLayout {
        let sublayouts = subnodes.compactMap { ($0 as? LayoutTestNode)?.currentLayoutBasedOnFrames(isRoot: false) }
        return ComputedLayout(
            element: self,
            size: frame.size,
            position: isRoot ? nil : frame.origin,
            sublayouts: sublayouts
        )
    }
}
