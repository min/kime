# Performance pass, round 4: scrolling (perf4-scroll)

Scope: `Sources/KimeCore`, `KimeDisplay`, `KimeLists`, `KimeNodes` (text only). KimeLayout, KimeNodes/Image,
`Benchmarks/`, `scripts/`, `Package.swift` and the unsafe allow-list were not touched. Scenario:
`testScrolling`. Target: main-thread CPU ≤ 0.97× Texture in a same-session comparison.

Device: iPhone Air. Kime-only runs alternate a build of `main` and a build of this branch, each swapped
into `.dd-bench` (`scripts/bench.sh --skip-build --kime-only`). The same-session comparison uses
`scripts/bench.sh --only testScrolling,testCollectionBatchUpdate --no-report --runs 3`, which alternates Kime
and Texture. Each figure is the median of one run's 10 iterations. The Main Thread Checker is loaded in both
bench schemes (the scheme setting is ignored by `build-for-testing`), as in round 3.

## Results (device)

Same session, this branch merged with `main` `93686d8`, three alternating runs per framework (medians
over the 30 iterations; run spread 1.2 % Kime, 0.4 % Texture):

| | Kime | Texture (same session) | Kime ÷ Texture | Texture, stored baseline (`texture-baseline.json`) |
|---|--:|--:|--:|--:|
| Main-thread CPU (ms) | 440.84 (σ 5.5) | 443.41 (σ 4.0) | **0.99×** | 438.39 |
| Process CPU (ms) | 716.14 | 774.83 | 0.92× | 764.68 |
| Clock (ms) | 4,106.81 | 4,106.86 | 1.00× | 4,105.88 |
| Missed frames, total over 30 passes | 4 | 3 | — | 3 over 20 |
| Hitch time (ms, σ over passes; median 0 on both sides) | 1.59 | 1.40 | — | 1.76 |
| Hitches over 16.7 ms | 0 | 0 | — | 0 |

Against the stored baseline, Kime's 440.8 ms is 1.01×; the full run that produced it measured Kime at
443.6 ms. Collection batch update in the same session: main-thread CPU 5.57 vs 6.34 ms (0.88×).

**The 0.97× target is not met** (0.99× in the same session). The changes below take about 3–4 ms
(0.8 %) off Kime's main thread; the remaining gap is explained in the last section.

Interleaved against `main`, Kime only, main-thread CPU per pass:

| Build | Run 1 | Run 2 | Run 3 |
|---|--:|--:|--:|
| Base: `main` `6a19e36` | 447.4 | 448.5 | 447.0 |
| This branch (all three commits) on `6a19e36` | 443.9 | 442.6 | 443.7 |
| Base: `main` `93686d8` (after the image-loading and builder merges), six-scenario runs | 449.1 | 448.9 | 450.4 |
| This branch merged with `93686d8`, six-scenario runs | 443.6 | 448.8 | 448.1 |

Process CPU on `6a19e36`: 724.1 / 724.5 / 723.4 ms against 730.4 / 730.3 / 727.1 ms. Missed frames: 1 in
30 passes on each side. In the six-scenario runs scrolling runs last, after the other scenarios have warmed
the phone; the second and third pairs are within noise of each other.

The accessibility change alone, measured before the other two commits: 445.9 / 451.5 ms against 446.2 /
449.0 ms. That is within run-to-run noise (σ of a run's median is about 2–3 ms here), so its effect is not
resolved separately; round 3's profile estimate was about 2.3 ms including UIKit's side.

## Fresh differential profile (ms per pass, main thread)

Kime `main` `6a19e36` (before this round) and Texture, both traced in this session with
`BENCH_PROFILE_SECONDS=30 BENCH_PROFILE_ITERATIONS=100 scripts/bench-profile.sh testScrolling [texture]`,
symbolicated (Texture against the local `AsyncDisplayKit.framework`) and cut to samples under
`ScrollDriver.run()`, about 6 passes each. One sample is 1 ms, so single rows are good to about ±0.5 ms.
Rows are inclusive and overlap.

| Phase | Kime | Texture | Δ |
|---|--:|--:|--:|
| Collection layoutSubviews (total) | 168.4 | 150.4 | +18.0 |
|   UIKit collection layout pass | 123.4 | 114.2 | +9.2 |
|     UIScrollView `_updatePockets` (UIKit, iOS 26 scroll-edge pockets) | 29.0 | 23.0 | +5.9 |
|     cellForItemAt | 59.8 | 55.9 | +3.9 |
|       configureContentView (view load + add to the cell) | 39.6 | 37.6 | +2.0 |
|       dequeue (UIKit) | 19.0 | 17.0 | +2.0 |
|   Range update | 43.1 | 45.6 | −2.5 |
|     range query (layout controller) | 24.8 | 23.0 | +1.7 |
|     interface-state propagation | 14.1 | 10.0 | +4.1 |
| Pending-state apply at load | 16.8 | 14.2 | +2.6 |
| Display queue (`RunLoopQueue`) | 38.7 | 42.9 | −4.2 |
| Layer actions (`actionForLayer:forKey:`) | 6.7 | 5.2 | +1.6 |
| Scroll tick (`setContentOffset:`) | 45.5 | 47.9 | −2.4 |
| **Total under `ScrollDriver.run()`** | **447.6** | **453.9** | **−6.3** |

(Texture's range update runs partly outside `layoutSubviews`, from its own `setNeedsUpdate` dispatch; Kime's
runs entirely inside it, which is why "Collection layoutSubviews" differs by more than its children.)

The same samples by runtime leaf:

| Runtime leaf | Kime | Texture | Δ |
|---|--:|--:|--:|
| Retain/release (objc + Swift, weak, side table) | 62.5 | 55.8 | +6.7 |
| Swift metadata, casts, conformances | 8.3 | 3.5 | +4.7 |
| Swift executor / isolation checks | 2.5 | 0.0 | +2.5 |
| Swift exclusivity checks | 1.4 | 0.3 | +1.0 |
| Hashing / dictionaries (half of it UIKit's own Observation tracking, on both sides) | 9.3 | 9.0 | +0.2 |
| Locks | 6.6 | 8.7 | −2.1 |
| `objc_msgSend` | 31.2 | 40.1 | −8.9 |
| malloc / free | 26.3 | 24.5 | +1.7 |

Framework-exclusive time (samples whose first framework frame from the leaf is reached without passing
through UIKit or Core Animation): Kime 88 ms, Texture 58 ms. UIKit and Core Animation cost Kime less, as in
round 3.

What the worklist assumed, checked against this profile:

- **Hashing (+3.5 ms in round 3)** is no longer a Kime surplus: 9.3 vs 9.0 ms, and about 4–5 ms of it on
  each side is UIKit's Observation tracking around `layoutSubviews` (`ObservationRegistrar.access`,
  `ObservationTracking._AccessList.addAccess`). Kime's own share is the range query's `Set<CellElement>`
  inserts (~1 ms) and the range controller's membership table (~1 ms), against Texture's `NSSet` /
  `NSOrderedSet` work of the same size.
- **Casts and metadata (+4.7 ms)** are spread over many sites of 0.2–0.7 ms each. The three largest
  removable ones are fixed below; what remains is mostly generic `RunLoopQueue<T>` metadata (rejected in
  round 3), `MainActor.assumeIsolated` thunks, NSArray bridging of `layer.sublayers` and of the flow
  layout's attribute arrays, and `ImageNode.drawParameters`' bridged reads (KimeNodes/Image, not in scope).
- **Retain/release (+6.7 ms)**: about 10 ms of it is the side-table slow path
  (`RefCounts::incrementSlow` / `doDecrementSlow`), which every retain and release of a `DisplayNode` takes
  because nodes are weakly referenced. It is spread over more than 30 call sites of 0.2–0.8 ms
  (`setInterfaceState`, `CellElementPayload.node`, `updateVisibleNodeIndexPaths`, `DisplayLayer.layoutSublayers`,
  `DisplayView.node`, …), each a single retain/release pair of a node that the operation needs.
- **Locks** cost Kime less than Texture (6.6 vs 8.7 ms).

## Changes, largest effect first

The three commits were measured together (table above). Per-item figures are profile estimates per pass.

1. **Text nodes compute their default accessibility label on demand** (`a415e5a`; KimeDisplay
   `DisplayNode+Accessibility`, `DisplayView+Accessibility`, `PendingState`; KimeNodes `TextNodeCommon`,
   `TextNode`, `TextKitTextNode`). See "The accessibility change" below. Profile: the label writes at load
   (`DisplayView.accessibilityLabel` setter, its node-lock mirror and UIKit's associated-object store)
   were about 1.2 ms of the 2.6 ms pending-state-apply surplus; round 3 estimated 2.3 ms with UIKit's side.
2. **`CATransactionQueue`'s run-loop observer returns before entering the main actor** (`0a3ba32`;
   KimeCore). It fires on every main run-loop turn and, with interface-state coalescing off, always finds
   an empty queue; it did a weak load and a `MainActor.assumeIsolated` executor check each time. It now
   checks an atomic flag first (the round-3 `RunLoopQueue` pattern). Profile: 1.85 ms.
3. **Dispatch without the overlay's default `flags: []`** (`0a3ba32`; KimeCore `asyncWithoutFlags`). The
   default argument goes through the unspecialised `SetAlgebra.init(arrayLiteral:)` (generic metadata and a
   conformance lookup) on every `DispatchQueue.async`. Used by `MainThread.perform`, the clear-contents
   scheduling in `applyPendingInterfaceState`, `RangeController.setNeedsUpdate`, pending-state flushes and
   transaction-queue drains. The overlay still takes its `dispatch_async` fast path. Profile: about 0.7 ms.
4. **Delegate interop and visibility-event conformance decided once** (`8a30cad`; KimeLists). Every cell's
   `willDisplay` / `didEndDisplaying` (and the supplementary-view variants) cast the delegate to
   `CollectionDelegateInterop`; the conformance is now decided when the delegate is set, as round 3 did for
   batch fetching. `CellNode.requestsVisibilityEvents` (a conformance check per displayed cell and per
   visibility change) is computed on first use. Profile: about 0.7 ms.

## The accessibility change

**Before.** A text change (`attributedText`) wrote `defaultAccessibilityLabel` (the text) into the label,
as upstream `setAttributedText:` does: on main at once, off main deferred (`DeferredTextAccessibility`) and
applied when accessibility was read through the node, when the node was measured, or when it loaded. The
write went to the node's values and to the pending state, and loading applied the pending
`accessibilityLabel` and `accessibilityAttributedLabel` to the view: two UIKit setters per text node, each
mirrored back into the node under its lock by `DisplayView`.

**After.** A text change calls `DisplayNode.useDefaultAccessibilityLabel()`, which sets one flag in the
node's accessibility values (`labelIsDefault`) and drops any label recorded in the pending state (it is
older than the text change, and the old write replaced it). While the flag is set:

- `DisplayNode.accessibilityLabel` returns `defaultAccessibilityLabel`, and
  `accessibilityAttributedLabel` returns it as a plain `NSAttributedString` — exactly what the old write
  stored (`baseSetAccessibilityLabel` built `NSAttributedString(string:)`).
- `DisplayView.accessibilityLabel` already forwarded to the node. `DisplayView.accessibilityAttributedLabel`
  is now overridden: it returns the node's value while the flag is set, and UIKit's otherwise. Its setter
  mirrors into the node's values and clears the flag, as the `accessibilityLabel` setter already did.
- Layer-backed nodes are exposed through `AccessibilityElement.make`, which copies the node's getters, so
  elements and container aggregation see the text.
- Any explicit write of the label (`accessibilityLabel`, `accessibilityAttributedLabel`, on the node or its
  view) stores the value and clears the flag, so an explicit label wins until the next text change, as
  before.
- An interactive node (link, button or keyboard-key trait) whose container made a custom action for it has
  the action renamed in place on a text change, as a label write renamed it (on main; off main, main renames
  it).
- A loaded node whose view is not a `DisplayView` (a custom view block; its getters do not ask the node)
  gets the label written as before.

Nothing is written to the pending state or the view in the default case, on any thread, so the label part of
the deferral is gone. The `isAccessibilityElement` update ("is an element when the text is not empty") keeps
its deferral unchanged, and so do traits.

**Equivalence.** All existing accessibility tests pass unchanged: `TextNodeDeferredAccessibilityTests`,
`TextNodeMeasuredAccessibilityTests`, `TextNodeTests`/`TextNode2Tests` accessibility cases,
`DisplayViewAccessibilityTests` (aggregation, custom actions, layer-backed elements, sort order),
`DisplayNodeBridgeTests`, `PendingStateTests`, `TextCellNodeTests`, `ButtonNodeTests`. The new
`TextNodeDefaultAccessibilityLabelTests` checks node and view values before load, after load, after an
off-main change of a loaded node, with an explicit label before and after a text change, with a write to
the view, for a layer-backed text node inside a container (elements and aggregated label), and the custom
action rename. All of these except the gap test below were also run against the old code and pass there,
so they pin today's values.

**Gap closed.** Before load, reading `accessibilityAttributedLabel` right after an off-main text change,
without first reading `accessibilityLabel` or `isAccessibilityElement`, returned the old label until a flush
(`accessibilityAttributedLabel` is not overridable, so the text nodes could not flush there).
`attributedLabelReadFirstAfterAnOffMainChangeIsTheNewText` fails on the old code and passes now.

One difference that no test observes and that is an improvement: off main, reading
`node.accessibilityAttributedLabel` of a loaded view-backed text node now returns the text; before it read
the pending state, which held nothing for a loaded node.

## Tried and rejected, or not pursued

- **Skipping `DisplayView`'s node-lock mirror while pending state is applied** (the
  `isAccessibilityElement` setter, 1.2 ms in the profile). Most of it is UIKit's own associated-object store
  (`+[NSNumber numberWithBool:]`, `objc_setAssociatedObject`), which Texture pays too; the mirror itself is
  below 0.5 ms.
- **Replacing the range controller's membership dictionary and the range query's sets with sorted arrays**
  (about 1–2 ms of hashing). Texture spends the same on `NSSet` / `NSOrderedSet`; the change would touch
  public `RangeElements` in KimeData for a gain inside the noise of a run.
- **Faster `performOnEveryNodeTraversingLayers`** (interface-state propagation, +4.1 ms). It follows
  upstream's algorithm (layer tree when loaded, to find nodes added as plain sublayers). Its surplus is the
  bridged `layer.sublayers` array, the weak `DisplayLayer.node` load per sublayer and node retains, i.e. the
  side-table cost again. Iterating subnodes instead would change which nodes are visited.
- **`DisplayView.action(for:forKey:)`** (+1.6 ms): a third of it is the `String` bridging of the key in the
  `@objc` thunk, which the override's imported signature imposes.

## What remains to 0.97× (about 11 ms against same-session Texture, 15 ms against the stored baseline)

| Item | Approx. ms per pass | Needs |
|---|--:|---|
| Side-table retain/release on weakly referenced nodes (every node retain/release takes the slow path) | 6–10 | Ruled out: `unowned(unsafe)` / `Unmanaged`, or not referencing nodes weakly (a design change) |
| Swift runtime checks: executor (`assumeIsolated`), exclusivity, remaining metadata | 4–6 | Ruled out: compiler flags; otherwise many 0.2 ms sites |
| UIKit `_updatePockets` (+5.9) and dequeue (+2.0): UIKit code, more of it on Kime's side in this trace | 0–8 | Not attributable to Kime code in the profile; may be noise or depend on subview order. Worth a dedicated look with more passes |
| Interface-state propagation (+4.1), view load (+2.0) | 3–5 | Mostly the side-table and bridging costs above |

## Guard scenarios

Interleaved, Kime only, base `main` `93686d8` / this branch merged with it, three pairs. Main-thread CPU
(clock for creation and serial layout, which run off main), medians per run, ms.

| Scenario | Metric | Base | This branch |
|---|---|--:|--:|
| Display | main-thread CPU | 7.46, 7.42, 7.41 | 7.26, 7.32, 7.29 |
| Collection batch update | main-thread CPU | 5.69, 5.70, 5.73 | 5.77, 5.75, 5.82 |
| Node creation | clock | 2.44, 2.50, 2.50 | 2.42, 2.39, 2.48 |
| Layout, serial | clock | 83.74, 83.81, 84.04 | 82.96, 82.78, 83.77 |
| Text measurement | main-thread CPU | 65.12, 65.09, 65.58 | 64.72, 64.81, 65.07 |
| Scrolling | main-thread CPU | 449.12, 448.92, 450.43 | 443.63, 448.78, 448.10 |

Display improves by about 0.15 ms (the default-label change: no label writes at load). Batch update is
0.07 ms (1 %) higher in these runs, inside its run-to-run σ (0.7 ms over iterations); in the same-session
run above it measured 5.57 ms against Texture's 6.34, and its process CPU is unchanged (267.9–270.1 vs
268.9–269.7 ms). Node creation, serial layout and text measurement are unchanged or slightly better.

`testSanityChecksums`: match (`feedHeight=300300.0 textHeight=105821.0`) on both builds.

## Gate

Run after merging `main` `d63a6c5` (the diffable data source pass), and before that on `93686d8`:

- `KIME_SIM=… KIME_STRICT=1 scripts/verify.sh all full`: passes (build, tvOS build, tests, Thread
  Sanitizer, unsafe check).
- `KIME_PURE=1 KIME_STRICT=1 scripts/verify.sh pure full`: passes.
- No unsafe annotations or compiler flags added.

A Kime-only check on the `d63a6c5` merge: scrolling main-thread CPU 443.13 ms, process CPU 721.54 ms,
1 missed frame in 10 passes (one run, built while the gate ran); checksums match.
