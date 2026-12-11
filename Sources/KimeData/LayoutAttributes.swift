import CoreGraphics
import Foundation

/// What a layout attributes value represents.
public enum ElementCategory: Sendable, Hashable {
    case cell
    case supplementaryView
    case decorationView
}

/// The fields of `UICollectionViewLayoutAttributes` that the data layer needs.
///
/// Equality compares every field; hashing uses the element identity fields (category, kind, index path).
public struct LayoutAttributes: Sendable, Hashable {
    public var frame: CGRect
    public var indexPath: IndexPath
    public var category: ElementCategory
    /// The supplementary or decoration kind; `nil` for cells.
    public var representedElementKind: String?
    /// Whether `transform3D` is the identity. Range selection keeps transformed attributes even when
    /// their frame lies outside the range.
    public var isTransformIdentity: Bool

    public init(
        frame: CGRect,
        indexPath: IndexPath,
        category: ElementCategory,
        representedElementKind: String? = nil,
        isTransformIdentity: Bool = true
    ) {
        self.frame = frame
        self.indexPath = indexPath
        self.category = category
        self.representedElementKind = representedElementKind
        self.isTransformIdentity = isTransformIdentity
    }

    /// Attributes for the cell at `indexPath`.
    public static func cell(indexPath: IndexPath, frame: CGRect) -> LayoutAttributes {
        LayoutAttributes(frame: frame, indexPath: indexPath, category: .cell)
    }

    /// Attributes for the supplementary element of `kind` at `indexPath`.
    public static func supplementary(kind: String, indexPath: IndexPath, frame: CGRect) -> LayoutAttributes {
        LayoutAttributes(frame: frame, indexPath: indexPath, category: .supplementaryView, representedElementKind: kind)
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(category)
        hasher.combine(representedElementKind)
        hasher.combine(indexPath)
    }
}
