import KimeUITestSupport
import UIKit

@MainActor func host(_ viewController: UIViewController, size: CGSize = CGSize(width: 390, height: 844)) -> UIWindow {
    let window = makeTestWindow(frame: CGRect(origin: .zero, size: size))
    window.rootViewController = viewController
    window.makeKeyAndVisible()
    window.layoutIfNeeded()
    return window
}

@MainActor func tearDown(_ window: UIWindow) {
    window.isHidden = true
    window.rootViewController = nil
}
