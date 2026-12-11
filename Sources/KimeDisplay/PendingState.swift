import KimeCore
import Synchronization
import UIKit

/// UIView/CALayer property values recorded before load or changed off the main thread after load.
/// Guarded by the node's lock.
package struct PendingState {
    /// Every bridged property. Declaration order is the application order (anchor point before position,
    /// bounds before position, frame last).
    package enum Property: Int, CaseIterable, Sendable {
        // Layer properties
        case anchorPoint, zPosition, transform, sublayerTransform
        case contents, contentsGravity, contentsRect, contentsCenter, contentsScale, rasterizationScale
        case clipsToBounds, backgroundColor, tintColor, isOpaque, isHidden, alpha
        case cornerRadius, maskedCorners, contentMode
        case shadowColor, shadowOpacity, shadowOffset, shadowRadius, borderWidth, borderColor
        case needsDisplayOnBoundsChange, allowsGroupOpacity, allowsEdgeAntialiasing, edgeAntialiasingMask
        case actions
        // View-only properties
        case autoresizesSubviews, autoresizingMask, isUserInteractionEnabled, isExclusiveTouch
        case semanticContentAttribute, layoutMargins, preservesSuperviewLayoutMargins, insetsLayoutMarginsFromSafeArea
        case isAsyncTransactionContainer
        // Accessibility (view only; layer-backed nodes keep them on the node)
        case isAccessibilityElement, accessibilityLabel, accessibilityAttributedLabel
        case accessibilityHint, accessibilityAttributedHint, accessibilityValue, accessibilityAttributedValue
        case accessibilityTraits, accessibilityFrame, accessibilityLanguage, accessibilityElementsHidden
        case accessibilityViewIsModal, shouldGroupAccessibilityChildren, accessibilityIdentifier
        case accessibilityNavigationStyle, accessibilityCustomActions, accessibilityActivationPoint, accessibilityPath
        /// Geometry, applied last
        case bounds, position, frame

        /// Where the property lives.
        package var target: BridgedPropertyTarget {
            switch self {
            case .clipsToBounds, .isHidden, .alpha, .bounds, .backgroundColor, .isOpaque, .isAsyncTransactionContainer:
                .viewOrLayer
            case .autoresizesSubviews, .autoresizingMask, .isUserInteractionEnabled, .isExclusiveTouch, .tintColor,
                 .semanticContentAttribute, .layoutMargins, .preservesSuperviewLayoutMargins,
                 .insetsLayoutMarginsFromSafeArea, .isAccessibilityElement, .accessibilityLabel,
                 .accessibilityAttributedLabel, .accessibilityHint, .accessibilityAttributedHint,
                 .accessibilityValue, .accessibilityAttributedValue, .accessibilityTraits, .accessibilityFrame,
                 .accessibilityLanguage, .accessibilityElementsHidden, .accessibilityViewIsModal,
                 .shouldGroupAccessibilityChildren, .accessibilityIdentifier, .accessibilityNavigationStyle,
                 .accessibilityCustomActions, .accessibilityActivationPoint, .accessibilityPath:
                .viewOnly
            case .frame:
                .special
            default:
                .layer
            }
        }
    }

    /// Rarely set properties stored out-of-line (copy-on-write) to keep inline `PendingState` small.
    private struct RareValues {
        var anchorPoint = CGPoint.zero
        var alpha: CGFloat = 0
        var cornerRadius: CGFloat = 0
        var contentsGravity: CALayerContentsGravity = .resize
        var zPosition: CGFloat = 0
        var transform = CATransform3DIdentity
        var sublayerTransform = CATransform3DIdentity
        var contents: Any?
        var contentsRect = CGRect.zero
        var contentsCenter = CGRect.zero
        var rasterizationScale: CGFloat = 0
        var tintColor: UIColor?
        var maskedCorners: CACornerMask = []
        var shadowColor: CGColor?
        var shadowOpacity: CGFloat = 0
        var shadowOffset = CGSize.zero
        var shadowRadius: CGFloat = 0
        var borderWidth: CGFloat = 0
        var borderColor: CGColor?
        var edgeAntialiasingMask: CAEdgeAntialiasingMask = []
        var actions: [String: any CAAction]?
        var autoresizingMask: UIView.AutoresizingMask = []
        var semanticContentAttribute: UISemanticContentAttribute = .unspecified
        var layoutMargins = UIEdgeInsets.zero
        var accessibilityLabel: String?
        var accessibilityAttributedLabel: NSAttributedString?
        var accessibilityHint: String?
        var accessibilityAttributedHint: NSAttributedString?
        var accessibilityValue: String?
        var accessibilityAttributedValue: NSAttributedString?
        var accessibilityTraits: UIAccessibilityTraits = .none
        var accessibilityFrame = CGRect.zero
        var accessibilityLanguage: String?
        var accessibilityIdentifier: String?
        var accessibilityNavigationStyle: UIAccessibilityNavigationStyle = .automatic
        var accessibilityCustomActions: [UIAccessibilityCustomAction]?
        var accessibilityActivationPoint = CGPoint.zero
        var accessibilityPath: UIBezierPath?
    }

    private final class RareBox {
        var values: RareValues
        init(_ values: RareValues) {
            self.values = values
        }
    }

    private var setMask: UInt64 = 0
    private var boolValues: UInt64 = 0
    private var boundsValue: CGRect = .zero
    private var positionValue: CGPoint = .zero
    private var frameValue: CGRect = .zero
    private var contentsScaleValue: CGFloat = 0
    private var backgroundColorValue: UIColor?
    private var rareBox: RareBox?
    private var contentModeRawValue: UInt8 = 0

    private static let geometryMask: UInt64 = bit(.bounds) | bit(.position) | bit(.frame)

    package var needsDisplay = false
    package var needsLayout = false
    package var needsLayoutIfNeeded = false

    package init() {}

    @inline(__always) private static func bit(_ property: Property) -> UInt64 {
        1 << UInt64(property.rawValue)
    }

    private var rare: RareBox {
        guard let rareBox else { preconditionFailure("a rare property is read but none is set") }
        return rareBox
    }

    @inline(__always) private mutating func mutateRare(_ body: (inout RareValues) -> Void) {
        if rareBox == nil {
            let box = RareBox(RareValues())
            body(&box.values)
            rareBox = box
            return
        }
        if !isKnownUniquelyReferenced(&rareBox), let existing = rareBox {
            rareBox = RareBox(existing.values)
        }
        if let box = rareBox {
            body(&box.values)
        }
    }

    /// The recorded value for `key`, or its default.
    package subscript<Value>(key: BridgedKey<Value>) -> Value {
        get {
            let property = key.property
            if setMask & Self.bit(property) != 0, let value = storedValue(property, as: Value.self) {
                return value
            }
            switch property {
            case .allowsGroupOpacity:
                return (KimeDisplayFramework.defaultAllowsGroupOpacity as? Value) ?? key.defaultValue
            case .allowsEdgeAntialiasing:
                return (KimeDisplayFramework.defaultAllowsEdgeAntialiasing as? Value) ?? key.defaultValue
            case .accessibilityActivationPoint:
                let frame = self[.accessibilityFrame]
                return (CGPoint(x: frame.midX, y: frame.midY) as? Value) ?? key.defaultValue
            default:
                return key.defaultValue
            }
        }
        set {
            setValue(newValue, for: key.property)
        }
    }

    private func storedValue<Value>(_ property: Property, as _: Value.Type) -> Value? {
        switch property {
        case .clipsToBounds, .isOpaque, .isHidden, .needsDisplayOnBoundsChange, .allowsGroupOpacity,
             .allowsEdgeAntialiasing, .autoresizesSubviews, .isUserInteractionEnabled, .isExclusiveTouch,
             .preservesSuperviewLayoutMargins, .insetsLayoutMarginsFromSafeArea, .isAsyncTransactionContainer,
             .isAccessibilityElement, .accessibilityElementsHidden, .accessibilityViewIsModal,
             .shouldGroupAccessibilityChildren:
            (boolValues & Self.bit(property) != 0) as? Value
        case .bounds: boundsValue as? Value
        case .position: positionValue as? Value
        case .frame: frameValue as? Value
        case .contentsScale: contentsScaleValue as? Value
        case .backgroundColor: backgroundColorValue as? Value
        case .contentMode: contentModeValue as? Value
        case .anchorPoint: rare.values.anchorPoint as? Value
        case .alpha: rare.values.alpha as? Value
        case .cornerRadius: rare.values.cornerRadius as? Value
        case .contentsGravity: rare.values.contentsGravity as? Value
        case .zPosition: rare.values.zPosition as? Value
        case .transform: rare.values.transform as? Value
        case .sublayerTransform: rare.values.sublayerTransform as? Value
        case .contents: rare.values.contents as? Value
        case .contentsRect: rare.values.contentsRect as? Value
        case .contentsCenter: rare.values.contentsCenter as? Value
        case .rasterizationScale: rare.values.rasterizationScale as? Value
        case .tintColor: rare.values.tintColor as? Value
        case .maskedCorners: rare.values.maskedCorners as? Value
        case .shadowColor: rare.values.shadowColor as? Value
        case .shadowOpacity: rare.values.shadowOpacity as? Value
        case .shadowOffset: rare.values.shadowOffset as? Value
        case .shadowRadius: rare.values.shadowRadius as? Value
        case .borderWidth: rare.values.borderWidth as? Value
        case .borderColor: rare.values.borderColor as? Value
        case .edgeAntialiasingMask: rare.values.edgeAntialiasingMask as? Value
        case .actions: rare.values.actions as? Value
        case .autoresizingMask: rare.values.autoresizingMask as? Value
        case .semanticContentAttribute: rare.values.semanticContentAttribute as? Value
        case .layoutMargins: rare.values.layoutMargins as? Value
        case .accessibilityLabel: rare.values.accessibilityLabel as? Value
        case .accessibilityAttributedLabel: rare.values.accessibilityAttributedLabel as? Value
        case .accessibilityHint: rare.values.accessibilityHint as? Value
        case .accessibilityAttributedHint: rare.values.accessibilityAttributedHint as? Value
        case .accessibilityValue: rare.values.accessibilityValue as? Value
        case .accessibilityAttributedValue: rare.values.accessibilityAttributedValue as? Value
        case .accessibilityTraits: rare.values.accessibilityTraits as? Value
        case .accessibilityFrame: rare.values.accessibilityFrame as? Value
        case .accessibilityLanguage: rare.values.accessibilityLanguage as? Value
        case .accessibilityIdentifier: rare.values.accessibilityIdentifier as? Value
        case .accessibilityNavigationStyle: rare.values.accessibilityNavigationStyle as? Value
        case .accessibilityCustomActions: rare.values.accessibilityCustomActions as? Value
        case .accessibilityActivationPoint: rare.values.accessibilityActivationPoint as? Value
        case .accessibilityPath: rare.values.accessibilityPath as? Value
        }
    }

    @inline(__always) private func assign<T>(_ value: some Any, to target: inout T) -> Bool {
        guard let typed = value as? T else { return false }
        target = typed
        return true
    }

    private mutating func setValue(_ value: some Any, for property: Property) {
        let bit = Self.bit(property)
        switch property {
        case .clipsToBounds, .isOpaque, .isHidden, .needsDisplayOnBoundsChange, .allowsGroupOpacity,
             .allowsEdgeAntialiasing, .autoresizesSubviews, .isUserInteractionEnabled, .isExclusiveTouch,
             .preservesSuperviewLayoutMargins, .insetsLayoutMarginsFromSafeArea, .isAsyncTransactionContainer,
             .isAccessibilityElement, .accessibilityElementsHidden, .accessibilityViewIsModal,
             .shouldGroupAccessibilityChildren:
            guard let flag = value as? Bool else { return }
            if flag {
                boolValues |= bit
            } else {
                boolValues &= ~bit
            }
        case .bounds: guard assign(value, to: &boundsValue) else { return }
        case .position: guard assign(value, to: &positionValue) else { return }
        case .frame: guard assign(value, to: &frameValue) else { return }
        case .contentsScale: guard assign(value, to: &contentsScaleValue) else { return }
        case .backgroundColor: guard assign(value, to: &backgroundColorValue) else { return }
        case .contentMode:
            guard let mode = value as? UIView.ContentMode else { return }
            contentModeRawValue = UInt8(truncatingIfNeeded: mode.rawValue)
        case .anchorPoint: guard setRare(value, \.anchorPoint) else { return }
        case .alpha: guard setRare(value, \.alpha) else { return }
        case .cornerRadius: guard setRare(value, \.cornerRadius) else { return }
        case .contentsGravity: guard setRare(value, \.contentsGravity) else { return }
        case .zPosition: guard setRare(value, \.zPosition) else { return }
        case .transform: guard setRare(value, \.transform) else { return }
        case .sublayerTransform: guard setRare(value, \.sublayerTransform) else { return }
        case .contents: guard setRare(value, \.contents) else { return }
        case .contentsRect: guard setRare(value, \.contentsRect) else { return }
        case .contentsCenter: guard setRare(value, \.contentsCenter) else { return }
        case .rasterizationScale: guard setRare(value, \.rasterizationScale) else { return }
        case .tintColor: guard setRare(value, \.tintColor) else { return }
        case .maskedCorners: guard setRare(value, \.maskedCorners) else { return }
        case .shadowColor: guard setRare(value, \.shadowColor) else { return }
        case .shadowOpacity: guard setRare(value, \.shadowOpacity) else { return }
        case .shadowOffset: guard setRare(value, \.shadowOffset) else { return }
        case .shadowRadius: guard setRare(value, \.shadowRadius) else { return }
        case .borderWidth: guard setRare(value, \.borderWidth) else { return }
        case .borderColor: guard setRare(value, \.borderColor) else { return }
        case .edgeAntialiasingMask: guard setRare(value, \.edgeAntialiasingMask) else { return }
        case .actions: guard setRare(value, \.actions) else { return }
        case .autoresizingMask: guard setRare(value, \.autoresizingMask) else { return }
        case .semanticContentAttribute: guard setRare(value, \.semanticContentAttribute) else { return }
        case .layoutMargins: guard setRare(value, \.layoutMargins) else { return }
        case .accessibilityLabel: guard setRare(value, \.accessibilityLabel) else { return }
        case .accessibilityAttributedLabel: guard setRare(value, \.accessibilityAttributedLabel) else { return }
        case .accessibilityHint: guard setRare(value, \.accessibilityHint) else { return }
        case .accessibilityAttributedHint: guard setRare(value, \.accessibilityAttributedHint) else { return }
        case .accessibilityValue: guard setRare(value, \.accessibilityValue) else { return }
        case .accessibilityAttributedValue: guard setRare(value, \.accessibilityAttributedValue) else { return }
        case .accessibilityTraits: guard setRare(value, \.accessibilityTraits) else { return }
        case .accessibilityFrame: guard setRare(value, \.accessibilityFrame) else { return }
        case .accessibilityLanguage: guard setRare(value, \.accessibilityLanguage) else { return }
        case .accessibilityIdentifier: guard setRare(value, \.accessibilityIdentifier) else { return }
        case .accessibilityNavigationStyle: guard setRare(value, \.accessibilityNavigationStyle) else { return }
        case .accessibilityCustomActions: guard setRare(value, \.accessibilityCustomActions) else { return }
        case .accessibilityActivationPoint: guard setRare(value, \.accessibilityActivationPoint) else { return }
        case .accessibilityPath: guard setRare(value, \.accessibilityPath) else { return }
        }
        setMask |= bit
    }

    @inline(__always)
    private mutating func setRare<Field>(_ value: some Any, _ keyPath: WritableKeyPath<RareValues, Field>) -> Bool {
        guard let value = value as? Field else { return false }
        mutateRare { $0[keyPath: keyPath] = value }
        return true
    }

    /// Forgets the recorded value of `property`, if any.
    package mutating func unset(_ property: Property) {
        setMask &= ~Self.bit(property)
    }

    /// Whether `property` has been set.
    package func isSet(_ property: Property) -> Bool {
        setMask & Self.bit(property) != 0
    }

    /// Whether any property or display/layout request is recorded.
    package var hasChanges: Bool {
        setMask != 0 || needsDisplay || needsLayout || needsLayoutIfNeeded
    }

    /// Forgets every recorded value and request.
    package mutating func clearChanges() {
        self = PendingState()
    }

    @MainActor private func shouldSetNeedsDisplay(view: UIView?, layer: CALayer, isInitialLoad: Bool) -> Bool {
        if needsDisplay {
            return true
        }
        if isInitialLoad {
            if isSet(.isOpaque), !boolValue(.isOpaque) {
                return true
            }
            if isSet(.backgroundColor), backgroundColorValue != nil {
                return true
            }
            if view != nil, isSet(.tintColor), rare.values.tintColor != nil {
                return true
            }
            return false
        }
        if isSet(.isOpaque), boolValue(.isOpaque) != (view?.isOpaque ?? layer.isOpaque) {
            return true
        }
        if isSet(.backgroundColor) {
            let current = if let view {
                view.backgroundColor
            } else {
                layer.backgroundColor.map { UIColor(cgColor: $0) }
            }
            if backgroundColorValue != current {
                return true
            }
        }
        if let view, isSet(.tintColor), rare.values.tintColor != view.tintColor {
            return true
        }
        return false
    }

    @MainActor private func applyMetrics(to layer: CALayer, isInitialLoad: Bool) {
        if isSet(.frame) {
            let useDefaultMetrics = isInitialLoad && !isSet(.bounds) && !isSet(.anchorPoint)
            let boundsOrigin = useDefaultMetrics ? .zero : layer.bounds.origin
            let anchorPoint = useDefaultMetrics ? CGPoint(x: 0.5, y: 0.5) : layer.anchorPoint
            let (bounds, position) = PendingState.boundsAndPosition(
                forFrame: frameValue, boundsOrigin: boundsOrigin, anchorPoint: anchorPoint
            )
            layer.bounds = bounds
            layer.position = position
        } else {
            if isSet(.bounds) {
                layer.bounds = boundsValue
            }
            if isSet(.position) {
                layer.position = positionValue
            }
        }
    }

    /// Bounds (preserving `boundsOrigin`) and position that produce `frame` with `anchorPoint`.
    package static func boundsAndPosition(
        forFrame frame: CGRect,
        boundsOrigin: CGPoint,
        anchorPoint: CGPoint
    ) -> (bounds: CGRect, position: CGPoint) {
        let bounds = CGRect(origin: boundsOrigin, size: frame.size)
        let position = CGPoint(
            x: frame.origin.x + frame.size.width * anchorPoint.x,
            y: frame.origin.y + frame.size.height * anchorPoint.y
        )
        return (bounds, position)
    }

    @inline(__always) private func forEachSetProperty(_ body: (Property) -> Void) {
        var mask = setMask & ~Self.geometryMask
        while mask != 0 {
            let raw = mask.trailingZeroBitCount
            mask &= mask &- 1
            if let property = Property(rawValue: raw) {
                body(property)
            }
        }
    }

    /// Applies recorded layer properties to `layer` in `Property` order.
    @MainActor package func apply(to layer: CALayer, isInitialLoad: Bool = false) {
        if shouldSetNeedsDisplay(view: nil, layer: layer, isInitialLoad: isInitialLoad) {
            layer.setNeedsDisplay()
        }
        forEachSetProperty { applyValue(of: $0, view: nil, layer: layer) }
        applyMetrics(to: layer, isInitialLoad: isInitialLoad)
        if needsLayout {
            layer.setNeedsLayout()
        }
        if needsLayoutIfNeeded {
            layer.layoutIfNeeded()
        }
    }

    /// Applies recorded properties to `view` and its layer.
    @MainActor package func apply(
        to view: UIView,
        specialPropertiesHandling: Bool,
        isInitialLoad: Bool = false
    ) {
        let layer = view.layer
        let fastInitial = isInitialLoad && !specialPropertiesHandling
        if shouldSetNeedsDisplay(view: view, layer: layer, isInitialLoad: fastInitial) {
            view.setNeedsDisplay()
        }
        forEachSetProperty { applyValue(of: $0, view: view, layer: layer) }
        if isSet(.frame), specialPropertiesHandling {
            view.frame = frameValue
        } else {
            applyMetrics(to: layer, isInitialLoad: fastInitial)
        }
        if needsLayout {
            view.setNeedsLayout()
        }
        if needsLayoutIfNeeded {
            view.layoutIfNeeded()
        }
    }

    /// Writes the recorded value of `property` to `view` or `layer` without closures or boxing.
    @MainActor package func applyValue(of property: Property, view: UIView?, layer: CALayer) {
        switch property {
        // Layer only
        case .anchorPoint: layer.anchorPoint = rare.values.anchorPoint
        case .zPosition: layer.zPosition = rare.values.zPosition
        case .transform: layer.transform = rare.values.transform
        case .sublayerTransform: layer.sublayerTransform = rare.values.sublayerTransform
        case .contents: layer.contents = rare.values.contents.flatMap(unboxedLayerContents)
        case .contentsGravity: layer.contentsGravity = rare.values.contentsGravity
        case .contentsRect: layer.contentsRect = rare.values.contentsRect
        case .contentsCenter: layer.contentsCenter = rare.values.contentsCenter
        case .contentsScale: layer.contentsScale = contentsScaleValue
        case .rasterizationScale: layer.rasterizationScale = rare.values.rasterizationScale
        case .cornerRadius: layer.cornerRadius = rare.values.cornerRadius
        case .maskedCorners: layer.maskedCorners = rare.values.maskedCorners
        case .shadowColor: layer.shadowColor = rare.values.shadowColor
        case .shadowOpacity: layer.shadowOpacity = Float(rare.values.shadowOpacity)
        case .shadowOffset: layer.shadowOffset = rare.values.shadowOffset
        case .shadowRadius: layer.shadowRadius = rare.values.shadowRadius
        case .borderWidth: layer.borderWidth = rare.values.borderWidth
        case .borderColor: layer.borderColor = rare.values.borderColor
        case .needsDisplayOnBoundsChange: layer.needsDisplayOnBoundsChange = boolValue(property)
        case .allowsGroupOpacity: layer.allowsGroupOpacity = boolValue(property)
        case .allowsEdgeAntialiasing: layer.allowsEdgeAntialiasing = boolValue(property)
        case .edgeAntialiasingMask: layer.edgeAntialiasingMask = rare.values.edgeAntialiasingMask
        case .actions: layer.actions = rare.values.actions
        case .position: layer.position = positionValue
        // View if there is one, else layer
        case .clipsToBounds:
            if let view {
                view.clipsToBounds = boolValue(property)
            } else {
                layer.masksToBounds = boolValue(property)
            }
        case .backgroundColor:
            let color = backgroundColorValue
            if let view {
                view.backgroundColor = color
            } else {
                layer.backgroundColor = color?.cgColor
            }
        case .isOpaque:
            let opaque = boolValue(property)
            if let view {
                view.isOpaque = opaque
            } else {
                layer.isOpaque = opaque
            }
        case .isHidden:
            if let view {
                view.isHidden = boolValue(property)
            } else {
                layer.isHidden = boolValue(property)
            }
        case .alpha:
            if let view {
                view.alpha = rare.values.alpha
            } else {
                layer.opacity = Float(rare.values.alpha)
            }
        case .contentMode:
            if let view {
                view.contentMode = contentModeValue
            } else {
                layer.contentsGravity = CoreAnimationExtras.contentsGravity(for: contentModeValue) ?? .resize
            }
        case .isAsyncTransactionContainer:
            (view?.layer ?? layer).isAsyncTransactionContainer = boolValue(property)
        case .bounds:
            if let view {
                view.bounds = boundsValue
            } else {
                layer.bounds = boundsValue
            }
        case .frame:
            if let view {
                view.frame = frameValue
            } else {
                layer.frame = frameValue
            }
        default:
            if let view {
                applyViewOnlyValue(of: property, to: view)
            }
        }
    }

    @MainActor private func applyViewOnlyValue(of property: Property, to view: UIView) {
        switch property {
        case .tintColor: view.tintColor = rare.values.tintColor
        case .autoresizesSubviews: view.autoresizesSubviews = boolValue(property)
        case .autoresizingMask: view.autoresizingMask = rare.values.autoresizingMask
        case .isUserInteractionEnabled: view.isUserInteractionEnabled = boolValue(property)
        case .isExclusiveTouch:
            #if !os(tvOS)
                view.isExclusiveTouch = boolValue(property)
            #endif
        case .semanticContentAttribute: view.semanticContentAttribute = rare.values.semanticContentAttribute
        case .layoutMargins: view.layoutMargins = rare.values.layoutMargins
        case .preservesSuperviewLayoutMargins: view.preservesSuperviewLayoutMargins = boolValue(property)
        case .insetsLayoutMarginsFromSafeArea: view.insetsLayoutMarginsFromSafeArea = boolValue(property)
        case .isAccessibilityElement: view.isAccessibilityElement = boolValue(property)
        case .accessibilityLabel: view.accessibilityLabel = rare.values.accessibilityLabel
        case .accessibilityAttributedLabel: view.accessibilityAttributedLabel = rare.values.accessibilityAttributedLabel
        case .accessibilityHint: view.accessibilityHint = rare.values.accessibilityHint
        case .accessibilityAttributedHint: view.accessibilityAttributedHint = rare.values.accessibilityAttributedHint
        case .accessibilityValue: view.accessibilityValue = rare.values.accessibilityValue
        case .accessibilityAttributedValue: view.accessibilityAttributedValue = rare.values.accessibilityAttributedValue
        case .accessibilityTraits: view.accessibilityTraits = rare.values.accessibilityTraits
        case .accessibilityFrame: view.accessibilityFrame = rare.values.accessibilityFrame
        case .accessibilityLanguage: view.accessibilityLanguage = rare.values.accessibilityLanguage
        case .accessibilityElementsHidden: view.accessibilityElementsHidden = boolValue(property)
        case .accessibilityViewIsModal: view.accessibilityViewIsModal = boolValue(property)
        case .shouldGroupAccessibilityChildren: view.shouldGroupAccessibilityChildren = boolValue(property)
        case .accessibilityIdentifier: view.accessibilityIdentifier = rare.values.accessibilityIdentifier
        case .accessibilityNavigationStyle: view.accessibilityNavigationStyle = rare.values.accessibilityNavigationStyle
        case .accessibilityCustomActions: view.accessibilityCustomActions = rare.values.accessibilityCustomActions
        case .accessibilityActivationPoint: view.accessibilityActivationPoint = rare.values.accessibilityActivationPoint
        case .accessibilityPath: view.accessibilityPath = rare.values.accessibilityPath
        default: break
        }
    }

    private var contentModeValue: UIView.ContentMode {
        UIView.ContentMode(rawValue: Int(contentModeRawValue)) ?? .scaleToFill
    }

    @inline(__always) private func boolValue(_ property: Property) -> Bool {
        boolValues & Self.bit(property) != 0
    }

    /// Reads `property` from `view` (if applicable) or `layer`; nil for view-only properties without a view.
    @MainActor package static func readValue(of property: Property, view: UIView?, layer: CALayer) -> Any? {
        switch property {
        case .anchorPoint: return layer.anchorPoint
        case .zPosition: return layer.zPosition
        case .transform: return layer.transform
        case .sublayerTransform: return layer.sublayerTransform
        case .contents: return layer.contents as Any
        case .contentsGravity: return layer.contentsGravity
        case .contentsRect: return layer.contentsRect
        case .contentsCenter: return layer.contentsCenter
        case .contentsScale: return layer.contentsScale
        case .rasterizationScale: return layer.rasterizationScale
        case .cornerRadius: return layer.cornerRadius
        case .maskedCorners: return layer.maskedCorners
        case .shadowColor: return layer.shadowColor as Any
        case .shadowOpacity: return CGFloat(layer.shadowOpacity)
        case .shadowOffset: return layer.shadowOffset
        case .shadowRadius: return layer.shadowRadius
        case .borderWidth: return layer.borderWidth
        case .borderColor: return layer.borderColor as Any
        case .needsDisplayOnBoundsChange: return layer.needsDisplayOnBoundsChange
        case .allowsGroupOpacity: return layer.allowsGroupOpacity
        case .allowsEdgeAntialiasing: return layer.allowsEdgeAntialiasing
        case .edgeAntialiasingMask: return layer.edgeAntialiasingMask
        case .actions: return layer.actions as Any
        case .position: return layer.position
        case .clipsToBounds: return view?.clipsToBounds ?? layer.masksToBounds
        case .backgroundColor:
            if let view {
                return view.backgroundColor as Any
            }
            return layer.backgroundColor.map { UIColor(cgColor: $0) } as Any
        case .isOpaque: return view?.isOpaque ?? layer.isOpaque
        case .isHidden: return view?.isHidden ?? layer.isHidden
        case .alpha: return view?.alpha ?? CGFloat(layer.opacity)
        case .contentMode: return view?.contentMode ?? CoreAnimationExtras.contentMode(for: layer.contentsGravity)
        case .isAsyncTransactionContainer: return (view?.layer ?? layer).isAsyncTransactionContainer
        case .bounds: return view?.bounds ?? layer.bounds
        case .frame: return view?.frame ?? layer.frame
        default:
            guard let view else { return nil }
            return readViewOnlyValue(of: property, from: view)
        }
    }

    @MainActor private static func readViewOnlyValue(of property: Property, from view: UIView) -> Any? {
        switch property {
        case .tintColor: return view.tintColor as UIColor? as Any
        case .autoresizesSubviews: return view.autoresizesSubviews
        case .autoresizingMask: return view.autoresizingMask
        case .isUserInteractionEnabled: return view.isUserInteractionEnabled
        case .isExclusiveTouch:
            #if os(tvOS)
                return false
            #else
                return view.isExclusiveTouch
            #endif
        case .semanticContentAttribute: return view.semanticContentAttribute
        case .layoutMargins: return view.layoutMargins
        case .preservesSuperviewLayoutMargins: return view.preservesSuperviewLayoutMargins
        case .insetsLayoutMarginsFromSafeArea: return view.insetsLayoutMarginsFromSafeArea
        case .isAccessibilityElement: return view.isAccessibilityElement
        case .accessibilityLabel: return view.accessibilityLabel as Any
        case .accessibilityAttributedLabel: return view.accessibilityAttributedLabel as Any
        case .accessibilityHint: return view.accessibilityHint as Any
        case .accessibilityAttributedHint: return view.accessibilityAttributedHint as Any
        case .accessibilityValue: return view.accessibilityValue as Any
        case .accessibilityAttributedValue: return view.accessibilityAttributedValue as Any
        case .accessibilityTraits: return view.accessibilityTraits
        case .accessibilityFrame: return view.accessibilityFrame
        case .accessibilityLanguage: return view.accessibilityLanguage as Any
        case .accessibilityElementsHidden: return view.accessibilityElementsHidden
        case .accessibilityViewIsModal: return view.accessibilityViewIsModal
        case .shouldGroupAccessibilityChildren: return view.shouldGroupAccessibilityChildren
        case .accessibilityIdentifier: return view.accessibilityIdentifier as Any
        case .accessibilityNavigationStyle: return view.accessibilityNavigationStyle
        case .accessibilityCustomActions: return view.accessibilityCustomActions as Any
        case .accessibilityActivationPoint: return view.accessibilityActivationPoint
        case .accessibilityPath: return view.accessibilityPath as Any
        default: return nil
        }
    }

    /// Writes an untyped value of `property` to `view` or `layer` via `setValue` + `applyValue`.
    @MainActor package static func writeValue(_ value: Any, of property: Property, view: UIView?, layer: CALayer) {
        var single = PendingState()
        single.setValue(value, for: property)
        guard single.isSet(property) else { return }
        single.applyValue(of: property, view: view, layer: layer)
    }

    /// Records an untyped value of `property`.
    package mutating func setRawValue(_ value: Any, for property: Property) {
        setValue(value, for: property)
    }

    /// The recorded value of `property` as `Any`, or nil if unset.
    package func rawValue(for property: Property) -> Any? {
        isSet(property) ? storedValue(property, as: Any.self) : nil
    }

    /// Captures all bridged properties of `layer`.
    @MainActor package static func capturing(from layer: CALayer) -> PendingState {
        capturing(view: nil, layer: layer)
    }

    /// Captures all bridged properties of `view`.
    @MainActor package static func capturing(from view: UIView) -> PendingState {
        capturing(view: view, layer: view.layer)
    }

    @MainActor private static func capturing(view: UIView?, layer: CALayer) -> PendingState {
        var state = PendingState()
        for property in Property.allCases where property != .frame && (view != nil || property.target != .viewOnly) {
            if let value = readValue(of: property, view: view, layer: layer) {
                state.setRawValue(value, for: property)
            }
        }
        return state
    }
}

/// Where a bridged property is applied.
package enum BridgedPropertyTarget: Sendable {
    case layer
    case viewOrLayer
    case viewOnly
    case special
}

/// A typed handle on a bridged property with its default value.
package struct BridgedKey<Value> {
    package let property: PendingState.Property
    package let defaultValue: Value

    package init(_ property: PendingState.Property, default defaultValue: Value) {
        self.property = property
        self.defaultValue = defaultValue
    }
}

package extension BridgedKey where Value == CGRect {
    static var frame: Self {
        .init(.frame, default: .zero)
    }

    static var bounds: Self {
        .init(.bounds, default: .zero)
    }

    static var contentsRect: Self {
        .init(.contentsRect, default: CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    static var contentsCenter: Self {
        .init(.contentsCenter, default: CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    static var accessibilityFrame: Self {
        .init(.accessibilityFrame, default: .zero)
    }
}

package extension BridgedKey where Value == CGPoint {
    static var position: Self {
        .init(.position, default: .zero)
    }

    static var anchorPoint: Self {
        .init(.anchorPoint, default: CGPoint(x: 0.5, y: 0.5))
    }

    static var accessibilityActivationPoint: Self {
        .init(.accessibilityActivationPoint, default: .zero)
    }
}

package extension BridgedKey where Value == CGFloat {
    static var alpha: Self {
        .init(.alpha, default: 1)
    }

    static var zPosition: Self {
        .init(.zPosition, default: 0)
    }

    static var cornerRadius: Self {
        .init(.cornerRadius, default: 0)
    }

    static var contentsScale: Self {
        .init(.contentsScale, default: 1)
    }

    static var rasterizationScale: Self {
        .init(.rasterizationScale, default: 1)
    }

    static var shadowOpacity: Self {
        .init(.shadowOpacity, default: 0)
    }

    static var shadowRadius: Self {
        .init(.shadowRadius, default: 3)
    }

    static var borderWidth: Self {
        .init(.borderWidth, default: 0)
    }
}

package extension BridgedKey where Value == Bool {
    static var clipsToBounds: Self {
        .init(.clipsToBounds, default: false)
    }

    static var isOpaque: Self {
        .init(.isOpaque, default: true)
    }

    static var isHidden: Self {
        .init(.isHidden, default: false)
    }

    static var needsDisplayOnBoundsChange: Self {
        .init(.needsDisplayOnBoundsChange, default: false)
    }

    static var allowsGroupOpacity: Self {
        .init(.allowsGroupOpacity, default: true)
    }

    static var allowsEdgeAntialiasing: Self {
        .init(.allowsEdgeAntialiasing, default: false)
    }

    static var autoresizesSubviews: Self {
        .init(.autoresizesSubviews, default: true)
    }

    static var isUserInteractionEnabled: Self {
        .init(.isUserInteractionEnabled, default: true)
    }

    static var isExclusiveTouch: Self {
        .init(.isExclusiveTouch, default: false)
    }

    static var preservesSuperviewLayoutMargins: Self {
        .init(.preservesSuperviewLayoutMargins, default: false)
    }

    static var insetsLayoutMarginsFromSafeArea: Self {
        .init(.insetsLayoutMarginsFromSafeArea, default: true)
    }

    static var isAsyncTransactionContainer: Self {
        .init(.isAsyncTransactionContainer, default: false)
    }

    static var isAccessibilityElement: Self {
        .init(.isAccessibilityElement, default: false)
    }

    static var accessibilityElementsHidden: Self {
        .init(.accessibilityElementsHidden, default: false)
    }

    static var accessibilityViewIsModal: Self {
        .init(.accessibilityViewIsModal, default: false)
    }

    static var shouldGroupAccessibilityChildren: Self {
        .init(.shouldGroupAccessibilityChildren, default: false)
    }
}

package extension BridgedKey where Value == CGSize {
    static var shadowOffset: Self {
        .init(.shadowOffset, default: CGSize(width: 0, height: -3))
    }
}

package extension BridgedKey where Value == CATransform3D {
    static var transform: Self {
        .init(.transform, default: CATransform3DIdentity)
    }

    static var sublayerTransform: Self {
        .init(.sublayerTransform, default: CATransform3DIdentity)
    }
}

/// Shared opaque RGB black so reading shadow/border defaults avoids allocating a `CGColor`.
private let opaqueBlackCGColor = CGColor(red: 0, green: 0, blue: 0, alpha: 1)

package extension BridgedKey where Value == CGColor? {
    static var shadowColor: Self {
        .init(.shadowColor, default: opaqueBlackCGColor)
    }

    static var borderColor: Self {
        .init(.borderColor, default: opaqueBlackCGColor)
    }
}

package extension BridgedKey where Value == UIColor? {
    static var backgroundColor: Self {
        .init(.backgroundColor, default: nil)
    }

    static var tintColor: Self {
        .init(.tintColor, default: nil)
    }
}

package extension BridgedKey where Value == String? {
    static var accessibilityLabel: Self {
        .init(.accessibilityLabel, default: nil)
    }

    static var accessibilityHint: Self {
        .init(.accessibilityHint, default: nil)
    }

    static var accessibilityValue: Self {
        .init(.accessibilityValue, default: nil)
    }

    static var accessibilityLanguage: Self {
        .init(.accessibilityLanguage, default: nil)
    }

    static var accessibilityIdentifier: Self {
        .init(.accessibilityIdentifier, default: nil)
    }
}

package extension BridgedKey where Value == NSAttributedString? {
    static var accessibilityAttributedLabel: Self {
        .init(.accessibilityAttributedLabel, default: nil)
    }

    static var accessibilityAttributedHint: Self {
        .init(.accessibilityAttributedHint, default: nil)
    }

    static var accessibilityAttributedValue: Self {
        .init(.accessibilityAttributedValue, default: nil)
    }
}

package extension BridgedKey where Value == CALayerContentsGravity {
    static var contentsGravity: Self {
        .init(.contentsGravity, default: .resize)
    }
}

package extension BridgedKey where Value == UIView.ContentMode {
    static var contentMode: Self {
        .init(.contentMode, default: .scaleToFill)
    }
}

package extension BridgedKey where Value == CACornerMask {
    static var maskedCorners: Self {
        .init(.maskedCorners, default: CornerRoundingType.allCorners)
    }
}

package extension BridgedKey where Value == CAEdgeAntialiasingMask {
    static var edgeAntialiasingMask: Self {
        .init(.edgeAntialiasingMask, default: [.layerLeftEdge, .layerRightEdge, .layerTopEdge, .layerBottomEdge])
    }
}

package extension BridgedKey where Value == UIView.AutoresizingMask {
    static var autoresizingMask: Self {
        .init(.autoresizingMask, default: [])
    }
}

package extension BridgedKey where Value == UISemanticContentAttribute {
    static var semanticContentAttribute: Self {
        .init(.semanticContentAttribute, default: .unspecified)
    }
}

package extension BridgedKey where Value == UIEdgeInsets {
    static var layoutMargins: Self {
        .init(.layoutMargins, default: UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8))
    }
}

package extension BridgedKey where Value == UIAccessibilityTraits {
    static var accessibilityTraits: Self {
        .init(.accessibilityTraits, default: .none)
    }
}

package extension BridgedKey where Value == UIAccessibilityNavigationStyle {
    static var accessibilityNavigationStyle: Self {
        .init(.accessibilityNavigationStyle, default: .automatic)
    }
}

package extension BridgedKey where Value == [UIAccessibilityCustomAction]? {
    static var accessibilityCustomActions: Self {
        .init(.accessibilityCustomActions, default: nil)
    }
}

package extension BridgedKey where Value == UIBezierPath? {
    static var accessibilityPath: Self {
        .init(.accessibilityPath, default: nil)
    }
}

package extension BridgedKey where Value == Any? {
    static var contents: Self {
        .init(.contents, default: nil)
    }
}

package extension BridgedKey where Value == [String: any CAAction]? {
    static var actions: Self {
        .init(.actions, default: nil)
    }
}

/// Moves single bridged values between nodes and loaded views/layers on the main actor.
@MainActor package enum BridgedPropertyTable {
    package struct Entry {
        package let property: PendingState.Property

        /// Writes a value to a layer (nil for view-only properties).
        package var applyToLayer: (@MainActor (CALayer, Any) -> Void)? {
            guard property.target != .viewOnly else { return nil }
            let property = property
            return { layer, value in BridgedPropertyTable.setRawValue(value, for: property, view: nil, layer: layer) }
        }
    }

    package static func entry(for property: PendingState.Property) -> Entry {
        Entry(property: property)
    }

    package static func value<Value>(_ key: BridgedKey<Value>, view: UIView?, layer: CALayer) -> Value {
        if let raw = PendingState.readValue(of: key.property, view: view, layer: layer), let value = raw as? Value {
            return value
        }
        return PendingState()[key]
    }

    package static func setValue<Value>(_ value: Value, for key: BridgedKey<Value>, view: UIView?, layer: CALayer) {
        PendingState.writeValue(value, of: key.property, view: view, layer: layer)
    }

    package static func rawValue(for property: PendingState.Property, view: UIView?, layer: CALayer) -> Any? {
        PendingState.readValue(of: property, view: view, layer: layer)
    }

    package static func setRawValue(_ value: Any, for property: PendingState.Property, view: UIView?, layer: CALayer) {
        PendingState.writeValue(value, of: property, view: view, layer: layer)
    }
}

/// Flushes pending state of loaded nodes whose bridged properties were set off the main thread.
package final class PendingStateController: Sendable {
    package static let shared = PendingStateController()

    private struct State {
        var nodes: [ObjectIdentifier: Node] = [:]
        var flushScheduled = false
    }

    private let state = Mutex(State())

    package init() {}

    package var hasChanges: Bool {
        state.withLock { !$0.nodes.isEmpty }
    }

    package func isRegistered(_ node: Node) -> Bool {
        state.withLock { $0.nodes[ObjectIdentifier(node)] === node }
    }

    /// Registers a loaded node with pending changes and schedules a flush on main. Any thread.
    package func register(_ node: Node) {
        let shouldSchedule = state.withLock { state -> Bool in
            state.nodes[ObjectIdentifier(node)] = node
            guard !state.flushScheduled else { return false }
            state.flushScheduled = true
            return true
        }
        if shouldSchedule {
            DispatchQueue.main.asyncWithoutFlags {
                MainActor.assumeIsolated { self.flush() }
            }
        }
    }

    /// Applies every registered node's pending state now. Main thread.
    @MainActor package func flush() {
        let nodes = state.withLock { state -> [Node] in
            let nodes = Array(state.nodes.values)
            state.nodes.removeAll()
            state.flushScheduled = false
            return nodes
        }
        for node in nodes {
            node.applyPendingViewState()
        }
    }
}

/// Unboxes `NSNull` (which represents a boxed nil optional) back to `nil` for `CALayer.contents`.
private func unboxedLayerContents(_ value: Any) -> Any? {
    (value as AnyObject) is NSNull ? nil : value
}
