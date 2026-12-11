import CoreGraphics
import Foundation
import KimeLayout
import Synchronization

/// A calculated collection layout: content size plus the layout attributes of every element.
public final class CollectionLayoutState<Payload: Sendable>: Sendable, LayoutAttributesProvider {
    public typealias Element = CollectionElement<Payload>

    public let context: CollectionLayoutContext<Payload>
    public let contentSize: CGSize

    private let attributesByElement: [ElementID: LayoutAttributes]
    private let pageToLayoutAttributes: PageTable<[LayoutAttributes]>
    private let unmeasuredPageToLayoutAttributes: Mutex<PageTable<[LayoutAttributes]>>

    public convenience init(context: CollectionLayoutContext<Payload>) {
        self.init(context: context, contentSize: .zero, layoutAttributes: [:])
    }

    public init(
        context: CollectionLayoutContext<Payload>,
        contentSize: CGSize,
        layoutAttributes: [ElementID: LayoutAttributes],
        isMeasured: (ElementID, LayoutAttributes) -> Bool = { _, _ in false }
    ) {
        self.context = context
        self.contentSize = contentSize
        attributesByElement = layoutAttributes
        let pageSize = context.viewportSize
        pageToLayoutAttributes = PageTable(
            layoutAttributes: layoutAttributes.values,
            contentSize: contentSize,
            pageSize: pageSize
        )
        let unmeasured = layoutAttributes.filter { !isMeasured($0.key, $0.value) }.values
        unmeasuredPageToLayoutAttributes = Mutex(PageTable(
            layoutAttributes: unmeasured,
            contentSize: contentSize,
            pageSize: pageSize
        ))
    }

    public convenience init(
        context: CollectionLayoutContext<Payload>,
        contentSize: CGSize,
        frames: [(element: Element, frame: CGRect)],
        isMeasured: (ElementID, LayoutAttributes) -> Bool = { _, _ in false }
    ) {
        var attributes: [ElementID: LayoutAttributes] = [:]
        for (element, frame) in frames {
            guard let indexPath = context.elements.indexPath(element: element) else { continue }
            attributes[element.id] = if let kind = element.supplementaryElementKind {
                .supplementary(kind: kind, indexPath: indexPath, frame: frame)
            } else {
                .cell(indexPath: indexPath, frame: frame)
            }
        }
        self.init(context: context, contentSize: contentSize, layoutAttributes: attributes, isMeasured: isMeasured)
    }

    package convenience init(
        context: CollectionLayoutContext<Payload>,
        layout: ComputedLayout,
        element: (ComputedLayout) -> Element?,
        isMeasured: (ElementID, LayoutAttributes) -> Bool = { _, _ in false }
    ) {
        var frames: [(element: Element, frame: CGRect)] = []
        var queue: [(layout: ComputedLayout, absolutePosition: CGPoint)] = [(layout, .zero)]
        var next = 0
        while next < queue.count {
            let (current, absolutePosition) = queue[next]
            next += 1
            if let element = element(current) {
                frames.append((element, CGRect(origin: absolutePosition, size: current.size)))
            }
            for sublayout in current.sublayouts {
                let position = sublayout.position ?? .zero
                queue.append((
                    sublayout,
                    CGPoint(x: absolutePosition.x + position.x, y: absolutePosition.y + position.y)
                ))
            }
        }
        self.init(context: context, contentSize: layout.size, frames: frames, isMeasured: isMeasured)
    }

    public var allLayoutAttributes: [LayoutAttributes] {
        Array(attributesByElement.values)
    }

    public func layoutAttributes(rect: CGRect) -> [LayoutAttributes] {
        let pageSize = context.viewportSize
        let pages = PageCoordinate.pages(intersecting: rect, contentSize: contentSize, pageSize: pageSize)
        guard !pages.isEmpty else { return [] }

        var result = Set<LayoutAttributes>()
        var ordered: [LayoutAttributes] = []
        func add(_ attributes: LayoutAttributes) {
            if result.insert(attributes).inserted {
                ordered.append(attributes)
            }
        }
        for page in pages {
            guard let attributesInPage = pageToLayoutAttributes[page], !attributesInPage.isEmpty else { continue }
            if rect.contains(page.pageRect(pageSize: pageSize)) {
                attributesInPage.forEach(add)
            } else {
                for attributes in attributesInPage where rect.intersects(attributes.frame) {
                    add(attributes)
                }
            }
        }
        return ordered
    }

    public func layoutAttributes(indexPath: IndexPath) -> LayoutAttributes? {
        context.elements.element(indexPath: indexPath).flatMap { attributesByElement[$0.id] }
    }

    public func layoutAttributes(
        supplementaryKind: String,
        indexPath: IndexPath
    ) -> LayoutAttributes? {
        context.elements.supplementaryElement(kind: supplementaryKind, indexPath: indexPath)
            .flatMap { attributesByElement[$0.id] }
    }

    public func layoutAttributes(element: Element) -> LayoutAttributes? {
        attributesByElement[element.id]
    }

    package func takeUnmeasuredLayoutAttributes(in rect: CGRect) -> PageTable<[LayoutAttributes]>? {
        let pageSize = context.viewportSize
        let contentSize = contentSize
        return unmeasuredPageToLayoutAttributes.withLock { unmeasured -> PageTable<[LayoutAttributes]>? in
            if unmeasured.isEmpty || rect.isNull || rect.isEmpty || contentSize == .zero || pageSize == .zero {
                return nil
            }
            let pagesInRect = PageCoordinate.pages(intersecting: rect, contentSize: contentSize, pageSize: pageSize)
            guard !pagesInRect.isEmpty else { return nil }

            var result = PageTable<[LayoutAttributes]>()
            for page in pagesInRect {
                guard let attributesInPage = unmeasured[page], !attributesInPage.isEmpty else { continue }
                let intersecting = rect.contains(page.pageRect(pageSize: pageSize))
                    ? attributesInPage
                    : attributesInPage.filter { rect.intersects($0.frame) }
                guard !intersecting.isEmpty else { continue }
                if intersecting.count == attributesInPage.count {
                    unmeasured.removeValue(forPage: page)
                } else {
                    unmeasured[page] = attributesInPage.filter { !intersecting.contains($0) }
                }
                result[page] = intersecting
            }
            return result.isEmpty ? nil : result
        }
    }
}
