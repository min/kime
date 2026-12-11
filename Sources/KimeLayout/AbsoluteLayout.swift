import CoreGraphics
import KimeCore
import Synchronization

/// Positions children at fixed positions given by their `style.layoutPosition`.
public final class AbsoluteLayout: LayoutContainer {
    /// How much space the container takes up.
    public enum Sizing: Sendable, Equatable {
        /// The maximum size possible.
        case `default`
        /// The union of all children's frames.
        case sizeToFit
    }

    public let core = LayoutContainerCore()
    private let _sizing: Mutex<Sizing>

    public init(sizing: Sizing = .default, children: [any LayoutElement] = []) {
        _sizing = Mutex(sizing)
        self.children = children
    }

    /// How much space the container takes up.
    public var sizing: Sizing {
        get { _sizing.withLock { $0 } }
        set {
            assert(isMutable, "Cannot set properties when layout spec is not mutable")
            _sizing.withLock { $0 = newValue }
        }
    }

    public func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        var size = CGSize(
            width: sizeRange.max.width.isValidForSize ? sizeRange.max.width : ParentSize.undefinedDimension,
            height: sizeRange.max.height.isValidForSize ? sizeRange.max.height : ParentSize
                .undefinedDimension
        )

        let sublayouts = children.map { child -> ComputedLayout in
            let layoutPosition = child.style.layoutPosition
            let autoMaxSize = CGSize(
                width: sizeRange.max.width - layoutPosition.x,
                height: sizeRange.max.height - layoutPosition.y
            )
            let childConstraint = child.style.size.resolve(
                parentSize: size, autoSizeRange: SizeRange(uncheckedMin: .zero, max: autoMaxSize)
            )
            var sublayout = child.measure(sizeRange: childConstraint, parentSize: size)
            sublayout.position = layoutPosition
            return sublayout
        }

        let sizing = sizing
        if sizing == .sizeToFit || size.width.isNaN {
            size.width = sizeRange.min.width
            for sublayout in sublayouts {
                size.width = max(size.width, (sublayout.position?.x ?? 0) + sublayout.size.width)
            }
        }
        if sizing == .sizeToFit || size.height.isNaN {
            size.height = sizeRange.min.height
            for sublayout in sublayouts {
                size.height = max(size.height, (sublayout.position?.y ?? 0) + sublayout.size.height)
            }
        }
        return ComputedLayout(element: self, size: sizeRange.clamp(size: size), sublayouts: sublayouts)
    }
}
