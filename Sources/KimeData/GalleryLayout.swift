import CoreGraphics
import Foundation
import KimeCore
import KimeLayout
import Synchronization

/// The inputs of a gallery layout (upstream `_ASCollectionGalleryLayoutInfo`), passed as a layout
/// context's `additionalInfo`.
package struct GalleryLayoutInfo: Sendable, Hashable {
    /// The fixed size of every item.
    package var itemSize: CGSize
    /// Minimum spacing between lines: rows when scrolling vertically, columns when scrolling horizontally.
    package var minimumLineSpacing: CGFloat
    /// Minimum spacing between items in a line.
    package var minimumInteritemSpacing: CGFloat
    /// Margins around the content.
    package var sectionInset: ContentInsets

    package init(
        itemSize: CGSize,
        minimumLineSpacing: CGFloat = 0,
        minimumInteritemSpacing: CGFloat = 0,
        sectionInset: ContentInsets = .zero
    ) {
        self.itemSize = itemSize
        self.minimumLineSpacing = minimumLineSpacing
        self.minimumInteritemSpacing = minimumInteritemSpacing
        self.sectionInset = sectionInset
    }
}

/// Arranges equally sized items into wrapped lines without measuring them
/// (upstream `+[ASCollectionGalleryLayoutDelegate calculateLayoutWithContext:]`).
///
/// As upstream, a wrapping `StackLayout` places fixed-size placeholder items (one per item
/// element): horizontal when scrolling vertically, vertical when scrolling horizontally, with
/// `minimumInteritemSpacing` as spacing, `minimumLineSpacing` as line spacing, and start
/// justification, item alignment and content alignment. It is wrapped in an `InsetLayout` when
/// `sectionInset` is not zero, laid out within `SizeRange.fitting(viewportSize:scrollableDirections:)`,
/// and the resulting layout tree becomes the layout attributes. Sizes and positions are therefore
/// the stack engine's, including its pixel rounding.
/// Supplementary elements are not supported. The UIKit-facing delegate class lives in KimeLists.
package enum GalleryLayout {
    /// The layout for `context`, whose `additionalInfo` must be a `GalleryLayoutInfo`. Returns an
    /// empty layout if it is missing, its item size is zero, or there are no items.
    ///
    /// - Precondition: `context.scrollableDirections` is vertical or horizontal, not both.
    package static func calculateLayout<Payload>(context: CollectionLayoutContext<Payload>)
        -> CollectionLayoutState<Payload> {
        let directions = context.scrollableDirections
        // Upstream `-initWithScrollableDirections:`: vertical or horizontal, but not both.
        precondition(
            directions.containsVerticalDirection != directions.containsHorizontalDirection,
            "Scrollable directions must be either vertical or horizontal, but not both"
        )

        guard let info = context.additionalInfo as? GalleryLayoutInfo, info.itemSize != .zero else {
            return CollectionLayoutState(context: context)
        }
        let children = context.elements.itemElements.map { GalleryLayoutItem(
            itemSize: info.itemSize,
            collectionElement: $0
        ) }
        guard !children.isEmpty else {
            return CollectionLayoutState(context: context)
        }

        // Use a stack spec to calculate the content size and frames of all elements without
        // actually measuring each element.
        let stackSpec = StackLayout(
            direction: directions.containsVerticalDirection ? .horizontal : .vertical,
            spacing: info.minimumInteritemSpacing,
            justifyContent: .start,
            alignItems: .start,
            flexWrap: .wrap,
            alignContent: .start,
            lineSpacing: info.minimumLineSpacing,
            children: children
        )
        stackSpec.isConcurrent = true

        var finalSpec: any LayoutContainer = stackSpec
        let inset = info.sectionInset
        if inset != .zero {
            finalSpec = InsetLayout(
                insets: LayoutInsets(top: inset.top, left: inset.left, bottom: inset.bottom, right: inset.right),
                child: stackSpec
            )
        }

        let sizeRange = SizeRange.fitting(viewportSize: context.viewportSize, scrollableDirections: directions)
        // `Layout` holds its element weakly; the spec keeps the placeholder items alive during the walk.
        return withExtendedLifetime(finalSpec) {
            let layout = finalSpec.measure(sizeRange: sizeRange)
            return CollectionLayoutState(context: context, layout: layout) { sublayout in
                (sublayout.element as? GalleryLayoutItem<Payload>)?.collectionElement
            }
        }
    }
}

/// A fixed-size placeholder for one item element in the gallery's stack (upstream `_ASGalleryLayoutItem`).
final class GalleryLayoutItem<Payload: Sendable>: LayoutElement {
    let itemSize: CGSize
    let collectionElement: CollectionElement<Payload>
    let style = LayoutStyle()
    private let traits = Mutex(TraitCollection.default)

    init(itemSize: CGSize, collectionElement: CollectionElement<Payload>) {
        assert(itemSize != .zero, "Item size should not be zero")
        self.itemSize = itemSize
        self.collectionElement = collectionElement
    }

    /// Upstream reports a layout container, so the item never counts as a node when flattening.
    var layoutElementType: LayoutElementType {
        .layoutContainer
    }

    var sublayoutElements: [any LayoutElement] {
        []
    }

    var traitCollection: TraitCollection {
        get { traits.withLock { $0 } }
        set { traits.withLock { $0 = newValue } }
    }

    func computeLayout(sizeRange: SizeRange) -> ComputedLayout {
        assert(
            itemSize == sizeRange.clamp(size: itemSize),
            "Item size \(itemSize) can't fit within the bounds of constrained size \(sizeRange)"
        )
        return ComputedLayout(element: self, size: itemSize)
    }
}
