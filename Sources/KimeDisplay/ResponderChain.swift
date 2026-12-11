import KimeCore
import UIKit

public extension UIResponder {
    /// This responder and every `next` responder after it.
    @MainActor var responderChain: UnfoldSequence<UIResponder, (UIResponder?, Bool)> {
        sequence(first: self) { $0.next }
    }

    /// The closest view controller in the responder chain.
    @MainActor var closestViewController: UIViewController? {
        for responder in responderChain {
            if let viewController = responder as? UIViewController {
                return viewController
            }
        }
        return nil
    }
}
