# KimeControllers porting ledger

KimeControllers is the top layer of Kime: node-backed view controllers, the navigation and tab bar
controllers that manage visibility depth, the visibility protocols, and the debug tools (range
overlay, tips, and one place for all debug switches). It builds on KimeDisplay (`DisplayNode`),
KimeLists (`RangeModeUpdating`, `RangeController`) and KimeNodes (`ScrollNode`, `ImageNode`,
`ControlNode`, `TextNode`).

The deployment target is iOS 26 / tvOS 26 (no availability checks). The impl pass is done: no
`unimplemented()` calls remain (the spec pass left 71). The module is small enough for one
implementation agent; there is no group split.

## Design

### Node view controllers: a non-generic base and a generic subclass

- `NodeViewController<Node: DisplayNode>` is a `@MainActor open class` (a `UIViewController`
  subclass). It is generic over its node type, so `controller.node` has the subclass's type with no
  cast. This matches upstream's `ASDKViewController<__covariant DisplayNodeType>`.
  - `node` is a `nonisolated public let`. `DisplayNode` is a main-actor class, so it is `Sendable`
    and code on any task can read the node.
  - Swift generics are invariant, so `NodeViewController<CollectionNode>` is not a
    `NodeViewController<DisplayNode>`. Code that handles any node controller uses
    `rootNode: DisplayNode` or the base class.
  - A generic subclass of a UIKit class is fine as long as it adds no `@objc` members. This one adds
    none; it only overrides UIKit methods.
  - `init(coder:)` is unavailable, because the controller has no node to load from a coder.
- `VisibilityViewController` is the non-generic base: a plain `UIViewController` that takes part in
  visibility depth. Upstream used `ASDKViewController` with a nil node ("for interoperability", one
  base class for controllers with and without nodes). In Kime that use is this base class. The
  upstream navigation and tab tests that create `[ASDKViewController new]` use it.
- Names: `ASDKViewController` → `NodeViewController`, `ASDKNavigationController` →
  `NodeNavigationController`, `ASTabBarController` → `NodeTabBarController`. Dropping the prefix
  would leave `DKViewController` or bare UIKit-like names, so the prefix is replaced with "Node".
  The test suites carry the same names.

### Visibility depth: protocols with default implementations

Upstream combined two protocols (`ASVisibilityDepth`, `ASManagesChildVisibilityDepth`),
`conformsToProtocol:` checks, two ivars and five macros pasted into every conforming class. Kime
replaces them like this:

| Upstream | Kime |
|---|---|
| `ASVisibilityDepth` (`visibilityDepth`, `visibilityDepthDidChange`) | `@MainActor protocol VisibilityDepth: UIViewController`. Requirements: `visibilityDepthState` (stored), `visibilityDepth`, `visibilityDepthDidChange()`. The last two have defaults. |
| `ASManagesChildVisibilityDepth` (`visibilityDepthOfChildViewController:`) | `protocol ManagesChildVisibilityDepth: VisibilityDepth` with `visibilityDepth(ofChild:) -> Int?`. `nil` replaces `NSNotFound`; the child then reports `Int.max`, which still maps to `.lowMemory`. The default gives every child in `children` the container's own depth. The default `visibilityDepthDidChange()` forwards to `children`. |
| ivars `_visibilityDepth`, `_parentManagesVisibilityDepth` | `VisibilityDepthState.ownDepth`. "Parent manages" is the computed `parentManagesVisibilityDepth`, a dynamic cast of `parent`. |
| `ASVisibilityDepthImplementation` | default `visibilityDepth` (`defaultVisibilityDepth`) |
| `ASVisibilitySetVisibilityDepth` | `setOwnVisibilityDepth(_:)` |
| `ASVisibilityViewWillAppear` / `ASVisibilityViewDidDisappearImplementation` / `ASVisibilityDidMoveToParentViewController` | `visibilityViewWillAppear()` / `visibilityViewDidDisappear()` / `visibilityDidMoveToParent()`, called from the conformer's UIKit overrides |
| `ASLayoutRangeModeForVisibilityDepth` | `LayoutRangeMode(visibilityDepth:)`: 0 → `.full`, 1 → `.minimum`, 2 → `.visibleOnly`, otherwise `.lowMemory` |

Classes that conform declare `visibilityDepth` and `visibilityDepthDidChange()` as `open` members
calling the defaults, so their subclasses can override them. This avoids the static dispatch of
protocol-extension members. A custom container needs only the stored state and the three lifecycle
calls; `KimeControllersClient.swift` has an example.

Behaviour change: upstream cached `_parentManagesVisibilityDepth`. It refreshed the cache only when
`visibilityDepth` was read while a parent existed, and reset it in `didMoveToParentViewController:`.
As a result, `viewWillAppear` could set the own depth even inside a managing parent if nobody had
read the depth yet. Kime evaluates the cast every time, so a managed controller never sets its own
depth.

### Range mode

- `NodeViewController.visibilityDepthDidChange()` sends `LayoutRangeMode(visibilityDepth:)` to
  every `rangeModeUpdaters` element (KimeLists' public `RangeModeUpdating`, upstream
  `ASRangeControllerUpdateRangeProtocol`).
- `rangeModeUpdaters` is overridable. By default it holds the controller if it adopts
  `RangeModeUpdating`, then the node if it does: a dynamic cast, as upstream's
  `conformsToProtocol:`. Overriding it reaches lists that are subnodes of the root node; upstream
  could not.
- `automaticallyAdjustsRangeModeBasedOnViewEvents` defaults to "at least one updater". Upstream
  computed this at init. Kime evaluates it lazily until it is set, because an override of
  `rangeModeUpdaters` may depend on subclass state that is not ready at init.
- Behaviour change: upstream sent nothing when a standalone controller first appeared, because its
  own depth was already 0 (`setVisibilityDepth:` returns early when the value is unchanged). Kime's
  `NodeViewController.viewWillAppear` sends the range mode on every appearance that no parent
  manages, so lists are at `.full` whenever their controller is on screen. `RangeModeTests`
  (`appearAndDisappearUpdateRangeMode`, `controllerAdoptingRangeModeUpdatingIsUpdated`,
  `overriddenUpdatersReachSubnodeLists`) expect this. `setOwnVisibilityDepth` still notifies only
  on a change, as `setOwnVisibilityDepthNotifiesOnlyOnChange` pins.

### Lifecycle (kept from upstream)

- `init(node:)` marks the node `isViewControllerRoot` (KimeDisplay package API). If the node is
  already loaded, it loads the view. Otherwise it loads the view from the node's `onDidLoad`.
- `loadView` calls `super.loadView()`, copies UIKit's frame and autoresizing mask onto the node,
  uses the node's view, and propagates traits before `viewDidLoad`.
- `viewWillLayoutSubviews`: when the traits' `containerSize` differs from the bounds size, it
  propagates new traits (KimeDisplay's package `propagateTraitCollection`) without animation and
  remeasures. Otherwise it calls `layoutThatFits(nodeConstrainedSize)`.
- `viewWillAppear` forces `node.view.layoutIfNeeded()` before the depth update, as upstream did.
  This brings automatically managed lists into the hierarchy before UIKit adjusts scroll view
  insets. Kime calls `super` after that forced layout; `UIViewController`'s implementation is empty,
  so upstream's order of layout before depth is kept.
- `viewDidLayoutSubviews` calls `recursivelyEnsureDisplaySynchronously(true)` once after appearing
  when `neverShowPlaceholders` is set.

### Traits, safe area, layout margins

- `traitCollectionDidChange(_:)` is deprecated, so the impl registers for trait changes in
  `init(node:)` (`registerForTraitChanges`) and handles them in `traitsDidChange()`.
  `didRotateFromInterfaceOrientation:` is dropped; the bounds change reaches
  `viewWillLayoutSubviews`.
- `overrideDisplayTraits` (`@MainActor (UITraitCollection) -> TraitCollection`) replaces
  `overrideDisplayTraitsWithTraitCollection`. The deprecated, never-read
  `overrideDisplayTraitsWithWindowSize` is dropped.
- Safe area: the node's view is the controller's view, so UIKit computes its safe area.
  `_updateNodeFallbackSafeArea` is dropped: upstream never called it (dead code since iOS 11).
  Layer-backed subnodes get insets through KimeDisplay's fallback mechanism, which
  `isViewControllerRoot` enables. The `additionalSafeAreaInsets` passthrough override is dropped
  because it only called `super`.

### Async API

`prepareForPresentation(in:) async throws` is the non-blocking counterpart of
`neverShowPlaceholders`. It does the following:

1. loads the view (cheap) and sizes it, and propagates the traits the node will have;
2. measures the node off the main actor with KimeDisplay's `measuredLayout(fitting:)`;
3. lays out the view, which finds that measurement in the cache;
4. awaits `recursivelyEnsureDisplay()`.

Loading comes first so that the traits are computed once, with the final frame; measuring before
loading would make `loadView` propagate full-screen traits and remeasure on main.

Cancelling the task cancels display and throws `CancellationError`. Upstream had no async hook. Its
`SynchronousConcurrency` example blocked the main thread instead.

### Debug tools

- `DebugOverlays` (`@MainActor` enum) holds every switch in one place:
  - `showsImageScalingOverlay` and `showsHitTestOverlay` forward to KimeNodes' `ImageNode` and
    `ControlNode` flags, which own those overlays;
  - `showsRangeOverlay` (upstream `ASDisplayNode.shouldShowRangeDebugOverlay`) belongs to this
    module;
  - `showsTips` (upstream compile-time `AS_ENABLE_TIPS`) belongs to this module.
- Range overlay (`Debug/RangeDebugOverlay.swift`):
  - The pure geometry is split out and tested against upstream's formulas: `RangeDebugBarMetrics`
    (ratios and rectangle frames) and `RangeDebugOverlayLayout` (initial frame, growth, pan
    clamping).
  - `RangeDebugOverlayView` (UIView, pan target-action) holds `RangeDebugBarNode`s. These are
    `DisplayNode` subclasses following the subclassing contract: `nonisolated override init()`,
    main-actor stored state, `layout()` override.
  - The overlay reads name and interface state through `RangeDebugSource`, which `RangeController`
    adopts here using KimeLists' package API.
  - Upstream created the overlay lazily and never removed it. Kime removes it when the switch is
    turned off.
  - Turning `showsRangeOverlay` on installs `RangeDebugOverlayView.Observer` (a new package struct)
    as KimeLists' `RangeController.debugObserver`; it forwards each event to
    `RangeDebugOverlayView.Reporter`. Turning it off uninstalls the observer and removes the overlay.
- Tips (`Debug/Tips.swift`):
  - `Tip`, `TipKind`, `TipProvider` (protocol instead of an abstract class),
    `LayerBackingTipProvider`, `TipsController`, `TipsWindow`, `TipNode` (`ControlNode` subclass),
    `TipState`.
  - The per-class switch, which upstream stored as an associated object on the class, becomes
    `TipsController.setTipsEnabled(_:for:)`, keyed by `ObjectIdentifier` of the exact type.
  - KimeDisplay cannot call `nodeDidAppear` from `didEnterVisibleState` as upstream did, so
    `collectVisibleNodes()` scans the watched window's layer tree (`DisplayNodeExtras.collectDisplayNodes`)
    on each run-loop turn. It reports only nodes that were not visible on the previous scan, which
    matches upstream's one call per appearance.
  - `start()` registers the window notification and the before-waiting run-loop observer, and
    watches the current key window. Upstream installed the run-loop observer only when it created
    the tips window; Kime installs it in `start()`, so scene-less windows are scanned too.
  - The tips window is created in the watched window's scene. Scene-less windows (tests) are
    watched without a tips window.
  - Upstream bug fixed: `runLoopDidTick` `return`ed from the whole loop at the first node that
    already had a tip. Kime `continue`s. The test `nodeWithTipIsSkippedAndOthersContinue` pins this.

### Concurrency

Every controller, the overlay and the tips machinery is main actor. The debug nodes keep their
state in main-actor stored properties and are only measured on main. There are no unsafe
annotations (`unsafe/KimeControllers.proposed.txt` proposes none).

## Sources

| Upstream file | Swift file(s) | Status | Notes |
|---|---|---|---|
| ASDKViewController.h / .mm | NodeViewController.swift, VisibilityViewController.swift | ported | Generic subclass plus non-generic base (see Design). `ASRangeControllerUpdateRangeProtocol` category: `automaticallyAdjustsRangeModeBasedOnViewEvents`, `rangeModeUpdaters`. `prepareForPresentation(in:)` is new. |
| ASDKNavigationController.h / .mm | NodeNavigationController.swift | ported | os_log/activity tracing dropped. |
| ASTabBarController.h / .mm | NodeTabBarController.swift | ported | Tab-tap watch item: see Open issues. |
| ASVisibilityProtocols.h / .mm | VisibilityDepth.swift | ported | Protocols with default implementations replace the protocol + macros + `conformsToProtocol:` combination. |
| ASContextTransitioning.h | — | moved to KimeDisplay | Already `TransitionContext.swift` (`ContextTransitioning`) in KimeDisplay. |
| Details/ASRangeControllerUpdateRangeProtocol+Beta.h | — | moved to KimeLists | `RangeModeUpdating`; used here. |
| Debug/AsyncDisplayKit+Debug.h / .mm, image-scaling part | DebugOverlays.swift (forwarding switch) | moved to KimeNodes | `ImageNode.shouldShowImageScalingOverlay` and the label are KimeNodes'. |
| Debug/AsyncDisplayKit+Debug.h / .mm, hit-test part | DebugOverlays.swift (forwarding switch) | moved to KimeNodes | `ControlNode.enableHitTestDebug` and the overlay `layout` are KimeNodes'. |
| Debug/AsyncDisplayKit+Debug.h / .mm, range part (`_ASRangeDebugOverlayView`, `_ASRangeDebugBarView`, `ASRangeController (DebugInternal)`, `ASDisplayNode (RangeDebugging)`) | Debug/RangeDebugOverlay.swift, Debug/DebugOverlays.swift | ported | Fed by KimeLists' `RangeController.debugObserver` through `RangeDebugOverlayView.Observer`. |
| Debug/AsyncDisplayKit+Tips.h / .mm | Debug/Tips.swift, Debug/DebugOverlays.swift | ported | `enableTips` → `setTipsEnabled(_:for:)`; `tipDisplayBlock` → `displayHandler`. |
| Private/ASTip.h / .mm | Debug/Tips.swift (`Tip`, `TipKind`) | ported | Value type. |
| Private/ASTipProvider.h / .mm | Debug/Tips.swift (`TipProvider`, `TipsController.providers`) | ported | Abstract class → protocol; `+all` → `providers`. |
| Private/ASLayerBackingTipProvider.h / .mm | Debug/Tips.swift (`LayerBackingTipProvider`) | ported | |
| Private/ASTipsController.h / .mm | Debug/Tips.swift (`TipsController`) | ported | Scan instead of the KimeDisplay callback; start/stop instead of a constructor. |
| Private/ASTipsWindow.h / .mm | Debug/Tips.swift (`TipsWindow`) | ported | Scene-based window. |
| Private/ASTipNode.h / .mm | Debug/Tips.swift (`TipNode`) | ported | `ControlNode` subclass; the nil-target action becomes a closure action. |
| Private/ASDisplayNodeTipState.h / .mm | Debug/Tips.swift (`TipState`) | ported | Weak node. |
| ASLayoutElementInspectorNode | — | dropped | Not present at upstream `d8aa8c7`. |
| Private/ASDisplayNode+DebugTiming.h / .mm | — | dropped | Not claimed by KimeDisplay. It records per-node creation timings into node ivars behind a compile-time timing macro and needs node internals. Instruments and signposts cover it. If wanted, it belongs in KimeDisplay. |
| tvOS/ASControlNode+tvOS.mm, tvOS/ASImageNode+tvOS.mm | — | moved to KimeNodes | Claimed by KimeNodes (`#if os(tvOS)`); nothing tvOS-specific remains. |

## Tests

Upstream test methods: 7 (5 ported, 2 adapted, 0 dropped). New tests: 77.

| Upstream test | Swift test | Status | Notes |
|---|---|---|---|
| ASDKViewControllerTests.testThatAutomaticSubnodeManagementScrollViewInsetsAreApplied | NodeViewControllerTests.automaticSubnodeManagementScrollViewInsetsAreApplied | adapted | `makeTestWindow` (320×480) replaces the main-screen window |
| ASDKViewControllerTests.testThatViewControllerFrameIsRightAfterCustomTransitionWithNonextendedEdges | NodeViewControllerTests.viewControllerFrameIsRightAfterCustomTransitionWithNonextendedEdges | adapted | OCMock delegate and animator become `PushAnimatingNavigationDelegate` and `CrossFadePushAnimator`; the XCTest expectation becomes `waitUntil`; `verify` becomes call counts |
| ASDKNavigationControllerTests.testSetViewControllers | NodeNavigationControllerTests.setViewControllers | ported | `[ASDKViewController new]` → `VisibilityViewController()` |
| ASDKNavigationControllerTests.testPopViewController | NodeNavigationControllerTests.popViewController | ported | same |
| ASDKNavigationControllerTests.testPushViewController | NodeNavigationControllerTests.pushViewController | ported | same |
| ASTabBarControllerTests.testTabBarControllerSelectIndex | NodeTabBarControllerTests.tabBarControllerSelectIndex | ported | same |
| ASTabBarControllerTests.testTabBarControllerSelectViewController | NodeTabBarControllerTests.tabBarControllerSelectViewController | ported | same |

New tests (each carries a `// new:` comment):

| Suite | Tests | What they cover |
|---|---|---|
| NodeViewControllerTests | 9 | node view becomes the controller's view, `isViewControllerRoot`; loading the node first loads the controller (onDidLoad); a pre-loaded node; UIKit frame and autoresizing mask kept; measured with the bounds; `interfaceState` passthrough; `neverShowPlaceholders` displays synchronously; `prepareForPresentation` measures, loads and displays, and throws when cancelled |
| NodeNavigationControllerTests | 2 | animated `setViewControllers`; `popToViewController` / `popToRootViewController` return values |
| NodeTabBarControllerTests | 1 | animated `setViewControllers` |
| VisibilityDepthTests | 12 | depth → range-mode mapping (7 arguments); standalone appear/disappear depth; `setOwnVisibilityDepth` notifies only on change; navigation child depths (top, root, middle); a stranger has no depth; push/pop notify the stack; tab child depths and selection changes; tab → navigation nesting; hosted container appear/disappear reaches children; protocol-default container; `didMove(toParent:)` notifies; an unlisted child reports `Int.max` |
| RangeModeTests | 9 | automatic adjustment default (on with an updater, off without); collection and table nodes are updaters; appear/disappear → `.full`/`.minimum`; push/pop; depth 2/3 → `.visibleOnly`/`.lowMemory`; tab switch in tab → navigation nesting; disabled adjustment; a controller adopting `RangeModeUpdating`; overridden `rangeModeUpdaters` reach subnode lists |
| ControllerInterfaceStateTests | 5 | appear/disappear (`.visible`, enter/exit callbacks); subnodes follow; navigation push/pop; tab selection; tab → navigation nesting |
| ControllerTraitsTests | 6 | traits propagated before `viewDidLoad`; container size follows bounds (and subnodes, remeasure); UIKit trait change (style) propagates; `overrideDisplayTraits`; `displayTraits(for:)` conversion; no repropagation when unchanged |
| ControllerSafeAreaTests | 4 | `additionalSafeAreaInsets` reach `node.safeAreaInsets` and the hook; layout margins follow the safe area and call the hook; a layout spec reading the safe area relayouts; a layer-backed subnode gets the safe area |
| DebugOverlayTests | 17 | the four switches (forwarding, overlay creation and removal, tips start/stop); bar metrics (vertical with preload larger, horizontal with display larger, zero tuning); rectangle frames (down, up, display larger); overlay initial frame, growth, pan clamping; bars added once and updated; invisible lists fade out; bars of deallocated controllers removed; bar label |
| TipsTests | 12 | layer-backing provider (tip, already layer backed, unsupported subtree); per-type switch; display handler; watched-window selection and state reset; `nodeDidAppear` filters; tick creates and drops states; last provider wins; a node with a tip is skipped and the loop continues; `collectVisibleNodes`; tip node appearance |

Test support: `Tests/KimeControllersTests/Support/ControllerTestSupport.swift` (no suites). It lives
in this target because it needs KimeLists and KimeControllers, which `KimeUITestSupport` does not
depend on. It contains:

- recording nodes: `RecordingNode`, `RangeModeRecordingNode`, `SolidColorNode`;
- controllers: `RangeModeRecordingViewController`, `RecordingNodeViewController`,
  `DefaultContainerViewController`, `DepthRecordingViewController`;
- window helpers: `host(_:frame:)` and `tearDown(_:)`, built on `makeTestWindow`;
- transition fakes: `PushAnimatingNavigationDelegate`, `CrossFadePushAnimator`;
- `sameControllers`, an identity comparison of controller arrays.

## Test changes

None. Every test passes as the spec pass wrote it. Three `RangeModeTests` expect a behaviour that
differs from upstream (the range mode is sent on a standalone controller's first appearance). The
implementation follows the tests; see "Range mode" under Design.

## Open issues

**For other modules**

- **KimeLists: range-overlay hook.** Done by KimeLists group D (`RangeController.debugObserver`,
  `RangeControllerDebugObserving`). `DebugOverlays.showsRangeOverlay` installs
  `RangeDebugOverlayView.Observer` there.
- **KimeDisplay (optional): appearance hook for tips.** A package hook called from
  `didEnterVisibleState` would let `TipsController` drop its layer-tree scan. Upstream called
  `[ASTipsController.shared nodeDidAppear:]` there.
- **KimeDisplay: package API used here.** `isViewControllerRoot`, `propagateTraitCollection`, and the
  fallback safe-area mechanism. `fallbackSafeAreaInsets` itself is not set, because upstream's
  setter call was dead code. Public API used: `recursivelyEnsureDisplaySynchronously`,
  `recursivelyEnsureDisplay()`, `measuredLayout(fitting:)`, `onDidLoad`, `safeAreaInsets`,
  `layoutMargins`, `automaticallyRelayoutOnSafeAreaChanges`, `NodeLookup`,
  `DisplayNodeExtras.collectDisplayNodes` / `findFirstNode`.
- **Package.swift (integrator).** KimeControllers imports KimeData (`LayoutRangeMode`,
  `ScrollDirection`, `RangeTuningParameters`) and KimeText (`AttributedText` for the bar labels).
  Neither is a declared dependency; both are reached transitively and the build accepts them.
  Consider declaring them.

**Watch items**

- **Tab selection by tapping (not confirmed, not changed).** On iOS 26 a tap on a tab goes
  through the tab bar's private `_UIContinuousSelectionGestureRecognizer` on a
  `_UITabBarPlatterView` of `_UITabButton`s. None of these are `UIControl`s with public actions.
  Calling `tabBar(_:didSelect:)` on the controller, as the old tab bar did, no longer changes the
  selection at all. `tabs` is empty for controllers configured through `viewControllers`, so
  `selectedTab` cannot be set either. No public API can drive the tap path in a test, so it is not
  known whether UIKit bypasses the overridden `selectedIndex` / `selectedViewController` setters.
  The ledger's suggested fix (overriding `tabBar(_:didSelect:)`) would not help, because that
  method no longer drives selection. If an app shows stale depths after taps, a robust fix is for
  `visibilityViewWillAppear()` in a managed child to ask its manager to re-notify its children.
  Check this on a device or in a UI test.
- **Interface-state tests.** These drain KimeCore's `CATransactionQueue` after each step
  (`waitForCATransactionQueue`). Containment changes are followed by `window.layoutIfNeeded()`.
- **Trait tests.** These rely on the registered trait handler running synchronously inside
  `updateTraitsIfNeeded()`, which holds on iOS 26.
- **`RangeDebugOverlayView.sharedIfEnabled(in:)`.** It sizes the overlay for the window it is
  given, while upstream always used the key window. `updateRangeController` computes metrics from
  the overlay's own bounds, as upstream did; `barsAreAddedOnceAndUpdated` pins this.
- **Shared state.** `DebugOverlayTests` is `.serialized` because the switches are process-wide.
  `TipsTests` use private `TipsController` instances (the initializer is package).
