import Foundation
import KimeData
import KimeLayout
import UIKit

/// Supplies the cell nodes of a `CollectionNode`. Main actor.
@MainActor public protocol CollectionDataSource: AnyObject {
    func sectionCount(collection: CollectionNode) -> Int
    func itemCount(collection: CollectionNode, section: Int) -> Int
    func model(collection: CollectionNode, indexPath: IndexPath) -> (any Sendable)?
    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory?
    func node(collection: CollectionNode, indexPath: IndexPath) -> CellNode?
    func supplementaryCellFactory(collection: CollectionNode, kind: String, indexPath: IndexPath) -> CellFactory?
    func supplementaryNode(collection: CollectionNode, kind: String, indexPath: IndexPath) -> CellNode?
    func sectionContext(collection: CollectionNode, section: Int) -> (any SectionContext)?
    func supplementaryKinds(collection: CollectionNode, section: Int) -> [String]?
    func canMoveItem(collection: CollectionNode, node: CellNode) -> Bool
    func moveItem(collection: CollectionNode, source: IndexPath, destination: IndexPath)
    func modelIdentifier(collection: CollectionNode, indexPath: IndexPath) -> String?
    func indexPath(collection: CollectionNode, modelIdentifier: String) -> IndexPath?
}

public extension CollectionDataSource {
    func sectionCount(collection: CollectionNode) -> Int {
        1
    }

    func itemCount(collection: CollectionNode, section: Int) -> Int {
        0
    }

    func model(collection: CollectionNode, indexPath: IndexPath) -> (any Sendable)? {
        nil
    }

    func cellFactory(collection: CollectionNode, indexPath: IndexPath) -> CellFactory? {
        nil
    }

    func node(collection: CollectionNode, indexPath: IndexPath) -> CellNode? {
        nil
    }

    func supplementaryCellFactory(collection: CollectionNode, kind: String, indexPath: IndexPath) -> CellFactory? {
        nil
    }

    func supplementaryNode(collection: CollectionNode, kind: String, indexPath: IndexPath) -> CellNode? {
        nil
    }

    func sectionContext(collection: CollectionNode, section: Int) -> (any SectionContext)? {
        nil
    }

    func supplementaryKinds(collection: CollectionNode, section: Int) -> [String]? {
        nil
    }

    func canMoveItem(collection: CollectionNode, node: CellNode) -> Bool {
        false
    }

    func moveItem(collection: CollectionNode, source: IndexPath, destination: IndexPath) {}

    func modelIdentifier(collection: CollectionNode, indexPath: IndexPath) -> String? {
        nil
    }

    func indexPath(collection: CollectionNode, modelIdentifier: String) -> IndexPath? {
        nil
    }
}

/// A data source that provides some items as UIKit cells.
@MainActor public protocol CollectionDataSourceInterop: CollectionDataSource {
    func cell(collectionView: UICollectionView, indexPath: IndexPath) -> UICollectionViewCell
    func supplementaryView(
        collectionView: UICollectionView,
        kind: String,
        indexPath: IndexPath
    ) -> UICollectionReusableView?
    static var dequeuesCellsForNodeBackedItems: Bool { get }
}

public extension CollectionDataSourceInterop {
    func supplementaryView(
        collectionView: UICollectionView,
        kind: String,
        indexPath: IndexPath
    ) -> UICollectionReusableView? {
        nil
    }

    static var dequeuesCellsForNodeBackedItems: Bool {
        false
    }
}

/// Receives UIKit display callbacks for interop cells.
@MainActor public protocol CollectionDelegateInterop: AnyObject {
    func willDisplay(collectionView: UICollectionView, cell: UICollectionViewCell, indexPath: IndexPath)
    func didEndDisplaying(collectionView: UICollectionView, cell: UICollectionViewCell, indexPath: IndexPath)
    func willDisplay(
        collectionView: UICollectionView,
        supplementaryView: UICollectionReusableView,
        kind: String,
        indexPath: IndexPath
    )
    func didEndDisplaying(
        collectionView: UICollectionView,
        supplementaryView: UICollectionReusableView,
        kind: String,
        indexPath: IndexPath
    )
}

public extension CollectionDelegateInterop {
    func willDisplay(collectionView: UICollectionView, cell: UICollectionViewCell, indexPath: IndexPath) {}
    func didEndDisplaying(collectionView: UICollectionView, cell: UICollectionViewCell, indexPath: IndexPath) {}
    func willDisplay(
        collectionView: UICollectionView,
        supplementaryView: UICollectionReusableView,
        kind: String,
        indexPath: IndexPath
    ) {}
    func didEndDisplaying(
        collectionView: UICollectionView,
        supplementaryView: UICollectionReusableView,
        kind: String,
        indexPath: IndexPath
    ) {}
}

/// Options for processing updates and managing collection cells.
public struct CellLayoutMode: OptionSet, Sendable, Hashable {
    public static let none: CellLayoutMode = []
    public static let alwaysSync = CellLayoutMode(rawValue: 1 << 1)
    public static let alwaysAsync = CellLayoutMode(rawValue: 1 << 2)
    public static let alwaysReloadData = CellLayoutMode(rawValue: 1 << 5)
    public static let disableRangeController = CellLayoutMode(rawValue: 1 << 6)
    public static let serializeNodeCreation = CellLayoutMode(rawValue: 1 << 8)
    public static let alwaysBatchUpdateSectionReload = CellLayoutMode(rawValue: 1 << 9)

    public let rawValue: UInt16

    public init(rawValue: UInt16) {
        self.rawValue = rawValue
    }
}
