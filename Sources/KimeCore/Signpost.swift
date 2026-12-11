import os

/// Points-of-interest signposts for Instruments (upstream `ASSignpost`).
package enum Signpost {
    /// The measured intervals.
    package enum Name: String, Sendable, CaseIterable {
        /// Allocating and laying out nodes before a collection update.
        case dataControllerBatch = "DataControllerBatch"
        /// One range-controller update pass.
        case rangeControllerUpdate = "RangeControllerUpdate"
        /// A client display callout.
        case layerDisplay = "LayerDisplay"
        /// One batch of a ``RunLoopQueue`` or ``CATransactionQueue``.
        case runLoopQueueBatch = "RunLoopQueueBatch"
        /// From the start to the end of a layout calculation.
        case calculateLayout = "CalculateLayout"
    }

    static let signposter = OSSignposter(subsystem: Log.subsystem, category: .pointsOfInterest)

    /// Runs `body` inside a signpost interval named `name`.
    package static func interval<R, E: Error>(_ name: Name, _ body: () throws(E) -> R) throws(E) -> R {
        let state = signposter.beginInterval(name.staticName)
        defer { signposter.endInterval(name.staticName, state) }
        return try body()
    }
}

private extension Signpost.Name {
    /// `OSSignposter` needs a `StaticString` interval name.
    var staticName: StaticString {
        switch self {
        case .dataControllerBatch: "DataControllerBatch"
        case .rangeControllerUpdate: "RangeControllerUpdate"
        case .layerDisplay: "LayerDisplay"
        case .runLoopQueueBatch: "RunLoopQueueBatch"
        case .calculateLayout: "CalculateLayout"
        }
    }
}
