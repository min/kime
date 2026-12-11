import KimeCore
import KimeLayout

// Upstream: Private/Layout/ASLayoutElementPrivate.h / ASLayoutElement.mm (`ASLayoutElementContext`,
// `ASLayoutElementPushContext`, `ASLayoutElementGetCurrentContext`, `ASLayoutElementPopContext`).
// Moved here from KimeLayout because only the node's layout uses it.
//
// Group: L (layout).

/// Per-measurement context: the id of the layout transition the measurement belongs to
/// (upstream `ASLayoutElementContext`, a thread-local stack). A task-local replaces the stack, so
/// the context follows async measurement.
package enum LayoutElementContext {
    /// Upstream `ASLayoutElementContextInvalidTransitionID`.
    package static let invalidTransitionID: Int32 = 0
    /// Upstream `ASLayoutElementContextDefaultTransitionID`.
    package static let defaultTransitionID: Int32 = 1

    /// The transition id of the current measurement (`invalidTransitionID` outside one).
    @TaskLocal package static var transitionID: Int32 = invalidTransitionID

    /// Runs `body` with `transitionID` set (upstream push/pop).
    package static func withTransitionID<R>(_ transitionID: Int32, _ body: () throws -> R) rethrows -> R {
        try $transitionID.withValue(transitionID, operation: body)
    }
}
