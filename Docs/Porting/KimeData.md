# KimeData porting ledger

## Sources
| Upstream file | Swift file(s) | Status | Notes |
|---|---|---|---|
| `Private/_ASHierarchyChangeSet.h/.mm` | `HierarchyChange.swift`, `HierarchyChangeSet.swift`, `HierarchyChangeSetError.swift` | ported | `package` (framework-private upstream). One `Sendable` struct with mutating builders; mappings are computed eagerly in `markCompleted` instead of lazily. Invalid updates throw `HierarchyChangeSetError` (typed throws) whose `description` keeps upstream's message text; the `suppressesInvalidCollectionUpdateExceptions` switch is gone, the caller decides. The change set is completed even when `markCompleted` throws. Upstream's "reload and delete same section" assertion is an error case too. Empty index sets / index path arrays are ignored (upstream callers filtered them; `_ASHierarchySectionChange` asserted). Misuse that upstream asserted on (modify/add completion after completion, query before completion, complete twice, `reloadData` twice, finalizing an intermediary type, empty change) is a `precondition`. `sectionMapping` is `.empty` after `reloadData()` (upstream would assert). `rootActivity` / `submitActivity` (os_activity) dropped. `ASDataControllerAnimationOptions` → `AnimationOptions` (`UInt`). Descriptions (`propertiesForDescription`, `smallDescription…`) not ported. |
| `Details/NSArray+Diffing.h/.mm` | `ArrayDiffing.swift` | ported | Generic over `Collection where Index == Int`; result is `ArrayDiff` (moves as `Move(from:to:)` instead of index paths `{from, to}`). Indexes are offsets from `startIndex`. Move detection only for `Hashable` elements (upstream asserted it was not combined with a custom comparator). Which duplicate an ambiguous move comes from is unspecified (upstream: libc++ `unordered_multimap` order), but the result must always rebuild the target. |
| `Details/ASElementMap.h/.mm` | `ElementMap.swift` | ported | Generic `ElementMap<Payload>` value type; identity lookups via `ElementID` instead of pointer-keyed `NSMapTable`. `ElementMapVersion` replaces object identity (copies share it, new snapshots get a new one). `numberOfItems(inSection:)` returns 0 out of bounds without asserting. `elementForLayoutAttributes:` takes the `LayoutAttributes` struct. `smallDescription` uses the header's documented format `{ itemCounts = [ <S0: 1> <S1: 16> ] }`, built with KimeCore's `ObjectDescription.makeWithoutObject` as upstream. Enumeration order unspecified (as `NSMapTable`). |
| `Private/ASMutableElementMap.h/.mm` | `MutableElementMap.swift` | ported | `package` struct; `copy` → `snapshot()`, `mutableCopy` → `ElementMap.mutableCopy()`. |
| `Private/ASSection.h/.mm` | `Section.swift` | ported | Struct, equal/hashable by `sectionID` (upstream compared section objects by identity; IDs are unique per data controller). |
| `Details/ASSectionContext.h` | `Section.swift` | ported | `SectionContext: AnyObject, Sendable` with `sectionName`; the weak `collectionView` back-reference belongs to KimeLists (refine the protocol there). |
| `Details/ASCollectionElement.h/.mm` | `CollectionElement.swift` | ported | Generic `CollectionElement<Payload>` with `id` and `supplementaryElementKind`. `nodeModel`, `nodeBlock`, `node`/`nodeIfAllocated`, `constrainedSize`, `owningNode`, `traitCollection` → moved to KimeLists (its payload). |
| `Details/ASPageTable.h/.mm` | `PageTable.swift` | ported | `PageCoordinate` stores x/y instead of a packed `uintptr_t + 1`. `PageTable<Value>` is a dictionary-backed value type. Weak-valued `pageTableForWeakObjectPointers` dropped (values are `Sendable` values). Attributes are the `LayoutAttributes` struct (frame, index path, category, kind, transform-is-identity). |
| `Details/ASLayoutRangeType.h` | `RangeTuning.swift` | ported | `RangeTuningParameters`, `LayoutRangeMode`, `LayoutRangeType`. |
| `Details/ASScrollDirection.h/.mm` | `ScrollDirection.swift` | ported | `OptionSet`; C helpers are members. |
| `Details/ASAbstractLayoutController.h/.mm`, `Private/ASAbstractLayoutController+FrameworkPrivate.h` | `RangeTuning.swift`, `LayoutController.swift` | ported | Tuning table → `RangeTuningTable` (`.default` = `+defaultTuningParameters`); buffers → `DirectionalScreenfulBuffer`; rect expansion → `CGRect.expandedToRange(_:scrollableDirections:scrollDirection:)`; the abstract class → `LayoutController` protocol with default tuning accessors. |
| `Details/ASLayoutController.h` | `LayoutController.swift` | ported | `NSHashTable` results → `Set<CollectionElement>`; display/preload out-parameters → `RangeElements`. |
| `Details/ASCollectionViewLayoutController.h/.mm` | `LayoutController.swift` | ported | `CollectionLayoutController` takes view bounds, scrollable directions and a `LayoutAttributesProvider` per call instead of holding a `UICollectionView`. Wiring to a real collection view → KimeLists. |
| `Details/ASTableLayoutController.h/.mm` | `LayoutController.swift` | ported | `TableLayoutController` against a `RowIndexPathProvider`. Wiring to `UITableView` → KimeLists. |
| `Details/ASBatchContext.h/.mm` | `BatchContext.swift` | ported | `Sendable` final class on a `Mutex`; adds `performBatchFetch(_:)` (cancels on throw / task cancellation) and `waitUntilNotFetching()`. |
| `Private/ASBatchFetching.h/.mm` | `BatchFetching.swift` | ported | `ASDisplayShouldFetchBatchForContext` → `BatchFetching.shouldFetchBatch(…)`; the delegate is a closure parameter. `ASDisplayShouldFetchBatchForScrollView` and `ASBatchFetchingScrollView` → moved to KimeLists. |
| `Details/ASBatchFetchingDelegate.h` | — | moved to KimeLists | KimeData takes `(remainingTime, hint) -> Bool`; the `@MainActor` delegate protocol lives with the views. |
| `Private/ASTwoDimensionalArrayUtils.h/.mm` | `TwoDimensionalArray.swift` | ported | Generic over element type. `ASTwoDimensionalArrayDeepMutableCopy` dropped (value semantics). Out-of-bounds deletes are skipped silently (upstream asserted and continued); unsorted input is a precondition failure. |
| `Details/NSIndexSet+ASHelpers.h/.mm` | `IndexSetHelpers.swift` | ported | `as_intersectionWithIndexes:` → Foundation's `IndexSet.intersection(_:)` (not re-implemented). |
| `ASInternalHelpers.h/.mm` (`NSIndexPath (ASInverseComparison)` only) | `IndexSetHelpers.swift` | ported | `inverseCompare(_:)`. Also adds `IndexPath(section:item:)`, `sectionIndex`, `itemIndex`: Foundation on macOS has no `item`/`section`; the names differ from UIKit's to avoid ambiguity in modules importing both. The rest of `ASInternalHelpers` belongs to other modules. |
| `Details/ASIntegerMap.h/.mm` | `IntegerMapping.swift` (seam only) | moved to KimeCore | KimeCore owns `IntegerMap`. KimeData declares the `IntegerMapping` protocol, makes `IntegerMap` conform in an extension (adding `isIdentity` = `self == .identity`, upstream's `mapping == identityMap` pointer check) and aliases `IndexMap = IntegerMap`. The stand-in `PendingIntegerMap` is deleted. |
| `Details/ASCollectionLayoutState.h/.mm`, `Private/ASCollectionLayoutState+Private.h` | `CollectionLayoutState.swift` | ported | `Sendable` final class; immutable attributes plus a `Mutex`-guarded unmeasured page table. Element→attributes keyed by `ElementID`. "Unmeasured" is decided by an `isMeasured` closure at init (upstream inspected the element's node). `-initWithContext:layout:getElementBlock:` → `package init(context:layout:element:isMeasured:)` (breadth-first walk of a KimeLayout `Layout` tree accumulating absolute positions from the root at the origin; content size is the root's size), used by `GalleryLayout` and available to KimeLists. `+elementToLayoutAttributesTable` dropped. Conforms to `LayoutAttributesProvider`. |
| `Details/ASCollectionLayoutContext.h/.mm`, `Private/ASCollectionLayoutContext+Private.h` | `CollectionLayoutContext.swift` | ported | Value type; `layoutDelegateClass` → `layoutDelegateID: ObjectIdentifier?`; `additionalInfo: (any Hashable & Sendable)?`; element map compared by `version`. The weak `layoutCache` reference → KimeLists (`CollectionLayout` owns the cache). |
| `Private/ASCollectionLayoutDefines.h/.mm` | `CollectionLayoutContext.swift` | ported | `ASSizeRangeForCollectionLayoutThatFitsViewportSize` → `SizeRange.fitting(viewportSize:scrollableDirections:)`, an extension on KimeLayout's `SizeRange` (the stand-in `CollectionLayoutSizeBounds` is gone). |
| `Private/ASCollectionLayoutCache.h/.mm` | `CollectionLayoutCache.swift` | ported | Keyed by `ElementMapVersion`; entries are not evicted automatically when a map goes away (maps are values) — owners call `removeLayouts(forElementsVersion:)` / `removeAllLayouts()`. |
| `Private/ASCollectionLayout.h/.mm` | `CollectionLayoutMeasurement.swift` | ported (pure parts) | Measure-range constants, measure rect, viewport size, and steps 1–3 of `_measureElementsInRect:blockingRect:layout:` (`elementsToMeasure`). The `UICollectionViewLayout` subclass, `ASDataControllerLayoutDelegate`, node measuring (steps 4–5) and frame setting → moved to KimeLists. |
| `Details/ASCollectionLayoutDelegate.h` | — | moved to KimeLists | Protocol with `@MainActor` parts and a static calculation; pure calculations here (`GalleryLayout`). |
| `Details/ASCollectionGalleryLayoutDelegate.h/.mm`, `Private/_ASCollectionGalleryLayoutInfo.h/.mm`, `Private/_ASCollectionGalleryLayoutItem.h/.mm` | `GalleryLayout.swift` | ported (pure parts) | `GalleryLayoutInfo` value type; `GalleryLayout.calculateLayout(context:)` builds the same wrapping `StackLayout` as upstream (concurrent, start-justified/aligned, interitem spacing, line spacing, wrapped in an `InsetLayout` only for a non-zero section inset) over internal `GalleryLayoutItem` placeholders (`_ASGalleryLayoutItem`, typed `.layoutSpec` as upstream), lays it out in `SizeRange.fitting(…)` and converts the layout tree with `CollectionLayoutState(context:layout:element:)`. Frames and content size are the stack engine's, pixel rounding included. The delegate class, `ASCollectionGalleryLayoutPropertiesProviding` and `additionalInfoForLayoutWithElements:` → moved to KimeLists. |
| `Details/ASCollectionFlowLayoutDelegate.h/.mm` | — | moved to KimeLists | Measures cell nodes through `ASStackLayoutSpec`. |

## Tests
| Upstream test | Swift test | Status | Notes |
|---|---|---|---|
| `ArrayDiffingTests.testDiffingCommonIndexes` | `ArrayDiffingTests.diffingCommonIndexes` | ported | |
| `ArrayDiffingTests.testDiffingInsertionsAndDeletions` | `ArrayDiffingTests.diffingInsertionsAndDeletions` | ported | |
| `ArrayDiffingTests.testDiffingInsertsDeletesAndMoves` | `ArrayDiffingTests.diffingInsertsDeletesAndMoves` | ported | Index paths `{from, to}` → `Move(from:to:)`. |
| `ArrayDiffingTests.testArrayDiffingRebuildingWithRandomElements` | `ArrayDiffingTests.arrayDiffingRebuildingWithRandomElements` | adapted | `arc4random` → seeded generator; the three regression sequences kept. |
| `ASBatchFetchingTests.testBatchNullState` | `BatchFetchingTests.batchNullState` | ported | |
| `ASBatchFetchingTests.testBatchAlreadyFetching` | `BatchFetchingTests.batchAlreadyFetching` | ported | |
| `ASBatchFetchingTests.testUnsupportedScrollDirections` | `BatchFetchingTests.unsupportedScrollDirections` | ported | |
| `ASBatchFetchingTests.testVerticalScrollToExactLeading` | `BatchFetchingTests.verticalScrollToExactLeading` | ported | |
| `ASBatchFetchingTests.testVerticalScrollToLessThanLeading` | `BatchFetchingTests.verticalScrollToLessThanLeading` | ported | |
| `ASBatchFetchingTests.testVerticalScrollingPastContentSize` | `BatchFetchingTests.verticalScrollingPastContentSize` | ported | |
| `ASBatchFetchingTests.testHorizontalScrollToExactLeading` | `BatchFetchingTests.horizontalScrollToExactLeading` | ported | Upstream passes vertical scrollable directions here; kept. |
| `ASBatchFetchingTests.testHorizontalScrollToLessThanLeading` | `BatchFetchingTests.horizontalScrollToLessThanLeading` | ported | |
| `ASBatchFetchingTests.testHorizontalScrollingPastContentSize` | `BatchFetchingTests.horizontalScrollingPastContentSize` | ported | |
| `ASBatchFetchingTests.testVerticalScrollingSmallContentSize` | `BatchFetchingTests.verticalScrollingSmallContentSize` | ported | |
| `ASBatchFetchingTests.testHorizontalScrollingSmallContentSize` | `BatchFetchingTests.horizontalScrollingSmallContentSize` | ported | |
| `ASCollectionViewThrashTests.testRecordedThrashCase` | `ChangeSetThrashTests.recordedThrashCase` | adapted | Data-model half: the recorded update is replayed into a `HierarchyChangeSet` and checked against the model instead of a collection node. View half → KimeLists. |
| `ASTableViewThrashTests.testRecordedThrashCase` | `ChangeSetThrashTests.recordedThrashCase` | adapted | Same replay (table and collection submit identical batches). View half → KimeLists. |
| `ASCollectionViewThrashTests.testThrashingWildly` | `ChangeSetThrashTests.thrashingWildly` | adapted | 10 seeded iterations (`kThrashingIterationCount`); deallocation check → KimeLists. |
| `ASTableViewThrashTests.testThrashingWildly` | `ChangeSetThrashTests.thrashingWildly` | adapted | As above. |
| `ASCollectionViewThrashTests.testInitialDataRead` | — | dropped | Reads data into a collection node; moved to KimeLists. |
| `ASTableViewThrashTests.testInitialDataRead` | — | dropped | Reads data into a table view; moved to KimeLists. |
| `ASCollectionViewThrashTests.testThrashingWildlyOnSameCollectionView` | — | dropped | Reuses one collection node; moved to KimeLists. |
| `ASCollectionViewThrashTests.testThrashingWildlyDispatchWildly` | — | dropped | Main-queue dispatch against a collection node; moved to KimeLists. |

Test support: `Tests/KimeDataTests/ThrashModel.swift` ports the data-model half of `ASThrashUtility.h/.m`
(`ASThrashTestItem`, `ASThrashTestSection`, `ASThrashUpdate` generation step for step, `randomIndexesLessThan:…`)
with a seeded generator, a replay into `HierarchyChangeSet`, a model applier, and a reader for the
`ASThrashTestRecordedCase` NSKeyedArchiver fixture (no KVC).

New tests (upstream has none; each cites the upstream function in a `// new:` comment):

| Swift suite | Count | Covers |
|---|---|---|
| `ArrayDiffingTests` | 3 | comparator variant, identical/empty arrays, slice offsets |
| `BatchFetchingTests` | 6 | invisible view, null states, cancelled/completed context, delegate remaining time and velocity rules |
| `BatchContextTests` | 12 | state machine, `performBatchFetch` outcomes incl. throw and task cancellation, `waitUntilNotFetching`, concurrency |
| `ChangeSetThrashTests` | 4 | fixture decoding, generator constraints, 300 chained seeded updates, 100 seeds × 30 chained updates (property tests: deletes-then-inserts rebuild the new model; mappings round-trip; every kind of change is exercised) |
| `HierarchyChangeSetTests` | 63 | change types, section/item change sorting/coalescing/finalizing, empty/complete/precondition rules, `reloadData`, completion handlers, every validation error and its message, sorted orders, moves, reload decomposition, every mapping query |
| `ElementMapTests` | 16 | every query, identity lookups, conversion between maps, versions, precondition, concurrent reads |
| `MutableElementMapTests` | 10 | every mutation, supplementary migration, snapshot precondition |
| `PageTableTests` | 9 | coordinates, page lookup/rect, pages intersecting (incl. clipping quirk), storage, attribute bucketing |
| `RangeTuningTests` | 16 | defaults table, setters, buffers, rect expansion in every direction, scroll direction helpers and transforms |
| `LayoutControllerTests` | 12 | display/preload selection for collection (down/up/visible-only/custom/horizontal/supplementary/decoration/out-of-rect/transformed) and table |
| `TwoDimensionalArrayTests` | 7 | delete, index paths, elements, lookup, preconditions |
| `IndexSetHelpersTests` | 7 | every helper, inverse compare, index path accessors |
| `CollectionLayoutContextTests` | 4 | equality/hash rules, element-map identity, viewport size range |
| `CollectionLayoutStateTests` | 10 | lookups, rect queries via pages, unmeasured bookkeeping, atomic take |
| `CollectionLayoutCacheTests` | 5 | store/replace/remove/evict by version, concurrency |
| `CollectionLayoutMeasurementTests` | 7 | constants, measure rect, viewport size, blocking/non-blocking split and clipping |
| `GalleryLayoutTests` | 7 | vertical/horizontal lines, insets, oversized items, empty layouts, precondition |

## Test changes
No assertion was changed, weakened or removed: every spec expectation matched upstream's behaviour.

- `ChangeSetThrashTests` (strengthened only): `verify` takes a `context` ("seed N, step M") that prefixes
  every failure message, and a validation failure records the seed and the update before rethrowing;
  `thrashingChainedUpdates` now also checks that the run exercised section and item inserts, deletes and
  reloads; new `thrashingManySeeds` runs 100 seeds × 30 chained updates with the same checks. Checked by
  mutation: building the section mapping from the post-reload deleted sections makes the recorded case
  and several seeds fail, with the seed in the message.

Consolidation pass (KimeLayout seam):

- `CollectionLayoutContextTests.sizeBoundsFittingViewport` → `sizeRangeFittingViewport`: the stand-in
  `CollectionLayoutSizeBounds` became KimeLayout's `SizeRange` (renamed type in every assertion, file
  imports `KimeLayout`). Same five assertions with the same expected min/max values.
- `GalleryLayoutTests`, `CollectionLayoutStateTests`, `CollectionLayoutMeasurementTests`: unchanged. Every
  hand-computed gallery expectation matched what the stack engine produces (all values are whole points,
  so the engine's pixel ceiling has no effect on them).

## Impl-pass behaviour notes
- `HierarchyChangeSet`: mappings are computed eagerly in `markCompleted`, from the *original* section
  deletes/inserts (upstream's lazy cache was always first filled before reloaded sections joined
  `_deletedSections`/`_insertedSections`) and the original item changes. A reload of a section that is
  also deleted is reported as `.reloadAndDeleteSameSection` before any validation error; processing
  continues as in upstream's non-asserting build (the reloaded section gets no insert half). A reloaded
  item whose new index path is `nil` gets no insert half (`ASArrayByFlatMapping`). Duplicate index paths
  are kept in the final changes, as upstream. `sortAndCoalesce` checks that every change has the type of
  the first (upstream checked only the first, plus `ensureItemChanges:ofSameType:` for items).
- `differenceDetectingMoves`: upstream's `unordered_multimap::find` becomes "the earliest remaining old
  occurrence"; an occurrence is consumed only when it becomes a move (as upstream, where `find` hitting
  an entry at the same index leaves it in place).
- `PageCoordinate(containing:pageSize:)` clamps page indexes to 0…65,534 (upstream truncated a float to
  `uint16_t`, undefined out of range); `PageCoordinate.pages(intersecting:…)` returns `[]` for an empty
  page size (upstream divided by zero). Both only change inputs that were undefined upstream.
- `CollectionLayoutMeasurement.elementsToMeasure`: an attribute spanning several pages is returned once,
  in the blocking bucket if any of its pages put it there (upstream's ordered sets deduplicated within a
  bucket only, so it could be measured twice). Pages are visited in x-then-y order.
- `BatchContext.waitUntilNotFetching()`: waiters are resumed by any transition to `.completed` or
  `.cancelled`, and by cancellation of the waiting task (checked under the lock, so a cancellation that
  races registration is not lost).

## Open issues
- **KimeLists must take:** `ASCollectionElement`'s node/size/trait parts (as the element payload), the
  `SectionContext.collectionView` back-reference, `ASBatchFetchingDelegate` and the scroll-view batch fetch entry
  point, `ASCollectionLayoutDelegate` + gallery/flow delegate classes, `ASCollectionLayout` (the
  `UICollectionViewLayout` subclass, node measuring), wiring `CollectionLayoutController`/`TableLayoutController`
  to real views, the view halves of the thrash tests. Building a `CollectionLayoutState` from a `Layout` tree is
  `CollectionLayoutState(context:layout:element:isMeasured:)` (`package`); upstream had it in a public header
  for custom layout delegates, so KimeLists may ask for it to become `public` when it ports
  `ASCollectionLayoutDelegate`.
- Resolved (consolidation pass), **KimeLayout:** the stand-in `CollectionLayoutSizeBounds` is replaced by
  KimeLayout's `SizeRange` (no typealias kept), and `GalleryLayout` runs a real wrapping `StackLayout`
  as upstream. `ElementMap.smallDescription` now uses KimeCore's `ObjectDescription.makeWithoutObject`
  (same output).
- **Left deliberately:** `ContentInsets` (used by `GalleryLayoutInfo.sectionInset`) duplicates KimeLayout's
  `EdgeInsets`. No ledger listed it, and replacing it would change `GalleryLayoutInfo`'s public API beyond
  the size-range stand-in, so `GalleryLayout` converts it to `EdgeInsets` at the call site. A later pass
  (or KimeLists, when it writes the gallery delegate's `sectionInset`) can decide whether to switch.
- **IndexSet short descriptions:** KimeCore's `ObjectDescription.valueString` does not special-case
  `IndexSet`; KimeData's `IndexSet.smallDescription` remains the place for upstream's
  `as_smallDescription` (change-set descriptions are not ported).
- **Range controller low-memory rule:** the range controller (KimeLists) must use an empty display set in
  `.lowMemory` mode instead of asking the layout controller (documented on `RangeTuningTable.default`).
- **Layout cache eviction:** maps are values, so the cache cannot drop entries when a map is released; the owner
  must evict (see `CollectionLayoutCache`).
- **Deployment target iOS 26 / macOS 26:** nothing in scope had OS-version branches.
