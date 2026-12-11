import KimeCore
import UIKit

package extension Node {
    /// Whether the view ever had a gesture recognizer attached.
    nonisolated var viewEverHadAGestureRecognizerAttached: Bool {
        withLock { storage._flags.viewEverHadAGestureRecognizerAttached }
    }

    /// Records that a gesture recognizer was attached; called by `NodeView`.
    @MainActor func nodeViewDidAddGestureRecognizer() {
        withLock { storage._flags.viewEverHadAGestureRecognizerAttached = true }
    }

    /// The node's view's next responder, or for a layer-backed node the closest view-backed ancestor.
    @MainActor var nextResponder: UIResponder? {
        if let view = withLock({ storage._view }) {
            return view.next
        }
        var layer = withLock { storage._layer }?.superlayer
        while let current = layer {
            if let view = current.delegate as? UIView {
                return view
            }
            layer = current.superlayer
        }
        return nil
    }
}
