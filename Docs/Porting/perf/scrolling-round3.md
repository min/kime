# Performance pass, round 3: scrolling (perf3-scroll)

Scope: `Sources/KimeCore`, `KimeDisplay`, `KimeLists`, `KimeNodes`, `KimeData`. KimeLayout, `Benchmarks/`,
`scripts/`, `Package.swift` and the unsafe allow-list were not touched. Scenario: `testScrolling`. Target:
main-thread CPU ≤ 0.97× Texture in a same-session comparison. The coordinator also asked whether Kime
misses more frames than Texture: 9 missed frames over 20 passes against Texture's 1 on main `85479b4`.

Device: iPhone Air. Kime-only runs used `scripts/bench.sh --skip-build --kime-only`, with base (main `85479b4`)
and new builds alternating. The same-session comparison used `scripts/bench.sh --only testScrolling
--no-report --runs 3`, which alternates Kime and Texture.

## Results (device)

Each figure is the median of one run's 10 iterations. Missed frames and hitch time are totals over that
run's 10 passes.

| Build | Main-thread CPU (ms) | Process CPU (ms) | Missed frames / passes | Hitch time (ms) |
|---|--:|--:|--:|--:|
| Kime base (main), interleaved | 455.8, 457.3, 460.4 | 728.9, 736.3, 738.0 | 2, 2, 0 / 30 | 9.2, 9.1, 0 |
| Kime new, interleaved | 448.3, 450.4, 448.5 | 726.0, 727.8, 728.1 | 0, 0, 0 / 30 | 0, 0, 0 |
| Kime new, same session | 441.0, 443.1, 443.9 | 717.9, 717.9, 721.2 | 0, 1, 0 / 30 | 0, 5.1, 0 |
| Texture, same session | 442.2, 443.6, 443.3 | 773.2, 775.2, 772.1 | 3, 0, 1 / 30 | 14.7, 0, 4.3 |
| Texture, stored baseline (`texture-baseline.json`) | 440.44 | 763.72 | 1 / 20 | — |

The same-session report gives main-thread CPU of 442.57 ms for Kime and 442.97 ms for Texture, a ratio of
**1.00×**. Before this round it was 1.03–1.05× against the baseline. Process CPU is 0.93×. Interleaved
against base, the change is −7 to −12 ms (about −2 %). One iteration in Kime's third same-session run took
525 ms against 429–451 for the rest; the medians are unaffected.

**The 0.97× target is not met.** Kime and Texture now spend the same main-thread time. The last section
lists what the remaining ~13 ms would need.

Guard scenarios: no regressions. Display is 6 % faster; see "Guard scenarios" below.

## Late frames

The 9-over-20 result does not reproduce at that size. Over the runs above:

- Kime base: 4 missed frames in 30 passes.
- Kime new: 1 in 60 passes.
- Texture: 4 in 30 passes.

No pass missed more than one frame on either side, and no hitch was over 16.7 ms. A missed frame here is a
single late frame at 120 Hz (about 4–5 ms of hitch time). It shows up on both frameworks at a similar low
rate.

The main-thread profile also rules out long CPU bursts. In the 30-second Kime trace the main thread is busy
about 11 % of the time, roughly 0.9 ms of each 8.3 ms frame. The densest 8.3 ms window contains 6 ms of
samples, and lock waits on main are negligible. Deallocation on main is lower than Texture's (10.8 vs
14.1 ms per pass) and spread evenly, with no bursts.

The extra missed frames in the earlier full run were therefore most likely run-to-run noise in a rare event.
The changes below did not add any.

## Method

- **Time Profiler.** Main-thread traces of both frameworks (`scripts/bench-profile.sh`) were symbolicated
  and cut to the scroll windows, with one sample per millisecond. Time was normalised to ms per pass (one
  pass = 4.106 s of scrolling). It was then split by phase and by runtime leaf (retain/release, msgSend,
  metadata, executor checks).
- **Call counts.** A temporary, uncommitted copy of the benchmarks swizzled UIView, CALayer and
  UICollectionView methods and counted calls per pass on the simulator, recording call stacks for the
  surplus calls.
- **Cell configuration.** The two benchmark cells are configured identically. `KimeFeedCell` and
  `TextureFeedCell` build the same node tree, both use `automaticallyManagesSubnodes`, and neither uses
  layer backing or rasterization. Both `testScrolling` methods drive the same `ScrollDriver` over the same
  data.

## Counts per scroll pass (simulator, same data)

| Call | Kime | Texture | Note |
|---|--:|--:|---|
| Node views + layers created | 396 | 396 | |
| `addSubview` / `insertSublayer` | 69 / 897 | 69 / 897 | |
| `layoutSublayers` | 1013 | 1013 | |
| `UIView.setFrame` | 2448 | 2448 | |
| Cells dequeued | 67 | 67 | |
| Flow layout `layoutAttributesForElements(in:)` | 138 | 201 | Kime does less |
| `actionForLayer:forKey:` | 8736 | 10056 | Kime does less |
| `CALayer.setBounds` / `setPosition` | 3788 / 3287 | 4560 / 3683 | Kime does less |
| `UIView.setBounds` | 1339 | 963 | Kime applies pending bounds through the view |
| `CALayer.setNeedsDisplay` | 1482 | 1284 | +198: see below |
| `UIView.setAccessibilityLabel` | 198 | 0 | Text nodes push their label at load |

The two surplus rows have the same cause: three text nodes per cell × 66 cells per pass.

- **`setAccessibilityLabel`.** `TextNode` pushes its accessibility label into the view when the view
  loads. Upstream returns it from the node when asked. This costs about 2.3 ms per pass, including UIKit's
  side.
- **`setNeedsDisplay`.** Core Animation raises the extra 198 itself. When pending state applies the view's
  bounds, the text layer has `needsDisplayOnBoundsChange` set, and the size changes from the zero-sized
  initial frame. Upstream's text layer gets its size before that flag takes effect. These calls are cheap:
  `DisplayLayer.setNeedsDisplay` costs 0.7 ms per pass in total.

## Differential profile (ms per pass, main thread)

Kime after this round (443.8 ms in the trace) against Texture (449.7 ms in the trace; the two traces were
taken in different sessions).

| Phase | Kime | Texture | Δ |
|---|--:|--:|--:|
| Display: transaction completion on main | 6.2 | 19.6 | −13.4 |
| Range: rest (visible-set bookkeeping) | 5.2 | 13.7 | −8.6 |
| Range: range query (flow layout) | 21.0 | 24.6 | −3.6 |
| Dealloc on main | 10.8 | 14.1 | −3.2 |
| CA commit (non-layout) | 44.4 | 46.5 | −2.2 |
| Range: interface-state propagation | 9.3 | 4.5 | +4.8 |
| RunLoopQueue / CATransactionQueue machinery | 5.2 | 0.7 | +4.5 |
| UIKit: collection visible-cells pass | 26.8 | 22.8 | +4.1 |
| Cell: configureContentView rest | 23.2 | 19.9 | +3.3 |
| Layer actions (`actionForKey`) | 11.2 | 8.2 | +3.0 |
| Load: pending-state apply | 13.9 | 11.2 | +2.7 |
| layoutSublayers, other | 22.5 | 19.9 | +2.6 |
| UIKit: dequeue/prepare | 22.7 | 20.9 | +1.8 |
| UIKit: scroll view layout, pockets, insets | 60.5 | 58.9 | +1.6 |
| Load: subnode view insertion | 5.7 | 4.4 | +1.3 |
| Everything else | 154.4 | 159.9 | −5.5 |
| **Total** | **443.8** | **449.7** | **−5.8** |

The same samples, split by runtime leaf:

| Runtime leaf | Kime | Texture | Δ |
|---|--:|--:|--:|
| Retain/release (objc + Swift, weak) | 52.8 | 43.7 | +9.1 |
| Hashing / Swift dictionaries | 6.7 | 3.2 | +3.5 |
| Swift metadata, casts, conformances | 4.3 | 1.7 | +2.6 |
| Locks | 7.4 | 5.2 | +2.2 |
| Swift executor / isolation checks | 1.5 | 0.0 | +1.5 |
| Swift exclusivity checks | 1.2 | 0.3 | +0.9 |
| `objc_msgSend` | 32.0 | 49.4 | −17.4 |
| Main Thread Checker | 14.6 | 14.1 | +0.6 |
| kdebug tracing | 13.8 | 17.6 | −3.8 |

By who executes it:

- **Framework code**, including the runtime calls it makes: 67.9 vs 49.5 ms (+18.4). Before this round
  it was 78.9 vs 49.5.
- **UIKit, Core Animation and system code**: 374.0 vs 399.0 ms (−25).

Kime wins on the system side through fewer layout-attribute queries, fewer action lookups and fewer bounds
and position sets. It gives that back in Swift runtime overhead in its own code.

## Changes, largest effect first

The three commits were measured together (table above, −7 to −12 ms). The per-item figures are profile
estimates per pass.

1. **Run-loop observers return early without entering the main actor** (`ea1ed31`; KimeCore
   `RunLoopQueue`, KimeDisplay `AsyncTransactionGroup`). Both register `beforeWaiting` observers that fire
   on every main run-loop turn and nearly always find nothing to do. Each call did a weak load (a
   side-table access), a `MainActor.assumeIsolated` executor check and, in `RunLoopQueue`, a lock. Each
   now first checks an atomic emptiness flag that is updated next to every change of its queue or
   container set. The `AsyncTransactionGroup` observer holds the group strongly: it is never removed, and
   only the immortal `main` group registers one. Effect: about 7 ms (observer overhead 4.2 + 3.8 ms
   before, against about 0.4 + 0.5 ms for upstream's observers). The `RunLoopQueue` processing itself is
   unchanged.
2. **Per-scroll-tick checks** (`743cf4b`; KimeDisplay `DisplayLayer`, KimeLists `CollectionView`). Every
   scroll tick sets the collection view's bounds origin. `CollectionViewLayer` then cast its delegate to
   `DisplayLayerBoundsObserving` (a conformance lookup) and entered the main actor to call a hook that
   returns at once unless the size changed. The layer now reports size changes only. The hook's only
   implementation acts on size alone, and so does upstream `ASCollectionView`'s. The batch-fetch check,
   also run on every tick, did an `is CollectionBatchFetching` cast each time. It now caches the result
   when the delegate is set, as upstream caches `respondsToSelector:`. Effect: about 2.5 ms. The bounds
   setter cost 6.3 ms, against 3.7 ms for `_ASDisplayLayer setBounds:`.
3. **Layout pass and display completion** (`a3c25b4`; KimeDisplay).
   - `DisplayNodeLayout.isValid` tested `layout != nil`, which resolves to `Layout`'s `Equatable`
     operator and copies the layout: a weak element reference plus a sublayout array.
   - `measureNodeWithBoundsIfNecessary` copied the pending and calculated layouts on every pass.
   - `layoutSublayouts` copied the calculated `Layout` and each matching sublayout. It now searches the
     sublayout array in place, with the same identity lookup and the same frame.
   - `captureDrawing` read border width and colour through the bridged getters (a second lock, an
     isolation check, `Any` boxing). It now reads them inside its existing lock, as it already did for
     opacity.
   - The display completion now reads `contentsScale` from the node's own layer, which is what the
     bridged getter returned for a loaded node.
   - `DisplayView.action(for:forKey:)` calls `layerAction(forKey:)` directly. It skips the layer-backed
     check, a lock, which can never be true for a node that has a `DisplayView`.

   Effect: about 3 ms (layout copies 3.3 ms, captureDrawing bridged reads 2.7 ms, `DisplayView.action`
   7.3 vs 3.5 ms).

## Tried and rejected, or not pursued

- **Removing the `DisplayView.bounds` override** (1.2 ms of getter thunk). This was rejected in round 2
  for the same reason it is rejected now: a `DisplayView` may have a layer that is not a `DisplayLayer`.
  It would need a behaviour change.
- **Overriding only the setter of `CollectionView.collectionViewLayout`** (0.9 ms of getter thunk). Swift
  cannot override only a setter; a `didSet` override still emits a getter override.
- **Specialising `RunLoopQueue<T>`** across modules. About 0.7 ms of generic-metadata instantiation
  remains. Fixing it needs `@inlinable` with `@usableFromInline` internals, or `@_specialize`; the cost
  is too small to justify that change.
- **Removing the surplus `setNeedsDisplay` calls.** Core Animation raises them itself. Avoiding them would
  mean reordering the pending-state apply (frame before `needsDisplayOnBoundsChange`). For 0.7 ms that
  ordering change is not worth the risk.

## What remains to 0.97× (about 13 ms), and what each would need

| Item | Approx. ms per pass | Needs |
|---|--:|---|
| Compiler flags (`-enforce-exclusivity=unchecked`, `-Ounchecked`-style removal of runtime checks; measured in round 2) | ~15 | Compiler flag (`Package.swift`) |
| Side-table retain/release on weakly referenced `DisplayNode`s (`doDecrementSlow`/`incrementSlow`, about 9 ms more than Texture's objc refcounting) | 5–9 | `unowned(unsafe)` or `Unmanaged` in hot paths (unsafe annotations), or not referencing nodes weakly (a design change) |
| Text nodes push their accessibility label into the view at load (198 sets per pass) | ~2.3 | Behaviour change: answer `accessibilityLabel` from the node on demand, as upstream does |
| `@objc` getter thunks on `DisplayLayer.bounds`, `DisplayView.bounds`, `CollectionView.collectionViewLayout` | ~3.3 | Behaviour change (drop the overrides; observe through other hooks) |
| Interface-state propagation (+4.8) and configureContentView (+3.3): Swift dictionary hashing, casts and side-table traffic spread across many small calls | 5–8 | No single fix; mostly the same runtime costs as above |
| Main Thread Checker loaded in both bench schemes (~15 ms each side) | 0 relative | Bench scheme change; lowers both sides about equally |

Main-thread CPU, kdebug tracing and Main Thread Checker cost about the same on both sides.

## Guard scenarios

Interleaved base (main) / new, `--kime-only`, against the stored Texture baseline. Main-thread CPU in ms.

| Scenario | Texture | Kime base | Kime new |
|---|--:|--:|--:|
| Display | 10.68 | 7.89, 7.86 | 7.41, 7.44 |
| Collection batch update | 6.48 | 5.63, 5.88 | 5.68, 5.78 |
| Node creation | 0.02 | 0.03, 0.03 | 0.03, 0.03 |

- **Display** improves by about 0.45 ms (−6 %), from the `captureDrawing` and display-completion changes.
- **Batch update** and **node creation** are unchanged, within noise.
- **`testSanityChecksums`**: match in all four runs (`feedHeight=300300.0 textHeight=105821.0`).

Process CPU is unchanged in all three scenarios.

## Gate

The gate was run after merging main (`ebf1f15`):

- `KIME_STRICT=1 scripts/verify.sh all full` passes. The first run after the merge failed once in the
  Thread Sanitizer step: `TextNodeDrawnLayoutTests.drawUsesTheMeasuredLayoutAfterEviction` asserted that
  the process-wide text layout cache was empty, while suites running in parallel were filling it. The test
  now checks only its own text (`213e20b`).
- `KIME_PURE=1 KIME_STRICT=1 scripts/verify.sh pure full` passes.
- `check-unsafe.sh` passes. No unsafe annotations or compiler flags were added.
