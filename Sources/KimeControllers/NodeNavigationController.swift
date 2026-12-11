import KimeCore
import UIKit

/// A drop-in replacement for `UINavigationController` that manages the visibility depth of the controllers on
/// its stack. Works with plain view controllers as well as `NodeViewController`s.
@MainActor open class NodeNavigationController: UINavigationController, ManagesChildVisibilityDepth {
    public var visibilityDepthState = VisibilityDepthState()

    public override init(rootViewController: UIViewController) {
        super.init(rootViewController: rootViewController)
    }

    public override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
    }

    public override init(navigationBarClass: AnyClass?, toolbarClass: AnyClass?) {
        super.init(navigationBarClass: navigationBarClass, toolbarClass: toolbarClass)
    }

    /// Creates an empty navigation controller.
    public init() {
        super.init(nibName: nil, bundle: nil)
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    // MARK: ManagesChildVisibilityDepth

    open var visibilityDepth: Int {
        defaultVisibilityDepth
    }

    /// Forwards to every controller on the stack that adopts `VisibilityDepth`.
    open func visibilityDepthDidChange() {
        notifyVisibilityDepthChange(controllers: viewControllers)
    }

    /// The top controller has this controller's depth; the root has depth + 1 (reachable by holding
    /// the back button); any other controller has depth + its distance from the top. `nil` for a
    /// controller that is not on the stack.
    open func visibilityDepth(child: UIViewController) -> Int? {
        let stack = viewControllers
        guard let index = stack.firstIndex(where: { $0 === child }) else { return nil }
        if index == stack.count - 1 {
            // At the top: our own depth.
            return visibilityDepth
        } else if index == 0 {
            // The root can be reached by holding the back button.
            return visibilityDepth + 1
        }
        return visibilityDepth + stack.count - 1 - index
    }

    // MARK: UIKit lifecycle

    open override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        visibilityViewWillAppear()
    }

    open override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        visibilityViewDidDisappear()
    }

    open override func didMove(toParent parent: UIViewController?) {
        super.didMove(toParent: parent)
        visibilityDidMoveToParent()
    }

    // MARK: Stack mutations (each calls super, then visibilityDepthDidChange())

    open override func pushViewController(_ viewController: UIViewController, animated: Bool) {
        super.pushViewController(viewController, animated: animated)
        visibilityDepthDidChange()
    }

    open override func popViewController(animated: Bool) -> UIViewController? {
        let popped = super.popViewController(animated: animated)
        visibilityDepthDidChange()
        return popped
    }

    open override func popToViewController(_ viewController: UIViewController, animated: Bool) -> [UIViewController]? {
        let popped = super.popToViewController(viewController, animated: animated)
        visibilityDepthDidChange()
        return popped
    }

    open override func popToRootViewController(animated: Bool) -> [UIViewController]? {
        let popped = super.popToRootViewController(animated: animated)
        visibilityDepthDidChange()
        return popped
    }

    /// Replaces the stack.
    open override var viewControllers: [UIViewController] {
        get { super.viewControllers }
        set {
            super.viewControllers = newValue
            visibilityDepthDidChange()
        }
    }

    open override func setViewControllers(_ viewControllers: [UIViewController], animated: Bool) {
        super.setViewControllers(viewControllers, animated: animated)
        visibilityDepthDidChange()
    }
}
