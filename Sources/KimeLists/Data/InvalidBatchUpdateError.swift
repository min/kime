import Foundation
import KimeData

/// A batch update whose changes do not match the data source's old and new item counts.
public struct InvalidBatchUpdateError: Error, Sendable, CustomStringConvertible {
    /// The validation failure from KimeData.
    package let reason: HierarchyChangeSetError

    /// The type name of the data source responsible for the counts, if known.
    public let dataSourceTypeName: String?

    package init(reason: HierarchyChangeSetError, dataSourceTypeName: String?) {
        self.reason = reason
        self.dataSourceTypeName = dataSourceTypeName
    }

    /// The validation message, prefixed with the data source type when known.
    public var message: String {
        guard let dataSourceTypeName else { return reason.description }
        return "\(dataSourceTypeName): \(reason.description)"
    }

    public var description: String {
        message
    }
}

/// Receives an invalid completion-handler batch update so the list can recover by reloading.
public typealias InvalidBatchUpdateHandler = @MainActor (InvalidBatchUpdateError) -> Void
