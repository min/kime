import KimeCore
import UIKit

/// Accessibility values kept on the node so layer-backed nodes can be exposed by their view-backed ancestor.
package struct AccessibilityState {
    package var isAccessibilityElement = false
    package var label: NSAttributedString?
    package var hint: NSAttributedString?
    package var value: NSAttributedString?
    package var traits: UIAccessibilityTraits = .none
    package var frame: CGRect = .zero
    package var language: String?
    package var elementsHidden = false
    package var viewIsModal = false
    package var shouldGroupChildren = false
    package var identifier: String?
    package var navigationStyle: UIAccessibilityNavigationStyle = .automatic
    package var customActions: [UIAccessibilityCustomAction]?
    package var activationPoint: CGPoint?
    package var path: UIBezierPath?
    package var respondsToUserInteraction = false
    /// Whether the label is computed dynamically from `defaultAccessibilityLabel`.
    package var labelIsDefault = false
    package init() {}
}

extension Node {
    // MARK: Plumbing

    nonisolated func accessibilityValue<Value>(
        _ key: BridgedKey<Value>,
        _ nodeValue: (AccessibilityState) -> Value
    ) -> Value {
        assertThreadAffinity()
        return withLock {
            if storage._layer == nil {
                return storage._pendingViewState[key]
            }
            return storage._view != nil ? bridgedValue(key) : nodeValue(storage._accessibility)
        }
    }

    nonisolated func accessibilityValue<Value>(
        _ key: BridgedKey<Value>,
        _ keyPath: KeyPath<AccessibilityState, Value>
    ) -> Value {
        accessibilityValue(key) { $0[keyPath: keyPath] }
    }

    nonisolated func setAccessibilityValue<Value>(
        _ value: Value,
        for key: BridgedKey<Value>,
        _ setNodeValue: (inout AccessibilityState) -> Void
    ) {
        assertThreadAffinity()
        withLock {
            setNodeValue(&storage._accessibility)
            setBridgedValue(value, for: key)
        }
    }

    nonisolated func setAccessibilityValue<Value>(
        _ value: Value,
        for key: BridgedKey<Value>,
        _ keyPath: WritableKeyPath<AccessibilityState, Value>
    ) {
        setAccessibilityValue(value, for: key) { $0[keyPath: keyPath] = value }
    }

    nonisolated func setAccessibilityStringPair(
        _ value: String?,
        plainKey: BridgedKey<String?>,
        attributedKey: BridgedKey<NSAttributedString?>,
        _ keyPath: WritableKeyPath<AccessibilityState, NSAttributedString?>
    ) {
        let attributed = value.map { NSAttributedString(string: $0) }
        withLock {
            setAccessibilityValue(value, for: plainKey) { $0[keyPath: keyPath] = attributed }
            setBridgedValue(attributed, for: attributedKey)
        }
    }

    nonisolated private func setAccessibilityAttributedPair(
        _ value: NSAttributedString?,
        attributedKey: BridgedKey<NSAttributedString?>,
        plainKey: BridgedKey<String?>,
        _ keyPath: WritableKeyPath<AccessibilityState, NSAttributedString?>
    ) {
        withLock {
            setAccessibilityValue(value, for: attributedKey) { $0[keyPath: keyPath] = value }
            setBridgedValue(value?.string, for: plainKey)
        }
    }

    /// Reads from the node's stored values after load (for properties `NodeView` forwards back to the node).
    nonisolated func viewForwardedAccessibilityValue<Value>(
        _ key: BridgedKey<Value>,
        _ nodeValue: (AccessibilityState) -> Value
    ) -> Value {
        assertThreadAffinity()
        return withLock {
            storage._layer == nil ? storage._pendingViewState[key] : nodeValue(storage._accessibility)
        }
    }

    nonisolated func viewForwardedAccessibilityValue<Value>(
        _ key: BridgedKey<Value>,
        _ keyPath: KeyPath<AccessibilityState, Value>
    ) -> Value {
        viewForwardedAccessibilityValue(key) { $0[keyPath: keyPath] }
    }

    nonisolated var baseAccessibilityLabel: String? {
        withLock {
            storage._accessibility.labelIsDefault
                ? defaultAccessibilityLabel
                : viewForwardedAccessibilityValue(.accessibilityLabel) { $0.label?.string }
        }
    }

    nonisolated func baseSetAccessibilityLabel(_ value: String?) {
        let attributed = value.map { NSAttributedString(string: $0) }
        withLock {
            let oldValue = storage._accessibility.labelIsDefault
                ? defaultAccessibilityLabel
                : storage._accessibility.label?.string
            setAccessibilityValue(value, for: .accessibilityLabel) {
                $0.label = attributed
                $0.labelIsDefault = false
            }
            setBridgedValue(attributed, for: .accessibilityAttributedLabel)
            // Rename an existing custom action if VoiceOver still holds a reference to it.
            let needsUpdateActionName = storage._layer != nil && oldValue != value
                && !storage._accessibility.traits.isDisjoint(with: .interactiveAccessibilityTraits)
            if needsUpdateActionName, let value, let action = storage._accessibilityCustomAction, MainThread.isCurrent {
                MainActor.assumeIsolated { action.name = value }
            }
        }
    }

    /// Restores the computed default label until the next explicit assignment.
    nonisolated package func useDefaultAccessibilityLabel() {
        withLock {
            let layer = storage._layer
            if layer != nil, let view = storage._view, !(view is NodeView) {
                baseSetAccessibilityLabel(defaultAccessibilityLabel)
                return
            }
            storage._accessibility.labelIsDefault = true
            storage._pendingViewState.unset(.accessibilityLabel)
            storage._pendingViewState.unset(.accessibilityAttributedLabel)
            guard layer != nil, storage._accessibilityCustomAction != nil,
                  !storage._accessibility.traits.isDisjoint(with: .interactiveAccessibilityTraits) else { return }
            if MainThread.isCurrent {
                renameAccessibilityCustomActionToLabel()
            } else {
                MainThread.perform { self.renameAccessibilityCustomActionToLabel() }
            }
        }
    }

    nonisolated private func renameAccessibilityCustomActionToLabel() {
        withLock {
            guard let action = storage._accessibilityCustomAction, let label = baseAccessibilityLabel else { return }
            MainActor.assumeIsolated {
                if action.name != label {
                    action.name = label
                }
            }
        }
    }
}

public extension Node {
    /// The attributed accessibility label. Setting it also updates the plain label.
    nonisolated var accessibilityAttributedLabel: NSAttributedString? {
        get {
            withLock {
                storage._accessibility.labelIsDefault
                    ? defaultAccessibilityLabel.map { NSAttributedString(string: $0) }
                    : accessibilityValue(.accessibilityAttributedLabel, \.label)
            }
        }
        set {
            withLock {
                setAccessibilityValue(newValue, for: .accessibilityAttributedLabel) {
                    $0.label = newValue
                    $0.labelIsDefault = false
                }
                setBridgedValue(newValue?.string, for: .accessibilityLabel)
            }
        }
    }

    nonisolated var accessibilityHint: String? {
        get { accessibilityValue(.accessibilityHint) { $0.hint?.string } }
        set {
            setAccessibilityStringPair(
                newValue,
                plainKey: .accessibilityHint,
                attributedKey: .accessibilityAttributedHint,
                \.hint
            )
        }
    }

    nonisolated var accessibilityAttributedHint: NSAttributedString? {
        get { accessibilityValue(.accessibilityAttributedHint, \.hint) }
        set {
            setAccessibilityAttributedPair(
                newValue,
                attributedKey: .accessibilityAttributedHint,
                plainKey: .accessibilityHint,
                \.hint
            )
        }
    }

    nonisolated var accessibilityAttributedValue: NSAttributedString? {
        get { accessibilityValue(.accessibilityAttributedValue, \.value) }
        set {
            setAccessibilityAttributedPair(
                newValue,
                attributedKey: .accessibilityAttributedValue,
                plainKey: .accessibilityValue,
                \.value
            )
        }
    }

    nonisolated var accessibilityFrame: CGRect {
        get { accessibilityValue(.accessibilityFrame, \.frame) }
        set { setAccessibilityValue(newValue, for: .accessibilityFrame, \.frame) }
    }

    nonisolated var accessibilityLanguage: String? {
        get { accessibilityValue(.accessibilityLanguage, \.language) }
        set { setAccessibilityValue(newValue, for: .accessibilityLanguage, \.language) }
    }

    nonisolated var accessibilityElementsHidden: Bool {
        get { accessibilityValue(.accessibilityElementsHidden, \.elementsHidden) }
        set { setAccessibilityValue(newValue, for: .accessibilityElementsHidden, \.elementsHidden) }
    }

    nonisolated var accessibilityViewIsModal: Bool {
        get { accessibilityValue(.accessibilityViewIsModal, \.viewIsModal) }
        set { setAccessibilityValue(newValue, for: .accessibilityViewIsModal, \.viewIsModal) }
    }

    nonisolated var shouldGroupAccessibilityChildren: Bool {
        get { accessibilityValue(.shouldGroupAccessibilityChildren, \.shouldGroupChildren) }
        set { setAccessibilityValue(newValue, for: .shouldGroupAccessibilityChildren, \.shouldGroupChildren) }
    }

    nonisolated var accessibilityIdentifier: String? {
        get { accessibilityValue(.accessibilityIdentifier, \.identifier) }
        set { setAccessibilityValue(newValue, for: .accessibilityIdentifier, \.identifier) }
    }

    nonisolated var accessibilityNavigationStyle: UIAccessibilityNavigationStyle {
        get { accessibilityValue(.accessibilityNavigationStyle, \.navigationStyle) }
        set { setAccessibilityValue(newValue, for: .accessibilityNavigationStyle, \.navigationStyle) }
    }

    nonisolated var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { accessibilityValue(.accessibilityCustomActions, \.customActions) }
        set { setAccessibilityValue(newValue, for: .accessibilityCustomActions, \.customActions) }
    }

    /// Default: the centre of `accessibilityFrame`.
    nonisolated var accessibilityActivationPoint: CGPoint {
        get {
            accessibilityValue(.accessibilityActivationPoint) { state in
                state.activationPoint ?? CGPoint(x: state.frame.midX, y: state.frame.midY)
            }
        }
        set { setAccessibilityValue(newValue, for: .accessibilityActivationPoint) { $0.activationPoint = newValue } }
    }

    nonisolated var accessibilityPath: UIBezierPath? {
        get { accessibilityValue(.accessibilityPath, \.path) }
        set { setAccessibilityValue(newValue, for: .accessibilityPath, \.path) }
    }

    /// Whether the node is an accessibility container that aggregates its subtree's labels. Default false.
    nonisolated var isAccessibilityContainer: Bool {
        get { withLock { storage._flags.isAccessibilityContainer } }
        set { withLock { storage._flags.isAccessibilityContainer = newValue } }
    }

    /// Whether the element responds to user interaction. Assigning on main also updates a loaded view.
    nonisolated var accessibilityRespondsToUserInteraction: Bool {
        get { withLock { storage._accessibility.respondsToUserInteraction } }
        set {
            withLock {
                storage._accessibility.respondsToUserInteraction = newValue
                if let view = storage._view, MainThread.isCurrent {
                    MainActor.assumeIsolated { view.accessibilityRespondsToUserInteraction = newValue }
                }
            }
        }
    }

    /// Clears cached accessibility elements on this view and its ancestors.
    @MainActor func invalidateAccessibilityElements() {
        assertMainThread()
        var layer = withLock { storage._layer }
        while let current = layer, !(current.delegate is UIView) {
            layer = current.superlayer
        }
        var view = layer?.delegate as? UIView
        while let current = view {
            (current as? NodeView)?.invalidateCachedAccessibilityElements()
            view = current.superview
        }
    }
}

/// An accessibility element standing in for a layer-backed node or a container's aggregated label.
@MainActor package final class AccessibilityElement: UIAccessibilityElement {
    /// The node described.
    package weak var node: Node?

    package init(container: Any, node: Node) {
        self.node = node
        super.init(accessibilityContainer: container)
    }

    /// Copies the node's accessibility values; the frame is computed from the node on each read.
    package static func make(container: UIView, node: Node, containerNode: Node) -> AccessibilityElement {
        let element = AccessibilityElement(container: container, node: node)
        element.accessibilityIdentifier = node.accessibilityIdentifier
        element.accessibilityLabel = node.accessibilityLabel
        element.accessibilityHint = node.accessibilityHint
        element.accessibilityValue = node.accessibilityValue
        element.accessibilityTraits = node.accessibilityTraits
        element.accessibilityElementsHidden = node.accessibilityElementsHidden
        if let label = node.accessibilityAttributedLabel {
            element.accessibilityAttributedLabel = label
        }
        if let hint = node.accessibilityAttributedHint {
            element.accessibilityAttributedHint = hint
        }
        if let value = node.accessibilityAttributedValue {
            element.accessibilityAttributedValue = value
        }
        return element
    }

    /// The node's bounds in its window.
    package override var accessibilityFrame: CGRect {
        get { node.map(AccessibilityCollection.accessibilityFrame(of:)) ?? super.accessibilityFrame }
        set { super.accessibilityFrame = newValue }
    }
}

/// A custom action performing `performAccessibilityCustomAction(_:)` on a node.
package final class AccessibilityCustomAction: UIAccessibilityCustomAction {
    package weak var node: Node?
    package weak var container: Node?

    /// An action named `name` that calls `node.performAccessibilityCustomAction(_:)`.
    @MainActor package convenience init(name: String, node: Node, container: Node?) {
        self.init(name: name) { [weak node] action in
            MainActor.assumeIsolated { node?.perform(accessibilityCustomAction: action) ?? false }
        }
        self.node = node
        self.container = container
    }

    /// The node's bounds in its window.
    package override var accessibilityFrame: CGRect {
        get {
            guard let node else { return super.accessibilityFrame }
            return MainActor.assumeIsolated { AccessibilityCollection.accessibilityFrame(of: node) }
        }
        set { super.accessibilityFrame = newValue }
    }
}

package extension UIAccessibilityTraits {
    /// Traits of nodes a container exposes as custom actions rather than aggregating their labels.
    static let interactiveAccessibilityTraits: UIAccessibilityTraits = [.link, .keyboardKey, .button]
}
