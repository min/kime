import CoreGraphics
import KimeCore
import Synchronization

/// Positions a corner element relative to a child element, centered on one of the child's corners. Both
/// elements should have a valid preferred size.
public final class CornerLayout: LayoutContainer {
    /// The corner the corner element is placed on.
    public enum Location: Sendable, Equatable {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    static let baseIndex = 0
    static let cornerIndex = 1

    struct Configuration: Sendable {
        var cornerLocation: Location
        var offset: CGPoint = .zero
        var wrapsCorner = false
    }

    public let core = LayoutContainerCore()
    let configuration: Mutex<Configuration>

    /// - Parameters:
    ///   - child: Laid out to determine the size of this container.
    ///   - corner: Laid out on a corner of the child.
    ///   - location: Which corner.
    public init(child: any LayoutElement, corner: any LayoutElement, location: Location) {
        configuration = Mutex(Configuration(cornerLocation: location))
        self.child = child
        self.corner = corner
    }

    /// The element that determines the container's size.
    public var child: any LayoutElement {
        get { child(index: Self.baseIndex)! }
        set { set(child: newValue, index: Self.baseIndex) }
    }

    /// The element placed on the child's corner.
    public var corner: any LayoutElement {
        get { child(index: Self.cornerIndex)! }
        set { set(child: newValue, index: Self.cornerIndex) }
    }

    /// Which corner of the child the corner element is centered on.
    public var cornerLocation: Location {
        get { configuration.withLock { $0.cornerLocation } }
        set { configuration.withLock { $0.cornerLocation = newValue } }
    }

    /// Offset from the default corner position. Default `.zero`.
    public var offset: CGPoint {
        get { configuration.withLock { $0.offset } }
        set { configuration.withLock { $0.offset = newValue } }
    }

    /// Whether the container's size is the union of child and corner (true) or the child's only (false,
    /// default). When wrapping, both sublayouts are shifted so the union starts at the origin.
    public var wrapsCorner: Bool {
        get { configuration.withLock { $0.wrapsCorner } }
        set { configuration.withLock { $0.wrapsCorner = newValue } }
    }

    public func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        let size = CGSize(
            width: sizeRange.max.width.isValidForSize ? sizeRange.max.width : ParentSize.undefinedDimension,
            height: sizeRange.max.height.isValidForSize ? sizeRange.max.height : ParentSize
                .undefinedDimension
        )

        let child = child
        let corner = corner
        let configuration = configuration.withLock { $0 }

        // Element validation.
        Self.validate(child)
        Self.validate(corner)

        var childFrame = CGRect.zero
        var cornerFrame = CGRect.zero

        // Layout child.
        var childLayout = child.measure(sizeRange: sizeRange, parentSize: size)
        childFrame.size = childLayout.size

        // Layout corner.
        var cornerLayout = corner.measure(sizeRange: sizeRange, parentSize: size)
        cornerFrame.size = cornerLayout.size

        // Calculate and update the corner's position.
        cornerFrame.origin = Self.cornerOrigin(
            in: childFrame, cornerSize: cornerFrame.size, location: configuration.cornerLocation,
            offset: configuration.offset
        )

        // Calculate size.
        var frame = childFrame
        if configuration.wrapsCorner {
            frame = childFrame.union(cornerFrame)
            frame.size = sizeRange.clamp(size: frame.size)
        }

        // Shift sublayouts' positions if they are off the bounds.
        if frame.origin.x != 0 {
            let deltaX = frame.origin.x
            childFrame.origin.x -= deltaX
            cornerFrame.origin.x -= deltaX
        }
        if frame.origin.y != 0 {
            let deltaY = frame.origin.y
            childFrame.origin.y -= deltaY
            cornerFrame.origin.y -= deltaY
        }

        childLayout.position = childFrame.origin
        cornerLayout.position = cornerFrame.origin

        return ComputedLayout(element: self, size: frame.size, sublayouts: [childLayout, cornerLayout])
    }

    /// Asserts on an invalid, negative preferred size.
    private static func validate(_ element: any LayoutElement) {
        // Reading preferredSize requires absolute dimensions.
        let preferredSize = element.style.preferredSize
        if preferredSize != .zero, !preferredSize.isValidForSize, preferredSize.width < 0 || preferredSize.height < 0 {
            assertionFailure(
                "[CornerLayout]: Should give a valid preferredSize value for \(element) before corner's position calculation."
            )
        }
    }

    /// Origin of a corner of `cornerSize` on `location` of `baseFrame`, plus `offset`.
    static func cornerOrigin(in baseFrame: CGRect, cornerSize: CGSize, location: Location, offset: CGPoint) -> CGPoint {
        let baseOrigin = baseFrame.origin
        let baseSize = baseFrame.size
        var cornerOrigin = CGPoint.zero
        switch location {
        case .topLeft:
            cornerOrigin.x = baseOrigin.x - cornerSize.width / 2
            cornerOrigin.y = baseOrigin.y - cornerSize.height / 2
        case .topRight:
            cornerOrigin.x = baseOrigin.x + baseSize.width - cornerSize.width / 2
            cornerOrigin.y = baseOrigin.y - cornerSize.height / 2
        case .bottomLeft:
            cornerOrigin.x = baseOrigin.x - cornerSize.width / 2
            cornerOrigin.y = baseOrigin.y + baseSize.height - cornerSize.height / 2
        case .bottomRight:
            cornerOrigin.x = baseOrigin.x + baseSize.width - cornerSize.width / 2
            cornerOrigin.y = baseOrigin.y + baseSize.height - cornerSize.height / 2
        }
        cornerOrigin.x += offset.x
        cornerOrigin.y += offset.y
        return cornerOrigin
    }
}
