# KimeDisplay porting ledger

KimeDisplay ports Texture's node kernel: `ASDisplayNode` and its categories, the backing view and
layer, pending state, asynchronous display and transactions, layout transitions, trait bridging and
the node-side extras. Yoga is dropped. Control, button, scroll, image, text and video nodes, cells,
collections, tables, view controllers and `ASVisibilityProtocols` belong to other modules.

The deployment target is iOS 26 (no availability checks).

## Design

### Isolation: a main-actor class with nonisolated members

`DisplayNode` is declared `@MainActor open class DisplayNode: Locking, LayoutElement`. Every member
that may run on any task is marked `nonisolated`:

- initialisers;
- measurement (`layoutThatFits`, `layoutSpecThatFits`, `calculateSizeThatFits`,
  `calculateLayoutThatFits`, `measuredLayout(fitting:)`);
- draw-parameter capture (`drawParameters()`) and the `displayFunction` class property;
- hierarchy mutation (`addSubnode` and friends);
- the bridged UIView/CALayer properties. These are callable from any thread before load. After load,
  reads assert thread affinity and off-main writes go through the pending state;
- `setNeedsLayout`, `setNeedsDisplay` and `invalidateCalculatedLayout`.

Main-actor members:

- `view` and `layer`;
- `didLoad`, `layout()` and `layoutDidFinish`;
- the interface-state and hierarchy callbacks;
- the display-progress callbacks;
- touches, hit testing and responder methods;
- transition animation hooks.

**Why not `@unchecked Sendable`.** The brief proposed an `@unchecked Sendable` node. Swift 6.4 warns on
every subclass of an unchecked-Sendable class: "class 'X' must restate inherited '@unchecked Sendable'
conformance". This holds even for subclasses of `Operation`, and there is no diagnostic group to
silence it. Client node subclasses would therefore need an unsafe annotation, which the
client-conformance rules forbid.

A global-actor-isolated class is `Sendable` without an annotation, and its subclasses inherit that.

The node's mutable state moves into one `DisplayNodeStorage` object, held as a `nonisolated let`.
That storage object is the only unsafe escape, and every field is guarded by `instanceLock`.
`NodeController` uses the same pattern.

What this means for subclass authors (checked by the compiler):

- Subclass stored `var`s are main-actor state. They are safe in `didLoad()`, `layout()` and the
  other main-actor hooks.
- State read by nonisolated hooks (measurement, `drawParameters()`) must be a `let` of a Sendable
  type, typically a `Mutex`, behind `nonisolated` accessors. Upstream required locking for such
  state too, but did not enforce it.
- Custom designated initialisers are written `nonisolated init(…)` so nodes can be created on any
  task. Overrides of `init()` inherit `nonisolated` automatically.

`Sources/KimeClientConformance/KimeDisplayClient.swift` shows all of this with no unsafe
annotations.

### Subclassing contract (hooks, isolation, "not overridden")

Swift cannot override members declared in extensions. Every `open` hook is therefore declared in
`DisplayNode.swift`, with a one-line body that forwards to a `base…` function in its group's
extension file.

| Hook | Isolation | Default / "not overridden" |
|---|---|---|
| `layoutSpecThatFits(_:) -> (any LayoutContainer)?` | nonisolated | returns `nil` = not implemented |
| `calculateSizeThatFits(_:)` | nonisolated | constrained size if valid, else zero |
| `calculateLayoutThatFits(_:)`, `…(_:restrictedTo:relativeToParentSize:)` | nonisolated | layoutSpecBlock → layoutSpecThatFits → calculateSizeThatFits |
| `implementsLayoutMethod` | nonisolated | `layoutSpecBlock != nil` (only Yoga used it upstream) |
| `willCalculateLayout(_:)`, `calculatedLayoutDidChange()` | nonisolated | empty |
| `invalidateCalculatedLayout()`, `setNeedsLayout()`, `rootNodeDidInvalidateSize()` | nonisolated | framework behaviour; call super |
| `traitCollection`, `asyncTraitCollectionDidChange(previous:)` | nonisolated | stored value; re-resolves dynamic colours |
| `class var displayFunction: DisplayFunction?` | nonisolated | `nil` = the node draws nothing |
| `drawParameters() -> (any Sendable)?` | nonisolated | `nil` |
| `displaysAsynchronously`, `setNeedsDisplay()`, `setNeedsDisplay(atScale:)`, `recursivelySetNeedsDisplay(atScale:)` | nonisolated | framework behaviour |
| `placeholderImage()`, `placeholderShouldPersist` | nonisolated | `nil` / `false` |
| `class var viewClass`, `class var layerClass` | nonisolated | `DisplayView` / `DisplayLayer`; anything else makes the node synchronous |
| `isLayerBacked`, `supportsLayerBacking`, `supportsRangeManagedInterfaceState` | nonisolated | framework behaviour |
| bridged `backgroundColor`, `isOpaque`, `isUserInteractionEnabled`, `shadowColor`, `shadowOpacity`, `shadowOffset`, `shadowRadius`, `isAccessibilityElement`, `accessibilityLabel`, `accessibilityValue`, `accessibilityTraits` | nonisolated | bridge (the properties upstream subclasses override) |
| `defaultAccessibility{Label,Hint,Value,Identifier,Traits}` | nonisolated | `nil` / `.none` |
| `didLoad()`, `willEnterHierarchy()`, `didEnterHierarchy()`, `didExitHierarchy()` | main | empty / framework behaviour; call super |
| `interfaceStateDidChange(_:from:)`, `didEnter/ExitVisibleState`, `…DisplayState`, `…PreloadState` | main | empty; call super |
| `layout()`, `layoutDidFinish()` | main | applies the calculated layout to subnode frames |
| `animateLayoutTransition(_:)`, `didCompleteLayoutTransition(_:)`, `layoutTransitionMeasurementDidFinish()`, `pendingLayoutTransitionDidComplete()` | main | default fade/move animation; removals |
| `displayWillStartAsynchronously(_:)`, `displayDidFinish()`, `subnodeDisplayWillStart/DidFinish(_:)`, `hierarchyDisplayDidFinish()`, `clearContents()` | main | framework behaviour; call super |
| `tintColorDidChange()`, `layoutMarginsDidChange()`, `safeAreaInsetsDidChange()` | main | framework behaviour |
| `layerAction(forKey:)` | main | `nil` = no action |
| `touchesBegan/Moved/Ended/Cancelled(_:with:)`, `gestureRecognizerShouldBegin(_:)`, `hitTest(_:with:)`, `point(inside:with:)` | main | UIView behaviour (forward to the next responder / super) |
| `canBecomeFirstResponder`, `becomeFirstResponder()`, `canResignFirstResponder`, `resignFirstResponder()`, `isFirstResponder`, `canPerformAction(_:withSender:)` | main | forward to the view's UIView behaviour |
| `performAccessibilityCustomAction(_:)`, `accessibilityElements` | main | `false` / collected elements |
| `accessibilityActivate()`, `accessibilityIncrement()`, `accessibilityDecrement()`, `accessibilityScroll(_:)`, `accessibilityPerformEscape()`, `accessibilityPerformMagicTap()` | main | forwarded from `DisplayView`; UIKit default behaviour |
| `descriptionForRecursiveDescription` | nonisolated | type name + debug name |

Upstream's "must not override" assertions (`calculatedSize`, `calculatedLayout`, `layoutThatFits`,
`recursivelyClearContents`, …) are enforced by declaring those members in extensions: they are
public but not `open`.

### `ASDisplayNodeMethodOverrides` replacement

Upstream detected overrides in `+initialize` and stored a bit per method. Kime uses no runtime
introspection:

| Upstream flag | Replacement |
|---|---|
| `TouchesBegan` / `Moved` / `Ended` / `Cancelled` | `_ASDisplayView` only forwarded touches when the node overrode them. `DisplayView` always forwards to the node's open hook, and the default hook calls the view's `super` (UIKit behaviour: pass to the next responder). Overriding replaces the forwarding. This is a behaviour change: calling `super` from an override now forwards the touch, where upstream's base was a no-op. |
| `LayoutSpecThatFits` | `layoutSpecThatFits(_:)` returns an optional; `nil` (the default) means "not implemented", and `calculateLayoutThatFits` falls back to `calculateSizeThatFits`. |
| `CalcLayoutThatFits`, `CalcSizeThatFits` | Only Yoga's `implementsLayoutMethod` read them. `implementsLayoutMethod` is now an overridable var defaulting to `layoutSpecBlock != nil`. The assertion that at most one of the three layout methods is overridden is dropped. |
| `DrawRect` (`+drawRect:withParameters:isCancelled:isRasterizing:`), `ImageDisplay` (`+displayWithParameters:isCancelled:`) | `open class var displayFunction: DisplayFunction?`, either `.draw` or `.image` with `@Sendable` closures. It is read once per instance at init into a stored `let`. `nil` means the node draws nothing. |
| `DrawParameters` (`-drawParametersForAsyncLayer:`) | `open func drawParameters() -> (any Sendable)?`, default `nil`. |
| `DidInit`, `WillDealloc` (`baseDidInit` / `baseWillDealloc`) | Dropped: these were hooks for categories, which Swift does not need. |
| `FetchData` / `ClearFetchedData` (deprecated) | Dropped; `didEnterPreloadState` / `didExitPreloadState` cover them. |
| `checkResponderCompatibility` (`+initialize` asserting that responder overrides on the node match the view class) | Dropped. `DisplayView` forwards every responder method to the node's open hooks, so there is no incompatible setup to detect. |

### Associated objects → stored properties

- `asyncdisplaykit_node` is a stored `weak var node` on `DisplayView` and on `DisplayLayer`.
- Plain UIKit views and layers backing synchronous nodes (view/layer blocks, custom view classes) are
  found through `NodeLookup`. This is a main-thread side table keyed by object identity that holds
  weak references to both the layer and the node; stale entries are purged lazily.
- The same table record holds the transaction-container state for layers that are not
  `DisplayLayer`s: the current transaction, the pending transactions and the container flag.

### Pending state: table-driven

`PendingState` replaces `_ASPendingState`'s roughly 60 hand-written setters and "was set" bits:

- A values dictionary keyed by `PendingState.Property`, plus the `needsDisplay`, `needsLayout` and
  `needsLayoutIfNeeded` flags.
- `Property` is `CaseIterable`. Its declaration order is the application order (upstream's
  `applyToLayer:` / `applyToView:` order).
- Each case has a `target`:
  - `.layer`: also applied to layer-backed nodes;
  - `.viewOrLayer`: applied to the view if there is one, else the layer;
  - `.viewOnly`: recorded but never applied for layer-backed nodes;
  - `.special` (frame).
- Typed access goes through `BridgedKey<Value>`, which carries upstream's defaults.
- Moving values to and from real views and layers goes through the main-actor
  `BridgedPropertyTable`, with one entry per property.
- `PendingStateController` (a Mutex-guarded `Sendable` class) flushes nodes written off main after
  load.

### Async API (alongside the synchronous one)

| API | Behaviour |
|---|---|
| `waitUntilLoaded() async throws` | Resumes after `onDidLoad` blocks and `didLoad()` have run. Throws `CancellationError` if the waiting task is cancelled; the node is not affected. |
| `measuredLayout(fitting:parentSize:) async -> Layout` | Same cache as `layoutThatFits`. The separate name avoids sync/async overload confusion. |
| `recursivelyEnsureDisplay() async throws` (main actor) | Cancelling the task bumps each node's display sentinel (cancelling in-flight async display) and throws. |
| `transitionLayout(to:animated:) async -> Bool` (main actor) | Returns whether the transition completed. Cancelling the task calls `cancelLayoutTransition()`. |
| `LayoutElementContext.transitionID` | A `@TaskLocal`, replacing the thread-local context stack, so the context follows async measurement. |

### Other decisions

- `ViewBlock` / `LayerBlock` / `DidLoadBlock` are `@MainActor @Sendable` closures.
- `LayoutSpecBlock` is a `@Sendable (DisplayNode, SizeRange) -> any LayoutContainer`.
- Interface-state delegates use the `InterfaceStateDelegate` protocol, whose requirements are
  individually `@MainActor`. This lets the non-main-actor-by-default `NodeController` generic
  conform. Delegates are held weakly, with no limit (upstream allowed 4). `nodeWillCalculateLayout`
  is dropped because only Yoga used it.
- `NodeController<Node: DisplayNode>` is a generic `@MainActor open class`. Its node access and
  `loadNode()` are nonisolated.
- Traits: the `ASTraitCollection` object and `ASTraitEnvironment` are replaced by KimeLayout's
  `TraitCollection` value and `LayoutElement.traitCollection`. Bridging goes through
  `TraitCollection(UITraitCollection)` and `.uiTraitCollection`.
- The graphics helper is `Graphics.makeImage(traitCollection:size:opaque:scale:sourceImage:isCancelled:work:)`
  (renamed so it does not collide with SwiftUI's `GraphicsContext`).
- Main-thread deallocation: the node's `deinit` hands `_view`, `_layer`, the placeholder layer and the
  clip-corner layers to `MainThread.releaseOnMain`. The `needsMainThreadDeallocation` heuristics and
  `ASMainThreadDeallocation`'s ivar scanning are dropped.
- Framework initialisation: `KimeDisplayFramework.initializeIfNeeded()` runs once on main from the
  first node init. It reads the default `allowsGroupOpacity` / `allowsEdgeAntialiasing`, starts the
  main transaction group, and calls `ConfigurationManager.shared.frameworkDidInitialize()`.
- `DisplayLayer.allowsHighlightDrawing` is stored so that KimeNodes can conform `DisplayLayer` to
  KimeText's `HighlightOverlayHost` (KimeDisplay does not depend on KimeText). It defaults to false,
  as upstream's `as_allowsHighlightDrawing`; with true, a text node's own layer took its highlight
  overlay and clipped it.
- `DisplayFunction.draw` receives a `DrawingContext` (CGContext, bounds, parameters,
  isRasterizing, isCancelled). It is deliberately not `Sendable`: it never leaves the drawing
  closure.

## File grouping

Sources (`Sources/KimeDisplay/`):

| Group | Files |
|---|---|
| Kernel | `DisplayNode.swift` (all stored state: atomics, immutable lets, `DisplayNodeStorage`; every open hook), `DisplayNode+Loading.swift`, `DisplayNode+Hierarchy.swift`, `DisplayNode+InterfaceState.swift`, `DisplayNode+Bridge.swift`, `PendingState.swift` (PendingState, BridgedKey, BridgedPropertyTable, PendingStateController), `DisplayView.swift` (all its stored state), `DisplayLayer.swift` (all its stored state, `DisplayLayerDelegate`), `InterfaceState.swift` (InterfaceState, HierarchyState, InterfaceStateDelegate), `NodeLookup.swift` |
| L (layout) | `DisplayNode+Layout.swift`, `DisplayNode+LayoutTransition.swift`, `DisplayNodeLayout.swift` (+ performance measurement types), `LayoutTransition.swift`, `TransitionContext.swift` (ContextTransitioning), `LayoutElementContext.swift`, `TraitBridging.swift` |
| D (display) | `DisplayNode+Display.swift` (async display, rasterization, placeholders, corner rounding, suspension), `DisplayLayer+Display.swift`, `DisplayFunction.swift` (DisplayFunction, DrawingContext, ContextModifier, CornerRoundingType), `AsyncTransaction.swift`, `AsyncTransactionGroup.swift`, `AsyncTransactionContainer.swift`, `Graphics.swift`, `CoreAnimationExtras.swift` (+ CornerLayerDelegate) |
| A (accessibility and extras) | `DisplayNode+Accessibility.swift`, `DisplayView+Accessibility.swift`, `DisplayNode+Events.swift`, `DisplayView+Events.swift`, `ResponderChain.swift`, `DisplayNodeExtras.swift`, `DisplayNode+Ancestry.swift`, `NodeController.swift`, `DisplayNode+Debugging.swift` |

Tests (`Tests/KimeDisplayTests/`) use the same groups as subdirectories: `Kernel/`, `Layout/`,
`Display/`, `Accessibility/`. `ASDisplayNodeTests.mm` spans every group; its tests are split into
per-group suites (e.g. `DisplayNodeBridgeTests`, `DisplayNodeHierarchyTests` in `Kernel/`,
`DisplayNodeLayoutGroupTests` in `Layout/`, `DisplayNodeDisplayGroupTests` in `Display/`,
`DisplayNodeExtrasGroupTests` in `Accessibility/`).

Per-group gates (`KIME_ONLY=<list> scripts/verify.sh KimeDisplay full`; each list is every suite in
the group's directory):

| Group | `KIME_ONLY` |
|---|---|
| Kernel | `InterfaceStateTests,PendingStateTests,BridgedPropertiesTests,DisplayNodeBridgeTests,DisplayNodeHierarchyTests,DisplayNodeAppearanceTests,LoadingAsyncTests,ConcurrencyStressTests,OverrideDetectionTests` |
| L | `DisplayNodeImplicitHierarchyTests,DisplayNodeLayoutGroupTests,DisplayNodeLayoutTests,LayoutEngineTests,LayoutFlatteningTests,LayoutTransitionTests,MeasurementTests,TraitBridgingTests` |
| D | `AsyncDisplayTests,CALayerTests,DisplayLayerTests,DisplayNodeDisplayGroupTests,DisplayNodeSnapshotTests,GraphicsContextTests,TransactionGroupTests,TransactionTests` |
| A | `DescriptionTests,DisplayNodeExtrasGroupTests,DisplayNodeExtrasTests,DisplayViewAccessibilityTests,NodeControllerTests` |

Test support (`Tests/KimeUITestSupport/`):

- `DisplayNodeTestsHelper.swift` (`ASDisplayNodeTestsHelper`): run loop until a condition (sync and
  async), `sizeToFit`, waiting for the CA transaction queue, thread helpers, `CallRecorder` and
  `Counter`.
- `LayoutTestNode.swift` (`ASLayoutTestNode`): the OCMock strict mock becomes a call log.
- `LayoutFixture.swift` (`ASTLayoutFixture`).
- `SnapshotSupport.swift` (`ASSnapshotTestCase`):
  - synchronous recursive render;
  - a pixel comparator that renders at @3x and compares against the upstream PNGs found through
    `SnapshotReference`, with per-pixel tolerance 0.02 and overall tolerance 0.02;
  - on failure, the actual, reference and diff images are written to
    `$TMPDIR/KimeSnapshotFailures/<suite>/`.

## Sources

| Upstream file | Swift file(s) | Status | Notes |
|---|---|---|---|
| ASDisplayNode.h / .mm (class, init, dealloc, loading, view/layer blocks, onDidLoad) | DisplayNode.swift, DisplayNode+Loading.swift | ported | See Design. `initWithViewClass:` / `initWithLayerClass:` are `package` inits; the public overridable `viewClass` / `layerClass` class vars replace them for subclasses. |
| ASDisplayNode.mm (hierarchy, coordinate conversion) | DisplayNode+Hierarchy.swift | ported | `UIView.addSubnode` / `CALayer.addSubnode` live here too (UIView+ASConvenience subnode part). |
| ASDisplayNode.mm (interface state, hierarchy state, visibility, enter/exit hierarchy, delegates) | DisplayNode+InterfaceState.swift, InterfaceState.swift | ported | Interface-state coalescing goes through KimeCore's `CATransactionQueue`. |
| ASDisplayNode+Subclasses.h | DisplayNode.swift (all open hooks) | ported | See the subclassing contract table. |
| ASDisplayNode+Beta.h | DisplayNode.swift, DisplayNode+Layout.swift, DisplayNode+Display.swift, DisplayNode+Accessibility.swift | ported | `recursivelyEnsureDisplaySynchronously:`, context modifiers, measurement options, accessibility container and defaults, `willCalculateLayout`, `enableSubtreeRasterization`. The collection-update exception suppression and the memory-warning range mode are dropped (they belong to KimeLists). |
| ASDisplayNode+InterfaceState.h | InterfaceState.swift | ported | The `ASInterfaceStateDelegate` protocol has per-member `@MainActor`. |
| ASDisplayNode+Layout.mm, ASDisplayNode+LayoutSpec.h/.mm | DisplayNode+Layout.swift, DisplayNode+LayoutTransition.swift | ported | Measurement caching with layout versions, `layoutSpecBlock`, automatic subnode management, trait propagation. |
| ASDisplayNode+Convenience.h / .mm | DisplayNode+Ancestry.swift (`closestViewController`), ResponderChain.swift | ported | |
| ASDisplayNode+Ancestry.h / .mm | DisplayNode+Ancestry.swift | ported | NSEnumerator becomes `UnfoldSequence`. |
| ASDisplayNodeExtras.h / .mm | DisplayNodeExtras.swift, NodeLookup.swift | ported | Free functions become static members of `DisplayNodeExtras`. The hierarchy-notification enable/disable pair becomes the scoped `withHierarchyNotificationsDisabled`. |
| Private/ASDisplayNodeInternal.h | DisplayNode.swift (`DisplayNodeStorage`, `Flags`) | ported | The bitfields become plain booleans. The 4-delegate limit is dropped. |
| Private/ASDisplayNode+FrameworkPrivate.h | DisplayNode+InterfaceState.swift, DisplayNode+Layout.swift, DisplayNode+Events.swift | ported | `package` API for KimeNodes/KimeLists/KimeControllers. |
| Private/ASDisplayNode+AsyncDisplay.mm | DisplayNode+Display.swift | ported | The display block is built on main and runs off main; what it draws is captured into the Sendable `NodeDrawing`. Subtree rasterization collects `(CGContext) -> Void` blocks. See "Group D deviations". |
| Private/ASDisplayNode+UIViewBridge.mm | DisplayNode+Bridge.swift, DisplayNode+Accessibility.swift | ported | Generic `bridgedValue` / `setBridgedValue` replace the macros. |
| Private/ASDisplayNodeLayout.h / .mm | DisplayNodeLayout.swift | ported | Value struct. |
| Private/ASDisplayNodeCornerLayerDelegate.h / .mm | CoreAnimationExtras.swift (`CornerLayerDelegate`) | ported | Returns `NSNull` for every key. |
| Private/_ASPendingState.h / .mm | PendingState.swift | ported | Table-driven; see Design. |
| Private/ASPendingStateController.h / .mm | PendingState.swift (`PendingStateController`) | ported | Mutex-guarded; strongly holds nodes until flushed. |
| Details/_ASDisplayLayer.h / .mm | DisplayLayer.swift, DisplayLayer+Display.swift | ported | Stored `node`, `asyncDelegate`, `allowsHighlightDrawing`. |
| Details/_ASDisplayView.h / .mm | DisplayView.swift, DisplayView+Events.swift | ported | Every responder and touch override forwards to the node. Hit testing, `point(inside:)` and the first-responder methods use upstream's re-entrancy (`_internalFlags.in…`, here the main-actor `ResponderReentrancy` side table): the node's base asks the view, whose re-entrant call gets UIView's behaviour, so view-subclass overrides apply. `super…` helpers give the node UIView's touch behaviour. Group A part ported. |
| Details/_ASDisplayViewAccessiblity.h / .mm | DisplayView+Accessibility.swift, DisplayNode+Accessibility.swift | ported | `ASAccessibilityElement` → `AccessibilityElement`, `ASAccessibilityCustomAction` → `AccessibilityCustomAction` (closure-based: its handler calls `performAccessibilityCustomAction(_:)` on the node, as upstream's target/selector did). Elements are not cached (upstream dropped the cache). The ASCollectionNode/ASTableNode check becomes "a subtree node's loaded view is a UICollectionView/UITableView". The default comparator keeps upstream's size tie-break (shorter, then thinner). |
| Details/UIView+ASConvenience.h | PendingState.swift, DisplayNode+Bridge.swift, DisplayNode+Hierarchy.swift | ported | The property protocols become the `PendingState.Property` table. |
| Details/_ASCoreAnimationExtras.h / .mm | CoreAnimationExtras.swift | ported | `resizableRoundedImage` (UIImage+ASConvenience) lives here too, without upstream's path cache. |
| Details/ASResponderChainEnumerator.h / .mm, UIResponder+AsyncDisplayKit | ResponderChain.swift | ported | `responderChain` sequence and `closestViewController`. |
| Details/Transactions/_ASAsyncTransaction.h / .mm | AsyncTransaction.swift | ported | Mutex-guarded `Sendable` class. Operation completions are `@MainActor`. `ASAsyncTransactionQueue` → `AsyncTransactionQueue` (thread limit per dispatch queue, priority order after the first thread). Completions are applied on the main run loop, not the main queue (see "Group D deviations"). |
| Details/Transactions/_ASAsyncTransactionGroup.h / .mm | AsyncTransactionGroup.swift | ported | `@MainActor`, run-loop observer; started by `KimeDisplayFramework.initializeIfNeeded()`. |
| Details/Transactions/_ASAsyncTransactionContainer.h / .mm, +Private.h | AsyncTransactionContainer.swift, NodeLookup.swift | ported | Per-layer state lives in the NodeLookup side table instead of associated objects. |
| ASGraphicsContext.h / .mm | Graphics.swift | ported | `Graphics.makeImage`; cancellation is checked before and after `work` (`runDrawingActions`), as upstream. |
| Private/ASLayoutTransition.h / .mm, Details/NSArray+Diffing.mm (move-detecting diff) | LayoutTransition.swift | ported | Subnode operations are computed once. `SubnodeDiff` ports `asdk_diffWithArray:…moves:` comparing nodes by identity (KimeDisplay does not depend on KimeData's `ArrayDiff`). |
| Private/_ASTransitionContext.h / .mm, ASContextTransitioning.h | TransitionContext.swift | ported | `ContextTransitioning` is a `@MainActor` protocol; the string keys become `TransitionContextKey`. |
| Private/Layout/ASLayoutElementPrivate.h (`ASLayoutElementContext`) | LayoutElementContext.swift | ported | Moved here from KimeLayout; the thread-local stack becomes a `@TaskLocal`. |
| ASTraitCollection.h / .mm | TraitBridging.swift | ported | The object and `ASTraitEnvironment` are dropped (see Design); the UIKit bridging is kept. |
| ASMainThreadDeallocation.h / .mm | DisplayNode+Loading.swift (`baseDeinit`) | ported | The ivar scanning is dropped; the view and layers are released through `MainThread.releaseOnMain`. |
| ASNodeController+Beta.h / .mm | NodeController.swift | ported | Generic over the node type. The default `loadNode()` creates a plain `DisplayNode`, as upstream; a controller whose `Node` is a subclass must override it (`DisplayNode.init()` is not `required`). `loadNode()` runs under the controller's recursive lock, so concurrent first accesses create one node. |
| ASInternalHelpers (override detection half) | DisplayNode.swift | dropped | `ASSubclassOverridesSelector` / `ASSubclassOverridesClassSelector` are replaced by the hook design. |
| ASInternalHelpers (`ASInitializeFrameworkMainThread`) | DisplayNode+Loading.swift (`KimeDisplayFramework`) | ported | Calls `ConfigurationManager.shared.frameworkDidInitialize()` once on main. |
| Private/_ASScopeTimer.h | DisplayNode+Layout.swift (`calculateLayoutThatFits` timing), DisplayNodeLayout.swift (`PerformanceMeasurementOptions`, `PerformanceMeasurements`) | ported | The RAII scope timer is absorbed into the performance measurement: the timed phases read `CACurrentMediaTime()` before and after and add the difference to the node's totals. |
| ASDisplayNode+Yoga, ASYogaUtilities, Layout/ASYoga* | — | dropped | Yoga is not ported. |

## Tests

One row per upstream test method, including the `DISABLED_` ones (205 rows: 90 ported, 100 adapted, 14 dropped, 1 moved to KimeNodes).
"Adapted" keeps the assertion semantics and changes the mechanics (OCMock → fakes, swizzling → subclass injection,
stand-in nodes for types owned by other modules). Every "dropped" row says why.

| Upstream test | Swift test | Status | Notes |
|---|---|---|---|
| ASDisplayNodeTests.testViewCreatedOffThreadCanBeRealizedOnThread | DisplayNodeTests.viewCreatedOffThreadCanBeRealizedOnThread | ported | `executeOffThread:` becomes an awaited `Task.detached` |
| ASDisplayNodeTests.testNodeCreatedOffThreadWithExistingView | DisplayNodeTests.nodeCreatedOffThreadWithExistingView | ported | |
| ASDisplayNodeTests.testNodeCreatedOffThreadWithLazyView | DisplayNodeTests.nodeCreatedOffThreadWithLazyView | ported | |
| ASDisplayNodeTests.testNodeCreatedWithLazyAsyncView | DisplayNodeTests.nodeCreatedWithLazyAsyncView | adapted | the `XCTAssertThrows([node view])` part traps (untestable without exit tests); the `isSynchronous` check is kept |
| ASDisplayNodeTests.testDefaultPropertyValuesLayer | DisplayNodeTests.defaultPropertyValuesLayer | adapted | contentsScale is compared with `ScreenScale.current`, not the hard-coded 3.0 |
| ASDisplayNodeTests.testDefaultPropertyValuesView | DisplayNodeTests.defaultPropertyValuesView | adapted | same |
| ASDisplayNodeTests.testSimpleUIViewBridgePropertiesSetOffThreadPropagate | DisplayNodeTests.simpleUIViewBridgePropertiesSetOffThreadPropagate | ported | |
| ASDisplayNodeTests.testSimpleCALayerBridgePropertiesSetOffThreadPropagate | DisplayNodeTests.simpleCALayerBridgePropertiesSetOffThreadPropagate | ported | |
| ASDisplayNodeTests.testPropertiesSetOffThreadBeforeLoadingExternalView | DisplayNodeTests.propertiesSetOffThreadBeforeLoadingExternalView | ported | |
| ASDisplayNodeTests.testPropertiesSetOnThreadAfterLoadingExternalView | DisplayNodeTests.propertiesSetOnThreadAfterLoadingExternalView | ported | |
| ASDisplayNodeTests.testPropertiesSetOffThreadBeforeLoadingExternalLayer | DisplayNodeTests.propertiesSetOffThreadBeforeLoadingExternalLayer | adapted | the CAShapeLayer is created inside the layer block because CALayer is not Sendable |
| ASDisplayNodeTests.testPropertiesSetOnThreadAfterLoadingExternalLayer | DisplayNodeTests.propertiesSetOnThreadAfterLoadingExternalLayer | ported | |
| ASDisplayNodeTests.testDeriveFrameFromBoundsPositionAnchorPoint | DisplayNodeTests.deriveFrameFromBoundsPositionAnchorPoint | ported | |
| ASDisplayNodeTests.testSetFrameSetsBoundsPosition | DisplayNodeTests.setFrameSetsBoundsPosition | ported | |
| ASDisplayNodeTests.testDisplayNodePointConversionWithFrames | DisplayNodeTests.displayNodePointConversionWithFrames | ported | |
| ASDisplayNodeTests.testDisplayNodePointConversionWithNonZeroBounds | DisplayNodeTests.displayNodePointConversionWithNonZeroBounds | ported | |
| ASDisplayNodeTests.testDisplayNodePointConversionWithNonZeroAnchorPoint | DisplayNodeTests.displayNodePointConversionWithNonZeroAnchorPoint | ported | |
| ASDisplayNodeTests.testDisplayNodePointConversionAgainstSelf | DisplayNodeTests.displayNodePointConversionAgainstSelf | ported | |
| ASDisplayNodeTests.testDisplayNodePointConversionFailureFromDisjointHierarchies | DisplayNodeTests.displayNodePointConversionFailureFromDisjointHierarchies | adapted | the throwing halves trap (untestable without exit tests); the same-hierarchy halves are kept |
| ASDisplayNodeTests.testDisplayNodePointConversionOnDeepHierarchies | DisplayNodeTests.displayNodePointConversionOnDeepHierarchies | ported | |
| ASDisplayNodeTests.testThatConvertPointGoesToWindowWhenPassedNil | DisplayNodeTests.convertPointGoesToWindowWhenPassedNil | ported | |
| ASDisplayNodeTests.testThatConvertPointGoesToWindowWhenPassedNil_layerBacked | DisplayNodeTests.convertPointGoesToWindowWhenPassedNilLayerBacked | ported | |
| ASDisplayNodeTests.testBackgroundColorOpaqueRelationshipView | DisplayNodeTests.backgroundColorOpaqueRelationshipView | ported | |
| ASDisplayNodeTests.testBackgroundColorOpaqueRelationshipLayer | DisplayNodeTests.backgroundColorOpaqueRelationshipLayer | ported | |
| ASDisplayNodeTests.testBackgroundColorOpaqueRelationshipNoView | DisplayNodeTests.backgroundColorOpaqueRelationshipNoView | ported | |
| ASDisplayNodeTests.testBackgroundColorOpaqueRelationshipNoLayer | DisplayNodeTests.backgroundColorOpaqueRelationshipNoLayer | ported | |
| ASDisplayNodeTests.testInitWithViewClass | DisplayNodeTests.initWithViewClass | ported | uses the package `init(viewClass:)` |
| ASDisplayNodeTests.testInitWithLayerClass | DisplayNodeTests.initWithLayerClass | ported | |
| ASDisplayNodeTests.testBounds | DisplayNodeTests.bounds | ported | |
| ASDisplayNodeTests.testScreenScale | DisplayNodeTests.screenScale | adapted | `ScreenScale.current` is compared with the window's `screen.scale` (`UIScreen.main` is deprecated) |
| ASDisplayNodeTests.testThatIfViewClassIsOverwrittenItsSynchronous | DisplayNodeTests.viewClassOverrideMakesNodeSynchronous | ported | |
| ASDisplayNodeTests.testThatIfLayerClassIsOverwrittenItsSynchronous | DisplayNodeTests.layerClassOverrideMakesNodeSynchronous | ported | |
| ASDisplayNodeTests.testThatSubnodeSafeAreaInsetsAreCalculatedCorrectly | DisplayNodeTests.subnodeSafeAreaInsetsAreCalculatedCorrectly | adapted | a plain UIViewController hosts the node, standing in for ASDKViewController (KimeControllers) |
| ASDisplayNodeTests.testReferenceCounting | DisplayNodeTests.referenceCounting | adapted | a weak reference plus a `do` scope replaces NS_VALID_UNTIL_END_OF_SCOPE |
| ASDisplayNodeTests.testAddingNodeToHierarchyRetainsNode | DisplayNodeTests.addingNodeToHierarchyRetainsNode | ported | relies on `DisplayView.keepaliveNode` |
| ASDisplayNodeTests.testAddingSubnodeDoesNotCreateRetainCycle | DisplayNodeTests.addingSubnodeDoesNotCreateRetainCycle | ported | |
| ASDisplayNodeTests.testThatUIKitDeallocationTrampoliningWorks | DisplayNodeTests.uiKitDeallocationTrampolining | adapted | only the view and layer are checked; the subclass-ivar scanning is dropped in Kime |
| ASDisplayNodeTests.testSubnodes | DisplayNodeTests.subnodes | adapted | `addSubnode(nil)` dropped (the parameter is non-optional) |
| ASDisplayNodeTests.testReplaceSubnodeNoView | DisplayNodeTests.replaceSubnodeNoView | ported | |
| ASDisplayNodeTests.testReplaceSubnodeNoLayer | DisplayNodeTests.replaceSubnodeNoLayer | ported | |
| ASDisplayNodeTests.testReplaceSubnodeView | DisplayNodeTests.replaceSubnodeView | ported | |
| ASDisplayNodeTests.testReplaceSubnodeLayer | DisplayNodeTests.replaceSubnodeLayer | ported | |
| ASDisplayNodeTests.testInsertSubnodeAtIndexView | DisplayNodeTests.insertSubnodeAtIndexView | adapted | nil insert dropped; invalid indexes observed through `NonFatalAssertion.handler` |
| ASDisplayNodeTests.testInsertSubnodeAtIndexLayer | DisplayNodeTests.insertSubnodeAtIndexLayer | adapted | same |
| ASDisplayNodeTests.testInsertSubnodeAtIndexNoView | DisplayNodeTests.insertSubnodeAtIndexNoView | adapted | same |
| ASDisplayNodeTests.testInsertSubnodeAtIndexNoLayer | DisplayNodeTests.insertSubnodeAtIndexNoLayer | adapted | same |
| ASDisplayNodeTests.testInsertSubviewAtIndexWithMeddlingViewsAndLayersViewBacked | DisplayNodeTests.insertSubviewAtIndexWithMeddlingViewsAndLayersViewBacked | ported | |
| ASDisplayNodeTests.testAppleBugInsertSubview | DisplayNodeTests.appleBugInsertSubview | ported | |
| ASDisplayNodeTests.testInsertSubviewAtIndexWithMeddlingView | DisplayNodeTests.insertSubviewAtIndexWithMeddlingView | ported | |
| ASDisplayNodeTests.testInsertSubnodeBelowWithView | DisplayNodeTests.insertSubnodeBelowWithView | adapted | nil-argument checks dropped (non-optional parameters) |
| ASDisplayNodeTests.testInsertSubnodeBelowWithNoView | DisplayNodeTests.insertSubnodeBelowWithNoView | adapted | same |
| ASDisplayNodeTests.testInsertSubnodeBelowWithNoLayer | DisplayNodeTests.insertSubnodeBelowWithNoLayer | adapted | same |
| ASDisplayNodeTests.testInsertSubnodeBelowWithLayer | DisplayNodeTests.insertSubnodeBelowWithLayer | adapted | same |
| ASDisplayNodeTests.testInsertSubnodeAboveWithView | DisplayNodeTests.insertSubnodeAboveWithView | adapted | same |
| ASDisplayNodeTests.testInsertSubnodeAboveWithNoView | DisplayNodeTests.insertSubnodeAboveWithNoView | adapted | same |
| ASDisplayNodeTests.testInsertSubnodeAboveWithLayer | DisplayNodeTests.insertSubnodeAboveWithLayer | adapted | same |
| ASDisplayNodeTests.testInsertSubnodeAboveWithNoLayer | DisplayNodeTests.insertSubnodeAboveWithNoLayer | adapted | same |
| ASDisplayNodeTests.testRemoveFromViewBackedLoadedSupernode | DisplayNodeTests.removeFromViewBackedLoadedSupernode | ported | |
| ASDisplayNodeTests.testRemoveFromLayerBackedLoadedSupernode | DisplayNodeTests.removeFromLayerBackedLoadedSupernode | ported | |
| ASDisplayNodeTests.testRemoveLayerBackedFromViewBackedLoadedSupernode | DisplayNodeTests.removeLayerBackedFromViewBackedLoadedSupernode | ported | |
| ASDisplayNodeTests.testSubnodeAddedBeforeLoadingExternalView | DisplayNodeTests.subnodeAddedBeforeLoadingExternalView | ported | |
| ASDisplayNodeTests.testSubnodeAddedAfterLoadingExternalView | DisplayNodeTests.subnodeAddedAfterLoadingExternalView | ported | |
| ASDisplayNodeTests.testInterfaceStateForNonCellNode | DisplayNodeTests.interfaceStateForNonCellNode | adapted | an explicit `waitForCATransactionQueue()` replaces the setInterfaceState override |
| ASDisplayNodeTests.testInterfaceStateForCellNode | DisplayNodeTests.interfaceStateForCellNode | adapted | a node with `supportsRangeManagedInterfaceState` = true stands in for ASCellNode (KimeLists) |
| ASDisplayNodeTests.testSetNeedsPreloadImmediateState | DisplayNodeTests.setNeedsPreloadImmediateState | adapted | range-managed node stands in for ASCellNode |
| ASDisplayNodeTests.testPreloadExitingAndEnteringRange | DisplayNodeTests.preloadExitingAndEnteringRange | adapted | same, plus `hierarchyState = .rangeManaged` |
| ASDisplayNodeTests.testDidEnterDisplayIsCalledWhenNodesEnterDisplayRange | DisplayNodeTests.didEnterDisplayIsCalledWhenNodesEnterDisplayRange | adapted | explicit queue wait |
| ASDisplayNodeTests.testDidExitDisplayIsCalledWhenNodesExitDisplayRange | DisplayNodeTests.didExitDisplayIsCalledWhenNodesExitDisplayRange | adapted | explicit queue wait |
| ASDisplayNodeTests.testDidEnterPreloadIsCalledWhenNodesEnterPreloadRange | DisplayNodeTests.didEnterPreloadIsCalledWhenNodesEnterPreloadRange | adapted | explicit queue wait |
| ASDisplayNodeTests.testDidExitPreloadIsCalledWhenNodesExitPreloadRange | DisplayNodeTests.didExitPreloadIsCalledWhenNodesExitPreloadRange | adapted | explicit queue wait |
| ASDisplayNodeTests.testThatLayerBackedSubnodesAreMarkedInvisibleBeforeDeallocWhenSupernodesViewIsRemovedFromHierarchyWhileBeingRetained | DisplayNodeTests.layerBackedSubnodesAreMarkedInvisibleBeforeDeallocWhenSupernodesViewIsRemovedWhileRetained | ported | |
| ASDisplayNodeTests.testThatLayerDelegateDoesntDangleAndCauseCrash | DisplayNodeTests.layerDelegateDoesNotDangleAndCauseCrash | ported | |
| ASDisplayNodeTests.testThatOnDidLoadThrowsIfCalledOnLoadedOffMain | — | dropped | traps (thread-affinity assertion); untestable without exit tests. The non-trapping half is the new `onDidLoadOnLoadedNodeRunsImmediately` |
| ASDisplayNodeTests.testThatOnDidLoadWorks | DisplayNodeTests.onDidLoadWorks | ported | |
| ASDisplayNodeTests.testSubnodesFastEnumeration | DisplayNodeTests.subnodesEnumeration | ported | |
| ASDisplayNodeTests.testInsertExistingSubnode | DisplayNodeTests.insertExistingSubnode | adapted | XCTAssertThrows becomes a recorded `NonFatalAssertion.handler` failure |
| ASDisplayNodeTests.testThatItsSafeToAutomeasureANodeMidTransition | DisplayNodeTests.itsSafeToAutomeasureANodeMidTransition | ported | |
| ASDisplayNodeTests.testSettingPropertiesViaStyllableProtocol | DisplayNodeTests.settingPropertiesViaStylableProtocol | ported | `styled { }` |
| ASDisplayNodeTests.testThatStackSpecOrdersSubnodesCorrectlyRandomness | DisplayNodeTests.stackSpecOrdersSubnodesCorrectlyRandomness | ported | |
| ASDisplayNodeTests.testThatStackSpecOrdersSubnodesCorrectly | DisplayNodeTests.stackSpecOrdersSubnodesCorrectly | ported | |
| ASDisplayNodeTests.testThatOverlaySpecOrdersSubnodesCorrectly | DisplayNodeTests.overlaySpecOrdersSubnodesCorrectly | ported | |
| ASDisplayNodeTests.testThatBackgroundLayoutSpecOrdersSubnodesCorrectly | DisplayNodeTests.backgroundLayoutSpecOrdersSubnodesCorrectly | ported | |
| ASDisplayNodeTests.testThatNodeGetsRenderedIfItGoesFromZeroSizeToRealSizeButOnlyOnce | DisplayNodeTests.nodeGetsRenderedIfItGoesFromZeroSizeToRealSizeButOnlyOnce | adapted | a fileprivate `.image` node stands in for ASImageNode (KimeNodes) |
| ASDisplayNodeTests.testThatRasterizedNodesGetInterfaceStateUpdatesWhenContainerEntersHierarchy | DisplayNodeTests.rasterizedNodesGetInterfaceStateUpdatesWhenContainerEntersHierarchy | adapted | an explicit CA transaction queue wait replaces the setInterfaceState override |
| ASDisplayNodeTests.testThatRasterizedNodesGetInterfaceStateUpdatesWhenAddedToContainerThatIsInHierarchy | DisplayNodeTests.rasterizedNodesGetInterfaceStateUpdatesWhenAddedToContainerThatIsInHierarchy | adapted | same |
| ASDisplayNodeTests.testThatRasterizingWrapperNodesIsNotAllowed | — | dropped | fatal assertion traps; untestable without exit tests |
| ASDisplayNodeTests.testThatSubnodesGetDisplayUpdatesIfRasterized | DisplayNodeTests.subnodesGetDisplayUpdatesIfRasterized | ported | |
| ASDisplayNodeTests.testThatSubnodeGetsInterfaceStateSetIfRasterized | DisplayNodeTests.subnodeGetsInterfaceStateSetIfRasterized | ported | |
| ASDisplayNodeTests.testCornerRoundingTypeClippingRoundedCornersIsUsingASDisplayNodeCornerLayerDelegate | DisplayNodeTests.clippingCornerLayersUseCornerLayerDelegate | ported | |
| ASDisplayNodeTests.testLayerActionForKeyIsCalled | DisplayNodeTests.layerActionForKeyIsCalled | adapted | the OCMock partial mock becomes a recording subclass |
| ASDisplayNodeTests.testPlaceholder | DisplayNodeTests.placeholder | ported | |
| ASDisplayNodeTests.testOverriddenNodeFirstResponderBehavior | DisplayNodeTests.overriddenNodeFirstResponderBehavior | ported | |
| ASDisplayNodeTests.testOverriddenDisplayViewFirstResponderBehavior | DisplayNodeTests.overriddenDisplayViewFirstResponderBehavior | ported | |
| ASDisplayNodeTests.testOverriddenViewFirstResponderBehavior | DisplayNodeTests.overriddenViewFirstResponderBehavior | ported | |
| ASDisplayNodeTests.testDefaultFirstResponderBehavior | DisplayNodeTests.defaultFirstResponderBehavior | ported | |
| ASDisplayNodeTests.testResponderMethodsBehavior | — | moved to KimeNodes | ASEditableTextNode forwards responder methods to its UITextView; ported as `EditableTextNodeTests.responderMethodsBehavior` (KimeNodes.md § Tests, group T) |
| ASDisplayNodeTests.testResponderOverrrideCanBecomeFirstResponder | DisplayNodeTests.responderOverrideCanBecomeFirstResponder | adapted | the window's private `firstResponder` is replaced by `superIsFirstResponder` and `node.isFirstResponder` |
| ASDisplayNodeTests.testUnsupportedResponderSetupWillThrow | DisplayNodeTests.unsupportedResponderSetupDoesNotForward | adapted | `checkResponderCompatibility` is gone, so nothing throws; checks the observable non-forwarding |
| ASDisplayNodeTests.testDebugDescription | DisplayNodeTests.recursiveDebugDescriptionIncludesSubnodes | adapted | UIView's private `-recursiveDescription` is replaced by structural checks |
| ASDisplayNodeTests.testNameInDescriptionLayer | DisplayNodeTests.nameInDescriptionLayer | ported | |
| ASDisplayNodeTests.testNameInDescriptionView | DisplayNodeTests.nameInDescriptionView | ported | |
| ASDisplayNodeTests._testThatHavingTheSameNodeTwiceInALayoutSpecCausesExceptionOnLayoutCalculation | — | dropped | disabled upstream (leading underscore); expected an ObjC exception, which is a trap in Kime and cannot be tested without exit tests (unavailable on the simulator) |
| ASDisplayNodeTests.DISABLED_testThatItIsAllowedToRetrieveDebugDescriptionIncludingVCOffMainThread | — | dropped | disabled upstream |
| ASDisplayLayerTests.testDelegateDisplaySync | DisplayLayerTests.delegateDisplaySync | adapted | respondsToSelector modes become an OptionSet; class drawing becomes a DisplayFunction; delegate callbacks are observed through the display hooks |
| ASDisplayLayerTests.testDelegateDisplayAsync | DisplayLayerTests.delegateDisplayAsync | adapted | same; `dispatch_suspend` acts on `DisplayLayer.displayQueue` |
| ASDisplayLayerTests.testDelegateDrawInContextSync | DisplayLayerTests.delegateDrawInContextSync | adapted | `.draw` DisplayFunction |
| ASDisplayLayerTests.testDelegateDrawInContextAsync | DisplayLayerTests.delegateDrawInContextAsync | adapted | `.draw` DisplayFunction |
| ASDisplayLayerTests.testDelegateDisplayAndDrawInContextSync | DisplayLayerTests.delegateDisplayAndDrawInContextSync | adapted | a node can have only one DisplayFunction, so `.image` is used (upstream's precedence); expected counts unchanged |
| ASDisplayLayerTests.testDelegateDisplayAndDrawInContextAsync | DisplayLayerTests.delegateDisplayAndDrawInContextAsync | adapted | same |
| ASDisplayLayerTests.testCancelAsyncDisplay | DisplayLayerTests.cancelAsyncDisplay | adapted | `cancelAsyncDisplay()` is not overridable; the test brackets its own call |
| ASDisplayLayerTests.DISABLED_testTransaction | DisplayLayerTests.transaction | adapted | disabled as upstream; checks `asyncTransactionContainerState` instead of overriding the container callbacks |
| ASDisplayLayerTests.testSuspendResumeAsync | DisplayLayerTests.suspendResumeAsync | adapted | fakes as above |
| ASDisplayLayerTests.testSuspendResumeSync | DisplayLayerTests.suspendResumeSync | adapted | fakes as above |
| ASDisplayLayerTests.testSetPosition | DisplayLayerTests.setPosition | adapted | XCTAssertThrows becomes a check through `NonFatalAssertion.handler` |
| ASDisplayLayerTests.testSetTransform | DisplayLayerTests.setTransform | adapted | same |
| ASDisplayNodeAppearanceTests.testAppearanceMethodsCalledWithRootNodeInWindowLayer | DisplayNodeAppearanceTests.appearanceMethodsCalledWithRootNodeInWindowLayer | adapted | the swizzle becomes a counting subclass overriding the hierarchy hooks |
| ASDisplayNodeAppearanceTests.testAppearanceMethodsCalledWithRootNodeInWindowView | DisplayNodeAppearanceTests.appearanceMethodsCalledWithRootNodeInWindowView | adapted | same |
| ASDisplayNodeAppearanceTests.testAppearanceMethodsNoLayer | DisplayNodeAppearanceTests.appearanceMethodsNoLayer | adapted | same |
| ASDisplayNodeAppearanceTests.testAppearanceMethodsNoView | DisplayNodeAppearanceTests.appearanceMethodsNoView | adapted | same |
| ASDisplayNodeAppearanceTests.testAppearanceMethodsLayer | DisplayNodeAppearanceTests.appearanceMethodsLayer | adapted | same |
| ASDisplayNodeAppearanceTests.testAppearanceMethodsView | DisplayNodeAppearanceTests.appearanceMethodsView | adapted | same |
| ASDisplayNodeAppearanceTests.testSynchronousIntermediaryView | DisplayNodeAppearanceTests.synchronousIntermediaryView | ported | |
| ASDisplayNodeAppearanceTests.testMoveAcrossHierarchyLayer | DisplayNodeAppearanceTests.moveAcrossHierarchyLayer | adapted | counting subclass |
| ASDisplayNodeAppearanceTests.testMoveAcrossHierarchyView | DisplayNodeAppearanceTests.moveAcrossHierarchyView | adapted | counting subclass |
| ASDisplayNodeAppearanceTests.testMoveAcrossHierarchyManualLayer | DisplayNodeAppearanceTests.moveAcrossHierarchyManualLayer | adapted | the manual disable/enable pair becomes the scoped `withHierarchyNotificationsDisabled(on:)` |
| ASDisplayNodeAppearanceTests.testMoveAcrossHierarchyManualView | DisplayNodeAppearanceTests.moveAcrossHierarchyManualView | adapted | same |
| ASDisplayNodeAppearanceTests.testDisableWithNodeAPILayer | DisplayNodeAppearanceTests.disableWithNodeAPILayer | adapted | same |
| ASDisplayNodeAppearanceTests.testDisableWithNodeAPIView | DisplayNodeAppearanceTests.disableWithNodeAPIView | adapted | same |
| ASDisplayNodeAppearanceTests.testPreventManualAppearanceMethods | — | dropped | calling the hooks manually trips a debug assertion, which traps; untestable without exit tests |
| ASDisplayNodeImplicitHierarchyTests.testFeatureFlag | DisplayNodeImplicitHierarchyTests.featureFlag | ported | |
| ASDisplayNodeImplicitHierarchyTests.testInitialNodeInsertionWithOrdering | DisplayNodeImplicitHierarchyTests.initialNodeInsertionWithOrdering | ported | |
| ASDisplayNodeImplicitHierarchyTests.testInitialNodeInsertionWhenEnterPreloadState | DisplayNodeImplicitHierarchyTests.initialNodeInsertionWhenEnterPreloadState | ported | |
| ASDisplayNodeImplicitHierarchyTests.testCalculatedLayoutHierarchyTransitions | DisplayNodeImplicitHierarchyTests.calculatedLayoutHierarchyTransitions | ported | |
| ASDisplayNodeImplicitHierarchyTests.testLayoutTransitionMeasurementCompletionBlockIsCalledOnMainThread | DisplayNodeImplicitHierarchyTests.layoutTransitionMeasurementCompletionBlockIsCalledOnMainThread | ported | |
| ASDisplayNodeImplicitHierarchyTests.testMeasurementInBackgroundThreadWithLoadedNode | DisplayNodeImplicitHierarchyTests.measurementInBackgroundThreadWithLoadedNode | ported | |
| ASDisplayNodeImplicitHierarchyTests.testTransitionLayoutWithAnimationWithLoadedNodes | DisplayNodeImplicitHierarchyTests.transitionLayoutWithAnimationWithLoadedNodes | ported | |
| ASBridgedPropertiesTests.testTheresASharedInstance | BridgedPropertiesTests.theresASharedInstance | ported | |
| ASBridgedPropertiesTests.DISABLED_testThatDirtyNodesAreNotRetained | — | dropped | disabled upstream; Kime's controller holds nodes strongly until flushed, by design |
| ASBridgedPropertiesTests.testThatSettingABridgedViewPropertyInBackgroundGetsFlushedOnNextRunLoop | BridgedPropertiesTests.settingABridgedViewPropertyInBackgroundGetsFlushedOnNextRunLoop | ported | |
| ASBridgedPropertiesTests.testThatSettingABridgedLayerPropertyInBackgroundGetsFlushedOnNextRunLoop | BridgedPropertiesTests.settingABridgedLayerPropertyInBackgroundGetsFlushedOnNextRunLoop | ported | |
| ASBridgedPropertiesTests.testThatReadingABridgedViewPropertyInBackgroundThrowsAnException | — | dropped | traps (thread-affinity assertion); untestable without exit tests |
| ASBridgedPropertiesTests.testThatReadingABridgedLayerPropertyInBackgroundThrowsAnException | — | dropped | traps; untestable without exit tests |
| ASBridgedPropertiesTests.testThatSettingTintColorSetNeedsDisplayOnView | BridgedPropertiesTests.settingTintColorSetNeedsDisplayOnView | ported | |
| ASBridgedPropertiesTests.testThatManuallyFlushingTheSyncControllerImmediatelyAppliesChanges | BridgedPropertiesTests.manuallyFlushingTheSyncControllerImmediatelyAppliesChanges | adapted | `test_isFlushScheduled` becomes `hasChanges` |
| ASBridgedPropertiesTests.testThatFlushingTheControllerInBackgroundThrows | — | dropped | `flush()` is `@MainActor`, so calling it off main does not compile |
| ASBridgedPropertiesTests.testThatSettingABridgedPropertyOnMainThreadPassesDirectlyToView | BridgedPropertiesTests.settingABridgedPropertyOnMainThreadPassesDirectlyToView | ported | |
| ASBridgedPropertiesTests.testThatCallingSetNeedsLayoutFromBackgroundCausesItToHappenLater | BridgedPropertiesTests.callingSetNeedsLayoutFromBackgroundCausesItToHappenLater | ported | |
| ASBridgedPropertiesTests.testThatCallingSetNeedsLayoutOnACellNodeFromBackgroundIsSafe | BridgedPropertiesTests.callingSetNeedsLayoutOnACellNodeFromBackgroundIsSafe | adapted | a node overriding `rootNodeDidInvalidateSize()` stands in for ASCellNode |
| ASBridgedPropertiesTests.testThatCallingSetNeedsDisplayFromBackgroundCausesItToHappenLater | BridgedPropertiesTests.callingSetNeedsDisplayFromBackgroundCausesItToHappenLater | ported | |
| ASDisplayNodeExtrasTests.testShallowFindSubnodesOfSubclass | DisplayNodeExtrasTests.shallowFindSubnodesOfSubclass | ported | |
| ASDisplayNodeExtrasTests.testDeepFindSubnodesOfSubclass | DisplayNodeExtrasTests.deepFindSubnodesOfSubclass | ported | |
| ASDisplayNodeLayoutTests.testMeasureOnLayoutIfNotHappenedBefore | DisplayNodeLayoutTests.measureOnLayoutIfNotHappenedBefore | adapted | a spec-based node stands in for ASButtonNode (KimeNodes) |
| ASDisplayNodeLayoutTests.testNotAllowAddingSubnodesInLayoutSpecThatFits | — | dropped | ASDisplayNodeAssert traps; untestable without exit tests |
| ASDisplayNodeLayoutTests.testNotAllowModifyingSubnodesInLayoutSpecThatFits | — | dropped | same |
| ASDisplayNodeLayoutTests.testMeasureOnLayoutIfNotHappenedBeforeNoRemeasureForSameBounds | DisplayNodeLayoutTests.measureOnLayoutIfNotHappenedBeforeNoRemeasureForSameBounds | adapted | button stand-in; Counter |
| ASDisplayNodeLayoutTests.testThatLayoutWithInvalidSizeCausesException | — | dropped | `Layout.init` asserts on an invalid size; traps |
| ASDisplayNodeLayoutTests.testThatLayoutCreatedWithInvalidSizeCausesException | — | dropped | same |
| ASDisplayNodeLayoutTests.testThatLayoutElementCreatedInLayoutSpecThatFitsDoNotGetDeallocated | DisplayNodeLayoutTests.layoutElementCreatedInLayoutSpecThatFitsDoNotGetDeallocated | adapted | a fixed-size DisplayNode stands in for ASTextNode |
| ASLayoutEngineTests.testFirstLayoutPassWhenInWindow | LayoutEngineTests.firstLayoutPassWhenInWindow | adapted | OCMock strict mocks become checks on `LayoutTestNode.calls`; on/off-main-thread expectations are not checked |
| ASLayoutEngineTests.testSetNeedsLayoutAndNormalLayoutPass | LayoutEngineTests.setNeedsLayoutAndNormalLayoutPass | adapted | same |
| ASLayoutEngineTests.testLayoutTransitionWithAsyncMeasurement | LayoutEngineTests.layoutTransitionWithAsyncMeasurement | adapted | same; main-thread work is scheduled from a spec-block wrapper |
| ASLayoutEngineTests.testLayoutTransitionWithSyncMeasurement | LayoutEngineTests.layoutTransitionWithSyncMeasurement | adapted | same |
| ASLayoutEngineTests.testCallingSetNeedsLayoutOnANodeThatWasSubjectToMultipassLayout | LayoutEngineTests.callingSetNeedsLayoutOnANodeThatWasSubjectToMultipassLayout | adapted | same; keeps upstream's `enforceCorrectBehavior = NO` expectations |
| ASLayoutEngineTests.DISABLE_testASetNeedsLayoutInterferingWithTheCurrentTransition | — | dropped | disabled upstream |
| ASLayoutFlatteningTests.testThatFlattenedLayoutContainsOnlyDirectSubnodesInValidOrder | LayoutFlatteningTests.flattenedLayoutContainsOnlyDirectSubnodesInValidOrder | ported | |
| ASLayoutFlatteningTests.testThatLayoutWithNonNullPositionIsNotReused | LayoutFlatteningTests.layoutWithNonNullPositionIsNotReused | ported | |
| ASLayoutFlatteningTests.testThatLayoutWithNullPositionAndNoSublayoutIsReused | LayoutFlatteningTests.layoutWithNullPositionAndNoSublayoutIsReused | ported | |
| ASLayoutFlatteningTests.testThatLayoutWithNullPositionAndFlattenedNodeSublayoutsIsReused | LayoutFlatteningTests.layoutWithNullPositionAndFlattenedNodeSublayoutsIsReused | ported | |
| ASLayoutFlatteningTests.testThatLayoutWithNullPositionAndUnflattenedSublayoutsIsNotReused | LayoutFlatteningTests.layoutWithNullPositionAndUnflattenedSublayoutsIsNotReused | ported | |
| ASTransactionTests.testWeak | TransactionTests.weakTransaction | ported | |
| ASTransactionTests.testWeakWhenCancelled | TransactionTests.weakTransactionWhenCancelled | ported | |
| ASTransactionTests.testWeakWithSingleOperation | TransactionTests.weakTransactionWithSingleOperation | ported | |
| ASGraphicsContextTests.testCanceled | GraphicsContextTests.canceled | adapted | expectation becomes a Counter; the experiment toggle is dropped (only one drawing path) |
| ASGraphicsContextTests.testCanceledNil | GraphicsContextTests.canceledNil | adapted | same |
| ASGraphicsContextTests.testTraitCollectionPassedToWork | GraphicsContextTests.traitCollectionPassedToWork | adapted | same |
| ASDisplayViewAccessibilityTests.testAccessibilityElementsAccessors | DisplayViewAccessibilityTests.accessibilityElementsAccessors | ported | |
| ASDisplayViewAccessibilityTests.testThatSubnodeAccessibilityLabelAggregationWorks | DisplayViewAccessibilityTests.subnodeAccessibilityLabelAggregation | ported | |
| ASDisplayViewAccessibilityTests.testThatContainerAccessibilityLabelOverrideStopsAggregation | DisplayViewAccessibilityTests.containerAccessibilityLabelOverrideStopsAggregation | ported | |
| ASDisplayViewAccessibilityTests.testAccessibilityLayerBackedContainerWithinAccessibilityContainer | DisplayViewAccessibilityTests.layerBackedContainerWithinAccessibilityContainer | adapted | a labelled DisplayNode stands in for ASTextNode (KimeNodes) |
| ASDisplayViewAccessibilityTests.testAccessibilityNonLayerbackedNodesOperationInNonContainer | DisplayViewAccessibilityTests.nonLayerBackedNodesInNonContainer | adapted | same |
| ASDisplayViewAccessibilityTests.testAccessibilityElementsAreNilForWrappedWKWebView | DisplayViewAccessibilityTests.accessibilityElementsAreNilForWrappedWKWebView | ported | |
| ASDisplayViewAccessibilityTests.testActionForwarding | DisplayViewAccessibilityTests.actionForwarding | adapted | the OCMock partial mock becomes a recording subclass (new accessibility action hooks) |
| ASDisplayViewAccessibilityTests.testThatAccessibilityElementsWorks | DisplayViewAccessibilityTests.accessibilityElementsWork | adapted | labelled DisplayNodes stand in for the text and button nodes |
| ASDisplayViewAccessibilityTests.testThatAccessibilityElementsOverrideWorks | DisplayViewAccessibilityTests.accessibilityElementsOverride | adapted | the setter becomes an override of `accessibilityElements`; returns the view (a node is not an NSObject) |
| ASDisplayViewAccessibilityTests.testHiddenAccessibilityElements | DisplayViewAccessibilityTests.hiddenAccessibilityElements | adapted | labelled DisplayNode |
| ASDisplayViewAccessibilityTests.testTransparentAccessibilityElements | DisplayViewAccessibilityTests.transparentAccessibilityElements | adapted | labelled DisplayNode |
| ASDisplayViewAccessibilityTests.testAccessibilityElementsNotInAppWindow | DisplayViewAccessibilityTests.accessibilityElementsNotInAppWindow | adapted | a node in a window stands in for ASDKViewController (KimeControllers) |
| ASDisplayViewAccessibilityTests.testAccessibilityElementsNotInAppWindowButInScrollView | DisplayViewAccessibilityTests.accessibilityElementsNotInAppWindowButInScrollView | adapted | a plain UIScrollView stands in for ASScrollNode |
| ASDisplayViewAccessibilityTests.testAccessibilitySort | DisplayViewAccessibilityTests.accessibilitySort | adapted | sorts UIAccessibilityElements through `AccessibilityCollection.sortElements` |
| ASDisplayViewAccessibilityTests.testCustomAccessibilitySort | DisplayViewAccessibilityTests.customAccessibilitySort | adapted | `userDefinedSortComparator`, reset afterwards |
| ASDisplayViewAccessibilityTests.testSubnodeIsModal | DisplayViewAccessibilityTests.subnodeIsModal | adapted | the OCMock stub becomes a DisplayView subclass |
| ASDisplayViewAccessibilityTests.testMultipleSubnodesAreModal | DisplayViewAccessibilityTests.multipleSubnodesAreModal | adapted | same |
| ASDisplayViewAccessibilityTests.testAccessibilityElementsHidden | DisplayViewAccessibilityTests.accessibilityElementsHidden | adapted | no view controller; labelled DisplayNodes |
| ASDisplayNodeSnapshotTests.testBasicHierarchySnapshotTesting | DisplayNodeSnapshotTests.basicHierarchySnapshotTesting | adapted | a drawing node stands in for ASTextNode (KimeNodes); the pixel match is the least certain of the snapshots |
| ASDisplayNodeSnapshotTests.testPrecompositedCornerRounding | DisplayNodeSnapshotTests.precompositedCornerRounding | adapted | an `.image` node stands in for ASImageNode; references _1/_3/_7/_15 |
| ASDisplayNodeSnapshotTests.testClippingCornerRounding | DisplayNodeSnapshotTests.clippingCornerRounding | adapted | same; light/dark references |
| ASDisplayNodeSnapshotTests.testUserInterfaceStyleSnapshotTesting | DisplayNodeSnapshotTests.userInterfaceStyleSnapshotTesting | ported | |
| ASDisplayNodeSnapshotTests.testBackgroundDynamicColor | DisplayNodeSnapshotTests.backgroundDynamicColor | adapted | an image node without an image |
| ASDisplayNodeSnapshotTests.testBackgroundDynamicColorLayerBacked | DisplayNodeSnapshotTests.backgroundDynamicColorLayerBacked | adapted | same |
| ASCALayerTests.testThatLayerBeginsWithCleanLayout | CALayerTests.layerBeginsWithCleanLayout | adapted | skipped upstream; translated and `.disabled` here |
| ASCALayerTests.testThatAddingSublayersDirtysLayout | CALayerTests.addingSublayersDirtiesLayout | adapted | skipped upstream; disabled here |
| ASCALayerTests.testThatRemovingSublayersDirtysLayout | CALayerTests.removingSublayersDirtiesLayout | adapted | skipped upstream; disabled here; OCMock becomes a recording CALayer subclass |
| ASCALayerTests.testDirtySublayerLayoutDoesntDirtySuperlayer | CALayerTests.dirtySublayerLayoutDoesNotDirtySuperlayer | adapted | skipped upstream; disabled here |
| ASCALayerTests.testDirtySuperlayerLayoutDoesntDirtySublayerLayout | CALayerTests.dirtySuperlayerLayoutDoesNotDirtySublayerLayout | adapted | skipped upstream; disabled here |
| ASCALayerTests.testDirtyHierarchyIsLaidOutTopDown | CALayerTests.dirtyHierarchyIsLaidOutTopDown | adapted | skipped upstream; disabled here |

New tests (126; each carries a `// new:` comment):

| Group | Swift tests | Status | What they cover |
|---|---|---|---|
| Kernel | InterfaceStateTests (5 tests) | new | InterfaceState / HierarchyState descriptions and change descriptions |
| Kernel | PendingStateTests (17 tests) | new | application order (anchorPoint/bounds before position, frame last), frame decomposition vs special handling, off-main flush on the next main turn with last write winning, `flush()`, display/layout requests applied once, property targets, view-only properties not applied to layers, layer-backed load, BridgedKey defaults, capture round-trips for view and layer, BridgedPropertyTable |
| Kernel | OverrideDetectionTests (12 tests) | new | no displayFunction draws nothing; `.draw`/`.image` receive `drawParameters()`; layoutSpecThatFits nil falls back to calculateSizeThatFits; the block takes precedence; implementsLayoutMethod; touches forwarded without an override and delivered with one; viewClass/layerClass decide synchronous and are the classes instantiated |
| Kernel | DisplayNodeTests.onDidLoadOnLoadedNodeRunsImmediately | new | `onDidLoad` on a loaded node runs at once on main |
| Kernel | ConcurrencyStressTests.concurrentMutationMeasurementAndLoading | new | 24 tasks × 300 iterations mutate, set bridged properties and measure one tree while main loads it and reads subnodes; checks hierarchy invariants afterwards |
| Kernel | ConcurrencyStressTests.nodeBuiltInDetachedTaskAppliesPendingStateOnLoad | new | a tree built in a detached task gets its pending state applied when loaded on main |
| Kernel | ConcurrencyStressTests.deinitOffMainReleasesViewOnMain | new | a node released off main has its view deinitialised on main |
| Kernel | LoadingAsyncTests (5 tests) | new | `waitUntilLoaded()`: resume order (onDidLoad blocks, didLoad, waiter), immediate return when already loaded, cancellation before and during the wait, many concurrent waiters |
| L | LayoutFlatteningTests (2 new tests) | new | a node's calculatedLayout is flattened; unflattened layout stored on request |
| L | LayoutTransitionTests (10 tests) | new | non-animated and animated transitions, transition context contents, removals after completeTransition, a newer transition cancels an older one (sync and async), cancelLayoutTransition, the async API returns true/false, task cancellation, the task-local transitionID during measurement |
| L | MeasurementTests (11 tests) | new | caching by size range and layoutVersion, async measurement sharing the cache, parentSize, concurrent measurement from tasks and threads, willCalculateLayout, performance measurement options |
| L | TraitBridgingTests (10 tests) | new | UITraitCollection round-trips for every modelled trait, unspecified and partial traits, containerSize dropped, change notification only on change (also off main), propagation to subnodes |
| D | TransactionGroupTests (9 tests) | new | operations run off main and completions run on main in add order after commit; empty transaction; cancel; waitUntilComplete; async `completed()`; the main group commits container transactions at the end of the run-loop turn; container state transitions; cancelAsyncTransactions |
| D | AsyncDisplayTests (8 tests) | new | `recursivelyEnsureDisplay()` async completion and cancellation (sentinel bump, isCancelled, no contents); display suspension (single node and recursive); sync display on main versus async display off main; subtree rasterization pixels; placeholder shown until display completes |
| A | DisplayNodeExtrasTests (15 new tests) | new | traversal orders, supernode searches, ultimateParent, ancestry sequences and description, NodeLookup for DisplayView/DisplayLayer, synchronous nodes and unrelated objects, responderChain and closestViewController |
| A | NodeControllerTests (6 tests) | new | lazy single loadNode (also concurrent), default loadNode, ownership and inversion, interface-state forwarding |
| A | DescriptionTests (7 tests) | new | description and debugDescription formats, debugName quoting, layer-backed flag, recursive indentation, asciiArtName |
| A | DisplayNodeExtrasGroupTests (3 new tests, impl pass) | new | `hitTestSlop` widens `point(inside:)` on node and view; hit testing through the node finds subnode views (also with a subnode's slop); a node's `hitTest` override decides what its view returns |
| A | DisplayViewAccessibilityTests (2 new tests, impl pass) | new | a container exposes interactive descendants as custom actions that call `performAccessibilityCustomAction(_:)` and are renamed in place with the node's label; a layer-backed element carries the node's values and its frame in window coordinates |

## Test changes

Kernel implementation pass:

- **Waiting for the main queue** (`BridgedPropertiesTests`, `PendingStateTests`). Upstream's
  `-waitForMainDispatchQueueToFlush` spun the run loop. A Swift Testing `@MainActor` test body runs as
  a job on the main dispatch queue, and a run loop spun inside a main-queue job never drains that
  queue, so the pending-state flush (`DispatchQueue.main.async`, as upstream's `dispatch_async`)
  never ran and every wait timed out after 10 s. The tests that wait are now `async` and suspend
  until a block enqueued on the main queue has run (FIFO, so the flush runs first).
  `runRunLoop(until:)` is still fine for conditions that do not need the main queue.
- **Shared controller state** (`BridgedPropertiesTests`). Upstream's global checks
  (`test_isFlushScheduled`) became `!controller.isRegistered(node)`, a new package query scoped to the
  test's node, because other suites running in parallel register their own nodes with
  `PendingStateController.shared`. The suite is also `.serialized`.
- **`PendingStateTests.offMainWritesAfterLoadAreFlushedOnNextMainTurnLastWriteWins`** uses alpha values
  exactly representable as `Float` (0.25, 0.75), since `UIView` stores alpha as `Float`.
- **`DisplayNodeHierarchyTests.appleBugInsertSubview`** keeps its nodes alive for the whole test, as
  upstream's `DeclareLayerNamed` / `DeclareViewNamed` locals did. A layer does not retain its
  layer-backed node, so the nodes were released at once and the order strings lost their names.
- New Kernel tests: `ConcurrencyStressTests.concurrentMovesKeepEveryChildInOneParent` (concurrent
  moves of unloaded nodes: each child ends in exactly one subnode list, with its final supernode's
  propagated `.rangeManaged`), `DisplayNodeHierarchyTests.addSubnodeOfExistingSubnodeIsNoOp`,
  `DisplayNodeHierarchyTests.layerBackedNodeFollowsItsLayerOrderInAndOut`.

Group A implementation pass:

- **`DisplayViewAccessibilityTests` is `.serialized`.** `customAccessibilitySort` sets the process-wide
  `AccessibilityCollection.userDefinedSortComparator`. That storage is main-actor state and the test
  sets and resets it inside one synchronous main-actor job, so no other collection or sort (all
  main-actor) can observe it; serializing the suite keeps that true should the test ever suspend.
  No assertion changed.
- New group A tests: see the new-tests table (3 in `DisplayNodeExtrasGroupTests`, 2 in
  `DisplayViewAccessibilityTests`).

Group L implementation pass:

- **`sizeToFit(_:_ size: CGSize)` is not upstream's `ASDisplayNodeSizeToFitSize`**
  (`DisplayNodeLayoutGroupTests`: the stack, overlay and background ordering tests). Upstream
  measured with `ASSizeRangeMake(size)`, an exact range; the `KimeUITestSupport` overload measures
  with `0…size`. The test nodes have no intrinsic size, so they measured 0 × 0, the layout pass
  skipped the zero bounds (as upstream) and no subnode was inserted. The four calls now pass
  `SizeRange(exactly: CGSize(width: 100, height: 100))`. The helper itself should be fixed by its
  owner; KimeNodes tests call it too.
- **`DisplayNodeImplicitHierarchyTests.measurementInBackgroundThreadWithLoadedNode`** measures a loaded
  node in a detached task. `KimeUITestSupport.sizeToFit` reads `bounds` to keep the origin, which
  trips the thread-affinity assertion off main on a loaded node; upstream's helper used
  `CGPointZero` and never read it. The two background calls use the new `sizeToFitAtOrigin`
  (`Layout/LayoutTestSupport.swift`), which is upstream's helper exactly.
- **`LayoutEngineTests.callingSetNeedsLayoutOnANodeThatWasSubjectToMultipassLayout`** switches to
  fixture 1 with the new `applyLeafTestSizes(of:)` instead of `fixture1.apply()`. Upstream's `apply`
  only reinstalled (and invalidated) a parent whose block had changed; fixtures 1 and 3 share nodeA's
  block, so upstream never invalidated nodeA here. `LayoutFixture.apply()` cannot compare Swift
  closures and always invalidates nodeA, which then relaid out to fixture 1 instead of the expected
  (documented-broken) fixture 3. A `LayoutFixture` that tracks block identity would let the test go
  back to `apply()`.
- **`LayoutTransitionTests.asyncTransitionSupersededReturnsFalse`** was racy (failed about one run in
  three). It started the first task, yielded and then started the second; the first's off-main
  measurement of two leaves usually finished, and queued its return to main, before the second task
  was even created, so the first applied and returned true. Both tasks are now created in the same
  main-actor turn and each sets its state first, so the second always starts before the first can
  apply. The assertions are unchanged.

Group D implementation pass:

- **`AsyncDisplayTests` drawing deadline** (the `AsyncDisplayTestNode` display function). The
  blocked draw used to give up after 5 s and finish normally. Suites run in parallel on the main
  actor, and window creation and the snapshot tests hold it for 3 to 10 s at the start of a run. In
  that time the draw in `cancellingRecursivelyEnsureDisplayCancelsInFlightDisplay` timed out before
  the test could cancel it, and the test failed. The deadline is now 30 s. It is only a guard
  against a hung test, not an assertion, and no expectation changed.
- No other test changed. The `DisplayLayerTests` async failures the Kernel pass saw were not caused
  by the harness. Completions were dispatched to the main queue, and a `@MainActor` test never
  drains the main queue while it spins the run loop. Completions now go through the main run loop
  (see "Group D deviations"), so the tests' `runRunLoop` waits work unchanged.

## Open issues

**Implementation status**

Every group is implemented and its gate passes (build, tests, Thread Sanitizer); no `TODO(group …)`
comment or `unimplemented()` body is left. Per group:

- **Kernel:** implemented. See "Kernel deviations from upstream" below.

- **L (layout):** implemented; the group L gate passes (build, tests, Thread Sanitizer). See
  "Group L implementation pass" under "Test changes" and "Group L deviations from upstream" below.
- **D (display):** done. Every group D suite passes, including under Thread Sanitizer, and the
  snapshots match the upstream reference images at upstream's tolerances. `CALayerTests` stays
  disabled because upstream skipped it.
- **A (accessibility and extras):** done; its gate passes (build, tests, Thread Sanitizer). No
  `unimplemented()` or `TODO(group A)` left. Deviations: the default touch hooks still forward to the
  next responder (see Behaviour changes); `gestureRecognizerShouldBegin` now follows upstream (true
  without a view, else the superview's answer, false without one); `canPerformAction` does not add
  upstream's `[node respondsToSelector:]` (no ObjC introspection), and `forwardingTargetForSelector:`
  to the node is dropped. `DisplayLayer.debugDescription` returns its `description` (which names the
  node), as upstream's tests assumed.

**Kernel deviations from upstream**

- **Atomic subnode moves.** Upstream's insert was three separate steps (remove from the old parent,
  insert, set the supernode), each under one lock, so two threads moving one unloaded node could
  leave it in two subnode lists. Kime does the structural change in one step under
  `LockSet.withLocks` over every involved node, retried if the supernode changed meanwhile; the index
  checks run under those locks; `addSubnode` of an existing subnode is a no-op decided under them.
  Loaded subnodes (main thread only) keep upstream's detach, remove view, insert order, because
  `DisplayView.didMoveToSuperview` removes a node whose view leaves a loaded supernode's view.
- **`moveLock`.** Each node has a second recursive lock, held by whoever moves it from the structural
  change through the side effects (propagated hierarchy state, traits). Concurrent moves of one node
  therefore apply their side effects in order, and the node never keeps a former supernode's state.
  It is taken before any instance lock and never while holding one; a caller that holds a node's
  instance lock while inserting or removing nodes could deadlock against a concurrent move (no
  caller does; upstream asserted the same for its transition code).
- **Order-in / order-out.** A layer-backed node enters and exits the hierarchy through its layer's
  delegate (`kCAOnOrderIn` / `kCAOnOrderOut`), as upstream. Core Animation only sends these when the
  layer joins or leaves a window's layer tree, so a layer-backed node added to a layer outside any
  window stays out of the hierarchy (as upstream).

**Group L deviations from upstream**

- **`calculatedLayout`** returns the pending layout (from `layoutThatFits`) while it is valid at the
  current layout version, as `calculatedSize` and `constrainedSizeForCalculatedLayout` already did
  upstream. Upstream returned only the applied layout, so a node that was measured but not yet laid
  out had a `calculatedSize` but no `calculatedLayout`. `MeasurementTests` and `LayoutFlatteningTests`
  require the consistent behaviour.
- **`willCalculateLayout(_:)`** is called before every new layout calculation, from
  `calculateLayoutThatFits(_:restrictedTo:relativeToParentSize:)`, with the unresolved constrained
  size. Upstream called it only from its Yoga path.
- **The 1.9.x `automaticallyManagesSubnodes` toggle** around transition measurement is dropped: Kime's
  measurement never reads the flag, and toggling it would be visible to concurrent readers.
- **Async transitions.** `transitionLayout(to:animated:) async` returns once the transition context
  completes: at once for a non-animated transition with the default animation, after the animation
  otherwise. A subclass that never calls `completeTransition(_:)` therefore never resumes it. Task
  cancellation cancels the transition only while it is still the current one.
- **Lock discipline** is upstream's (`ASScopedLockSelfOrToRoot` without Yoga locks only the node):
  measurement, including transition measurement, holds the node's lock across `layoutSpecThatFits` /
  `layoutSpecBlock` / `calculateSizeThatFits` and the children's measurement (parent before child).
  Applying layouts, inserting and removing subnodes and the transition hooks run on main without it.

**Group D deviations from upstream**

- **Completions on the main run loop.** Upstream notified transactions on the main queue. Kime
  performs completion blocks on the main run loop in its common modes (`CFRunLoopPerformBlock` plus
  a wake-up). In an app this behaves the same, but the blocks also run while main spins a nested run
  loop from inside a main-queue block, such as `runRunLoop` in a `@MainActor` test. Operations whose
  queue is `DispatchQueue.main` run the same way.
- **Precomposited corners.** Upstream scaled the corner radii by `contentsScale` in a context that
  was already scaled. With `.image` display functions it also drew into a context `contentsScale`
  times too large. Kime draws at the node's size with the radius in points. The precomposited
  snapshots still match the upstream references. Upstream's `.draw` path clipped to radius r and
  then punched with radius 3r. Kime punches the corners once, with radius r, after drawing. A node
  drawn into a rasterizing ancestor gets no precomposited corners: upstream's TODO says that clip
  should be removed, because it would act on the ancestor's whole context.
- **Rasterized subnodes' display callbacks.** `displayWillStartAsynchronously` and
  `displayDidFinish` are called for every rasterized subnode, as upstream did. Upstream passed a nil
  layer to `willDisplayAsyncLayer:` / `didDisplayAsyncLayer:`. The Kernel pass had skipped subnodes
  without a layer, which is every rasterized subnode.
- **Background on a style change.** `baseAsyncTraitCollectionDidChange` sets the background,
  resolved against the node's traits, on the layer of view-backed nodes too, as upstream did. The
  Kernel pass only did this for layer-backed nodes, and `testBackgroundDynamicColor_dark` failed.
- **`recursivelyEnsureDisplay()` (async)** triggers display like `recursivelyEnsureDisplaySynchronously(false)`,
  then awaits the pending transactions of every layer in the subtree, skipping layers whose node
  has `shouldBypassEnsureDisplay`. Cancelling it bumps the display sentinel of every node it
  displayed, including rasterized subnodes.
- **Placeholder image.** `placeholderImage()` is called outside the instance lock (upstream called
  it with the lock held).

**Edits outside group D's files** (one-line calls into group D, at the `TODO(group D)` sites the
Kernel pass left):

- `DisplayNode+InterfaceState.swift` (enter hierarchy): `showPlaceholderOnEnteringHierarchy(in:)`.
- `DisplayNode+Loading.swift`: `initializeIfNeeded()` starts `AsyncTransactionGroup.main`. The
  clip-corner TODO in `didLoad` is replaced by a comment: upstream creates those layers when
  clipping is set, and the layout pass adds them.
- `DisplayNode+Layout.swift` (group L): `layoutPass()` calls `layoutPlaceholderIfNecessary()` and
  `layoutClipCornersIfNeeded()`. `baseAsyncTraitCollectionDidChange` redraws the clip corners and
  sets the layer background for view-backed nodes too (see above).
- `DisplayNode+LayoutTransition.swift` (group L): `basePendingLayoutTransitionDidComplete()` calls
  `preparePlaceholderImageIfNeeded()`.
- `NodeLookup.swift` (Kernel fix): `layer(withIdentifier:)` removes a record whose layer has gone.
  Without that, the stale record kept the layer's transactions alive (`TransactionTests.weakTransactionWithSingleOperation`).

**For other modules**

- **KimeNodes and HighlightOverlayHost.** KimeNodes should conform `DisplayLayer` (and its node layers) to KimeText's
  `HighlightOverlayHost`. `DisplayLayer.allowsHighlightDrawing` already exists for that purpose.
- **Overriding descriptions from other modules.** `propertiesForDescription` and `propertiesForDebugDescription` are
  `package`, because KimeCore's `DescriptionProperty` is `package`. Node subclasses in KimeNodes/KimeLists therefore
  cannot override them, since an override across modules needs `open` plus a public type. Either KimeCore makes
  `DescriptionProperty` public, or the integrator accepts that subclass properties are added some other way.
- **Package API for KimeNodes / KimeLists / KimeControllers.** These members are `package` so the other modules can
  build on them:
  - interface state: `setInterfaceState`, `enter/exitInterfaceState`, `recursivelySetInterfaceState`,
    `applyPendingInterfaceState`;
  - hierarchy state: `enter/exitHierarchyState` (range managers set `.rangeManaged` through public `hierarchyState`);
  - view controllers: `isViewControllerRoot`, `fallbackSafeAreaInsets`;
  - layout: `setNeedsLayoutFromAbove`, `measureNodeWithBoundsIfNecessary`, `layoutSublayouts`,
    `displayNodeDidInvalidateSize`;
  - display: `shouldBypassEnsureDisplay`, `isRasterizedByAncestor`, `scheduleDisplay`, `cancelAsyncDisplay`,
    `makeDisplayBlock`;
  - pending state and loading: `PendingState`/`BridgedKey`, `bridgedValue`/`setBridgedValue`,
    `assertThreadAffinity`;
  - lookup and transactions: `NodeLookup.setNode`, `AsyncTransaction`, `AsyncTransactionGroup.main`;
  - assorted: `AccessibilityCollection`, `nodeController`, `init(viewClass:)` / `init(layerClass:)`.

  Cell nodes override the open `rootNodeDidInvalidateSize()` and `supportsRangeManagedInterfaceState`. Control nodes
  override `isUserInteractionEnabled`, `supportsLayerBacking` and `isLayerBacked`. Text nodes override `shadowColor`,
  `shadowOpacity`, `shadowOffset`, `shadowRadius` (shadow padding), `placeholderImage()` and `displayFunction`.

**Behaviour changes**

- **Isolation.** `DisplayNode` is a `@MainActor` class with nonisolated members rather than an `@unchecked Sendable`
  class (see Design). As a result:
  - subclass `var`s are main-actor state;
  - custom subclass initialisers are `nonisolated init`.
- **Touches.** The default touch hooks forward to the next responder. In upstream they were no-ops, and the view only
  called them when the node overrode them.
- **Responder setup.** The responder-compatibility check in `+initialize` is gone.
- **Retention.** `PendingStateController` holds dirty nodes strongly until it flushes them. Upstream wanted them held
  weakly, but its test for that was disabled.
- **Recoverable assertions.** Upstream misuse checks that recover (an invalid insert index, inserting an existing
  subnode, NaN layer position or transform) must be implemented with `NonFatalAssertion.check`, because the tests
  observe them through `NonFatalAssertion.handler`. Checks that trap upstream are untested; there are no exit tests on
  iOS.

**Tests**

- **ASCALayerTests.** These tests were skipped upstream. They are translated here and disabled with `.disabled(…)`.
  They document CALayer layout assumptions.
- **Process-wide state.** Some tests touch state that Swift Testing suites share while running in parallel:
  `PendingStateController.shared` (resolved for Kernel: checks are per node, see "Test changes"), `NonFatalAssertion.handler`, the suspended `DisplayLayer.displayQueue`
  (DisplayLayerTests is `.serialized`) and `AccessibilityCollection.userDefinedSortComparator` (resolved for A: main-actor state set and reset in one synchronous job; the suite is `.serialized`). If they turn out flaky
  in the implementation pass, make them injectable or serialize the affected suites.
- **LayoutEngineTests thread checks.** These tests cannot check upstream's on-main / off-main mock expectations,
  because `LayoutTestNode.Call` does not record the thread. Adding that to `Tests/KimeUITestSupport` would restore
  those checks.
- **Snapshots.** `DisplayNodeSnapshotTests.basicHierarchySnapshotTesting` draws its own text in place of `ASTextNode`.
  It still matches the upstream reference image at upstream's tolerances (0.02 / 0.02), as do all the other snapshots.
- **cancelLayoutTransition semantics.** Upstream invalidates the transition ID. The tests require
  `isTransitioningLayout == false` right after a cancel.
- **Accessibility elements.** `DisplayView.accessibilityElements` must not return stale cached elements after
  accessibility properties change; the tests check this, as upstream dropped the cache. Group A computes them on
  every read; `DisplayView.cachedAccessibilityElements` / `lastAccessibilityElementsFrame` (kernel stored state) are
  now unused and can be removed by the integrator.
- **UIWindow in tests.** iOS 26 deprecates scene-less `UIWindow` initialisers. Tests create windows with
  `makeTestWindow(frame:)` from `Tests/KimeUITestSupport`.
