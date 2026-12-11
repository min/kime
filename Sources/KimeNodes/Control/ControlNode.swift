import KimeDisplay
import KimeLayout
import Synchronization
import UIKit

/// A closure invoked for control events (the typed alternative to target-action). Runs on main.
public typealias ControlActionHandler = @MainActor @Sendable (ControlNode, UIEvent?) -> Void

/// The base class for nodes that track touches and send actions.
/// User interaction stays disabled until a target or action is added.
open class ControlNode: Node {
    /// Kinds of events a control node can send. Identical to their `UIControl.Event` counterparts.
    public struct Event: OptionSet, Sendable, Hashable, CustomStringConvertible {
        public let rawValue: UInt
        public init(rawValue: UInt) {
            self.rawValue = rawValue
        }

        public static let touchDown = Event(rawValue: 1 << 0)
        public static let touchDownRepeat = Event(rawValue: 1 << 1)
        public static let touchDragInside = Event(rawValue: 1 << 2)
        public static let touchDragOutside = Event(rawValue: 1 << 3)
        public static let touchUpInside = Event(rawValue: 1 << 4)
        public static let touchUpOutside = Event(rawValue: 1 << 5)
        public static let touchCancel = Event(rawValue: 1 << 6)
        public static let valueChanged = Event(rawValue: 1 << 12)
        public static let primaryActionTriggered = Event(rawValue: 1 << 13)
        public static let allEvents = Event(rawValue: 0xFFFF_FFFF)

        public var singleEvents: [Event] {
            (0..<UInt.bitWidth).compactMap { bit in
                let event = Event(rawValue: 1 << UInt(bit))
                return contains(event) && event.rawValue <= 0xFFFF_FFFF ? event : nil
            }
        }

        public var description: String {
            "ControlNode.Event(0x\(String(rawValue, radix: 16)))"
        }

        var dispatchedEvents: [Event] {
            singleEvents.filter { $0.rawValue <= Event.primaryActionTriggered.rawValue }
        }
    }

    // MARK: - Stored state

    struct State: Sendable {
        var isEnabled = true
        var isHighlighted = false
        var isSelected = false
        var isTracking = false
        var isTouchInside = false
        var dispatchTable: [UInt: [ControlTargetAction]] = [:]
        var hasHadRegistrations = false
    }

    nonisolated let controlStorage = Mutex(State())
    var debugHighlightOverlay: ImageNode?

    #if os(tvOS)
        var pressTarget: ControlNodePressTarget?
    #endif

    /// Draws a translucent overlay over each control's tappable area (including `hitTestSlop`) when true.
    nonisolated public static var showsHitTestOverlay: Bool {
        get { hitTestDebugFlag.load(ordering: .relaxed) }
        set { hitTestDebugFlag.store(newValue, ordering: .relaxed) }
    }

    nonisolated private static let hitTestDebugFlag = Atomic<Bool>(false)

    // MARK: - Initialisation

    nonisolated public override init() {
        super.init()
        isUserInteractionEnabled = false
    }

    // MARK: - Control state

    nonisolated open var isEnabled: Bool {
        get { controlStorage.withLock { $0.isEnabled } }
        set { controlStorage.withLock { $0.isEnabled = newValue } }
    }

    nonisolated open var isHighlighted: Bool {
        get { controlStorage.withLock { $0.isHighlighted } }
        set { controlStorage.withLock { $0.isHighlighted = newValue } }
    }

    nonisolated open var isSelected: Bool {
        get { controlStorage.withLock { $0.isSelected } }
        set { controlStorage.withLock { $0.isSelected = newValue } }
    }

    nonisolated package var uiControlState: UIControl.State {
        var state: UIControl.State = .normal
        if !isEnabled {
            state.insert(.disabled)
        }
        if isHighlighted {
            state.insert(.highlighted)
        }
        if isSelected {
            state.insert(.selected)
        }
        return state
    }

    nonisolated public var isTracking: Bool {
        controlStorage.withLock { $0.isTracking }
    }

    nonisolated public var isTouchInside: Bool {
        controlStorage.withLock { $0.isTouchInside }
    }

    // MARK: - Target-action (selector based)

    nonisolated public func add(
        target: (any AnyObject & Sendable)?,
        action: Selector,
        events: ControlNode.Event
    ) {
        assert(!events.isEmpty, "events must not be empty")
        assert(!isLayerBacked, "ControlNode is layer backed, will never be able to call target in target:action: pair.")
        let entry = ControlTargetAction(kind: .targetAction(
            target: ControlTargetAction.WeakTarget(object: target),
            action: action,
            createdWithNoTarget: target == nil
        ))
        register(entry, for: events)
    }

    nonisolated public func actions(
        target: any AnyObject & Sendable,
        event: ControlNode.Event
    ) -> [Selector]? {
        assert(event.rawValue != 0 && event != .allEvents, "event must be a single event")
        return controlStorage.withLock { state -> [Selector]? in
            guard let entries = state.dispatchTable[event.rawValue] else { return nil }
            return entries.compactMap { entry -> Selector? in
                guard case .targetAction(let entryTarget, let action, _) = entry.kind,
                      entryTarget.object === target else { return nil }
                return action
            }
        }
    }

    nonisolated public func allTargets() -> (targets: [any AnyObject & Sendable], includesNilTarget: Bool) {
        controlStorage.withLock { state in
            var targets: [any AnyObject & Sendable] = []
            var seen = Set<ObjectIdentifier>()
            var includesNilTarget = false
            for entries in state.dispatchTable.values {
                for entry in entries {
                    guard case .targetAction(let target, _, let createdWithNoTarget) = entry.kind else { continue }
                    if let object = target.object {
                        if seen.insert(ObjectIdentifier(object)).inserted {
                            targets.append(object)
                        }
                    } else if createdWithNoTarget {
                        includesNilTarget = true
                    }
                }
            }
            return (targets, includesNilTarget)
        }
    }

    nonisolated public func remove(
        target: (any AnyObject & Sendable)?,
        action: Selector?,
        events: ControlNode.Event
    ) {
        assert(!events.isEmpty, "events must not be empty")
        controlStorage.withLock { state in
            for event in events.dispatchedEvents {
                guard var entries = state.dispatchTable[event.rawValue] else { continue }
                entries.removeAll { $0.isStale || $0.matches(target: target, action: action) }
                state.dispatchTable[event.rawValue] = entries.isEmpty ? nil : entries
            }
        }
    }

    // MARK: - Actions (closure based)

    @discardableResult nonisolated public func add(
        events: ControlNode.Event,
        action: @escaping ControlActionHandler
    ) -> ControlActionToken {
        assert(!events.isEmpty, "events must not be empty")
        let token = ControlActionToken.next()
        register(ControlTargetAction(kind: .handler(token: token, handler: action)), for: events)
        return token
    }

    nonisolated public func remove(token: ControlActionToken) {
        controlStorage.withLock { state in
            for (key, var entries) in state.dispatchTable {
                let count = entries.count
                entries.removeAll { $0.token == token }
                guard entries.count != count else { continue }
                state.dispatchTable[key] = entries.isEmpty ? nil : entries
            }
        }
    }

    nonisolated public func events(matching: ControlNode.Event) -> AsyncStream<ControlNode.Event> {
        assert(!matching.isEmpty, "matching must not be empty")
        let token = ControlActionToken.next()
        let (stream, continuation) = AsyncStream.makeStream(of: ControlNode.Event.self)
        register(ControlTargetAction(kind: .stream(token: token, continuation: continuation)), for: matching)
        continuation.onTermination = { [weak self] _ in self?.remove(token: token) }
        return stream
    }

    nonisolated private func register(_ entry: ControlTargetAction, for controlEvents: ControlNode.Event) {
        let isFirstRegistration = controlStorage.withLock { state in
            let isFirst = !state.hasHadRegistrations
            state.hasHadRegistrations = true
            for event in controlEvents.dispatchedEvents {
                var entries = state.dispatchTable[event.rawValue] ?? []
                entries.removeAll { $0.isStale || $0.isDuplicate(of: entry) }
                entries.append(entry)
                state.dispatchTable[event.rawValue] = entries
            }
            return isFirst
        }
        if isFirstRegistration, ControlNode.showsHitTestOverlay {
            Task { @MainActor in self.installDebugHighlightOverlay() }
        }
        isUserInteractionEnabled = true
    }

    // MARK: - Sending actions & tracking hooks

    @MainActor open func sendActions(events: ControlNode.Event, event: UIEvent?) {
        assert(!events.isEmpty, "events must not be empty")
        let pending: [(entry: ControlTargetAction, event: ControlNode.Event)] = controlStorage.withLock { state in
            events.dispatchedEvents.flatMap { controlEvent in
                (state.dispatchTable[controlEvent.rawValue] ?? []).map { ($0, controlEvent) }
            }
        }

        for (entry, controlEvent) in pending {
            switch entry.kind {
            case .targetAction(let weakTarget, let action, let createdWithNoTarget):
                var target: Any? = weakTarget.object
                if target == nil, createdWithNoTarget {
                    target = view.target(forAction: action, withSender: self)
                }
                guard let receiver = target as? NSObjectProtocol else { continue }
                _ = receiver.perform(action, with: self, with: event)
            case .handler(_, let handler):
                handler(self, event)
            case .stream(_, let continuation):
                continuation.yield(controlEvent)
            }
        }
    }

    @MainActor open func beginTracking(touch: UITouch, event: UIEvent?) -> Bool {
        true
    }

    @MainActor open func continueTracking(touch: UITouch, event: UIEvent?) -> Bool {
        true
    }

    @MainActor open func cancelTracking(event: UIEvent?) {}
    @MainActor open func endTracking(touch: UITouch?, event: UIEvent?) {}

    // MARK: - Overrides

    @MainActor open override func didLoad() {
        super.didLoad()
        #if os(tvOS)
            isUserInteractionEnabled = true
            let pressTarget = ControlNodePressTarget(node: self)
            self.pressTarget = pressTarget
            let recognizer = UITapGestureRecognizer(
                target: pressTarget,
                action: #selector(ControlNodePressTarget.pressDown)
            )
            recognizer.allowedPressTypes = [NSNumber(value: UIPress.PressType.select.rawValue)]
            view.addGestureRecognizer(recognizer)
        #endif
    }

    @MainActor open override func layout() {
        super.layout()
        if ControlNode.showsHitTestOverlay {
            layoutDebugHighlightOverlay()
        }
    }

    nonisolated open override var isUserInteractionEnabled: Bool {
        get { super.isUserInteractionEnabled }
        set {
            super.isUserInteractionEnabled = newValue
            isAccessibilityElement = newValue
        }
    }

    nonisolated open override var supportsLayerBacking: Bool {
        super.supportsLayerBacking && !isUserInteractionEnabled
    }

    @MainActor open override func didExitHierarchy() {
        super.didExitHierarchy()
        if isTracking {
            cancelTrackingInternal(with: nil)
        }
    }

    @MainActor open override func touchesBegan(touches: Set<UITouch>, event: UIEvent?) {
        guard isEnabled, let touch = touches.first, beginTracking(touch: touch, event: event) else { return }
        if touches.count > 1 || isTracking {
            cancelTrackingInternal(with: event)
            return
        }
        controlStorage.withLock {
            $0.isTracking = true
            $0.isTouchInside = true
        }
        isHighlighted = true
        sendActions(events: touch.tapCount == 1 ? .touchDown : .touchDownRepeat, event: event)
    }

    @MainActor open override func touchesMoved(touches: Set<UITouch>, event: UIEvent?) {
        guard isEnabled, let touch = touches.first else { return }
        assert(touches.count == 1, "Expected one moving touch")
        guard isTracking, continueTracking(touch: touch, event: event) else {
            controlStorage.withLock { $0.isTracking = false }
            return
        }

        let location = touch.location(in: view)
        let dragIsInsideBounds = pointInside(point: location, event: nil)
        let dragIsInsideExpandedBounds = expandedBounds().contains(location)
        controlStorage.withLock { $0.isTouchInside = dragIsInsideExpandedBounds }
        isHighlighted = dragIsInsideExpandedBounds
        sendActions(events: dragIsInsideBounds ? .touchDragInside : .touchDragOutside, event: event)
    }

    @MainActor open override func touchesEnded(touches: Set<UITouch>, event: UIEvent?) {
        guard isEnabled, isTracking, let touch = touches.first else { return }
        assert(touches.count == 1, "Expected one ending touch")
        let location = touch.location(in: view)
        controlStorage.withLock {
            $0.isTracking = false
            $0.isTouchInside = false
        }
        isHighlighted = false
        endTracking(touch: touch, event: event)
        sendActions(events: expandedBounds().contains(location) ? .touchUpInside : .touchUpOutside, event: event)
    }

    @MainActor open override func touchesCancelled(touches: Set<UITouch>, event: UIEvent?) {
        guard isEnabled else { return }
        cancelTrackingInternal(with: event)
    }

    @MainActor open override func hitTest(point: CGPoint, event: UIEvent?) -> UIView? {
        guard isEnabled else { return nil }
        return super.hitTest(point: point, event: event)
    }

    @MainActor open override func gestureRecognizerShouldBegin(gestureRecognizer: UIGestureRecognizer) -> Bool {
        if isEnabled, let tap = gestureRecognizer as? UITapGestureRecognizer, tap.view !== view {
            return tap.numberOfTapsRequired != 1
        }
        return true
    }

    // MARK: - Internal

    @MainActor func expandedBounds() -> CGRect {
        let inset: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? -25 : -70
        return view.bounds.inset(by: hitTestSlop).insetBy(dx: inset, dy: inset)
    }

    @MainActor func cancelTrackingInternal(with event: UIEvent?) {
        controlStorage.withLock {
            $0.isTracking = false
            $0.isTouchInside = false
        }
        isHighlighted = false
        sendActions(events: .touchCancel, event: event)
        cancelTracking(event: event)
    }

    // MARK: - Hit-test debug overlay

    @MainActor func installDebugHighlightOverlay() {
        guard debugHighlightOverlay == nil else { return }
        clipsToBounds = false
        let overlay = ImageNode()
        overlay.zPosition = 1000
        overlay.isLayerBacked = true
        debugHighlightOverlay = overlay
        add(subnode: overlay)
    }

    @MainActor private func layoutDebugHighlightOverlay() {
        guard let overlay = debugHighlightOverlay else { return }

        var intersectRect = bounds.inset(by: hitTestSlop)
        var clippedEdges: UIRectEdge = []
        var clipsToBoundsClippedEdges: UIRectEdge = []
        let layer = layer
        var intersectLayer = layer
        var intersectSuperlayer = layer.superlayer

        while let superlayer = intersectSuperlayer, !(superlayer.delegate is UIScrollView) {
            var parentHitRect = superlayer.bounds
            var parentClipsToBounds = false
            if let parentNode = NodeLookup.node(for: superlayer), parentNode.hitTestSlop != .zero {
                parentClipsToBounds = parentNode.clipsToBounds
                if !parentClipsToBounds {
                    parentHitRect = parentHitRect.inset(by: parentNode.hitTestSlop)
                }
            }

            let rectInParent = superlayer.convert(intersectRect, from: intersectLayer)
            intersectRect = parentHitRect.intersection(rectInParent)
            if parentHitRect.size != rectInParent.size {
                let edges = Self.clippedEdges(of: rectInParent, in: parentHitRect)
                clippedEdges.formUnion(edges)
                if parentClipsToBounds {
                    clipsToBoundsClippedEdges.formUnion(edges)
                }
            }
            intersectLayer = superlayer
            intersectSuperlayer = superlayer.superlayer
        }

        let fillColor = UIColor.green.withAlphaComponent(0.4)
        if clippedEdges.isEmpty {
            overlay.backgroundColor = fillColor
        } else {
            let borderWidth: CGFloat = 2
            let borderColor = UIColor.orange.withAlphaComponent(0.8)
            let clipsBorderColor = UIColor(red: 30 / 255, green: 90 / 255, blue: 50 / 255, alpha: 0.7)
            let imageRect = CGRect(x: 0, y: 0, width: 2 * borderWidth + 1, height: 2 * borderWidth + 1)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let image = UIGraphicsImageRenderer(size: imageRect.size, format: format).image { context in
                fillColor.setFill()
                context.fill(imageRect)
                Self.drawClippedEdges(clippedEdges, color: clipsBorderColor, width: borderWidth, in: imageRect, context)
                Self.drawClippedEdges(
                    clipsToBoundsClippedEdges,
                    color: borderColor,
                    width: borderWidth,
                    in: imageRect,
                    context
                )
            }
            let insets = UIEdgeInsets(top: borderWidth, left: borderWidth, bottom: borderWidth, right: borderWidth)
            overlay.image = image.resizableImage(withCapInsets: insets, resizingMode: .stretch)
            overlay.backgroundColor = nil
        }
        overlay.frame = intersectLayer.convert(intersectRect, to: layer)
    }

    private static func clippedEdges(of childRect: CGRect, in parentRect: CGRect) -> UIRectEdge {
        var edges: UIRectEdge = []
        if childRect.minY < parentRect.minY {
            edges.insert(.top)
        }
        if childRect.minX < parentRect.minX {
            edges.insert(.left)
        }
        if childRect.maxY > parentRect.maxY {
            edges.insert(.bottom)
        }
        if childRect.maxX > parentRect.maxX {
            edges.insert(.right)
        }
        return edges
    }

    private static func drawClippedEdges(
        _ edges: UIRectEdge,
        color: UIColor,
        width: CGFloat,
        in rect: CGRect,
        _ context: UIGraphicsImageRendererContext
    ) {
        color.setFill()
        if edges.contains(.top) {
            context.fill(CGRect(x: 0, y: 0, width: rect.width, height: width))
        }
        if edges.contains(.left) {
            context.fill(CGRect(x: 0, y: 0, width: width, height: rect.height))
        }
        if edges
            .contains(.bottom) {
            context.fill(CGRect(x: 0, y: rect.height - width, width: rect.width, height: width))
        }
        if edges
            .contains(.right) {
            context.fill(CGRect(x: rect.width - width, y: 0, width: width, height: rect.height))
        }
    }

    #if os(tvOS)
        @MainActor func pressDown() {
            UIView.animate(withDuration: 0.1, delay: 0, options: .curveLinear) {
                self.setPressedState()
            } completion: { finished in
                guard finished else { return }
                UIView.animate(withDuration: 0.1, delay: 0, options: .curveLinear) {
                    self.setFocusedState()
                }
            }
        }

        @MainActor open func setDefaultFocusAppearance() {
            applyFocusShadow(offset: .zero, radius: 0, opacity: 0, transform: .identity)
        }

        @MainActor func setFocusedState() {
            applyFocusShadow(
                offset: CGSize(width: 2, height: 10),
                radius: 12,
                opacity: 0.45,
                transform: CGAffineTransform(scaleX: 1.1, y: 1.1)
            )
        }

        @MainActor func setPressedState() {
            applyFocusShadow(offset: CGSize(width: 2, height: 2), radius: 12, opacity: 0.45, transform: .identity)
        }

        @MainActor private func applyFocusShadow(
            offset: CGSize,
            radius: CGFloat,
            opacity: Float,
            transform: CGAffineTransform
        ) {
            let layer = layer
            layer.shadowOffset = offset
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowRadius = radius
            layer.shadowOpacity = opacity
            layer.shadowPath = UIBezierPath(rect: layer.bounds).cgPath
            view.transform = transform
        }
    #endif
}

#if os(tvOS)
    @MainActor final class ControlNodePressTarget: NSObject {
        weak var node: ControlNode?
        init(node: ControlNode) {
            self.node = node
        }

        @objc func pressDown() {
            node?.pressDown()
        }
    }
#endif
