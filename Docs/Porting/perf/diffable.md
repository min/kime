# Performance pass: diffable data sources (perf-diffable)

Scope: `Sources/KimeData/ListSnapshot.swift`, `ListSnapshotDiff.swift`, `KeyedDiffing.swift`,
`Sources/KimeLists/Diffable/*`, and their tests. `Benchmarks/`, `scripts/`, `Package.swift`, the
unsafe allow-list and other agents' modules were not touched. Scenarios: `testCollectionBatchUpdate`
(hand-written, 1,000 inserts in one batch), `testCollectionDiffableApply` (the same through
`CollectionDiffableDataSource.apply`), `testCollectionDiffableUpdate` (1,000 items on screen; one apply
that deletes 100, inserts 100 and moves 100).

Target: `testCollectionDiffableApply` main-thread CPU ≤ the hand-written Kime scenario in the same session,
and below Texture's 6.15 ms, with clock and process CPU no worse than hand-written.

## Results (device)

iPhone Air. `scripts/bench.sh --skip-build --kime-only --no-report --only testCollectionBatchUpdate,testCollectionDiffableApply,testCollectionDiffableUpdate`,
three runs each of base (`main` at `93686d8`) and new (this branch with `main` merged), interleaved
base, new, base, new, base, new. Each figure is the median of one run's 10 iterations. Texture: the stored
baseline (`Benchmarks/texture-baseline.json`).

| Scenario | Metric | Base (3 runs) | New (3 runs) | Hand-written Kime, same sessions | Texture |
|---|---|--:|--:|--:|--:|
| Diffable apply, 1,000 inserts | Clock (ms) | 103.51, 102.70, 102.69 | 102.68, 102.52, 103.11 | 102.04–102.91 | 105.22 |
| | Process CPU (ms) | 273.93, 272.10, 272.37 | 273.43, 273.56, 276.24 | 269.89–271.19 | 301.27 |
| | **Main-thread CPU (ms)** | 7.79, 7.91, 7.85 | **7.04, 6.64, 6.83** | 5.52–5.76 | 6.15 |
| Diffable mixed update (100/100/100 in 1,000) | Clock (ms) | 31.40, 31.49, 31.58 | 31.11, 31.79, 30.55 | — | — |
| | Process CPU (ms) | 56.63, 56.53, 57.47 | 56.63, 58.30, 56.24 | — | — |
| | **Main-thread CPU (ms)** | 12.22, 12.03, 12.99 | **10.92, 11.23, 10.72** | — | — |
| Hand-written insert (`testCollectionBatchUpdate`) | Main-thread CPU (ms) | 5.52, 5.58, 5.59 | 5.61, 5.67, 5.76 | | 6.15 |

Medians: diffable apply main thread 7.85 → 6.83 ms (−1.0 ms, −13 %); mixed update 12.22 → 10.92 ms
(−1.3 ms, −11 %). Clock is level with hand-written in both builds. Process CPU is within about 1 % of
hand-written, as before. Heap growth is unchanged (22.4 MB apply, 0.93 MB update).

**The main-thread target is not met.** The apply is at 6.83 ms against 5.61–5.76 ms hand-written and
6.15 ms Texture. The remaining ~1.1 ms is not the diff, which now costs about 0.13 ms per apply in the
scenario (13 µs warm). See "What remains".

## Profiles (device, Time Profiler)

`scripts/bench-profile.sh <scenario> kime`, main thread, samples under `DiffableApplyQueue.run()`, summed
over the recorded iterations (about 30 per 12 s recording, so compare within a row only):

| Frame | Apply, base | Apply, new | Update, base | Update, new |
|---|--:|--:|--:|--:|
| `DiffableApplyQueue.run()` (the whole apply) | 165 ms | 124 ms | 200 ms | 128 ms |
| `ListSnapshot.difference(to:)` | 29 ms | 4 ms | 78 ms | 13 ms |
| `CollectionDiffableDataSource.collectionNode(_:nodeBlockForItemAt:)` | 26 ms | 8 ms (then 2 ms of snapshot copies removed) | 18 ms | 11 ms |
| of which `ListSnapshot.itemIdentifier(at:)` | 14 ms | inlined | 7 ms | inlined |
| `DataController.update(with:)` (shared with the hand-written path) | 134 ms | 112 ms | 110 ms | 105 ms |

After the change the diff runs in `specialized static ListItemDiff.diff<A>` (the `Int` kernel) with no
`swift_getGenericMetadata` or witness-table calls under it, and the app's `appendItems` shows as
`specialized ListSnapshot.appendItems(_:toSection:)` (4 ms per recording, 20 ms before). The hand-written
scenario's profile has the same shape inside the batch: `endUpdates` 108 ms (diffable 113 ms),
`nodeBlockAt` 21 ms (20 ms), `nodeModelForItemAt` 9 ms (10 ms).

## The diff alone on the device

Measured with a temporary probe (not committed) in `DiffableApplyQueue.run()`: `difference(to:)` called
from unspecialised generic code, as the queue calls it, in the Release bench build on the phone, medians
of 21, one section of `n` items. "Custom" is a two-`Int` struct identifier, which none of the specialised
kernels covers (it runs the generic one).

| n | Shape | Base, `Int` | New, `Int` | Base, custom | New, custom |
|--:|---|--:|--:|--:|--:|
| 100 | first load | 19 µs | 2.4 µs | 17 µs | 2.5 µs |
| | append 10% | 55 µs | 1.2 µs | 56 µs | 2.5 µs |
| | delete 10% | 53 µs | 3.9 µs | 54 µs | 14 µs |
| | mixed 10/10/10 | 64 µs | 6.2 µs | 67 µs | 16 µs |
| | shuffle | 113 µs | 11 µs | 113 µs | 20 µs |
| 1,000 | first load | 140 µs | 13 µs | 119 µs | 13 µs |
| | append 10% | 455 µs | 2.8 µs | 434 µs | 12 µs |
| | delete 10% | 409 µs | 26 µs | 407 µs | 118 µs |
| | mixed 10/10/10 | 504 µs | 51 µs | 494 µs | 140 µs |
| | shuffle | 1,180 µs | 102 µs | 1,135 µs | 187 µs |
| 10,000 | first load | 1,116 µs | 108 µs | 1,152 µs | 98 µs |
| | append 10% | 3,761 µs | 15 µs | 4,398 µs | 89 µs |
| | delete 10% | 3,576 µs | 291 µs | 4,186 µs | 1,011 µs |
| | mixed 10/10/10 | 4,509 µs | 572 µs | 5,051 µs | 1,285 µs |
| | shuffle | 11,182 µs | 1,147 µs | 12,160 µs | 1,802 µs |

In the benchmark scenarios themselves the diff costs more than these warm medians (the profile gives about
0.13 ms per first load and 0.4 ms per mixed update, cold caches and fresh allocations), but the ratio holds.

### Off-main threshold: 2,000 → 10,000 items (old plus new)

Diffing off the main actor costs almost no main-thread time, but the batch then waits for two executor
hops: to the pool, and back to the main actor, which can be a run-loop turn later (a frame, if the apply
came from a user action). The question is what inline diff is acceptable on the main thread.

- At the old threshold, the worst inline case (a shuffle of 1,000 → 1,000) cost about 1.2 ms.
- The same budget now covers about 10,000 items: 5,000 → 5,000 shuffled is about 0.55 ms for `Int`
  and about 0.9 ms for a custom type; mixed updates are half that; first loads and appends are 0.1 ms
  or less.
- Lowering the threshold would add the hop's latency to every mid-size apply to save tens of microseconds.

So the threshold went up, to keep the worst case at the previous budget (about 1 ms, an eighth of a
120 Hz frame). `largeSnapshot` (9,000 items) now diffs inline; a new test, `offMainDiff` (6,000 → 5,900
plus a newer apply right behind), covers the off-main path above the new threshold.

## Changes, largest effect first

1. **Diff fast paths** (`ListSnapshotDiff.swift`). Same change sets as the general algorithm:
   - Same sections in the same order: no section hashing.
   - In each item-level section that changed, the items equal at the start and at the end stay in place
     and are matched by comparison. Only the middle is hashed. A first load, an append, a prepend or
     pagination therefore hashes nothing: an empty old snapshot is the empty-prefix case, an empty new
     one leaves every old item unmatched.
   - Deletions come from a bitmap of matched old items instead of a lookup in the new snapshot.
   - Index paths are collected as integer pairs, sorted only if they came out of order, and built with
     `IndexPath(index:).appending(_:)`. That is 8 ns per path against 21 ns for `IndexPath(indexes: [s, i])`,
     which allocates a temporary array.
   - LIS membership is a `[Bool]`, not an `IndexSet`.

   Why the shortcut cannot change the update: the prefix and suffix items are the lowest and highest old
   indexes, in order, at the start and end of the section's kept items. Patience sorting's chosen
   subsequence therefore runs through all of them, and its choices in the middle are those it makes on the
   middle alone. Effect: host first load of 1,000 items 150 → 13 µs; append 10% 546 → 2.8 µs (generic
   caller, `Int`).
2. **Specialised kernels reached from generic code** (`ListItemDiff.run`). The data sources are open
   classes reached through vtables, so `DiffableApplyQueue.run()` always runs the generic diff. Measured in
   a standalone package: `@_specialize(exported: true, where …)` adds no runtime dispatch to the generic
   entry point (generic caller 0.24 s with or without it, specialised caller 0.04 s). The item-level kernel
   is therefore generic over the item identifier only, and the dispatcher checks the type once per diff:
   `ItemID.self == Int.self`, then a cast of a generic struct holding the arrays and marks. Such a cast is
   O(1) when the types match (40 ns for 100,000 items). Casting `[[ItemID]]` to `[[Int]]` would convert
   element by element (1.5–3.8 ms for 100,000). Covered types: `Int`, `String`, `UUID`, `ObjectIdentifier`
   (`AnyHashable` cannot be an identifier: it is not `Sendable`). Effect at 1,000 items, generic caller:
   mixed update 160 µs (custom type, generic kernel) against 44 µs (`Int`) and 66 µs (`String`).
3. **`@inlinable` snapshot** (`ListSnapshot.swift`). Storage `@usableFromInline`; building (`init`,
   `appendSections`, `appendItems`, `register`), lookups and the diff `@inlinable`. The app's own calls
   are then specialised for its identifier types. `appendItems` of 1,000 items: 99.7 → 8.5 µs (host).
   `register` reserves capacity once for a multi-item append (geometric, so repeated small appends do not
   reallocate each time). `appendSections` no longer rebuilds the whole section index.
4. **Per-item callbacks** (`DiffableApplyQueue`, both data sources):
   - Reading `queue.current` from the open class's generic code copied the whole snapshot (seven buffers)
     per call. The queue now keeps the shown items as `[[ItemID]]`, and `numberOfItems`,
     `nodeModelForItemAt` and `nodeBlockForItemAt` read that.
   - `takeReusableNode` hashed every inserted identifier even without moves (`Dictionary.removeValue`
     hashes when empty); a `Bool` now short-circuits it.

   Device profile: `nodeBlockForItemAt` 26 → 8 ms per recording before the snapshot-copy fix, of which
   2 ms were the copies it removes (not re-profiled after it).
5. **Threshold** 2,000 → 10,000 (above).

## Public ABI surface exposed

`ListSnapshot`:
- Stored properties are now `@usableFromInline internal`: `_sectionIdentifiers`, `items`,
  `sectionIndexes`, `itemSections`, `_reloadedItemIdentifiers`, `_reconfiguredItemIdentifiers`,
  `_reloadedSectionIdentifiers`.
- The public `sectionIdentifiers` and `reloaded…`/`reconfigured…` properties are `@inlinable` computed
  getters over that storage. The setters were private before, so no public API changed.
- Newly `@inlinable` (bodies are now part of the module interface): `init()`, `init(validating:)`,
  `==`, `numberOfSections`, `numberOfItems`, `numberOfItems(inSection:)`, `itemIdentifiers(inSection:)`,
  `itemIdentifiers(inSectionAt:)`, `sectionIdentifier(containingItem:)`, `indexOfSection(_:)`,
  `itemIdentifier(at:)`, `contains(_:)`, `containsSection(_:)`, `appendItems(_:toSection:)`,
  `appendSections(_:)`, `withoutMarks`, `difference(to:)`.
- `@usableFromInline` internals: `requireIndex(of:)`, `register(_:in:)`, and in `ListSnapshotDiff.swift`
  `ListItemDiffInput`, `ListSectionPlan`, `ListPathAccumulator` and `ListItemDiff`, all internal.

`package` additions, visible only inside this package:
- `ListSnapshot.difference(to:fastPaths:)`, `numberOfItems(inSectionAt:)`,
  `itemIdentifier(section:item:)`, `itemIdentifiersBySection`, `hasMarks`.
- `longestIncreasingSubsequenceMask(_:)` (`@usableFromInline package`).

No public declaration was added or removed, and no signature changed. A later change to the inlined
bodies or the storage layout is only binary-compatible for clients that are rebuilt. Kime is built from
source (no library evolution), so this is the same trade-off `CollectionView.swift`/`TableView.swift`
already make.

## Tests

- `ListSnapshotDiffEquivalenceTests` (new). `referenceDifference` is the pre-pass algorithm, kept
  verbatim. It is compared with `difference(to:)` and with `difference(to:fastPaths: false)` over
  randomised snapshots, and the brute-force model (`verify`) checks every result. The inputs include
  random edits (moves within and across sections, section moves, reloads, reconfigures), unrelated
  snapshots, and edits of the kinds the fast paths take: first load, emptied snapshot, appends, prepends,
  pagination, middle edits with the ends kept, random marks. Each pair is also re-diffed with `String`,
  `UUID`, `ObjectIdentifier` and a custom identifier type (generic kernel), each from specialised and from
  unspecialised generic code. Further cases: the named fast paths by hand, duplicate rejection, and
  `[Bool]` LIS against the `IndexSet` version.
- A mutation (wrong old index for marked suffix items) fails 8 of the test cases.
- `CollectionDiffableDataSourceTests.offMainDiff` (new): the off-main path above the new threshold.
- `ListSnapshotDiffBenchmarkTests` (host, release, `KIME_DIFF_BENCH=1`): the existing `timings()` plus
  `scenarioShapes()` (the device scenarios' shapes, from specialised and generic callers, per identifier
  type) and `building()` (`appendItems`).

## Findings for other modules (not changed here)

Scrolling hot paths in `DataController`/`CollectionView`. Numbers are from the
`testCollectionDiffableUpdate` profile, main thread, summed over about 30 iterations. These are shared
with every batch update, hand-written or diffable.

- `DataController.insertElements(into:kind:sections:…)` 38 ms, the largest single item. It rebuilds
  element maps for the whole section on a 100/100/100 change in 1,000 items.
- `HierarchyChangeSet.markCompleted(newItemCounts:)` 16 ms: `sortAndCoalesceChangeArrays()` 13 ms, of
  which `Array.isSorted(descending:)`/`ItemChange.sortAndCoalesce` re-sort index paths that the diff
  already delivers sorted, and `computeItemMappings()` 11 ms. A "pre-sorted, unique" flag on
  `insertItems(at:)`/`deleteItems(at:)` from `ListUpdate` would skip the sort.
- `_ArrayBuffer._consumeAndCreateNew` 8 ms: arrays grown without `reserveCapacity`, or copied on write
  inside the update.
- `TwoDimensionalArray.deleteElements` 7 ms.
- `CollectionView.dataController(_:nodeModelForItemAt:)` about 10 ms per apply recording, almost all
  `swift_weakLoadStrong` / `swift_unknownObjectWeakLoadStrong`: the data source is loaded through a weak
  reference once per item, twice per item counting `nodeBlockAt`. The hand-written path pays the same
  (9 ms). Loading it once per batch would save most of it.
- `-[UICollectionView insertItemsAtIndexPaths:]` / `UICollectionViewUpdateItem` creation (about 10 ms) is
  UIKit's.

## Rejected or not done

- `@_specialize` alone: no effect from the generic call path (measured above). Using it alongside the
  explicit dispatch would only duplicate code.
- An `@inlinable` data source initialiser capturing a specialised diff closure from the app (it would
  cover every identifier type). It needs the open class's stored properties `@usableFromInline` and
  setters for `public private(set)` properties. Making the designated initialiser a convenience one
  would break subclasses that call `super.init(collectionNode:cellProvider:)`.
- Lowering the off-main threshold (see above).

## What remains

**The remaining ~1.1 ms of the diffable apply is a Core Animation commit that only the diffable scenario
measures.** Final profile of the new build (`testCollectionDiffableApply`, main thread):
`CA::Transaction::flush_as_runloop_observer` takes 64 ms in the recording. Of that, 56 ms runs in run-loop
turns called straight from the test closure (the inlined `Bench.spin` in the scenario's `apply` helper,
inside `Bench.begin`/`end`), and only 8 ms under `Bench.settle`. That is roughly 1.5 ms per iteration:
the commit of the newly visible cells.

- The scenario spins until the apply's completion fires. By the data source's contract, `apply` resumes
  after UIKit's batch completion, and UIKit delivers that only after a commit.
- `testCollectionBatchUpdate` stops its clock after `waitUntilAllUpdatesAreProcessed()` and
  `layoutIfNeeded()`. Its commit (36 ms per recording, all in run-loop turns, and its only run-loop
  calls are `Bench.settle`) falls outside the window.
- Inside the batch the two paths now cost the same (profile table above). The diffable path's own extra
  work is the diff (≈0.13 ms per apply in the scenario), the queue's Task hop, and the waiter bookkeeping.

Resuming `apply` before UIKit's completion would change documented behaviour, so it was not done.
**Proposal for the integrator** (`Benchmarks/`): measure both scenarios to the same point. Either:
- have `testCollectionBatchUpdate` also spin until `performBatch`'s completion runs, matching the
  diffable scenario and UIKit's own notion of "applied", which would add the same commit to it; or
- end the diffable window when the data source has switched snapshots and the batch is processed
  (`waitUntilAllUpdatesAreProcessed()` + `layoutIfNeeded()`, as the hand-written one does), without waiting
  for the completion.

Either way, I expect the diffable apply to land within about 0.2 ms of hand-written: the diff plus the
hop. That is below Texture's 6.15 ms. Not verified: it needs a benchmark change.

Other remaining costs:
- Mixed update (10.9 ms main thread): the diff is now ≈0.4 ms of it per apply in the scenario. The rest
  is the batch machinery listed under "Findings for other modules" (element map rebuild,
  `HierarchyChangeSet` re-sorting already-sorted paths, array copies, weak data-source loads, UIKit's
  update items).
- Identifier types other than `Int`/`String`/`UUID`/`ObjectIdentifier`, called through a data source,
  run the generic kernel, about 2.5× slower per hashed item than the specialised ones. Covering them
  would need a specialised entry point captured where the app instantiates the data source (see
  "Rejected").
