# Performance pass, round 2: scrolling (perf2-scroll)

Scope: `Sources/KimeDisplay/**`, `Sources/KimeLists/**`, `Sources/KimeData/**`, `Sources/KimeCore/**`,
`Sources/KimeLayout/**`. Scenario: `testScrolling` (2,000 feed cells, 20,000 pt at 40 pt per 120 Hz frame).
Guard scenario: `testCollectionBatchUpdate`. Target: ≤ 0.97× on main-thread and process CPU.
Device: iPhone, `scripts/bench.sh --skip-build --kime-only --only …`, base and new builds alternated in
one session (warm phone), against `Benchmarks/texture-baseline.json`.

## Results (device)

| Scenario | Metric | Texture | Kime before | Kime after | Before K/T | After K/T |
|---|---|--:|--:|--:|--:|--:|
| Scrolling | Main-thread CPU (ms) | 430.52 | 466.98, 474.14 | 460.71, 462.68, 460.13 | 1.08–1.10× | **1.07×** |
| | Process CPU (ms) | 754.29 | 812.83, 822.16 | 809.31, 813.98, 806.48 | 1.08–1.09× | 1.07–1.08× |
| Collection batch update | Main-thread CPU (ms) | 6.15 | 5.93, 5.83 | 5.53, 5.83 | 0.95–0.97× | 0.90–0.95× |
| | Process CPU (ms) | 302.79 | 295.68, 295.85 | 297.08, 294.90 | 0.98× | 0.97–0.98× |
| | Clock (ms) | 105.02 | 105.34, 105.10 | 104.63, 105.01 | 1.00× | 1.00× |
| Display | Main-thread CPU (ms) | 10.62 | 8.50 | 8.13 | 0.80× | 0.77× |

The round-1 numbers in the brief (457 main / 800 process) were taken on a cooler phone; in this session the
same main-branch build measured 467–474 ms, so all comparisons here are base vs new in the same session.
**The target is not met**: main-thread CPU is about 9 ms lower (−1.9 %), process CPU about 6 ms lower.
`testSanityChecksums`: match (`feedHeight=300300.0 textHeight=105821.0`). Node creation is noise-level
(0.07 vs 0.08 ms main, σ 0.03).

## Changes, largest effect first

1. **No `bounds`/`frame` overrides on `CollectionView`** (KimeLists + KimeDisplay). UIKit reads the
   collection view's `bounds` many times per frame (scroll-view offset updates, safe-area and pocket
   updates, flow-layout queries). A Swift override, even a pass-through, is always called through an
   `@objc` thunk that checks main-actor isolation (`swift_task_isCurrentExecutor`). Profile: the getter
   thunk cost 9.9 ms per pass, and `-[UIView _updateSafeAreaInsets]` was 23.1 vs 9.4 ms on Texture.
   Upstream `ASCollectionView` has no such override. Bounds changes are now observed through the layer:
   `DisplayLayer` has a `reportsBoundsChangesToDelegate` flag (set by `CollectionViewLayer`), and when it
   is set the bounds setter calls `DisplayLayerBoundsObserving.layerDidChangeBounds(_:)` on the delegate
   view if the applied bounds changed. Before vs after, per pass: getter thunk 9.9 → 0,
   `_updateSafeAreaInsets` 23.1 → 15.7, executor checks 8.2 → 3.6 ms.
2. **Responder re-entrancy guard without a `Set`** (KimeDisplay, `DisplayView+Events.swift`). Every
   `hitTest`, `point(inside:)` and first-responder query inserted a key into a shared `Set` and removed it
   again. Each method now has one bit in `DisplayView.responderCallsInProgress` (upstream also uses
   per-view flag bits, `_internalFlags`). `canBecomeFirstResponder` 3.4 → 0.7 ms per pass.
3. **`@inlinable` `WeakSet`/`WeakReference`** (KimeCore). The display path's pending-node set
   (`isDisplaySuspended` → `pendingNodeDidDisplay`) is a `WeakSet<DisplayNode>` used from KimeDisplay;
   unspecialised it went through generic metadata and value witnesses. About 1 ms per pass.

Together: about −9 ms main, −6 ms process per pass. All three are behaviour-neutral; the hierarchy,
collection and responder tests pass unchanged.

## Where the main-thread time goes (frame-aligned profiles)

Time Profiler on the device, both apps, samples restricted to the windows where the main thread is in
`ScrollDriver.run`, normalised per pass (1 sample = 1 ms). "Before" = main branch, "after" = this branch.

| Frame (inclusive) | Kime before | Kime after | Texture |
|---|--:|--:|--:|
| `ScrollDriver.run` | 455.9 | 454.3 | 439.4 |
| `CA::Layer::layout_and_display_if_needed` | 224.2 | 225.1 | 197.4 |
| `CollectionView.layoutSubviews` | 171.0 | 175.9 | 148.9 |
| `-[UICollectionView _updateVisibleCellsNow:]` | 91.9 | 87.1 | 78.7 |
| `cellForItemAt` | 60.1 | 63.2 | 54.0 |
| `RangeController.configureContentView` | 42.1 | 42.6 | 38.1 |
| Range update (`updateVisibleNodeIndexPaths`) | 40.7 | 45.7 | 42.5 |
| Flow layout `layoutAttributesForElementsInRect:` | 22.4 | 24.9 | 24.3 |
| View/layer loading (`loadViewOrLayerIfNeeded` / `-[ASDisplayNode view]`) | 37.8 | 39.2 | 19.3 |
| `recursivelySetInterfaceState` | 14.4 | 16.7 | 10.2 |
| Run-loop queue (`processQueue`) | 44.7 | 42.8 | 42.0 |
| `recursivelyTriggerDisplay` | 11.3 | 10.2 | 18.8 |
| `-[UIScrollView _updatePockets]` | 26.9 | 31.7 | 25.6 |
| `-[UIView _updateSafeAreaInsets]` | 23.1 | 15.7 | 9.4 |
| `CollectionView.bounds` getter | 9.9 | 0 | — |

(The profiles cover fewer passes than a bench run and include profiler overhead; single rows move by
2–4 ms between runs. Range update, flow layout and the run-loop queue are equal to Texture within that.)

### The leads from round 1

- **Range update and flow-layout queries**: equal (45.7/42.5 and 24.9/24.3 ms; counts match, the range
  controller runs only on willDisplay/didEndDisplaying, the mode stays `.minimum` on both sides because
  the benchmark never drags). Nothing to do.
- **Layout attributes when a cell leaves the screen**: already cleared in `didEndDisplaying`
  (`cell.updateLayoutAttributes(nil)`), as upstream does; the note in `lists.md` is stale.
  `configureContentView` is identical to upstream.
- **Window-move callbacks, `layoutSubviews`/`layoutSublayers`**: the extra in `layoutSubviews` is the
  view loading and interface-state work below, not extra UIKit callbacks.
- **Display triggering**: `recursivelyTriggerDisplay` is cheaper than Texture's (10 vs 19 ms).
- **View loading** is the largest remaining gap (+20 ms per pass):
  - `PendingState.apply` 79 vs 43 samples over the trace. The UIKit leaves are the same calls at similar
    cost (`_setBackgroundColor`, `CA::Layer::set_bit`, `setBounds`, `setOpaque`, …); the extra is Swift
    wrapper cost in the `BridgedPropertyTable` closures (`Any` boxing, `as? V` casts, closure contexts).
    This is property-setter code (perf2-create's area this round); not changed.
  - `TextNode.didLoad` → deferred accessibility flush: 6.3 ms per pass, Kime only (perf2-text).
  - Subnode insertion during the preload layout (`completePendingLayoutTransition` →
    `insertSubnode`): about +2 ms; the extra is the move-lock / lock-set machinery and the
    `hierarchyState` setter's `supernode` weak load. Thread safety of concurrent moves depends on it.
- **Interface state** (`applyPendingInterfaceState` 56 vs 26 samples): the preload `layoutIfNeeded` part
  is the subnode insertion above; the rest is `isDisplaySuspended` (weak-set and side-table refcounting,
  `MainThread.perform`), about +1 ms per pass.
- **Swift runtime overhead** spread across the main thread: exclusivity checks (`swift_beginAccess`),
  main-actor isolation checks in `@objc` thunks, side-table retain/release of weakly referenced nodes
  (`doDecrementSlow`, `incrementSlow`), metadata-cache lookups. About 120 samples over the trace
  before this pass; see the compiler-flag experiment below.
- **`DisplayView.action(for:forKey:)`**: 28 vs 13 samples, of which ~9 are `String` bridging of the key,
  which a Swift override cannot avoid.

### Off the main thread

Windowed process CPU minus main: Kime 335 vs Texture 312 ms per pass (+23).

- Text drawing: `Renderer.drawAll` 42 vs `ASTextDrawRun` 34 ms per pass (perf2-text).
- `TextLayoutCache.Entry` deallocation: about 4 ms per pass, Kime only (KimeText).
- Image drawing (`ImageNode.displayImage`): +3–5 ms per pass (KimeNodes/Image).
- Async-transaction scheduling and completion: about +5 ms per pass (closure contexts, `Dictionary`
  modify in `drainOperations`, `operationDidFinish`).
- Equal: text layout at draw time (74 vs 73), bitmap setup (`UIGraphicsImageRenderer` path vs upstream's
  `UIGraphicsBeginImageContext` path, both clear the bitmap with `CGContextClearRect`, 11.9 vs 12.3 ms per
  second), the number of draws (same text-to-image ratio).

## Tried and rejected

- **Compiler flags** `-enforce-exclusivity=unchecked` and `-Xfrontend -disable-dynamic-actor-isolation`
  (through `.unsafeFlags` in `Package.swift`, integrator-owned, reverted): a further −15 ms main
  (443.05, 448.33 vs 460.98) and −12 ms process (789.22, 798.41 vs 806.57). With them the scenario is at
  about 1.03×. Proposed below, not committed.
- **Removing the `DisplayView.bounds` override** the same way: not possible, a `DisplayView` may be
  backed by a layer that is not a `DisplayLayer` (custom layer classes), so the layer cannot always
  report.
- **Avoiding the action-key bridging** in `action(for:forKey:)`: the `String` parameter is bridged by
  the override itself.
- **Reworking `PendingState.apply` / `BridgedPropertyTable`** into typed per-property storage: would
  remove most of the +9 ms, but it is the property-setter path that perf2-create is changing this
  round; left as a finding.

## What remains and why

After this pass: about +30 ms main and +55 ms process per pass against Texture.

| Remainder (main, per pass) | ms | Where |
|---|--:|---|
| Swift runtime checks (exclusivity, isolation thunks) | ~15 | compiler settings (integrator) |
| `PendingState.apply` wrapper cost | ~9 | KimeDisplay setter path (perf2-create) |
| `TextNode.didLoad` accessibility flush | ~6 | KimeNodes/Text (perf2-text) |
| Subnode insertion locking, interface-state bookkeeping | ~3 | KimeDisplay, needed for concurrent moves |
| UIKit `_updateSafeAreaInsets` / `_updatePockets` residue | ~6–12 | UIKit; same call counts, noisy |

Further work in my modules alone would need a semantic change (the move locks) or an unsafe annotation;
the rest lies in other modules or compiler settings.

## Findings for other modules

- **perf2-text (KimeNodes/Text)**: `TextNode.didLoad` → `flushDeferredTextAccessibility` costs ~6 ms per
  pass on main and has no upstream counterpart at load time; deferring it to first accessibility access
  would remove it. Off main, text drawing is +8 ms per pass (`Renderer.drawAll` vs `ASTextDrawRun`), and
  `TextLayoutCache.Entry` deallocation ~4 ms per pass (consider releasing entries in bulk or reusing them).
- **perf2-create (KimeDisplay setters)**: `PendingState.apply` through `BridgedPropertyTable` closures is
  ~9 ms per pass over upstream with identical UIKit calls; typed storage for the common properties
  (background colour, opaque, bounds, position, clips, needsDisplayOnBoundsChange) would avoid `Any`
  boxing and the `as? V` casts.
- **KimeNodes/Image** (no owner this round): image drawing +3–5 ms per pass off main.

## Proposals for the integrator

1. `-enforce-exclusivity=unchecked` and `-Xfrontend -disable-dynamic-actor-isolation` for release builds
   of the library targets: −15 ms main, −12 ms process in `testScrolling` (measured above). Trade-off:
   no runtime exclusivity traps and no dynamic isolation checks in `@objc` thunks in release; both are
   still checked in debug and by the test gate. Needs `unsafeFlags`, which SwiftPM refuses for
   dependencies, so it would apply to the benchmark/app build only, or via an Xcode build setting.
2. Package-level cross-module optimisation (`-cross-module-optimization` / package CMO) would make the
   manual `@inlinable` work in KimeCore/KimeData unnecessary; not measured.
3. Update `lists.md`: the note about layout attributes not being cleared in `didEndDisplaying` is stale.

## Gate

`KIME_SIM=$(scripts/sim.sh create perf2-scroll)`, `scripts/verify.sh all full`: build (iOS simulator and
generic tvOS simulator), all tests and Thread Sanitizer pass, `check-unsafe` OK. One run of the plain test
phase had 4 timeouts in `MultiplexImageNodeCancellationTests` (15 s waits) while device benchmarks ran in
parallel; the suite passes alone and the whole test phase passed when rerun on an idle machine
(1,574 tests). The only compiler warning is the tvOS deprecation of `UITraitCollection(traitsFrom:)` in
`TraitBridging.swift`, which comes from main and is not touched here.
