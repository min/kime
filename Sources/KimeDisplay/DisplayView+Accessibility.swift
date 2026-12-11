import KimeCore
import UIKit

/// Implemented by canvas-drawn nodes that supply custom VoiceOver elements without child nodes.
package protocol CustomAccessibilityElementsProvider: AnyObject {
    @MainActor func customAccessibilityElements(in container: UIView) -> [Any]?
}

extension NodeView {
    /// The accessibility elements exposed by the node, computed on each read.
    open override var accessibilityElements: [Any]? {
        get { node.map(\.accessibilityElements) ?? [] }
        set {}
    }

    /// Forwards accessibility-element status to the node; writes update both UIKit and the node.
    open override var isAccessibilityElement: Bool {
        get { node?.isAccessibilityElement ?? super.isAccessibilityElement }
        set {
            super.isAccessibilityElement = newValue
            if let node {
                node.withLock { node.storage._accessibility.isAccessibilityElement = newValue }
            }
        }
    }

    /// Forwards to the node's `accessibilityLabel`; writes are mirrored like `isAccessibilityElement`.
    open override var accessibilityLabel: String? {
        get { node.map(\.accessibilityLabel) ?? super.accessibilityLabel }
        set {
            super.accessibilityLabel = newValue
            mirrorAccessibilityLabel(newValue.map { NSAttributedString(string: $0) })
        }
    }

    /// The node's default label while it uses one, otherwise UIKit's value; writes are mirrored.
    open override var accessibilityAttributedLabel: NSAttributedString? {
        get {
            guard let node, node.withLock({ node.storage._accessibility.labelIsDefault }) else {
                return super.accessibilityAttributedLabel
            }
            return node.accessibilityAttributedLabel
        }
        set {
            super.accessibilityAttributedLabel = newValue
            mirrorAccessibilityLabel(newValue)
        }
    }

    private func mirrorAccessibilityLabel(_ label: NSAttributedString?) {
        guard let node else { return }
        node.withLock {
            node.storage._accessibility.label = label
            node.storage._accessibility.labelIsDefault = false
        }
    }

    /// Accessibility elements are computed on demand.
    package func invalidateCachedAccessibilityElements() {}

    /// Forwards to the node's `accessibilityActivate()`.
    open override func accessibilityActivate() -> Bool {
        node?.accessibilityActivate() ?? super.accessibilityActivate()
    }

    /// Forwards to the node's `accessibilityIncrement()`.
    open override func accessibilityIncrement() {
        if let node {
            node.accessibilityIncrement()
        } else {
            super.accessibilityIncrement()
        }
    }

    /// Forwards to the node's `accessibilityDecrement()`.
    open override func accessibilityDecrement() {
        if let node {
            node.accessibilityDecrement()
        } else {
            super.accessibilityDecrement()
        }
    }

    /// Forwards to the node's `accessibilityScroll(_:)`.
    open override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        node?.accessibilityScroll(direction: direction) ?? super.accessibilityScroll(direction)
    }

    /// Forwards to the node's `accessibilityPerformEscape()`.
    open override func accessibilityPerformEscape() -> Bool {
        node?.accessibilityPerformEscape() ?? super.accessibilityPerformEscape()
    }

    /// Forwards to the node's `accessibilityPerformMagicTap()`.
    open override func accessibilityPerformMagicTap() -> Bool {
        node?.accessibilityPerformMagicTap() ?? super.accessibilityPerformMagicTap()
    }
}

@MainActor package enum AccessibilityCollection {
    /// A comparator replacing the default top-to-bottom, left-to-right order used by `sortElements(_:)`.
    package static var userDefinedSortComparator: ((NSObject, NSObject) -> ComparisonResult)?

    /// The elements exposed for `node`'s subtree inside `view`.
    package static func collectElements(for node: Node, in view: UIView) -> [Any] {
        var elements: [Any] = []
        collectElements(for: node, view: view, into: &elements)
        return elements
    }

    private static func collectElements(for node: Node, view: UIView, into elements: inout [Any]) {
        guard !node.isLayerBacked, let window = view.window else { return }

        // Discover nested list views without importing KimeLists.
        let anySubnodeIsCollection = DisplayNodeExtras.findFirstNode(in: node) { candidate in
            candidate.withLock {
                candidate.storage._view is UICollectionView || candidate.storage._view is UITableView
            }
        } != nil

        if node.isAccessibilityContainer, !anySubnodeIsCollection {
            collectElements(forContainer: node, view: view, into: &elements)
            return
        }
        if node.rasterizesSubtree {
            collectUIAccessibilityElements(for: node, containerNode: node, container: view, into: &elements)
            return
        }
        if isHiddenFromAccessibility(node) {
            return
        }
        if let provider = node as? any CustomAccessibilityElementsProvider,
           let custom = provider.customAccessibilityElements(in: view) {
            elements.append(contentsOf: custom)
            return
        }

        // If a subnode is modal, only the last modal subnode's elements are collected (matching UIKit).
        let subnodes = node.subnodes
        let candidates = subnodes.last(where: { $0.accessibilityViewIsModal }).map { [$0] } ?? subnodes
        let isInScrollView = sequence(first: view, next: \.superview).contains { $0 is UIScrollView }

        for subnode in candidates {
            if isHiddenFromAccessibility(subnode) {
                continue
            }
            if !window.frame.intersects(node.convert(rect: subnode.frame, target: nil)), !isInScrollView {
                continue
            }
            if let provider = subnode as? any CustomAccessibilityElementsProvider,
               let custom = provider.customAccessibilityElements(in: view) {
                elements.append(contentsOf: custom)
            } else if subnode.isAccessibilityElement {
                if subnode.isLayerBacked {
                    elements.append(AccessibilityElement.make(container: view, node: subnode, containerNode: node))
                } else {
                    elements.append(subnode.view)
                }
            } else if subnode.isLayerBacked {
                collectUIAccessibilityElements(for: subnode, containerNode: node, container: view, into: &elements)
            } else if subnode.view.accessibilityElementCount() > 0 {
                elements.append(subnode.view)
            }
        }
    }

    private static func collectUIAccessibilityElements(
        for node: Node, containerNode: Node, container: UIView, into elements: inout [Any]
    ) {
        DisplayNodeExtras.performOnEveryNodeBreadthFirst(node) { current in
            if current !== containerNode,
               let provider = current as? any CustomAccessibilityElementsProvider,
               let custom = provider.customAccessibilityElements(in: container) {
                elements.append(contentsOf: custom)
            } else if current !== containerNode, current.isAccessibilityElement {
                elements.append(AccessibilityElement.make(
                    container: container,
                    node: current,
                    containerNode: containerNode
                ))
            }
        }
    }

    /// One element for `container` whose label aggregates its subtree and whose custom actions are its
    /// interactive descendants. Nested containers add their own element.
    private static func collectElements(forContainer container: Node, view: UIView, into elements: inout [Any]) {
        let containerElement = AccessibilityElement.make(container: view, node: container, containerNode: container)
        var labeledNodes: [Any] = []
        var actions: [Any] = []
        let shouldAggregateSubnodeLabels = (container.accessibilityLabel ?? "").isEmpty
            || !container.accessibilityTraits.isDisjoint(with: .interactiveAccessibilityTraits)

        var queue: [Node] = [container]
        var index = 0
        while index < queue.count {
            let node = queue[index]
            index += 1

            if node !== container, node.isAccessibilityContainer {
                collectElements(forContainer: node, view: node.isLayerBacked ? view : node.view, into: &elements)
                continue
            }
            if let label = node.accessibilityLabel, !label.isEmpty {
                if !node.accessibilityTraits.isDisjoint(with: .interactiveAccessibilityTraits) {
                    let action = AccessibilityCustomAction(name: label, node: node, container: container)
                    actions.append(action)
                    node.withLock { node.storage._accessibilityCustomAction = action }
                } else if node === container || shouldAggregateSubnodeLabels {
                    labeledNodes.append(AccessibilityElement.make(
                        container: view,
                        node: node,
                        containerNode: container
                    ))
                }
            }
            queue.append(contentsOf: node.subnodes)
        }

        sortElements(&labeledNodes)
        let attributedLabel = NSMutableAttributedString()
        for (offset, element) in labeledNodes.enumerated() {
            if offset != 0 {
                attributedLabel.append(NSAttributedString(string: ", "))
            }
            let element = element as? AccessibilityElement
            if let label = element?.accessibilityAttributedLabel {
                attributedLabel.append(label)
            } else if let label = element?.accessibilityLabel {
                attributedLabel.append(NSAttributedString(string: label))
            }
        }
        containerElement.accessibilityAttributedLabel = attributedLabel

        sortElements(&actions)
        containerElement.accessibilityCustomActions = actions.compactMap { $0 as? UIAccessibilityCustomAction }
        elements.append(containerElement)
    }

    private static func isHiddenFromAccessibility(_ node: Node) -> Bool {
        node.isHidden || node.alpha == 0 || node.accessibilityElementsHidden
    }

    /// The node's bounds in its window's coordinates.
    package static func accessibilityFrame(of node: Node) -> CGRect {
        node.convert(rect: node.bounds, target: nil)
    }

    /// Sorts by frame origin: top-to-bottom, then left-to-right (or with `userDefinedSortComparator`).
    package static func sortElements(_ elements: inout [Any]) {
        let comparator = userDefinedSortComparator ?? defaultComparator
        elements.sort { a, b in
            guard let a = a as? NSObject, let b = b as? NSObject else { return false }
            return comparator(a, b) == .orderedAscending
        }
    }

    private static func defaultComparator(_ a: NSObject, _ b: NSObject) -> ComparisonResult {
        let f1 = a.accessibilityFrame
        let f2 = b.accessibilityFrame
        for (lhs, rhs) in [
            (f1.origin.y, f2.origin.y),
            (f1.origin.x, f2.origin.x),
            (f1.size.height, f2.size.height),
            (f1.size.width, f2.size.width),
        ] where lhs != rhs {
            return lhs < rhs ? .orderedAscending : .orderedDescending
        }
        return .orderedSame
    }
}
