import CoreGraphics
import KimeCore
import Synchronization

/// A node in the layout tree: the size and position of the element that created it, plus the layouts of its
/// immediate children.
public struct ComputedLayout: Sendable, Equatable, CustomStringConvertible {
    private weak var weakElement: (any LayoutElement)?
    private var retainedElement: (any LayoutElement)?

    public let elementID: ObjectIdentifier
    public let type: LayoutElementType
    public let size: CGSize
    public var position: CGPoint?
    public private(set) var sublayouts: [ComputedLayout]

    public init(element: any LayoutElement, size: CGSize, position: CGPoint? = nil, sublayouts: [ComputedLayout] = []) {
        assert(sublayouts.allSatisfy { $0.position != nil }, "Invalid position is not allowed in sublayout.")
        weakElement = element
        elementID = ObjectIdentifier(element)
        type = element.layoutElementType
        if size.isValidForSize {
            self.size = size.ceiledToPixel()
        } else {
            assertionFailure(
                "layoutSize is invalid and unsafe to provide to Core Animation! Size = \(size), element = \(element)"
            )
            self.size = .zero
        }
        self.position = position?.ceiledToPixel()
        self.sublayouts = ComputedLayout.retainsSublayoutElements
            ? sublayouts.map { $0.retainingElement() }
            : sublayouts
    }

    func retainingElement() -> ComputedLayout {
        var copy = self
        copy.retainedElement = element
        return copy
    }

    public var element: (any LayoutElement)? {
        retainedElement ?? weakElement
    }

    public var frame: CGRect {
        var origin = position ?? CGPoint(x: CGFloat.nan, y: CGFloat.nan)
        if !origin.x.isFinite {
            assert(position == nil, "Layout has an invalid position")
            origin.x = 0
        }
        if !origin.y.isFinite {
            assert(position == nil, "Layout has an invalid position")
            origin.y = 0
        }
        var adjustedSize = size
        if !adjustedSize.width.isFinite {
            assertionFailure("Layout has an invalid size")
            adjustedSize.width = 0
        }
        if !adjustedSize.height.isFinite {
            assertionFailure("Layout has an invalid size")
            adjustedSize.height = 0
        }
        return CGRect(origin: origin, size: adjustedSize)
    }

    public func frame(element: any LayoutElement) -> CGRect? {
        let id = ObjectIdentifier(element)
        return sublayouts.first { $0.elementID == id }?.frame
    }

    public func retainingSublayoutElements() -> ComputedLayout {
        var copy = self
        copy.sublayouts = sublayouts.map { $0.retainingElement() }
        return copy
    }

    package var isFlattened: Bool {
        position == nil && sublayouts.allSatisfy { $0.type == .node && $0.sublayouts.isEmpty }
    }

    public func filteredNodeLayoutTree() -> ComputedLayout {
        if isFlattened {
            return retainingSublayoutElements()
        }
        var flattenedSublayouts: [ComputedLayout] = []
        Self.appendFlattened(sublayouts, offset: .zero, to: &flattenedSublayouts)
        var layout = self
        layout.position = nil
        layout.sublayouts = flattenedSublayouts
        return layout
    }

    private static func appendFlattened(
        _ layouts: [ComputedLayout],
        offset: CGPoint,
        to result: inout [ComputedLayout]
    ) {
        for index in layouts.indices {
            let absolutePosition = offset + (layouts[index].position ?? .zero)
            if layouts[index].type == .node {
                var layout = layouts[index]
                let ceiledPosition = absolutePosition.ceiledToPixel()
                if !layout.sublayouts.isEmpty || ceiledPosition != layout.position {
                    layout.position = ceiledPosition
                    layout.sublayouts = []
                }
                layout.retainedElement = layout.element
                result.append(layout)
            } else if !layouts[index].sublayouts.isEmpty {
                appendFlattened(layouts[index].sublayouts, offset: absolutePosition, to: &result)
            }
        }
    }

    public static func == (lhs: ComputedLayout, rhs: ComputedLayout) -> Bool {
        lhs.size == rhs.size && lhs.position == rhs.position
            && lhs.elementID == rhs.elementID && lhs.sublayouts == rhs.sublayouts
    }

    public var description: String {
        var properties = ["size = {\(size.width), \(size.height)}"]
        if let element {
            properties.append("layoutElement = \(element)")
        }
        if let position {
            properties.append("position = {\(position.x), \(position.y)}")
        }
        return "<Layout; \(properties.joined(separator: "; "))>"
    }

    public var recursiveDescription: String {
        recursiveDescription(level: 0)
    }

    private func recursiveDescription(level: Int) -> String {
        let prefix = level > 0 ? String(repeating: "    |", count: level) + " " : ""
        return ([prefix + description] + sublayouts.map { $0.recursiveDescription(level: level + 1) })
            .joined(separator: "\n")
    }

    private static let retainsSublayoutElementsStorage = Atomic<Bool>(false)

    public static var retainsSublayoutElements: Bool {
        get { retainsSublayoutElementsStorage.load(ordering: .relaxed) }
        set { retainsSublayoutElementsStorage.store(newValue, ordering: .relaxed) }
    }
}
