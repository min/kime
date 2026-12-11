import KimeCore
import UIKit

/// A drop-in replacement for `UITabBarController` that manages the visibility depth of its tabs: the selected
/// tab has the tab bar controller's depth, the others one more.
@MainActor open class NodeTabBarController: UITabBarController, ManagesChildVisibilityDepth {
    public var visibilityDepthState = VisibilityDepthState()

    public override init(nibName nibNameOrNil: String?, bundle nibBundleOrNil: Bundle?) {
        super.init(nibName: nibNameOrNil, bundle: nibBundleOrNil)
    }

    /// Creates a tab bar controller without tabs.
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

    /// Forwards to every tab's controller that adopts `VisibilityDepth`.
    open func visibilityDepthDidChange() {
        notifyVisibilityDepthChange(controllers: viewControllers ?? [])
    }

    /// This controller's depth for the selected tab, depth + 1 for the others, `nil` for a
    /// controller that is not one of the tabs.
    open func visibilityDepth(child: UIViewController) -> Int? {
        guard let tabs = viewControllers, tabs.contains(where: { $0 === child }) else { return nil }
        return selectedViewController === child ? visibilityDepth : visibilityDepth + 1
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

    // MARK: Tab and selection changes (each calls super, then visibilityDepthDidChange())

    open override var viewControllers: [UIViewController]? {
        get { super.viewControllers }
        set {
            super.viewControllers = newValue
            visibilityDepthDidChange()
        }
    }

    open override func setViewControllers(_ viewControllers: [UIViewController]?, animated: Bool) {
        super.setViewControllers(viewControllers, animated: animated)
        visibilityDepthDidChange()
    }

    open override var selectedIndex: Int {
        get { super.selectedIndex }
        set {
            super.selectedIndex = newValue
            visibilityDepthDidChange()
        }
    }

    open override var selectedViewController: UIViewController? {
        get { super.selectedViewController }
        set {
            super.selectedViewController = newValue
            visibilityDepthDidChange()
        }
    }
}
