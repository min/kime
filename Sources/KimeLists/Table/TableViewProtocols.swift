import Foundation
import KimeData
import KimeLayout
import UIKit

/// Supplies the rows of a `TableNode`. Main actor.
@MainActor public protocol TableDataSource: AnyObject {
    func sectionCount(table: TableNode) -> Int
    func rowCount(table: TableNode, section: Int) -> Int
    func cellFactory(table: TableNode, indexPath: IndexPath) -> CellFactory?
    func node(table: TableNode, indexPath: IndexPath) -> CellNode?
    func model(table: TableNode, indexPath: IndexPath) -> (any Sendable)?
    func canMoveRow(table: TableNode, indexPath: IndexPath) -> Bool
    func moveRow(table: TableNode, source: IndexPath, destination: IndexPath)
    func modelIdentifier(table: TableNode, indexPath: IndexPath) -> String?
    func indexPath(table: TableNode, modelIdentifier: String) -> IndexPath?
}

public extension TableDataSource {
    func sectionCount(table: TableNode) -> Int {
        1
    }

    func rowCount(table: TableNode, section: Int) -> Int {
        0
    }

    func cellFactory(table: TableNode, indexPath: IndexPath) -> CellFactory? {
        nil
    }

    func node(table: TableNode, indexPath: IndexPath) -> CellNode? {
        nil
    }

    func model(table: TableNode, indexPath: IndexPath) -> (any Sendable)? {
        nil
    }

    func canMoveRow(table: TableNode, indexPath: IndexPath) -> Bool {
        false
    }

    func moveRow(table: TableNode, source: IndexPath, destination: IndexPath) {}

    func modelIdentifier(table: TableNode, indexPath: IndexPath) -> String? {
        nil
    }

    func indexPath(table: TableNode, modelIdentifier: String) -> IndexPath? {
        nil
    }
}
