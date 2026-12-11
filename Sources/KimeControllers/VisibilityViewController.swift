import UIKit

/// A `UIViewController` that tracks its visibility depth. Use it as the base class of view controllers that
/// have no node hierarchy but live in a `NodeNavigationController` or `NodeTabBarController`.
@MainActor open class VisibilityViewController: UIViewController, VisibilityDepth {
    public var visibilityDepthState = VisibilityDepthState()

    /// Creates a controller whose root view is a standard `UIView`.
    public init() {
        super.init(nibName: nil, bundle: nil)
    }

    public override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    // MARK: VisibilityDepth

    /// See `VisibilityDepth.visibilityDepth`. Overridable; the default asks the managing parent.
    open var visibilityDepth: Int {
        defaultVisibilityDepth
    }

    /// See `VisibilityDepth.visibilityDepthDidChange()`. Default: nothing.
    open func visibilityDepthDidChange() {}

    // MARK: UIKit

    /// Sets the own visibility depth to 0 unless the parent manages it.
    open override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        visibilityViewWillAppear()
    }

    /// Sets the own visibility depth to 1 unless the parent manages it.
    open override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        visibilityViewDidDisappear()
    }

    /// Re-evaluates the depth: the managing parent may have changed.
    open override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        visibilityDidMoveToParent()
    }
}
