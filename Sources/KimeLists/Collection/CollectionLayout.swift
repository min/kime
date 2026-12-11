import Foundation
import KimeCore
import KimeData
import KimeLayout
import Synchronization
import UIKit

/// Calculates whole collection layouts off the main thread.
public protocol CollectionLayoutDelegate: AnyObject, Sendable {
    nonisolated var scrollableDirections: ScrollDirection { get }
    @MainActor func additionalInfo(elements: CellElementMap) -> (any Hashable & Sendable)?
    nonisolated static func calculateLayout(context: CellLayoutContext) -> CellLayoutState
}

public extension CollectionLayoutDelegate {
    @MainActor func additionalInfo(elements: CellElementMap) -> (any Hashable & Sendable)? {
        nil
    }
}

/// The `UICollectionViewLayout` that hosts layouts calculated by a `CollectionLayoutDelegate`.
public final class CollectionLayout: UICollectionViewLayout {
    public let layoutDelegate: any CollectionLayoutDelegate
    public package(set) weak var collectionNode: CollectionNode?

    package let layoutCache = CollectionLayoutCache<CellElementPayload>()
    package private(set) var currentLayout: CellLayoutState?

    public init(layoutDelegate: any CollectionLayoutDelegate) {
        self.layoutDelegate = layoutDelegate
        super.init()
    }

    @available(*, unavailable) public required init?(coder: NSCoder) {
        fatalError("CollectionLayout is created in code")
    }

    // MARK: UICollectionViewLayout

    public override func prepare() {
        super.prepare()
        let context = layoutContext(with: collectionNode?.visibleElements ?? CellElementMap())
        if let currentLayout, currentLayout.context == context {
            return
        }
        currentLayout = layoutCache.layout(for: context)
            ?? Self.calculateLayout(context: context, delegateType: type(of: layoutDelegate), cache: layoutCache)
    }

    public override func invalidateLayout() {
        super.invalidateLayout()
        if let currentLayout {
            layoutCache.removeLayout(for: currentLayout.context)
            self.currentLayout = nil
        }
    }

    public override var collectionViewContentSize: CGSize {
        currentLayout?.contentSize ?? .zero
    }

    public override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard !rect.isEmpty, let layout = currentLayout else { return nil }
        let measureRect = CollectionLayoutMeasurement.measureRect(
            for: rect,
            scrollableDirections: layout.context.scrollableDirections
        )
        Self.measureElements(in: measureRect, blockingRect: rect, layout: layout)

        let elements = layout.context.elements
        return layout.layoutAttributes(rect: rect).map { attributes in
            if let element = elements.element(attributes: attributes) {
                Self.setSize(attributes.frame.size, to: element)
            }
            return Self.uiKitAttributes(attributes)
        }
    }

    public override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard let layout = currentLayout,
              let element = layout.context.elements.element(indexPath: indexPath),
              let attributes = layout.layoutAttributes(element: element) else { return nil }
        return attributesMeasuringNode(attributes, element: element)
    }

    public override func layoutAttributesForSupplementaryView(
        ofKind elementKind: String,
        at indexPath: IndexPath
    ) -> UICollectionViewLayoutAttributes? {
        guard let layout = currentLayout,
              let element = layout.context.elements.supplementaryElement(kind: elementKind, indexPath: indexPath),
              let attributes = layout.layoutAttributes(element: element) else { return nil }
        return attributesMeasuringNode(attributes, element: element)
    }

    public override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool {
        Self.boundsSize(for: collectionNode) != newBounds.size
    }

    // MARK: Internals

    nonisolated package static func measureElements(in rect: CGRect, blockingRect: CGRect, layout: CellLayoutState) {
        let (blocking, nonBlocking) = CollectionLayoutMeasurement.elementsToMeasure(
            in: rect,
            blockingRect: blockingRect,
            layout: layout
        )
        let elements = layout.context.elements
        if !blocking.isEmpty {
            ParallelDispatch.apply(iterations: blocking.count) { index in
                measureNode(for: blocking[index], in: elements)
            }
        }
        if !nonBlocking.isEmpty {
            ParallelDispatch.async(iterations: nonBlocking.count) { index in
                measureNode(for: nonBlocking[index], in: elements)
            }
        }
    }

    nonisolated private static func measureNode(for attributes: LayoutAttributes, in elements: CellElementMap) {
        let element = if let kind = attributes.representedElementKind {
            elements.supplementaryElement(kind: kind, indexPath: attributes.indexPath)
        } else {
            elements.element(indexPath: attributes.indexPath)
        }
        guard let node = element?.node else { return }
        let expectedSize = attributes.frame.size
        if expectedSize != node.measuredSize {
            _ = node.measure(sizeRange: SizeRange(size: expectedSize))
        }
    }

    package static func uiKitAttributes(_ attributes: LayoutAttributes) -> UICollectionViewLayoutAttributes {
        let result = switch attributes.category {
        case .cell:
            UICollectionViewLayoutAttributes(forCellWith: attributes.indexPath)
        case .supplementaryView:
            UICollectionViewLayoutAttributes(
                forSupplementaryViewOfKind: attributes.representedElementKind ?? "",
                with: attributes.indexPath
            )
        case .decorationView:
            UICollectionViewLayoutAttributes(
                forDecorationViewOfKind: attributes.representedElementKind ?? "",
                with: attributes.indexPath
            )
        }
        result.frame = attributes.frame
        return result
    }

    private func attributesMeasuringNode(
        _ attributes: LayoutAttributes,
        element: CellElement
    ) -> UICollectionViewLayoutAttributes {
        let node = element.node
        let elementSize = attributes.frame.size
        if elementSize != node.measuredSize {
            _ = node.measure(sizeRange: SizeRange(size: elementSize))
        }
        Self.setSize(elementSize, to: element)
        return Self.uiKitAttributes(attributes)
    }

    private static func setSize(_ size: CGSize, to element: CellElement) {
        let node = element.node
        if node.frame.size != size {
            node.frame = CGRect(origin: .zero, size: size)
        }
    }

    nonisolated private static func calculateLayout(
        context: CellLayoutContext,
        delegateType: any CollectionLayoutDelegate.Type,
        cache: CollectionLayoutCache<CellElementPayload>
    ) -> CellLayoutState {
        let layout = delegateType.calculateLayout(context: context)
        cache.setLayout(layout, for: context)
        let initialRect = CGRect(origin: context.initialContentOffset, size: context.viewportSize)
        let measureRect = CollectionLayoutMeasurement.measureRect(
            for: initialRect,
            scrollableDirections: context.scrollableDirections
        )
        measureElements(in: measureRect, blockingRect: measureRect, layout: layout)
        return layout
    }

    private static func boundsSize(for collectionNode: CollectionNode?) -> CGSize {
        guard let collectionNode else { return .zero }
        return collectionNode.isLoaded ? collectionNode.view.bounds.size : collectionNode.bounds.size
    }
}

extension CollectionLayout: DataControllerLayoutDelegate {
    package func layoutContext(with elements: CellElementMap) -> CellLayoutContext {
        let delegateID = ObjectIdentifier(type(of: layoutDelegate))
        guard let collectionNode else {
            return CellLayoutContext(
                viewportSize: .zero,
                initialContentOffset: .zero,
                scrollableDirections: [],
                elements: CellElementMap(),
                layoutDelegateID: delegateID,
                additionalInfo: nil
            )
        }
        let scrollableDirections = layoutDelegate.scrollableDirections
        let inset = collectionNode.contentInset
        let viewportSize = CollectionLayoutMeasurement.viewportSize(
            boundsSize: Self.boundsSize(for: collectionNode),
            contentInset: ContentInsets(top: inset.top, left: inset.left, bottom: inset.bottom, right: inset.right),
            scrollableDirections: scrollableDirections
        )
        return CellLayoutContext(
            viewportSize: viewportSize,
            initialContentOffset: collectionNode.contentOffset,
            scrollableDirections: scrollableDirections,
            elements: elements,
            layoutDelegateID: delegateID,
            additionalInfo: layoutDelegate.additionalInfo(elements: elements)
        )
    }

    package var layoutCalculation: @Sendable (CellLayoutContext) -> CellLayoutState {
        let delegateType = type(of: layoutDelegate)
        let cache = layoutCache
        return { context in
            CollectionLayout.calculateLayout(context: context, delegateType: delegateType, cache: cache)
        }
    }
}

// MARK: - Gallery

/// Lays out same-sized items in rows (vertical) or columns (horizontal) with KimeData's `GalleryLayout`.
public final class CollectionGalleryLayoutDelegate: CollectionLayoutDelegate {
    private struct Providers: Sendable {
        var itemSize: (@MainActor @Sendable (CellElementMap) -> CGSize)?
        var minimumLineSpacing: (@MainActor @Sendable (CellElementMap) -> CGFloat)?
        var minimumInteritemSpacing: (@MainActor @Sendable (CellElementMap) -> CGFloat)?
        var sectionInset: (@MainActor @Sendable (CellElementMap) -> UIEdgeInsets)?
    }

    public let scrollableDirections: ScrollDirection
    private let providers = Mutex(Providers())

    public init(scrollableDirections: ScrollDirection) {
        self.scrollableDirections = scrollableDirections
    }

    public var itemSizeProvider: (@MainActor @Sendable (CellElementMap) -> CGSize)? {
        get { providers.withLock { $0.itemSize } }
        set { providers.withLock { $0.itemSize = newValue } }
    }

    public var minimumLineSpacingProvider: (@MainActor @Sendable (CellElementMap) -> CGFloat)? {
        get { providers.withLock { $0.minimumLineSpacing } }
        set { providers.withLock { $0.minimumLineSpacing = newValue } }
    }

    public var minimumInteritemSpacingProvider: (@MainActor @Sendable (CellElementMap) -> CGFloat)? {
        get { providers.withLock { $0.minimumInteritemSpacing } }
        set { providers.withLock { $0.minimumInteritemSpacing = newValue } }
    }

    public var sectionInsetProvider: (@MainActor @Sendable (CellElementMap) -> UIEdgeInsets)? {
        get { providers.withLock { $0.sectionInset } }
        set { providers.withLock { $0.sectionInset = newValue } }
    }

    @MainActor public func additionalInfo(elements: CellElementMap) -> (any Hashable & Sendable)? {
        let current = providers.withLock { $0 }
        guard let itemSizeProvider = current.itemSize else { return nil }
        let inset = current.sectionInset?(elements) ?? .zero
        return GalleryLayoutInfo(
            itemSize: itemSizeProvider(elements),
            minimumLineSpacing: current.minimumLineSpacing?(elements) ?? 0,
            minimumInteritemSpacing: current.minimumInteritemSpacing?(elements) ?? 0,
            sectionInset: ContentInsets(top: inset.top, left: inset.left, bottom: inset.bottom, right: inset.right)
        )
    }

    public static func calculateLayout(context: CellLayoutContext) -> CellLayoutState {
        GalleryLayout.calculateLayout(context: context)
    }
}

// MARK: - Flow

/// Lays out items like a flow layout without supplementary views: a wrapping stack along the non-scrolling axis.
public final class CollectionFlowLayoutDelegate: CollectionLayoutDelegate {
    public let scrollableDirections: ScrollDirection

    public init(scrollableDirections: ScrollDirection = .vertical) {
        self.scrollableDirections = scrollableDirections
    }

    public static func calculateLayout(context: CellLayoutContext) -> CellLayoutState {
        let children: [CellNode] = context.elements.itemElements.map(\.node)
        guard !children.isEmpty else { return CellLayoutState(context: context) }
        let stackSpec = StackLayout(
            direction: .horizontal,
            spacing: 0,
            justifyContent: .start,
            alignItems: .start,
            flexWrap: .wrap,
            alignContent: .start,
            lineSpacing: 0,
            children: children
        )
        stackSpec.isConcurrent = true
        let sizeRange = SizeRange.fitting(
            viewportSize: context.viewportSize,
            scrollableDirections: context.scrollableDirections
        )
        return withExtendedLifetime((stackSpec, children)) {
            let layout = stackSpec.measure(sizeRange: sizeRange)
            return CellLayoutState(context: context, layout: layout) { sublayout in
                (sublayout.element as? CellNode)?.collectionElement
            }
        }
    }
}
