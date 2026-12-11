import CoreGraphics
import Foundation
import KimeCore
import KimeLayout

/// Insets of a section or scroll view content. Defined here so KimeData needs no UIKit.
public struct ContentInsets: Sendable, Hashable {
    public var top: CGFloat
    public var left: CGFloat
    public var bottom: CGFloat
    public var right: CGFloat

    public init(top: CGFloat, left: CGFloat, bottom: CGFloat, right: CGFloat) {
        self.top = top
        self.left = left
        self.bottom = bottom
        self.right = right
    }

    public static let zero = ContentInsets(top: 0, left: 0, bottom: 0, right: 0)
}

/// Everything a collection layout calculation may use.  Two contexts are equal when viewport size,
/// scrollable directions, element map version, layout delegate and additional info are equal.
/// `initialContentOffset` is not compared.
public struct CollectionLayoutContext<Payload: Sendable>: Sendable, Hashable {
    public let viewportSize: CGSize
    public let initialContentOffset: CGPoint
    public let scrollableDirections: ScrollDirection
    public let elements: ElementMap<Payload>
    /// Identifies the layout delegate type that calculates the layout.
    public let layoutDelegateID: ObjectIdentifier?
    /// Extra input for the calculation; must implement equality and hashing.
    public let additionalInfo: (any Hashable & Sendable)?

    public init(
        viewportSize: CGSize,
        initialContentOffset: CGPoint,
        scrollableDirections: ScrollDirection,
        elements: ElementMap<Payload>,
        layoutDelegateID: ObjectIdentifier? = nil,
        additionalInfo: (any Hashable & Sendable)? = nil
    ) {
        self.viewportSize = viewportSize
        self.initialContentOffset = initialContentOffset
        self.scrollableDirections = scrollableDirections
        self.elements = elements
        self.layoutDelegateID = layoutDelegateID
        self.additionalInfo = additionalInfo
    }

    public static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.viewportSize == rhs.viewportSize
            && lhs.scrollableDirections == rhs.scrollableDirections
            && lhs.elements.version == rhs.elements.version
            && lhs.layoutDelegateID == rhs.layoutDelegateID
            && lhs.additionalInfo.map { AnyHashable($0) } == rhs.additionalInfo.map { AnyHashable($0) }
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(viewportSize.width)
        hasher.combine(viewportSize.height)
        hasher.combine(scrollableDirections)
        hasher.combine(elements.version)
        hasher.combine(layoutDelegateID)
        hasher.combine(additionalInfo.map { AnyHashable($0) })
    }
}

public extension SizeRange {
    /// The size range a collection layout is calculated within: unconstrained, except that each axis the
    /// layout cannot scroll along is fixed to the viewport.
    static func fitting(viewportSize: CGSize, scrollableDirections: ScrollDirection) -> SizeRange {
        var sizeRange = SizeRange.unconstrained
        if !scrollableDirections.containsVerticalDirection {
            sizeRange.min.height = viewportSize.height
            sizeRange.max.height = viewportSize.height
        }
        if !scrollableDirections.containsHorizontalDirection {
            sizeRange.min.width = viewportSize.width
            sizeRange.max.width = viewportSize.width
        }
        return sizeRange
    }
}
