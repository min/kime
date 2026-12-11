@testable import KimeControllers
import KimeCore
import KimeData
import KimeDisplay
import KimeLayout
import KimeLists
import KimeUITestSupport
import Synchronization
import UIKit

// Shared fakes for the KimeControllers suites (no suites here). Upstream used OCMock mocks; these
// are hand-written recorders. Kept in this target because they need KimeLists/KimeControllers,
// which KimeUITestSupport does not depend on.

/// A node that records the main-actor callbacks a hosting view controller drives.
final class RecordingNode: Node {
    /// Every `interfaceStateDidChange(newState:oldState:)` as (new, old).
    var interfaceStateChanges: [(new: InterfaceState, old: InterfaceState)] = []
    var didEnterVisibleCount = 0
    var didExitVisibleCount = 0
    var safeAreaInsetsDidChangeCount = 0
    var layoutMarginsDidChangeCount = 0
    var didLoadCount = 0

    /// Trait changes arrive on any thread.
    nonisolated let traitChanges = CallRecorder<TraitCollection>()

    override func didLoad() {
        super.didLoad()
        didLoadCount += 1
    }

    override func interfaceStateDidChange(newState: InterfaceState, oldState: InterfaceState) {
        super.interfaceStateDidChange(newState: newState, oldState: oldState)
        interfaceStateChanges.append((newState, oldState))
    }

    override func didEnterVisible() {
        super.didEnterVisible()
        didEnterVisibleCount += 1
    }

    override func didExitVisible() {
        super.didExitVisible()
        didExitVisibleCount += 1
    }

    override func safeAreaInsetsDidChange() {
        super.safeAreaInsetsDidChange()
        safeAreaInsetsDidChangeCount += 1
    }

    override func layoutMarginsDidChange() {
        super.layoutMarginsDidChange()
        layoutMarginsDidChangeCount += 1
    }

    nonisolated override func asyncTraitCollectionDidChange(previous: TraitCollection) {
        super.asyncTraitCollectionDidChange(previous: previous)
        traitChanges.append(traitCollection)
    }
}

/// A node standing in for a collection or table node: records every forced range mode
/// (KimeLists' `RangeModeUpdating`, upstream `ASRangeControllerUpdateRangeProtocol`).
final class RangeModeRecordingNode: Node, RangeModeUpdating {
    var rangeModes: [LayoutRangeMode] = []

    func update(rangeMode: LayoutRangeMode) {
        rangeModes.append(rangeMode)
    }
}

/// A node view controller that itself adopts `RangeModeUpdating` (upstream checked the controller
/// as well as the node).
final class RangeModeRecordingViewController: NodeViewController<Node>, RangeModeUpdating {
    var rangeModes: [LayoutRangeMode] = []

    init() {
        super.init(node: Node())
    }

    func update(rangeMode: LayoutRangeMode) {
        rangeModes.append(rangeMode)
    }
}

/// A node view controller with a plain node that records `viewDidLoad` state.
final class RecordingNodeViewController: NodeViewController<RecordingNode> {
    /// The node's traits as seen in `viewDidLoad` (upstream: traits are propagated before it).
    var traitsInViewDidLoad: TraitCollection?

    init() {
        super.init(node: RecordingNode())
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        traitsInViewDidLoad = node.traitCollection
    }
}

/// A container that adopts `ManagesChildVisibilityDepth` with only the protocol defaults: every
/// child gets the container's depth.
final class DefaultContainerViewController: UIViewController, ManagesChildVisibilityDepth {
    var visibilityDepthState = VisibilityDepthState()

    func embed(_ child: UIViewController) {
        addChild(child)
        view.addSubview(child.view)
        child.view.frame = view.bounds
        child.didMove(toParent: self)
    }
}

/// A `VisibilityViewController` that counts `visibilityDepthDidChange()` calls and remembers the
/// depth seen in each.
final class DepthRecordingViewController: VisibilityViewController {
    var observedDepths: [Int] = []

    override func visibilityDepthDidChange() {
        super.visibilityDepthDidChange()
        observedDepths.append(visibilityDepth)
    }
}

/// Puts `controller` in a new key, visible test window and lays it out.
@MainActor
func host(_ controller: UIViewController, frame: CGRect = CGRect(x: 0, y: 0, width: 320, height: 480)) -> UIWindow {
    let window = makeTestWindow(frame: frame)
    window.rootViewController = controller
    window.makeKeyAndVisible()
    window.layoutIfNeeded()
    return window
}

/// Hides `window` and drops its root view controller, so appearance callbacks for disappearing run.
@MainActor func tearDown(_ window: UIWindow) {
    window.rootViewController = nil
    window.isHidden = true
}

/// A navigation controller delegate that returns `animator` for pushes (replaces upstream's
/// OCMock nice mock of `UINavigationControllerDelegate`).
@MainActor final class PushAnimatingNavigationDelegate: NSObject, UINavigationControllerDelegate {
    let animator: UIViewControllerAnimatedTransitioning
    var animationControllerRequests = 0

    init(animator: UIViewControllerAnimatedTransitioning) {
        self.animator = animator
    }

    func navigationController(
        _ navigationController: UINavigationController,
        animationControllerFor operation: UINavigationController.Operation,
        from fromVC: UIViewController,
        to toVC: UIViewController
    ) -> UIViewControllerAnimatedTransitioning? {
        guard operation == .push else { return nil }
        animationControllerRequests += 1
        return animator
    }
}

/// A 0.3 s cross-fade push animator that places the incoming view at its final frame (replaces
/// upstream's OCMock mock of `UIViewControllerAnimatedTransitioning` and its `andDo:` block).
@MainActor final class CrossFadePushAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    var transitionDurationRequests = 0
    var animateTransitionCalls = 0
    var didComplete = false

    func transitionDuration(using transitionContext: UIViewControllerContextTransitioning?) -> TimeInterval {
        transitionDurationRequests += 1
        return 0.3
    }

    func animateTransition(using transitionContext: UIViewControllerContextTransitioning) {
        animateTransitionCalls += 1
        guard let toVC = transitionContext.viewController(forKey: .to),
              let fromVC = transitionContext.viewController(forKey: .from) else { return }
        let container = transitionContext.containerView
        container.addSubview(toVC.view)
        toVC.view.alpha = 0
        toVC.view.frame = transitionContext.finalFrame(for: toVC)
        UIView.animate(withDuration: 0.3) {
            toVC.view.alpha = 1
            fromVC.view.alpha = 0
        } completion: { finished in
            fromVC.view.removeFromSuperview()
            transitionContext.completeTransition(finished)
            self.didComplete = true
        }
    }
}

/// A node that draws a solid colour, so display completion is observable through `layer.contents`.
final class SolidColorNode: Node {
    nonisolated override init() {
        super.init()
        isOpaque = true
    }

    nonisolated override class var displayFunction: DisplayFunction? {
        .draw { context in
            context.cgContext.setFillColor(UIColor.systemTeal.cgColor)
            context.cgContext.fill(context.bounds)
        }
    }

    nonisolated override func size(fitting: CGSize) -> CGSize {
        fitting
    }
}

/// Whether `lhs` holds exactly the controllers of `rhs`, by identity and in order.
@MainActor
func sameControllers<S: Sequence>(_ lhs: [UIViewController]?, _ rhs: S) -> Bool where S.Element: UIViewController {
    guard let lhs else { return false }
    let rhs = Array(rhs)
    return lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { $0 === $1 }
}
