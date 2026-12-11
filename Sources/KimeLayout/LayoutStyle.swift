import CoreGraphics
import KimeCore
import Synchronization

/// The thread-safe size constraints and layout options of a layout element.
public final class LayoutStyle: Sendable, CustomStringConvertible {
    public enum Property: Sendable, Equatable {
        case width, minWidth, maxWidth
        case height, minHeight, maxHeight
        case spacingBefore, spacingAfter, flexGrow, flexShrink, flexBasis, alignSelf, ascender, descender
        case layoutPosition
    }

    struct Storage {
        var size = ElementSize()
        var flexBasis: Dimension = .auto
        var layoutPosition: CGPoint = .zero
        var extensions: [ObjectIdentifier: any Sendable] = [:]
        var onChange: (@Sendable (LayoutStyle, Property) -> Void)?
    }

    let storage = Mutex(Storage())

    private let _spacingBefore = Atomic<UInt>(CGFloat(0).bitPattern)
    private let _spacingAfter = Atomic<UInt>(CGFloat(0).bitPattern)
    private let _flexGrow = Atomic<UInt>(CGFloat(0).bitPattern)
    private let _flexShrink = Atomic<UInt>(CGFloat(0).bitPattern)
    private let _ascender = Atomic<UInt>(CGFloat(0).bitPattern)
    private let _descender = Atomic<UInt>(CGFloat(0).bitPattern)
    private let _alignSelf = Atomic<UInt8>(AlignSelf.auto.atomicValue)

    public init() {}

    public init(onChange: (@Sendable (LayoutStyle, Property) -> Void)?) {
        storage.withLock { $0.onChange = onChange }
    }

    public var onChange: (@Sendable (LayoutStyle, Property) -> Void)? {
        get { storage.withLock { $0.onChange } }
        set { storage.withLock { $0.onChange = newValue } }
    }

    public package(set) var size: ElementSize {
        get { storage.withLock { $0.size } }
        set { storage.withLock { $0.size = newValue } }
    }

    // MARK: Change notification helpers

    private func updateSize(notifying properties: Property..., change body: (inout ElementSize) -> Void) {
        let (changed, handler) = storage.withLock { storage -> (Bool, (@Sendable (LayoutStyle, Property) -> Void)?) in
            let old = storage.size
            body(&storage.size)
            return (storage.size != old, storage.onChange)
        }
        guard changed, let handler else { return }
        for property in properties {
            handler(self, property)
        }
    }

    private func update<Value: Equatable & Sendable>(
        _ keyPath: WritableKeyPath<Storage, Value> & Sendable, to newValue: Value, notifying property: Property
    ) {
        let (changed, handler) = storage.withLock { storage -> (Bool, (@Sendable (LayoutStyle, Property) -> Void)?) in
            let old = storage[keyPath: keyPath]
            storage[keyPath: keyPath] = newValue
            return (old != newValue, storage.onChange)
        }
        guard changed, let handler else { return }
        handler(self, property)
    }

    private func load(_ atomic: borrowing Atomic<UInt>) -> CGFloat {
        CGFloat(bitPattern: atomic.load(ordering: .acquiring))
    }

    private func store(_ newValue: CGFloat, in atomic: borrowing Atomic<UInt>, notifying property: Property) {
        let old = CGFloat(bitPattern: atomic.exchange(newValue.bitPattern, ordering: .acquiringAndReleasing))
        guard old != newValue, let handler = storage.withLock({ $0.onChange }) else { return }
        handler(self, property)
    }

    private func pointSize(
        _ width: KeyPath<ElementSize, Dimension>,
        _ height: KeyPath<ElementSize, Dimension>,
        name: String
    ) -> CGSize {
        let current = size
        let w = current[keyPath: width]
        let h = current[keyPath: height]
        if w.unit == .fraction {
            assertionFailure("Cannot get \(name) of element with fractional width. Width: \(w).")
            return .zero
        }
        if h.unit == .fraction {
            assertionFailure("Cannot get \(name) of element with fractional height. Height: \(h).")
            return .zero
        }
        return CGSize(width: w.value, height: h.value)
    }

    private func setLayoutSize(
        _ newSize: LayoutSize,
        width: WritableKeyPath<ElementSize, Dimension>,
        height: WritableKeyPath<ElementSize, Dimension>,
        notifying wProp: Property,
        _ hProp: Property
    ) {
        updateSize(notifying: wProp, hProp) {
            $0[keyPath: width] = newSize.width
            $0[keyPath: height] = newSize.height
        }
    }

    private func setPointSize(
        _ newSize: CGSize,
        width: WritableKeyPath<ElementSize, Dimension>,
        height: WritableKeyPath<ElementSize, Dimension>,
        notifying wProp: Property,
        _ hProp: Property
    ) {
        setLayoutSize(
            LayoutSize(width: Dimension(points: newSize.width), height: Dimension(points: newSize.height)),
            width: width, height: height, notifying: wProp, hProp
        )
    }

    // MARK: Sizing

    public var width: Dimension {
        get { size.width }
        set { updateSize(notifying: .width) { $0.width = newValue } }
    }

    public var height: Dimension {
        get { size.height }
        set { updateSize(notifying: .height) { $0.height = newValue } }
    }

    public var minHeight: Dimension {
        get { size.minHeight }
        set { updateSize(notifying: .minHeight) { $0.minHeight = newValue } }
    }

    public var maxHeight: Dimension {
        get { size.maxHeight }
        set { updateSize(notifying: .maxHeight) { $0.maxHeight = newValue } }
    }

    public var minWidth: Dimension {
        get { size.minWidth }
        set { updateSize(notifying: .minWidth) { $0.minWidth = newValue } }
    }

    public var maxWidth: Dimension {
        get { size.maxWidth }
        set { updateSize(notifying: .maxWidth) { $0.maxWidth = newValue } }
    }

    // MARK: Size helpers

    public var preferredSize: CGSize {
        get { pointSize(\.width, \.height, name: "preferredSize") }
        set { setPointSize(newValue, width: \.width, height: \.height, notifying: .width, .height) }
    }

    public var minSize: CGSize {
        get { pointSize(\.minWidth, \.minHeight, name: "minSize") }
        set { setPointSize(newValue, width: \.minWidth, height: \.minHeight, notifying: .minWidth, .minHeight) }
    }

    public var maxSize: CGSize {
        get { pointSize(\.maxWidth, \.maxHeight, name: "maxSize") }
        set { setPointSize(newValue, width: \.maxWidth, height: \.maxHeight, notifying: .maxWidth, .maxHeight) }
    }

    public var preferredLayoutSize: LayoutSize {
        get { let s = size; return LayoutSize(width: s.width, height: s.height) }
        set { setLayoutSize(newValue, width: \.width, height: \.height, notifying: .width, .height) }
    }

    public var minLayoutSize: LayoutSize {
        get { let s = size; return LayoutSize(width: s.minWidth, height: s.minHeight) }
        set { setLayoutSize(newValue, width: \.minWidth, height: \.minHeight, notifying: .minWidth, .minHeight) }
    }

    public var maxLayoutSize: LayoutSize {
        get { let s = size; return LayoutSize(width: s.maxWidth, height: s.maxHeight) }
        set { setLayoutSize(newValue, width: \.maxWidth, height: \.maxHeight, notifying: .maxWidth, .maxHeight) }
    }

    // MARK: Stack & absolute layout options

    public var spacingBefore: CGFloat {
        get { load(_spacingBefore) }
        set { store(newValue, in: _spacingBefore, notifying: .spacingBefore) }
    }

    public var spacingAfter: CGFloat {
        get { load(_spacingAfter) }
        set { store(newValue, in: _spacingAfter, notifying: .spacingAfter) }
    }

    public var flexGrow: CGFloat {
        get { load(_flexGrow) }
        set { store(newValue, in: _flexGrow, notifying: .flexGrow) }
    }

    public var flexShrink: CGFloat {
        get { load(_flexShrink) }
        set { store(newValue, in: _flexShrink, notifying: .flexShrink) }
    }

    public var flexBasis: Dimension {
        get { storage.withLock { $0.flexBasis } }
        set { update(\.flexBasis, to: newValue, notifying: .flexBasis) }
    }

    public var alignSelf: AlignSelf {
        get { AlignSelf(atomicValue: _alignSelf.load(ordering: .acquiring)) }
        set {
            let old = _alignSelf.exchange(newValue.atomicValue, ordering: .acquiringAndReleasing)
            guard old != newValue.atomicValue, let handler = storage.withLock({ $0.onChange }) else { return }
            handler(self, .alignSelf)
        }
    }

    public var ascender: CGFloat {
        get { load(_ascender) }
        set { store(newValue, in: _ascender, notifying: .ascender) }
    }

    public var descender: CGFloat {
        get { load(_descender) }
        set { store(newValue, in: _descender, notifying: .descender) }
    }

    public var layoutPosition: CGPoint {
        get { storage.withLock { $0.layoutPosition } }
        set { update(\.layoutPosition, to: newValue, notifying: .layoutPosition) }
    }

    public subscript<Key: LayoutStyleKey>(key: Key.Type) -> Key.Value {
        get { (storage.withLock { $0.extensions[ObjectIdentifier(key)] } as? Key.Value) ?? Key.defaultValue }
        set { storage.withLock { $0.extensions[ObjectIdentifier(key)] = newValue } }
    }

    // MARK: Description

    public var description: String {
        let (size, flexBasis, position) = storage.withLock { ($0.size, $0.flexBasis, $0.layoutPosition) }
        var properties: [DescriptionProperty] = []
        func appendSize(_ name: String, _ w: Dimension, _ h: Dimension) {
            if w.unit != .auto || h.unit != .auto {
                properties.append(DescriptionProperty(name, LayoutSize(width: w, height: h)))
            }
        }
        appendSize("minLayoutSize", size.minWidth, size.minHeight)
        appendSize("preferredSize", size.width, size.height)
        appendSize("maxLayoutSize", size.maxWidth, size.maxHeight)
        if alignSelf != .auto {
            properties.append(DescriptionProperty("alignSelf", alignSelf))
        }
        if ascender != 0 {
            properties.append(DescriptionProperty("ascender", ascender))
        }
        if descender != 0 {
            properties.append(DescriptionProperty("descender", descender))
        }
        if flexBasis != .auto {
            properties.append(DescriptionProperty("flexBasis", flexBasis))
        }
        if flexGrow != 0 {
            properties.append(DescriptionProperty("flexGrow", flexGrow))
        }
        if flexShrink != 0 {
            properties.append(DescriptionProperty("flexShrink", flexShrink))
        }
        if spacingAfter != 0 {
            properties.append(DescriptionProperty("spacingAfter", spacingAfter))
        }
        if spacingBefore != 0 {
            properties.append(DescriptionProperty("spacingBefore", spacingBefore))
        }
        if position != .zero {
            properties.append(DescriptionProperty("layoutPosition", "{\(position.x), \(position.y)}"))
        }
        return ObjectDescription.make(self, properties)
    }
}

private extension AlignSelf {
    var atomicValue: UInt8 {
        switch self {
        case .auto: 0
        case .start: 1
        case .end: 2
        case .center: 3
        case .stretch: 4
        }
    }

    init(atomicValue: UInt8) {
        switch atomicValue {
        case 1: self = .start
        case 2: self = .end
        case 3: self = .center
        case 4: self = .stretch
        default: self = .auto
        }
    }
}
