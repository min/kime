import CoreGraphics
import Synchronization

/// Lays out a single child and centers it within the container's bounds. `RelativeLayout` offers all of this and
/// more.
public final class CenterLayout: LayoutContainer {
    /// How the child is centered. The empty set places the child at {0, 0}.
    public struct CenteringOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) {
            self.rawValue = rawValue
        }

        public static let x = CenteringOptions(rawValue: 1 << 0)
        public static let y = CenteringOptions(rawValue: 1 << 1)
        public static let xy: CenteringOptions = [.x, .y]
    }

    /// How much space the container takes up. The empty set takes the maximum size possible.
    public struct SizingOptions: OptionSet, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) {
            self.rawValue = rawValue
        }

        public static let minimumX = SizingOptions(rawValue: 1 << 0)
        public static let minimumY = SizingOptions(rawValue: 1 << 1)
        public static let minimumXY: SizingOptions = [.minimumX, .minimumY]
    }

    struct Configuration: Sendable {
        var centeringOptions: CenteringOptions
        var sizingOptions: SizingOptions
    }

    public let core = LayoutContainerCore()
    let configuration: Mutex<Configuration>

    public init(centeringOptions: CenteringOptions, sizingOptions: SizingOptions = [], child: any LayoutElement) {
        configuration = Mutex(Configuration(centeringOptions: centeringOptions, sizingOptions: sizingOptions))
        self.child = child
    }

    public var centeringOptions: CenteringOptions {
        get { configuration.withLock { $0.centeringOptions } }
        set {
            assert(isMutable, "Cannot set properties when layout spec is not mutable")
            configuration.withLock { $0.centeringOptions = newValue }
        }
    }

    public var sizingOptions: SizingOptions {
        get { configuration.withLock { $0.sizingOptions } }
        set {
            assert(isMutable, "Cannot set properties when layout spec is not mutable")
            configuration.withLock { $0.sizingOptions = newValue }
        }
    }

    /// `.center` when centering on X, otherwise `.none`.
    public var horizontalPosition: RelativeLayout.Position {
        centeringOptions.contains(.x) ? .center : .none
    }

    /// `.center` when centering on Y, otherwise `.none`.
    public var verticalPosition: RelativeLayout.Position {
        centeringOptions.contains(.y) ? .center : .none
    }

    public func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        RelativeLayout.calculateLayout(
            spec: self, child: child, horizontalPosition: horizontalPosition, verticalPosition: verticalPosition,
            sizingOption: RelativeLayout.SizingOption(rawValue: sizingOptions.rawValue),
            sizeRange: sizeRange
        )
    }
}
