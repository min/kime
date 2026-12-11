import CoreGraphics
import KimeCore
import Synchronization

/// Lays out a single child and positions it within the container's bounds by a horizontal and a vertical position:
/// any corner, the middle of any edge, or the center.
public final class RelativeLayout: LayoutContainer {
    /// Where the child sits along one axis.
    public enum Position: Sendable, Equatable {
        /// At point 0.
        case none
        /// At point 0 of the axis (left / top).
        case start
        /// Centered along the axis.
        case center
        /// At the maximum point of the axis (right / bottom).
        case end
    }

    /// How much space the container takes up. The empty set takes the maximum size possible.
    public struct SizingOption: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) {
            self.rawValue = rawValue
        }

        /// The minimum size possible along the X axis.
        public static let minimumWidth = SizingOption(rawValue: 1 << 0)
        /// The minimum size possible along the Y axis.
        public static let minimumHeight = SizingOption(rawValue: 1 << 1)
        /// The minimum size along both axes.
        public static let minimumSize: SizingOption = [.minimumWidth, .minimumHeight]
    }

    struct Configuration: Sendable {
        var horizontalPosition: Position
        var verticalPosition: Position
        var sizingOption: SizingOption
    }

    public let core = LayoutContainerCore()
    let configuration: Mutex<Configuration>

    public init(
        horizontalPosition: Position, verticalPosition: Position, sizingOption: SizingOption,
        child: any LayoutElement
    ) {
        configuration = Mutex(Configuration(
            horizontalPosition: horizontalPosition, verticalPosition: verticalPosition, sizingOption: sizingOption
        ))
        self.child = child
    }

    public var horizontalPosition: Position {
        get { configuration.withLock { $0.horizontalPosition } }
        set {
            assert(isMutable, "Cannot set properties when layout spec is not mutable")
            configuration.withLock { $0.horizontalPosition = newValue }
        }
    }

    public var verticalPosition: Position {
        get { configuration.withLock { $0.verticalPosition } }
        set {
            assert(isMutable, "Cannot set properties when layout spec is not mutable")
            configuration.withLock { $0.verticalPosition = newValue }
        }
    }

    public var sizingOption: SizingOption {
        get { configuration.withLock { $0.sizingOption } }
        set {
            assert(isMutable, "Cannot set properties when layout spec is not mutable")
            configuration.withLock { $0.sizingOption = newValue }
        }
    }

    public func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        let configuration = configuration.withLock { $0 }
        return Self.calculateLayout(
            spec: self, child: child, horizontalPosition: configuration.horizontalPosition,
            verticalPosition: configuration.verticalPosition, sizingOption: configuration.sizingOption,
            sizeRange: sizeRange
        )
    }

    /// The relative layout algorithm, shared with `CenterLayout`. Child offsets are `roundedToPixel`.
    static func calculateLayout(
        spec: any LayoutContainer, child: (any LayoutElement)?,
        horizontalPosition: Position, verticalPosition: Position, sizingOption: SizingOption,
        sizeRange: SizeRange
    ) -> ComputedLayout {
        guard let child else {
            assertionFailure("Child cannot be nil")
            return ComputedLayout(element: spec, size: sizeRange.min)
        }
        // If we have a finite size in any direction, pass this so that the child can resolve percentages
        // against it. Otherwise pass an undefined dimension as the size will depend on the content.
        var size = CGSize(
            width: sizeRange.max.width.isValidForSize ? sizeRange.max.width : ParentSize.undefinedDimension,
            height: sizeRange.max.height.isValidForSize ? sizeRange.max.height : ParentSize
                .undefinedDimension
        )

        // Layout the child.
        let minChildSize = CGSize(
            width: horizontalPosition != .none ? 0 : sizeRange.min.width,
            height: verticalPosition != .none ? 0 : sizeRange.min.height
        )
        var sublayout = child.measure(sizeRange: SizeRange(min: minChildSize, max: sizeRange.max), parentSize: size)

        // If we have an undetermined height or width, use the child size to define the layout size.
        size = sizeRange.clamp(size: CGSize(
            width: size.width.isFinite ? size.width : sublayout.size.width,
            height: size.height.isFinite ? size.height : sublayout.size.height
        ))

        // If minimum size options are set, attempt to shrink the size to the size of the child.
        size = sizeRange.clamp(size: CGSize(
            width: min(size.width, sizingOption.contains(.minimumWidth) ? sublayout.size.width : size.width),
            height: min(size.height, sizingOption.contains(.minimumHeight) ? sublayout.size.height : size.height)
        ))

        // Compute the position for the child on each axis according to layout parameters.
        let xPosition = proportionOfAxis(for: horizontalPosition)
        let yPosition = proportionOfAxis(for: verticalPosition)

        sublayout.position = CGPoint(
            x: ((size.width - sublayout.size.width) * xPosition).roundedToPixel(),
            y: ((size.height - sublayout.size.height) * yPosition).roundedToPixel()
        )

        return ComputedLayout(element: spec, size: size, sublayouts: [sublayout])
    }

    /// 0 for none/start, 0.5 for center, 1 for end.
    static func proportionOfAxis(for position: Position) -> CGFloat {
        switch position {
        case .center: 0.5
        case .end: 1.0
        case .none, .start: 0.0
        }
    }
}
