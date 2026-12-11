# Performance pass: lists (perf-lists)

Scope: `Sources/KimeData/**`, `Sources/KimeLists/**`. Scenarios: `testCollectionBatchUpdate`, `testScrolling`.
Device: iPhone Air, `scripts/bench.sh --kime-only` (10 iterations, against `Benchmarks/texture-baseline.json`).

## Results (device)

| Scenario | Metric | Texture | Kime before | Kime after | Before K/T | After K/T |
|---|---|--:|--:|--:|--:|--:|
| Collection batch update | Clock (ms) | 105.26 | 111.73 | 109.81 | 1.06× | 1.04× |
| | Process CPU (ms) | 303.49 | 360.03 | 359.88 | 1.19× | 1.19× |
| | Main-thread CPU (ms) | 6.36 | 10.28 | **5.93** | 1.62× | **0.93×** |
| Scrolling | Clock (ms) | 4,105.42 | 4,107.56 | 4,106.96 | 1.00× | 1.00× |
| | Process CPU (ms) | 765.31 | 863.27 | 856.08 | 1.13× | 1.12× |
| | Main-thread CPU (ms) | 436.23 | 512.22 | 499.05 | 1.17× | 1.14× |

`testSanityChecksums`: match (`feedHeight=300300.0 textHeight=105821.0`). Memory metrics unchanged.

## Changes, largest effect first

1. **Specialisation of the generic data structures** (KimeData, commit `3d50fce`). `ElementMap<Payload>`,
   `MutableElementMap`, `CollectionElement`, `TwoDimensionalArray`, the `IndexPath` helpers and the range
   selection in `CollectionLayoutController`/`TableLayoutController` are generic, and KimeLists uses them
   with `CellElementPayload`, which KimeData cannot name. Nothing was `@inlinable`, so every call from
   KimeLists ran unspecialised code: element copies through value witnesses, metadata lookups in the
   generic cache (`swift_cvw_initWithCopyImpl`, `LockingConcurrentMap<GenericCacheEntry>` in the profiles).
   The hot members are now `@inlinable` (with `@usableFromInline` storage). Host micro-benchmark for a
   1,000-item insert (release): map inserts ~250 → 7 µs, iterating the map 284 → 6 µs.
2. **`ElementMap` index** (same commit). The element → index path table stored `(element, IndexPath)` per
   element and grew without reserving; it now stores `(section, item)` integers in a pre-sized table, with
   supplementary elements in a separate table (same lookup precedence as before). Iteration walks the
   arrays with a custom iterator instead of building an array from the dictionary. All fields live in one
   immutable final class, so copying a map (every `visibleMap` read in the UIKit data-source and delegate
   callbacks, ~1,000 per batch in `sizeForItemAt`) is one retain. Host: `snapshot()` 1,783 → 18 µs (with
   item 1). Device profile: `MutableElementMap.snapshot` 35 → 2 samples per run.
3. **Change-set coalescing** (same commit). `ItemChange` no longer re-sorts index paths that are already
   in order (O(n) check with a direct two-index comparison instead of Foundation's generic
   `IndexPath.<`); `sortAndCoalesce` has a single-change fast path, and the general path sorts
   `(index path, submission order)` instead of hashing every `IndexPath` into a dictionary (same output,
   duplicates kept, last options win). Item index sets are built by runs (`IndexSetBuilder`) instead of one
   bridged `NSMutableIndexSet` insert per index. Host: `markCompleted` for 1,000 inserts 929 → 52 µs.
   Device profile: `ItemChange.sortAndCoalesce` 47 → ~0 samples.
   Items 1–3 together: batch main-thread 10.28 → 6.13 ms.
4. **Range update keyed by integer positions** (KimeLists, `8bfb743`). `updateVisibleNodeIndexPaths`
   built three `Set<IndexPath>`, sorted four index path collections and kept a fourth set for the
   ordered union. It now records each item's ranges in one `[ItemPosition: RangeMembership]` table and
   sorts once by (visit group, position): the same items in the same order. The range controller's own
   work is now ~5 ms per scroll pass (Texture's equivalent: ~11). Scroll main-thread 512 → 499 ms
   (with items 1–2).
5. **One weak reference per list view for node blocks** (KimeLists, `316cc5d`). Each wrapped node block
   captured `[weak self]` of the (Objective-C) view: one weak-table registration per item on main. The
   blocks now share one `SharedWeakReference`. Batch main-thread 6.13 → 5.93 ms.

The table path shares items 1–4 (same `RangeController`, same `ElementMap`, `TableLayoutController` is
specialised) and item 5 (`TableView` node blocks).

## What remains and why

**Batch update: clock 1.04×, process CPU 1.19×.** The main thread now spends less than Texture. The
rest is off the main thread: allocating and measuring 1,000 feed cells in `DataController.allocateNodes`
(`ParallelDispatch.apply` → `CellNode` block → `DisplayNode.layoutThatFits` → stack/inset specs →
`TextNode.calculateSizeThatFits` → `TextLayoutCache` / CoreText). The fan-out matches upstream
(`dispatch_apply`-style, every new node allocated and measured); the cost per node is in KimeDisplay,
KimeLayout and KimeText/KimeNodes. Per-node lists overhead (element lock, task-local for the max
constrained size) is negligible next to the layout.

**Scrolling: main thread 1.14×, process CPU 1.12×.** Per pass (Time Profiler, ms of main-thread CPU,
Kime after / Texture):

| Kime | Texture | Kime | Texture | Owner |
|---|---|--:|--:|---|
| `CollectionView.layoutSubviews` | `-[ASCollectionView layoutSubviews]` | 188 | 148 | |
| … `RangeController.updateVisibleNodeIndexPaths` | `_updateVisibleNodeIndexPaths` | 53 | 41 | |
| … … `-[UICollectionViewFlowLayout layoutAttributesForElementsInRect:]` (range query) | same | 28 | ~23 | UIKit |
| … … `DisplayNode.recursivelySetInterfaceState` | `recursivelySetInterfaceState:` | 17 | 9 | kernel |
| … … the range controller's own work | | ~5 | ~11 | lists |
| … `collectionView(_:cellForItemAt:)` | same | 66 | 58 | |
| … … `RangeController.configureContentView` | `configureContentView:forCellNode:` | 44 | 39 | kernel/UIKit |

The lists code around these is now cheaper than upstream's. The remaining gap is in:
- **KimeDisplay (kernel).** `recursivelySetInterfaceState` → `setInterfaceState` →
  `applyPendingInterfaceState`, `didEnterPreloadStateInternal` → `layoutIfNeeded` →
  `completePendingLayoutTransition` (~+8 ms/pass). `configureContentView` runs the same code as upstream
  (`contentView.addSubview(node.view)`); its extra cost is `DisplayNode.view` → `loadViewOrLayerIfNeeded`
  → `lockedApplyPendingViewState` / `PendingState.apply` and the `DisplayView` window-move callbacks
  (`_postMovedFromSuperview` → `_didMoveFromWindow`). The render-queue display trigger and display
  itself are also kernel.
- **UIKit.** The flow layout's `layoutAttributesForElementsInRect:` for the range rect costs ~5 ms/pass
  more in Kime. Kime asks for the same rect as upstream: same tuning, range mode logic, scroll direction
  fallback and expansion (`expandedToRange` matches `CGRectExpandToRangeWithScrollableDirections`). The
  Swift conversion of the returned attributes is ~0.3 ms/pass. I found no lists-side cause.

## Tried and rejected / not done

- Lazily building the element → index path table. It would move the cost out of the measured interval
  (the first range update reads it) without saving work; upstream builds it eagerly.
- Bypassing the `LayoutAttributes` conversion for UIKit layouts. Measured at ~0.3 ms/pass, not worth
  duplicating the range-selection logic.
- Caching constrained sizes or data-source answers within a batch. That would be a behaviour change: the
  delegate is asked per item, as upstream.

## Findings for other modules

- **KimeDisplay:** see the scrolling table (`recursivelySetInterfaceState`, view loading and pending view
  state in `configureContentView`, `DisplayView` window-move handling).
- **KimeLayout / KimeText / KimeNodes:** the batch scenario's process CPU and clock gap is node layout:
  `StackUnpositionedLayout.relayoutItems` → `TextNode.calculateSizeThatFits` → `TextLayoutCache.layout`
  → `LayoutBuilder.init` (`CTFramesetterCreateWithAttributedString` dominates).

## Proposals for the integrator

- **Package-wide cross-module optimisation.** Generic code in one package module, used from another
  with a concrete type, stays unspecialised unless it is `@inlinable`. Item 1 fixes that by hand for the
  list data structures. Swift 6's package CMO (`-Xfrontend -experimental-package-cmo
  -Xfrontend -experimental-allow-non-resilient-access`, or full `-cross-module-optimization`) would do it
  for every module, including generic code in KimeCore/KimeLayout/KimeDisplay that other agents may hit.
  Worth trying in `Package.swift` for Release builds.

## Other notes

- `ListAsyncAPITests.coordinatorCancel` fails in the full KimeLists Thread Sanitizer run on this machine
  (load average ~265 from parallel agents). It fails the same way with the baseline sources (`abf042b`)
  and passes when its suite runs alone. Pre-existing and timing-related, not caused by this work.
- Correction (integrator, round 2): an earlier version of this note said Kime does not clear a cell's
  layout attributes when it ends display. It does: `collectionView(_:didEndDisplaying:forItemAt:)` ends
  with `cell.updateLayoutAttributes(nil)`, as upstream's `didEndDisplayingCell` does.
