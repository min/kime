# KimeLists porting ledger

KimeLists ports Texture's list machinery: cell nodes, the data controller (node allocation and
measurement off the main thread), the range controller (interface states from visibility and tuning
ranges), the collection node/view and its layouts, the pager, and the table node/view. The
geometry and bookkeeping it builds on (element maps, change sets, range tuning, layout controllers,
batch context, collection layout state, gallery geometry) are KimeData's. IGListKit glue is dropped.

The deployment target is iOS 26 (no availability checks). Every module group is implemented; no
`unimplemented()` body is left.

## Group split

No source file or test suite spans two groups. Shared test support (`Tests/KimeListsTests/Support/`)
contains no suites and belongs to no group (see "Test support").

| Group | Sources | Test suites (`KIME_ONLY`) |
|---|---|---|
| D — data & ranges | `Sources/KimeLists/Data/`: CellNode.swift, CellElement.swift, RangeManagingNode.swift, InvalidBatchUpdateError.swift, DataController.swift, RangeController.swift, ListBatchFetching.swift, ListScrollDelegate.swift, ScrollDirectionTracker.swift, DelegateForwarders.swift | `KIME_ONLY=CellVisibilityScrollEventTests,RangeControllerTests,DataControllerTests,InvalidBatchUpdateTests,DelegateForwarderTests,CellNodeTests,ListAsyncAPITests,ListConcurrencyStressTests,ScrollDirectionTrackerTests` (files in `Tests/KimeListsTests/Data/`) |
| C — collection | `Sources/KimeLists/Collection/`: CollectionNode.swift, CollectionView.swift, CollectionViewProtocols.swift, CollectionViewCell.swift, CollectionViewLayoutInspector.swift, CollectionLayout.swift, CollectionRangeLayoutSource.swift, PagerNode.swift | `KIME_ONLY=CollectionViewTests,CollectionModernDataSourceTests,UICollectionViewTests,CollectionViewFlowLayoutInspectorTests,PagerNodeTests,CollectionViewThrashTests,CollectionLayoutTests` (files in `Tests/KimeListsTests/Collection/`) |
| T — table | `Sources/KimeLists/Table/`: TableNode.swift, TableView.swift, TableViewProtocols.swift, TableViewCell.swift | `KIME_ONLY=TableViewTests,TableViewThrashTests` (files in `Tests/KimeListsTests/Table/`) |

Cross-group dependencies are by declaration only: group D declares the protocols the views
implement (`DataControllerSource`, `RangeControllerDataSource`/`Delegate`, `RangeLayoutSource`,
`CellNodeInteractionDelegate`, `BatchFetchingScrollView`, the forwarders' interceptor protocols);
C and T implement them. `PagerNodeForwarder` (D) conforms to C's `CollectionDataSource`/`Delegate`.
`CollectionSectionContext` (D) names C's `CollectionView`. `CellVisibilityScrollEventTests` and
`InvalidBatchUpdateTests` (D) host collection and table nodes because they test D's plumbing
through them; they are D suites.

## Design

### Isolation

- `CellNode`, `CollectionNode`, `PagerNode`, `TableNode` follow KimeDisplay's subclassing
  contract: `@MainActor open class` (inherited), `nonisolated` initialisers and off-main API.
  Off-main-readable cell state (selection, highlight, node model, table-cell passthrough values,
  the element back-reference, the interaction delegate) lives in one `nonisolated package let
  cellState: Mutex<CellState>`. UIKit objects (`layoutAttributes`, `selectedBackgroundView`,
  `backgroundView`, the hosted view controller, `scrollView`) are main-actor stored properties —
  a behaviour change: upstream allowed setting them from any thread under the node lock.
- `CollectionNode`/`TableNode` keep pre-load configuration in main-actor stored properties (upstream
  `_ASCollectionPendingState` / `_ASTablePendingState`) applied in `didLoad()`. Their
  `indexPath(for:)` is `nonisolated` (cells call it from any thread through `RangeManagingNode`); it
  reads the data controller's maps through `dataControllerBox: Mutex<WeakReference<DataController>>`.
- `CollectionNode`'s UIKit-layout initialisers are main actor (UIKit layouts are main-actor objects).
  `init()`, `init(layoutDelegate:layoutFacilitator:)` and the designated
  `init(frame:layoutFactory:layoutFacilitator:layoutDelegate:)` are `nonisolated`: the layout is
  created on main at load from a `@MainActor @Sendable` factory. `TableNode.init(style:)` is
  `nonisolated`. `PagerNode.init()` is `nonisolated` (layout factory).
- `CellElementPayload` (the node half of upstream `ASCollectionElement`; KimeData's
  `CollectionElement<Payload>` is the identity half) is a `Sendable` final class whose mutable state
  is one `Mutex`. The node is allocated at most once from the node block by the first reader.
  Cells hold a weak `CellElementReference` back (upstream's weak `collectionElement`), so there is no
  retain cycle and `collectionElement` is rebuilt on demand.
- `DataController` is `@MainActor package final class`: every data-source call happens on main. The
  pending/visible maps are a `Mutex`, the transaction count an `Atomic`, the editing queue a serial
  `DispatchQueue` (a work queue, not a lock), completions run on KimeCore's `MainSerialQueue`.
- `RangeController`, the forwarders, `BatchFetchCoordinator`, `ScrollDirectionTracker`,
  `CellInteractionPlumbing`, the views and cells are main actor.
- `CollectionLayoutDelegate` is `AnyObject, Sendable` with a `nonisolated static
  calculateLayout(context:)` (upstream's class method) run on the editing queue, and a main-actor
  `additionalInfoForLayout(with:)`. `CollectionGalleryLayoutDelegate` keeps its weak provider in a
  `Mutex`.
- No unsafe annotations in the module (see `unsafe/KimeLists.proposed.txt`: none proposed).

### Data source and delegate protocols (respondsToSelector mapping)

All protocols are `@MainActor`. Each upstream `@optional` method is a requirement with a default.
Where upstream branched on whether a method existed (`_asyncDataSourceFlags`,
`_asyncDelegateFlags`, `ASDataControllerSource` flags, `ASPagerNodeProxy`), the requirement returns
an optional and the default returns `nil` = "not implemented". Opt-in behaviours that upstream
detected by selector become refinement protocols checked with a dynamic cast.

| Upstream (selector or flag) | Kime | Default / meaning |
|---|---|---|
| `numberOfSectionsInCollectionNode:` / `…TableNode:` | `numberOfSections(in:)` | 1 |
| `collectionNode:numberOfItemsInSection:` / `tableNode:numberOfRowsInSection:` | same | 0 |
| `…nodeModelForItemAtIndexPath:` (flag `nodeModelForItem`) | `-> (any Sendable)?` | nil = no model |
| `…nodeBlockForItemAtIndexPath:` (flag `nodeBlockForItem`) | `-> CellNodeBlock?` | nil = use `nodeForItemAt` |
| `…nodeForItemAtIndexPath:` (flag `nodeForItem`) | `-> CellNode?` (main) | nil; both nil → non-fatal assertion, empty cell |
| `…nodeBlockForSupplementaryElementOfKind:` / `…nodeForSupplementaryElementOfKind:` | optional-returning pair | nil |
| `…contextForSection:` (flag) | `-> (any SectionContext)?` | nil |
| `…supplementaryElementKindsInSection:` (flag) | `-> [String]?` | nil = use registered kinds |
| `…canMoveItemWithNode:` / `tableView:canMoveRowAtIndexPath:` | `canMoveItemWith` / `canMoveRowAt` | false |
| `…moveItemAtIndexPath:toIndexPath:` | same | empty |
| `modelIdentifierForElementAtIndexPath:inNode:` / `indexPathForElementWithModelIdentifier:inNode:` | same | nil |
| `collectionView:cellForItemAtIndexPath:` (Interop) | `CollectionDataSourceInterop` (required) | — |
| `…viewForSupplementaryElementOfKind:` (Interop) | `-> UICollectionReusableView?` | nil |
| `+dequeuesCellsForNodeBackedItems` | `static var` | false |
| `…constrainedSizeForItemAtIndexPath:` / `…ForRowAtIndexPath:` (flag) | `-> SizeRange?` | nil = layout inspector / table width |
| `willDisplay…WithNode:` / `didEndDisplaying…WithNode:` (items, supplementary, rows) | same | empty |
| `shouldHighlight…` / `shouldSelect…` / `shouldDeselect…` | same | true |
| `didHighlight` / `didUnhighlight` / `didSelect` / `didDeselect` | same | empty |
| `tableNode:willSelectRowAtIndexPath:` / `willDeselect…` | same | returns `indexPath` |
| `shouldShowMenuFor…` / `canPerformAction:…` | same | false |
| `performAction:…` | same | empty |
| `willBeginBatchFetchWithContext:` + `shouldBatchFetchFor…` (flags) | `CollectionBatchFetching` / `TableBatchFetching` refinement: `fetchBatchWith context: BatchContext) async throws -> Bool`; `shouldBatchFetch(for:)` | not conforming = no batch fetching; `shouldBatchFetch` true |
| Interop `willDisplayCell:` / `didEndDisplayingCell:` / supplementary view variants | `CollectionDelegateInterop` | empty |
| `ASCollectionDelegateFlowLayout` `sizeRangeForHeader/FooterInSection:` | `CollectionDelegateFlowLayout`, `-> SizeRange?` | nil = UIKit delegate's or layout's reference size |
| `UICollectionViewDelegateFlowLayout` insets/spacing/reference sizes (forwarded by the proxy) | read from the delegate when it also conforms to `UICollectionViewDelegateFlowLayout` | flow layout's values |
| `UIScrollViewDelegate` intercepted five (`didScroll`, `willBeginDragging`, `willEndDragging`, `didEndDragging`, `didEndDecelerating`) | `ListScrollDelegate` (inherited by `CollectionDelegate` / `TableDelegate`), `inout targetContentOffset` | empty |
| other `UIScrollViewDelegate` / `UITableViewDelegate` / `UICollectionViewDelegate` methods | forwarded when the delegate also conforms to the UIKit protocol (fixed list in `DelegateForwarders.swift`) | UIKit default |
| `ASPagerDataSource` `pagerNode:nodeBlockAtIndex:` / `nodeAtIndex:` | optional-returning pair | nil |
| `ASDataControllerSource` `dataController:presentedSizeForElement:matchesSize:`, `shouldSynchronouslyProcessChangeSet:` | required package requirements | — |
| `ASDataControllerSource` `dataController:shouldEagerlyLayoutNode:` / `dataControllerShouldSerializeNodeCreation:` | `dataControllerShouldEagerlyLayoutNodes` / `dataControllerShouldSerializeNodeCreation` read once on main per transaction | upstream asked per node off main; it never depended on the node |
| `ASDataControllerSource` supplementary kinds/count/block/size, `contextForSection:` | package requirements with defaults | none / 0 / nil / zero / nil |
| Deprecated `collectionView:`/`tableView:`-flavoured data source/delegate methods, `…LockDataSource:` | dropped | — |
| `ASCollectionViewLayoutInspecting` optional methods | defaults in extension | zero / 0 |

### Async API

- `try await node.performBatchUpdates(animated:_:) -> Bool` returns when UIKit finished applying and
  animating the batch (upstream `completion(finished)`). It throws `InvalidBatchUpdateError` (after
  `reloadData` resynchronises the view) or `CancellationError` when the awaiting task is cancelled;
  a cancelled caller stops waiting but the batch still applies (a submitted change set cannot be
  withdrawn).
- `await reloadData()`, `try await onDidFinishProcessingUpdates()` (cancellable wait); the completion
  forms and the blocking `waitUntilAllUpdatesAreProcessed()` stay.
- Batch fetching: `BatchFetchCoordinator` runs the delegate's async `fetchBatchWith` in one stored
  main-actor `Task` inside KimeData's `BatchContext.performBatchFetch`, so returning completes the
  batch (`true`/`false`) and throwing or cancellation cancels it. The task is cancelled when the
  delegate is replaced, the list deallocates, or `cancelBatchFetching()` is called. Upstream's
  completion-style `willBeginBatchFetchWithContext:` is replaced by the async method.
- `CellNodeAllocation.maxConstrainedSize` (`@TaskLocal`) replaces upstream's
  `ASThreadDictMaxConstraintSizeKey` thread-dictionary entry. The data controller sets it with
  `withValue` around each node block on the worker thread (`ParallelDispatch` workers do not inherit
  task-locals, so it is bound per block).

### Invalid batch updates (throw/trap rule)

- `DataController.update(with:)` throws `InvalidBatchUpdateError` when
  `HierarchyChangeSet.markCompleted(newItemCounts:)` fails; nothing is applied. The error wraps
  KimeData's `HierarchyChangeSetError` (package) and carries the data source's type name; `message` is
  upstream's exception reason (`"<DataSourceType>: <validation message>"`).
- The `async` batch API rethrows it (after `reloadData`).
- The completion-handler batch API and the single edit calls (`insertItems` etc., which are implicit
  one-edit batches) trap with the message — upstream raised `ASCollectionInvalidUpdateException` —
  unless the node's `invalidUpdateHandler` is set (replaces upstream's global
  `suppressesInvalidCollectionUpdateExceptions`): then the handler gets the error, the node reloads
  its data and the completion receives `false`.
- Misuse that upstream asserted (edits outside a batch while `beginUpdates` is open, tuning for
  `.unspecified`) goes through KimeCore's `NonFatalAssertion`.

### Forwarding objects (replacing ASDelegateProxy)

Upstream installed NSProxy-like `ASTableViewProxy` / `ASCollectionViewProxy` / `ASPagerNodeProxy`
objects that sent intercepted selectors to the list view (`forwardingTargetForSelector:`) and
everything else to the user's delegate. Kime has explicit forwarding objects in
`DelegateForwarders.swift`: `TableViewForwarder`, `CollectionViewForwarder` (both subclass
`ScrollViewDelegateForwarder`, an `NSObject` adopting the UIKit protocols) and `PagerNodeForwarder`
(a plain `CollectionDataSource & CollectionDelegate`). Every intercepted selector of upstream's
`interceptsSelector:` lists is a method calling the interceptor through a package protocol
(`TableViewInterceptor`, `CollectionViewInterceptor`, `PagerNodeInterceptor`) that restates the UIKit
signature. An explicit list of further UIKit callbacks is forwarded to the user's object when it
conforms to the UIKit protocol: every non-intercepted, non-deprecated method of
`UIScrollViewDelegate`, `UITableViewDelegate`/`UITableViewDataSource`/`UITableViewDataSourcePrefetching`
and `UICollectionViewDelegate`/`UICollectionViewDataSource`/`UICollectionViewDataSourcePrefetching`
in the iOS 26 SDK (55 table selectors with the scroll ones, 35 collection; the list and its
exclusions are in the header of `DelegateForwarders.swift`). Not forwarded: SDK-deprecated methods
(the deprecated menu callbacks upstream intercepted stay intercepted) and drag and drop, which UIKit
reads from separate delegate properties. Data-source and prefetching callbacks go to
`dataSourceTarget` when it implements them, otherwise to `target`. `responds(to:)` reports a
forwarded selector only when that object implements it, so UIKit's handling of unimplemented optional methods (header heights, editing,
zooming) is unchanged. No `forwardingTarget`, no NSProxy, no private API. `UIDataSourceModelAssociation`
is answered by the forwarders from the data source.

### Visibility events

Upstream detected an override of `-cellNodeVisibilityEvent:inScrollView:withCellFrame:` in
`+initialize` (`requestsVisibilityNotifications`). Kime: a cell opts in by conforming to
`CellNodeVisibilityObserving`; `requestsVisibilityEvents` is a dynamic cast. Events are
`CellNodeVisibilityEvent` (`.visible`, `.visibleRectChanged`, `.invisible`, `.willBeginDragging`,
`.didEndDragging`, `.didStopScrolling`), fanned out by `CellInteractionPlumbing` (shared by both views).

### Range controller

Unchanged algorithm (see the header of `RangeController.swift`): the first update uses `.minimum`;
after that the mode changes automatically only once `contentHasBeenScrolled` is set (the views set it
in `scrollViewWillBeginDragging`, with `updateCurrentRange(with: .full)`, as upstream) and only while
the owner is visible (`.full`); forced modes last at least one update; with nothing visible only the
visible set is resolved (`.visibleOnly` display range); `.lowMemory` empties
the display range (KimeData's open "low-memory rule") — memory warnings and app backgrounding apply
`RangeController.rangeModeForMemoryWarnings` (default `.lowMemory`) to every live controller and
foregrounding restores. States are pushed with KimeDisplay's package
`recursivelySetInterfaceState` only when they differ from `pendingInterfaceState`. Geometry comes from
a `RangeLayoutSource` (C: `CollectionRangeLayoutSource` over KimeData's `CollectionLayoutController`
and the view's layout; T: `TableRangeLayoutSource` over `TableLayoutController`), so tests use fakes.
`RangeModeUpdating` (public) replaces `ASRangeControllerUpdateRangeProtocol` for KimeControllers.
The range debug overlay (upstream `ASRangeController (DebugInternal)` + `+layoutDebugOverlayIfNeeded`)
is reached through `RangeController.debugObserver` (main actor, `any RangeControllerDebugObserving`),
installed by KimeControllers: `rangeControllerDidStart(_:)` from `init`,
`rangeController(_:didUpdateWithScrollableDirections:scrollDirection:rangeMode:displayTuningParameters:preloadTuningParameters:interfaceState:)`
after each range update that got past the visible-set check, and `rangeControllerNeedsDebugLayout()`
from `RangeController.layoutDebugOverlayIfNeeded()`, which the collection and table nodes call from
their `layout()`. Scrollable directions come from the data source when it is a
`BatchFetchingScrollView`, else up/down (upstream's default).

### Collection layout

`CollectionLayout` (a `UICollectionViewLayout`) is the data controller's `DataControllerLayoutDelegate`:
the context is built on main (`layoutContext(with:)`, including the delegate's `additionalInfo`), the
layout calculated off main on the editing queue (`layoutCalculation`), cached per context in KimeData's
`CollectionLayoutCache`, and recalculated synchronously in `prepare()` only when the viewport changed.
Elements are measured lazily (visible rect plus one viewport blocking on main, the rest off main).
KimeData's `CollectionLayoutState(context:layout:element:isMeasured:)` and
`takeUnmeasuredLayoutAttributes` are package, which is enough inside the package.

### Behaviour changes and UIKit primitives (iOS 26)

- Views are created only by nodes; the standalone `ASCollectionView`/`ASTableView` initialisers
  and the deprecated view-level mirror of the node API are not ported. Upstream tests that used them
  are adapted to the node API.
- `traitCollectionDidChange(_:)` (deprecated since iOS 17) → `registerForTraitChanges` in the views'
  init; same effect (push traits to the node). Group C: upstream `ASCollectionView` had no such
  override, so `CollectionView` has none; `CollectionNode.asyncTraitCollectionDidChange` pushes the
  new traits to the elements (`DataController.environmentDidChange`).
- `UICollectionView.isPrefetchingEnabled = false`, as upstream: the range controller is the prefetcher.
- `TableNode.style` is `tableStyle` (`style` is DisplayNode's layout-element style).
- `PagerNode.indexOfPage(with:)` returns `nil` instead of `NSNotFound`; `PagerNode` exposes
  `pagerDataSource` / `pagerDelegate` (upstream overrode `dataSource`/`delegate` with narrower types).
- `CellLayoutMode` drops upstream's deprecated flags (`ForceIfNeeded`, `AlwaysPassthroughDelegate`,
  `AlwaysLazy`).
- `CellNode` UIKit-object properties are main actor (see Isolation).
- Isolated conformances (`@MainActor LayoutAttributesProvider` / `RowIndexPathProvider`) adapt
  UIKit layouts and table views to KimeData's providers.
- Private API: none used upstream in these files beyond `ASThreadDictMaxConstraintSizeKey` (replaced
  by the task-local) and the ObjC runtime forwarding (replaced by forwarders).

### Test seams

`CollectionView.superUpdateCallLog` / `TableView.superUpdateCallLog` (upstream
`test_enableSuperUpdateCallLogging`, and the `-[UITableView reloadData]` swizzle in ASTableViewTests),
`DataController.relayoutAllNodesCount` (upstream's `ASTestDataController` subclass),
`TableView.willDeallocate` (upstream `ASTestTableView.willDeallocBlock`), `RangeController.rangeUpdateCount`.

### Test support

`Tests/KimeListsTests/Support/` (shared, no suites): `ThrashModel.swift` is a copy of
`Tests/KimeDataTests/ThrashModel.swift` plus `ip(_:_:)` and `SeededGenerator` (test targets cannot
import each other); `ListTestHelpers.swift` has `TestTextCellNode` (stand-in for `ASTextCellNode`,
deterministic size without text layout), `FixedSizeCellNode` and `hostInWindow`. These UI helpers
live in the test target, not KimeUITestSupport (not in this pass's ownership).

## Sources

| Upstream file | Swift file(s) | Status | Notes |
|---|---|---|---|
| ASCellNode.h / .mm (ASCellNode) | Data/CellNode.swift | adapted | Group D. Visibility opt-in by protocol; UIKit properties main actor; `viewControllerBlock` hosts the view in a plain `DisplayNode` (upstream's `ASDKViewController` branch dropped: KimeControllers depends on KimeLists, not the reverse) |
| ASCellNode.h / .mm (ASTextCellNode) | Data/TextCellNode.swift | ported | `TextCellNode`; attributes kept on a one-character `AttributedText` carrier (not Sendable as a dictionary); the text node is updated after the cell's lock is released. Tested by `TextCellNodeTests` (7 new tests); the list suites keep using `TestTextCellNode` |
| ASCellNode.mm (ASWrapperCellNode) | Data/CellNode.swift `WrapperCellNode` | adapted | package; interop cells |
| Private/ASCellNode+Internal.h | Data/CellNode.swift | ported | `CellNodeInteractionDelegate`, `setSelectedFromUIKit`, `collectionElement` |
| Details/ASCollectionElement.h / .mm | Data/CellElement.swift | ported | `CellElementPayload` + typealiases over KimeData's `CollectionElement` |
| ASLayout.h `ASThreadDictMaxConstraintSizeKey` | Data/CellElement.swift `CellNodeAllocation` | adapted | task-local |
| ASRangeManagingNode.h | Data/RangeManagingNode.swift | ported | |
| Details/ASRangeControllerUpdateRangeProtocol+Beta.h | Data/RangeManagingNode.swift `RangeModeUpdating` | ported | |
| Details/ASSectionContext.h (collectionView back-ref) | Data/RangeManagingNode.swift `CollectionSectionContext` | ported | `sectionName` half is KimeData's `SectionContext` |
| Details/ASDataController.h / .mm | Data/DataController.swift, Data/InvalidBatchUpdateError.swift | adapted | package; always on the non-experimental pipeline (waits for the previous editing step); a change set whose list went away is completed with `false` instead of never |
| Details/ASRangeController.h / .mm | Data/RangeController.swift | ported | package; `RangeLayoutSource`; debug-overlay hooks through `RangeControllerDebugObserving` |
| Details/ASBatchFetchingDelegate.h | Data/ListBatchFetching.swift | adapted | |
| Private/ASBatchFetching.h/.mm (`ASDisplayShouldFetchBatchForScrollView`) | Data/ListBatchFetching.swift | ported | geometry half is KimeData's `BatchFetching` |
| Details/ASDelegateProxy.h / .mm | Data/DelegateForwarders.swift | adapted | explicit forwarders; documented list of every non-deprecated UIKit callback |
| ASCollectionView.mm / ASTableView.mm (scroll direction, selection plumbing) | Data/ScrollDirectionTracker.swift, Data/ListScrollDelegate.swift | adapted | shared by both views |
| ASCollectionNode.h / .mm, ASCollectionNode+Beta.h | Collection/CollectionNode.swift | adapted | pending state in stored properties; async + completion batch API; edits before load ignored, as upstream |
| ASCollectionView.h / .mm, Details/ASCollectionInternal.h, Private/ASCollectionView+Undeprecated.h | Collection/CollectionView.swift | adapted | deprecated view API not ported; `CollectionViewLayer` reports bounds changes; gesture-delegate forwarding dropped |
| ASCollectionViewProtocols.h | Collection/CollectionViewProtocols.swift | adapted | `CellLayoutMode` |
| Details/_ASCollectionViewCell.h / .mm, Details/_ASCollectionReusableView.h / .mm | Collection/CollectionViewCell.swift | ported | package |
| Details/ASCollectionViewLayoutInspector.h / .mm, Private/ASCollectionViewFlowLayoutInspector.h / .mm, ASCollectionViewLayoutFacilitatorProtocol.h, Details/UICollectionViewLayout+ASConvenience.h / .mm | Collection/CollectionViewLayoutInspector.swift | ported | delegate read at call time (no `respondsToSelector:` cache); internal `CollectionLayoutInspector` for `CollectionLayout` |
| Private/ASCollectionLayout.h / .mm, Details/ASCollectionLayoutDelegate.h, Details/ASCollectionGalleryLayoutDelegate.h / .mm, Details/ASCollectionFlowLayoutDelegate.h / .mm | Collection/CollectionLayout.swift | ported | |
| Details/ASCollectionViewLayoutController.h / .mm (UIKit wiring) | Collection/CollectionRangeLayoutSource.swift | adapted | geometry in KimeData; `CollectionLayout`'s state read directly |
| — | Collection/CollectionSupport.swift | new | main-actor box for change-set completions, one-shot async waiter, inverted transform |
| ASPagerNode.h / .mm, ASPagerNode+Beta.h, ASPagerFlowLayout.h / .mm | Collection/PagerNode.swift | adapted | one forwarder as data source and delegate; `contentInsetAdjustmentBehavior = .never` replaces the view-controller inset switch |
| ASTableNode.h / .mm, ASTableNode+Beta.h | Table/TableNode.swift | adapted | Group T. Edits and batches before load are no-ops (`performBatch` runs `updates`), as upstream; `reloadData` loads the view (upstream only called the completion before load). Completion form and single edits: invalid update → `invalidUpdateHandler`, reload, `completion(false)`, all synchronous; no handler → trap. Async form: reload, rethrow. Adds `layout()` override (debug overlay), package `pendingRangeMode` / `pendingAnimatesContentOffset` |
| ASTableView.h / .mm, ASTableViewInternal.h, Private/ASTableView+Undeprecated.h | Table/TableView.swift | adapted | upstream's nested change set (`_changeSet` / `_batchUpdateCount`) kept privately; `reloadData()` override routes through the data controller, `super.reloadData()` is the logged UIKit reload. `dataController` is `package private(set) lazy var` (was `let`: it needs `self` as source). First reload reads the width (the node creates the view at `.zero`). Change sets apply in upstream's order, then `rangeController.setNeedsUpdate()` + `updateIfNeeded()` before the completion (upstream's `ASExperimentalRangeUpdateOnChangesetUpdate`, needed by the preload test). Trait changes: not registered — upstream `ASTableView` had no override; traits reach the node from the node hierarchy / `NodeViewController` |
| ASTableViewProtocols.h | Table/TableViewProtocols.swift | ported | unchanged in the impl pass |
| ASTableView.mm `_ASTableViewCell`, Details/ASTableLayoutController.h / .mm (UIKit wiring) | Table/TableViewCell.swift | ported | `TableRangeLayoutSource`; explicit tint read from `storage._tintColor` (KimeDisplay fix commit) |
| Details/ASElementMap, Private/ASMutableElementMap, ASCollectionLayoutContext/State/Cache/Defines, ASPageTable, _ASCollectionGalleryLayoutInfo/Item | — | moved to KimeData | |
| ASCollections.h / .mm | — | dropped | unretained-array helper; Swift arrays |
| IGListAdapter+AsyncDisplayKit.h / .mm, Private/ASIGListAdapterBasedDataSource.h / .mm, AsyncDisplayKit+IGListKitMethods.h / .mm, Layout/ASLayout+IGListDiffKit.h / .mm | — | dropped | IGListKit glue |
| ASSectionController.h | — | dropped | IGListKit glue: used only by `ASIGListAdapterBasedDataSource` and `AsyncDisplayKit+IGListKitMethods` |
| ASSupplementaryNodeSource.h | — | dropped | IGListKit glue: used only by `ASIGListAdapterBasedDataSource` and `AsyncDisplayKit+IGListKitMethods` |
| ASBlockTypes.h | Data/CellNode.swift (`CellNodeBlock`) | ported | `ASCellNodeBlock` → `CellNodeBlock`; the `isCancelled` block types became closures in KimeDisplay and KimeText |

## Tests

Counts: 107 upstream test methods — 24 ported, 82 adapted, 1 dropped. Upstream
`DISABLED_`/`disabled_` tests are translated and marked `.disabled`, as is
`UICollectionViewTests.thatSupplementariesWithItemIndexesMustBeWithinNormalSections` (upstream body
commented out). 119 new tests (3 added by the group D impl pass). Upstream's `_testThatIssuingAnUpdateBeforeInitialReloadIsUnacceptable`
(ASUICollectionViewTests) is a helper never run by XCTest and is not translated (dropped row below). KimeData's four
dropped view tests are `CollectionViewThrashTests.initialDataRead`, `.thrashingWildlyOnSameCollectionView`,
`.thrashingWildlyDispatchWildly` and `TableViewThrashTests.initialDataRead`.

| Upstream test | Swift test | Status | Notes |
|---|---|---|---|
| ASCellVisibilityScrollEventTests.testTableNodeEvents | CellVisibilityScrollEventTests.tableNodeEvents | adapted | opt-in by conformance to `CellNodeVisibilityObserving`; `TestTextCellNode` + `hostInWindow`; private categories → package view methods |
| ASCellVisibilityScrollEventTests.testCollectionNodeEvents | CellVisibilityScrollEventTests.collectionNodeEvents | adapted | as above |
| ASCollectionViewTests.testDataSourceImplementsNecessaryMethods | CollectionViewTests.dataSourceImplementsNecessaryMethods | adapted | type system rejects non-conforming objects; checks an all-defaults data source can be set |
| ASCollectionViewTests.testThatItSetsALayoutInspectorForFlowLayouts | CollectionViewTests.thatItSetsALayoutInspectorForFlowLayouts | adapted | through the node |
| ASCollectionViewTests.testThatADefaultLayoutInspectorIsProvidedForCustomLayouts | CollectionViewTests.thatADefaultLayoutInspectorIsProvidedForCustomLayouts | adapted | through the node |
| ASCollectionViewTests.testThatRegisteringASupplementaryNodeStoresItForIntrospection | CollectionViewTests.thatRegisteringASupplementaryNodeStoresItForIntrospection | adapted | package `DataControllerSource` method with the real data controller |
| ASCollectionViewTests.testReloadIfNeeded | CollectionViewTests.reloadIfNeeded | ported | |
| ASCollectionViewTests.testSelection | CollectionViewTests.selection | ported | counter on the `isSelected` setter |
| ASCollectionViewTests.testTuningParametersWithExplicitRangeMode | CollectionViewTests.tuningParametersWithExplicitRangeMode | ported | |
| ASCollectionViewTests.testTuningParameters | CollectionViewTests.tuningParameters | adapted | tuning on the node |
| ASCollectionViewTests.testThatCollectionNodeCanHandleNilRangeController | CollectionViewTests.thatCollectionNodeCanHandleNilRangeController | ported | |
| ASCollectionViewTests.testThatCollectionNodeConformsToExpectedProtocols | CollectionViewTests.thatCollectionNodeConformsToExpectedProtocols | adapted | `is any RangeModeUpdating` |
| ASCollectionViewTests.testInvertedCollectionViewHitTest | CollectionViewTests.invertedCollectionViewHitTest | ported | |
| ASCollectionViewTests.testThatSubmittingAValidInsertDoesNotThrowAnException | CollectionViewTests.thatSubmittingAValidInsertDoesNotThrowAnException | adapted | recording `invalidUpdateHandler` stays empty |
| ASCollectionViewTests.testThatSubmittingAValidReloadDoesNotThrowAnException | CollectionViewTests.thatSubmittingAValidReloadDoesNotThrowAnException | adapted | same |
| ASCollectionViewTests.testThatSubmittingAnInvalidInsertThrowsAnException | CollectionViewTests.thatSubmittingAnInvalidInsertThrowsAnException | adapted | handler gets exactly one error |
| ASCollectionViewTests.testThatSubmittingAnInvalidDeleteThrowsAnException | CollectionViewTests.thatSubmittingAnInvalidDeleteThrowsAnException | adapted | same |
| ASCollectionViewTests.testThatDeletingAndReloadingTheSameItemThrowsAnException | CollectionViewTests.thatDeletingAndReloadingTheSameItemThrowsAnException | adapted | async form, `#expect(throws: InvalidBatchUpdateError.self)` |
| ASCollectionViewTests.testThatHavingAnIncorrectSectionCountThrowsAnException | CollectionViewTests.thatHavingAnIncorrectSectionCountThrowsAnException | adapted | handler |
| ASCollectionViewTests.testThatHavingAnIncorrectItemCountThrowsAnException | CollectionViewTests.thatHavingAnIncorrectItemCountThrowsAnException | adapted | handler |
| ASCollectionViewTests.testThatHavingAnIncorrectItemCountWithNoUpdatesThrowsAnException | CollectionViewTests.thatHavingAnIncorrectItemCountWithNoUpdatesThrowsAnException | adapted | async throws |
| ASCollectionViewTests.testThatInsertingAnInvalidSectionThrowsAnException | CollectionViewTests.thatInsertingAnInvalidSectionThrowsAnException | adapted | async throws |
| ASCollectionViewTests.testThatDeletingAndReloadingASectionThrowsAnException | CollectionViewTests.thatDeletingAndReloadingASectionThrowsAnException | adapted | async throws |
| ASCollectionViewTests.testItemsInsertedIntoThePreloadRangeGetPreloaded | CollectionViewTests.itemsInsertedIntoThePreloadRangeGetPreloaded | adapted | async batches; last visible = `.max()` |
| ASCollectionViewTests.testCellNodeLayoutAttributes | CollectionViewTests.cellNodeLayoutAttributes | adapted | scrolls to the item after the last visible one (see Test changes, group C) |
| ASCollectionViewTests.testCellNodeIndexPathConsistency | CollectionViewTests.cellNodeIndexPathConsistency | ported | |
| ASCollectionViewTests.testThatDisappearingSupplementariesWithLayerBackedNodesDontFailAssert | CollectionViewTests.thatDisappearingSupplementariesWithLayerBackedNodesDontFailAssert | adapted | hand-written data source/delegate |
| ASCollectionViewTests.testThatNodeCalculatedSizesAreUpdatedBeforeFirstPrepareLayoutAfterRotation | CollectionViewTests.thatNodeCalculatedSizesAreUpdatedBeforeFirstPrepareLayoutAfterRotation | adapted | flow-layout subclass with `prepare()` hook replaces OCMock partial mock |
| ASCollectionViewTests.testThatNestedBatchCompletionsAreCalledInOrder | CollectionViewTests.thatNestedBatchCompletionsAreCalledInOrder | adapted | node API |
| ASCollectionViewTests.testThatSectionContextsAreCorrectAfterTheInitialLayout | CollectionViewTests.thatSectionContextsAreCorrectAfterTheInitialLayout | ported | |
| ASCollectionViewTests.testThatSectionContextsAreCorrectAfterSectionMove | CollectionViewTests.thatSectionContextsAreCorrectAfterSectionMove | adapted | node `moveSection` |
| ASCollectionViewTests.testThatSectionContextsAreCorrectAfterReloadData | CollectionViewTests.thatSectionContextsAreCorrectAfterReloadData | ported | |
| ASCollectionViewTests.testThatSectionContextsAreCorrectAfterReloadASection | CollectionViewTests.thatSectionContextsAreCorrectAfterReloadASection | adapted | node API |
| ASCollectionViewTests.testThatIssuingAnUpdateBeforeInitialReloadIsAcceptable | CollectionViewTests.thatIssuingAnUpdateBeforeInitialReloadIsAcceptable | adapted | handler stays empty |
| ASCollectionViewTests.testThatNodeAtIndexPathIsCorrectImmediatelyAfterSubmittingUpdate | CollectionViewTests.thatNodeAtIndexPathIsCorrectImmediatelyAfterSubmittingUpdate | adapted | node edits |
| ASCollectionViewTests.DISABLED_testThatSupplementaryNodeAtIndexPathIsCorrectImmediatelyAfterSubmittingUpdate | CollectionViewTests.thatSupplementaryNodeAtIndexPathIsCorrectImmediatelyAfterSubmittingUpdate | ported | `.disabled` as upstream |
| ASCollectionViewTests.testThatNilBatchUpdatesCanBeSubmitted | CollectionViewTests.thatNilBatchUpdatesCanBeSubmitted | ported | |
| ASCollectionViewTests.testThatDeletedItemsAreMarkedInvisible | CollectionViewTests.thatDeletedItemsAreMarkedInvisible | ported | `waitUntil` |
| ASCollectionViewTests.disabled_testThatMultipleBatchFetchesDontHappenUnnecessarily | CollectionViewTests.thatMultipleBatchFetchesDontHappenUnnecessarily | adapted | `.disabled` (XCTest never ran it); async fetch |
| ASCollectionViewTests.testThatBatchFetchHappensForEmptyCollection | CollectionViewTests.thatBatchFetchHappensForEmptyCollection | adapted | fetch waits until cancelled (upstream's never-completing fetch) |
| ASCollectionViewTests.testThatWeBatchFetchUntilContentRequirementIsMet_Animated | CollectionViewTests.thatWeBatchFetchUntilContentRequirementIsMet_Animated | adapted | async fetch |
| ASCollectionViewTests.testThatWeBatchFetchUntilContentRequirementIsMet_Nonanimated | CollectionViewTests.thatWeBatchFetchUntilContentRequirementIsMet_Nonanimated | adapted | async fetch |
| ASCollectionViewTests.testThatWeBatchFetchUntilContentRequirementIsMet_Invisible | CollectionViewTests.thatWeBatchFetchUntilContentRequirementIsMet_Invisible | adapted | async fetch |
| ASCollectionViewTests.testThatWhenWeBecomeVisibleWeWillFetchAdditionalContent | CollectionViewTests.thatWhenWeBecomeVisibleWeWillFetchAdditionalContent | adapted | async fetch |
| ASCollectionViewTests.testInitialRangeBounds | CollectionViewTests.initialRangeBounds | adapted | KVC range-mode read → `rangeController.currentRangeMode`; content inset adjustment off (see Test changes, group C) |
| ASCollectionViewTests.testInitialRangeBoundsCellLayoutModeAlwaysAsync | CollectionViewTests.initialRangeBoundsCellLayoutModeAlwaysAsync | adapted | same (shared helper) |
| ASCollectionViewTests.testTraitCollectionChangesMidUpdate | CollectionViewTests.traitCollectionChangesMidUpdate | ported | |
| ASCollectionViewTests.testASPrimitiveTraitCollectionToUITraitCollection | CollectionViewTests.traitCollectionToUITraitCollection | ported | |
| ASCollectionViewTests.DISABLED_testThatAutomaticallyManagedSubnodesGetPreloadCallBeforeDisplay | CollectionViewTests.thatAutomaticallyManagedSubnodesGetPreloadCallBeforeDisplay | adapted | `.disabled`; checks every subnode (no `textNode` on the stand-in cell) |
| ASCollectionViewTests.testAllPendingStatePropertiesTransferredToView | CollectionViewTests.allPendingStatePropertiesTransferredToView | adapted | delegate/data source read back through the node |
| ASCollectionModernDataSourceTests.testInitialDataLoading | CollectionModernDataSourceTests.initialDataLoading | adapted | recording data source replaces strict OCMock |
| ASCollectionModernDataSourceTests.testReloadingAnItem | CollectionModernDataSourceTests.reloadingAnItem | adapted | |
| ASCollectionModernDataSourceTests.testInsertingAnItem | CollectionModernDataSourceTests.insertingAnItem | adapted | |
| ASCollectionModernDataSourceTests.testReloadingAnItemWithACompatibleNodeModel | CollectionModernDataSourceTests.reloadingAnItemWithACompatibleNodeModel | adapted | cell records `canUpdate(toNodeModel:)` |
| ASCollectionModernDataSourceTests.testReloadingASection | CollectionModernDataSourceTests.reloadingASection | adapted | |
| ASUICollectionViewTests.testNormalTwoIndexSupplementaryElement | UICollectionViewTests.normalTwoIndexSupplementaryElement | adapted | fake layout and data source |
| ASUICollectionViewTests.testThatSupplementariesWithItemIndexesMustBeWithinNormalSections | UICollectionViewTests.thatSupplementariesWithItemIndexesMustBeWithinNormalSections | adapted | `.disabled`: upstream body commented out; Swift cannot catch the ObjC exception |
| ASUICollectionViewTests.testThatSupplementariesWithOneIndexAreOKOutOfSectionBounds | UICollectionViewTests.thatSupplementariesWithOneIndexAreOKOutOfSectionBounds | adapted | |
| ASUICollectionViewTests.testThatNestedBatchCompletionsAreCalledInOrder | UICollectionViewTests.thatNestedBatchCompletionsAreCalledInOrder | adapted | `async`, waits with `waitUntil` (see Test changes, group C) |
| ASUICollectionViewTests._testThatIssuingAnUpdateBeforeInitialReloadIsUnacceptable | — | dropped | disabled upstream (leading underscore, never run by XCTest); expects an Objective-C exception from `UICollectionView`, which Swift cannot catch (comment in `UICollectionViewTests.swift`) |
| ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAVerticalConstrainedSizeFromTheHeaderDelegateImplementation | CollectionViewFlowLayoutInspectorTests.returnsAVerticalConstrainedSizeFromTheHeaderDelegateImplementation | adapted | standalone view → `CollectionNode(frame:collectionViewLayout:)` |
| ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAVerticalConstrainedSizeFromTheFooterDelegateImplementation | CollectionViewFlowLayoutInspectorTests.returnsAVerticalConstrainedSizeFromTheFooterDelegateImplementation | adapted | node instead of standalone view |
| ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAVerticalConstrainedSizeFromTheHeaderProperty | CollectionViewFlowLayoutInspectorTests.returnsAVerticalConstrainedSizeFromTheHeaderProperty | adapted | node instead of standalone view |
| ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAVerticalConstrainedSizeFromTheFooterProperty | CollectionViewFlowLayoutInspectorTests.returnsAVerticalConstrainedSizeFromTheFooterProperty | adapted | node instead of standalone view |
| ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAHorizontalConstrainedSizeFromTheHeaderDelegateImplementation | CollectionViewFlowLayoutInspectorTests.returnsAHorizontalConstrainedSizeFromTheHeaderDelegateImplementation | adapted | node instead of standalone view |
| ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAHorizontalConstrainedSizeFromTheFooterDelegateImplementation | CollectionViewFlowLayoutInspectorTests.returnsAHorizontalConstrainedSizeFromTheFooterDelegateImplementation | adapted | node instead of standalone view |
| ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAHorizontalConstrainedSizeFromTheHeaderProperty | CollectionViewFlowLayoutInspectorTests.returnsAHorizontalConstrainedSizeFromTheHeaderProperty | adapted | keeps upstream's comparison against `bounds.width` (square bounds) |
| ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsAHorizontalConstrainedSizeFromTheFooterProperty | CollectionViewFlowLayoutInspectorTests.returnsAHorizontalConstrainedSizeFromTheFooterProperty | adapted | as above |
| ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsZeroSizeWhenNoReferenceSizeIsImplemented | CollectionViewFlowLayoutInspectorTests.returnsZeroSizeWhenNoReferenceSizeIsImplemented | adapted | node instead of standalone view |
| ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsOneWhenAValidSizeIsImplementedOnTheDelegate | CollectionViewFlowLayoutInspectorTests.returnsOneWhenAValidSizeIsImplementedOnTheDelegate | adapted | node instead of standalone view |
| ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsOneWhenAValidSizeIsImplementedOnTheLayout | CollectionViewFlowLayoutInspectorTests.returnsOneWhenAValidSizeIsImplementedOnTheLayout | adapted | node instead of standalone view |
| ASCollectionViewFlowLayoutInspectorTests.testThatItReturnsNoneWhenNoReferenceSizeIsImplemented | CollectionViewFlowLayoutInspectorTests.returnsNoneWhenNoReferenceSizeIsImplemented | adapted | node instead of standalone view |
| ASCollectionViewFlowLayoutInspectorTests.testThatItThrowsIfNodeConstrainedSizeIsImplementedOnDataSourceButNotOnDelegateLayoutInspector | CollectionViewFlowLayoutInspectorTests.usesTheDelegatesNodeConstrainedSizeNotTheDataSourcesLayoutInspector | adapted | the misconfiguration cannot be expressed (no data-source size requirement); checks the fallback size, then the delegate's |
| ASCollectionViewFlowLayoutInspectorTests.testThatItThrowsIfNodeConstrainedSizeIsImplementedOnDataSourceButNotOnDelegateFlowLayoutInspector | CollectionViewFlowLayoutInspectorTests.usesTheDelegatesNodeConstrainedSizeNotTheDataSourcesFlowLayoutInspector | adapted | same, flow inspector |
| ASPagerNodeTests.testPagerReturnsIndexOfPages | PagerNodeTests.pagerReturnsIndexOfPages | ported | |
| ASPagerNodeTests.testPagerReturnsNotFoundForCellThatDontExistInPager | PagerNodeTests.pagerReturnsNotFoundForCellThatDontExistInPager | ported | `NSNotFound` → `nil` |
| ASPagerNodeTests.testScrollPageToIndex | PagerNodeTests.scrollPageToIndex | ported | |
| ASPagerNodeTests.DISABLED_testThatRootPagerNodeDoesGetTheRightInsetWhilePoppingBack | PagerNodeTests.rootPagerNodeDoesGetTheRightInsetWhilePoppingBack | adapted | `.disabled` as upstream; `ListHostViewController` for `ASDKViewController`; delays → `waitUntil` |
| ASCollectionViewThrashTests.testInitialDataRead | CollectionViewThrashTests.initialDataRead | ported | from KimeData's dropped view tests |
| ASCollectionViewThrashTests.testRecordedThrashCase | CollectionViewThrashTests.recordedThrashCase | ported | fixture + `decodeRecordedThrashUpdate` |
| ASCollectionViewThrashTests.testThrashingWildly | CollectionViewThrashTests.thrashingWildly | ported | seeded RNG; deallocation checked with `waitUntil` |
| ASCollectionViewThrashTests.testThrashingWildlyOnSameCollectionView | CollectionViewThrashTests.thrashingWildlyOnSameCollectionView | ported | from KimeData's dropped view tests |
| ASCollectionViewThrashTests.testThrashingWildlyDispatchWildly | CollectionViewThrashTests.thrashingWildlyDispatchWildly | adapted | from KimeData's dropped view tests; task group hopping to main with `MainActor.run` |
| ASTableViewTests.testDataSourceImplementsNecessaryMethods | TableViewTests.dataSourceImplementsNecessaryMethods | adapted | "throws for an object missing required methods" is now a compile-time guarantee; only acceptance of a conforming source remains |
| ASTableViewTests.testConstrainedSizeForRowAtIndexPath | TableViewTests.constrainedSizeForRowAtIndexPath | adapted | node API; separator height `1 / ScreenScale.current` |
| ASTableViewTests.DISABLED_testTableViewDoesNotRetainItselfAndDelegate | TableViewTests.tableViewDoesNotRetainItselfAndDelegate | adapted | `.disabled` as upstream; `TableView.willDeallocate` seam |
| ASTableViewTests.DISABLED_testReloadData | TableViewTests.reloadData | adapted | `.disabled` as upstream; `SeededGenerator`; begin/end updates → `performBatch` |
| ASTableViewTests.testRelayoutAllNodesWithNonZeroSizeInitially | TableViewTests.relayoutAllNodesWithNonZeroSizeInitially | adapted | `dataController.relayoutAllNodesCount` replaces `ASTestDataController` |
| ASTableViewTests.testRelayoutVisibleRowsWhenEditingModeIsChanged | TableViewTests.relayoutVisibleRowsWhenEditingModeIsChanged | adapted | checks after `await performBatchUpdates` |
| ASTableViewTests.DISABLED_testRelayoutRowsAfterEditingModeIsChangedAndTheyBecomeVisible | TableViewTests.relayoutRowsAfterEditingModeIsChangedAndTheyBecomeVisible | adapted | `.disabled` as upstream |
| ASTableViewTests.testIndexPathForNode | TableViewTests.indexPathForNode | adapted | `await node.reloadData()` |
| ASTableViewTests.testThatTableNodeConformsToExpectedProtocols | TableViewTests.thatTableNodeConformsToExpectedProtocols | ported | `RangeModeUpdating` |
| ASTableViewTests.testThatInitialDataLoadHappensInOneShot | TableViewTests.thatInitialDataLoadHappensInOneShot | adapted | `superUpdateCallLog` replaces the `reloadData` swizzle; 2 entries |
| ASTableViewTests.testThatReloadDataHappensInOneShot | TableViewTests.thatReloadDataHappensInOneShot | adapted | `superUpdateCallLog`; 1 entry |
| ASTableViewTests.testThatNodeConstrainedSizesAreCorrectIfReloadIsPreempted | TableViewTests.thatNodeConstrainedSizesAreCorrectIfReloadIsPreempted | ported | max height upstream's `CGFLOAT_MAX` |
| ASTableViewTests.testSectionIndexHandling | TableViewTests.sectionIndexHandling | adapted | section index titles via a data source that also adopts `UITableViewDataSource` (forwarded) |
| ASTableViewTests.testThatNilBatchUpdatesCanBeSubmitted | TableViewTests.thatNilBatchUpdatesCanBeSubmitted | ported | |
| ASTableViewTests.testItemsInsertedIntoThePreloadRangeGetPreloaded | TableViewTests.itemsInsertedIntoThePreloadRangeGetPreloaded | adapted | test window; async batch updates |
| ASTableViewTests.testIssue2252 | TableViewTests.issue2252 | adapted | `ListHostViewController`; timer → loop; `FixedSizeCellNode` of 44 − 1 / scale makes 44 pt rows, keeping upstream's rect (see Test changes) |
| ASTableViewTests.testThatInvalidUpdateExceptionReasonContainsDataSourceClassName | TableViewTests.thatInvalidUpdateExceptionReasonContainsDataSourceClassName | adapted | `invalidUpdateHandler`; `message` contains the data source type name |
| ASTableViewTests.testAutomaticallyAdjustingContentOffset | TableViewTests.automaticallyAdjustingContentOffset | ported | |
| ASTableViewTests.testTableViewReloadDoesReloadIfEditableTextNodeIsFirstResponder | TableViewTests.tableViewReloadDoesReloadIfEditableTextNodeIsFirstResponder | adapted | `ASEditableTextNode` → `DisplayNode(viewBlock: { UITextView() })` (KimeNodes not available) |
| ASTableViewTests.testTintColorIsPropagatedToTableViewCell | TableViewTests.tintColorIsPropagatedToTableViewCell | adapted | node API |
| ASTableViewTests.testAllPendingStatePropertiesTransferredToView | TableViewTests.allPendingStatePropertiesTransferredToView | adapted | `asyncDelegate`/`asyncDataSource` → `view.tableNode === node` and node delegates |
| ASTableViewThrashTests.testInitialDataRead | TableViewThrashTests.initialDataRead | adapted | from KimeData's dropped view tests; harness on `TableNode` |
| ASTableViewThrashTests.testRecordedThrashCase | TableViewThrashTests.recordedThrashCase | adapted | fixture decode failure fails the test (upstream returned silently) |
| ASTableViewThrashTests.testThrashingWildly | TableViewThrashTests.thrashingWildly | adapted | seeded RNG; deallocation predicate → `waitUntil` on weak references |
| new | CellNodeTests.defaults | new | table-cell defaults, clipping, never layer-backed, placeholders allowed |
| new | CellNodeTests.passthroughPropertiesRoundTrip | new | passthrough properties |
| new | CellNodeTests.programmaticSelectionNotifiesDelegate | new | programmatic selection notifies the interaction delegate on main |
| new | CellNodeTests.programmaticHighlightNotifiesDelegate | new | programmatic highlight notifies |
| new | CellNodeTests.uiKitDrivenChangesDoNotNotify | new | `setSelected/HighlightedFromUIKit` do not notify |
| new | CellNodeTests.canUpdateToNodeModelSameTypeRule | new | same-type rule |
| new | CellNodeTests.indexPathNilWhenNotInList | new | no owner → nil |
| new | CellNodeTests.indexPathFromOwningNode | new | index path/owner from the element's owner |
| new | CellNodeTests.layoutAttributesApplyOnlyOnChange | new | `applyLayoutAttributes` only on change |
| new | CellNodeTests.viewControllerCreatedOnLoad | new | view controller block on load |
| new | CellNodeTests.viewControllerAccessLoadsNode | new | `viewController` loads the node |
| new | CellNodeTests.hostedViewControllerFillsCell | new | hosted controller node fills the cell |
| new | CellNodeTests.rootNodeDidInvalidateSizeGoesToInteractionDelegate | new | size invalidation → interaction delegate |
| new | CellNodeTests.payloadAllocatesNodeOnceAndSetsBackReference | new | single allocation (concurrent), back-reference |
| new | CellNodeTests.elementBackReferenceIsWeak | new | weak back-reference |
| new | CellNodeTests.traitCollectionPropagation | new | trait propagation |
| new | CellNodeTests.payloadStoresConstrainedSizeAndOwner | new | payload stores size and owner |
| new | CellNodeTests.visibilityOptInByConformance | new | visibility opt-in |
| new | DataControllerTests.initialReloadPopulatesMaps | new | initial reload |
| new | DataControllerTests.updatesAfterReload | new | item inserts/deletes |
| new | DataControllerTests.sectionInsertsAndDeletes | new | section changes, fresh section IDs |
| new | DataControllerTests.updatesBeforeInitialReloadAreSkipped | new | skipped, completion still runs |
| new | DataControllerTests.emptyChangeSetReusesPendingMap | new | empty change set |
| new | DataControllerTests.completionsRunInSubmissionOrder | new | submission-order completions |
| new | DataControllerTests.visibleMapChangesOnlyInsideUpdateBlock | new | pending vs visible map timing |
| new | DataControllerTests.onDidFinishSynchronizingWaitsForCompletions | new | `onDidFinishSynchronizing` |
| new | DataControllerTests.nodeBlocksRunOffMainThread | new | node blocks off main |
| new | DataControllerTests.nodeBlocksRunConcurrently | new | concurrent allocation |
| new | DataControllerTests.serializedNodeCreation | new | serialized allocation |
| new | DataControllerTests.maxConstrainedSizeVisibleInNodeBlocks | new | `CellNodeAllocation.maxConstrainedSize` |
| new | DataControllerTests.constrainedSizesUsedForMeasurement | new | constrained sizes → measurement |
| new | DataControllerTests.noEagerLayoutLeavesNodesUnmeasured | new | no eager layout |
| new | DataControllerTests.zeroSizeRangeSkipsMeasurement | new | zero size range skips measurement |
| new | DataControllerTests.allocateNodesStrictlyOnCurrentThread | new | strict current-thread allocation |
| new | DataControllerTests.isProcessingUpdatesAndWaiting | new | `isProcessingUpdates` / `waitUntilAllUpdatesAreProcessed` |
| new | DataControllerTests.synchronousProcessing | new | `shouldSynchronouslyProcess` |
| new | DataControllerTests.onDidFinishProcessingUpdatesCompletionForm | new | completion form |
| new | DataControllerTests.onDidFinishProcessingUpdatesAsyncForm | new | async form |
| new | DataControllerTests.onDidFinishProcessingUpdatesHonoursCancellation | new | cancellation → CancellationError, update finishes |
| new | DataControllerTests.relayoutAllNodes | new | relayout all |
| new | DataControllerTests.relayoutNodesReturnsOnlyChangedNodes | new | `relayoutNodes` |
| new | DataControllerTests.clearData | new | `clearData` |
| new | DataControllerTests.nodeReuseThroughNodeModel | new | node reuse via model |
| new | DataControllerTests.reloadDataDoesNotReuseNodes | new | full reload never reuses |
| new | DataControllerTests.supplementaryElements | new | supplementary elements |
| new | DataControllerTests.noSupplementaryElementsWithoutBlocks | new | nil supplementary block |
| new | DataControllerTests.sectionContexts | new | section contexts |
| new | DelegateForwarderTests.tableInterceptedCallbacksReachInterceptorOnly | new | table intercepted callbacks |
| new | DelegateForwarderTests.tableForwardedCallbacksReachTarget | new | table forwarded callbacks |
| new | DelegateForwarderTests.tableRespondsToSelector | new | table `responds(to:)` |
| new | DelegateForwarderTests.tableTargetIsWeak | new | weak target |
| new | DelegateForwarderTests.collectionInterceptedCallbacksReachInterceptorOnly | new | collection intercepted callbacks |
| new | DelegateForwarderTests.collectionForwardedCallbacksReachTarget | new | collection forwarded callbacks |
| new | DelegateForwarderTests.collectionRespondsToSelector | new | collection `responds(to:)` |
| new | DelegateForwarderTests.tableAdditionalForwardedCallbacksReachTarget | new | impl pass: callbacks added to the table list; `dataSourceTarget` routing |
| new | DelegateForwarderTests.collectionAdditionalForwardedCallbacksReachTarget | new | impl pass: callbacks added to the collection list |
| new | DelegateForwarderTests.pagerPageCallbacksReachInterceptor | new | pager page callbacks |
| new | DelegateForwarderTests.pagerOtherCallbacksReachTarget | new | pager other callbacks |
| new | InvalidBatchUpdateTests.dataControllerThrowsWithSourcePrefixAndLeavesMapsUnchanged | new | throw with prefix, maps unchanged |
| new | InvalidBatchUpdateTests.dataControllerErrorWithoutSourceName | new | no prefix without source name |
| new | InvalidBatchUpdateTests.dataControllerInvalidSectionCount | new | invalid section count |
| new | InvalidBatchUpdateTests.collectionNodeAsyncBatchUpdateRethrows | new | async rethrow + resync |
| new | InvalidBatchUpdateTests.collectionNodeErrorNamesDataSource | new | data source type name |
| new | InvalidBatchUpdateTests.tableNodeCompletionFormUsesInvalidUpdateHandler | new | handler + reload + completion(false) |
| new | InvalidBatchUpdateTests.collectionNodeCompletionFormUsesInvalidUpdateHandler | new | same, collection |
| new | InvalidBatchUpdateTests.tableNodeAsyncBatchUpdateRethrows | new | table async rethrow |
| new | ListAsyncAPITests.performBatchUpdatesReturnsAfterChangeIsVisible | new | `await performBatchUpdates` |
| new | ListAsyncAPITests.tablePerformBatchUpdates | new | table variant |
| new | ListAsyncAPITests.reloadDataAsync | new | `await reloadData()` |
| new | ListAsyncAPITests.reloadDataCompletionForm | new | `reloadData(completion:)` |
| new | ListAsyncAPITests.onDidFinishProcessingUpdatesCancellation | new | node-level waiter cancellation |
| new | ListAsyncAPITests.onDidFinishProcessingUpdatesReturns | new | wait returns |
| new | ListAsyncAPITests.batchFetchReturningTrueCompletesContext | new | return completes the batch |
| new | ListAsyncAPITests.batchFetchThrowingCancelsContext | new | throw cancels |
| new | ListAsyncAPITests.cancelBatchFetchingCancelsRunningTask | new | `cancelBatchFetching()` |
| new | ListAsyncAPITests.replacingDelegateCancelsFetch | new | delegate replacement cancels |
| new | ListAsyncAPITests.batchFetchInsertingItems | new | fetch inserting items |
| new | ListAsyncAPITests.coordinatorCompletesContext | new | coordinator completes |
| new | ListAsyncAPITests.coordinatorIgnoresBeginWhileFetching | new | no overlapping fetches |
| new | ListAsyncAPITests.coordinatorCancel | new | coordinator cancel |
| new | ListConcurrencyStressTests.collectionBatchUpdatesWhileScrollingAndReading | new | concurrent edits + scrolling + background reads (TSan) |
| new | ListConcurrencyStressTests.tableBatchUpdatesWhileScrollingAndReading | new | table variant |
| new | DataRangeConcurrencyStressTests.updatesWhileReadingFromBackgroundThreads | new | impl pass: data controller + range controller with fakes, concurrent edits, background reads and selection flips (TSan); runs without groups C and T |
| new | RangeControllerTests.rangeModeSelection | new | range mode table |
| new | RangeControllerTests.interfaceStateForVisibleOwner | new | state table, visible owner |
| new | RangeControllerTests.interfaceStateForInvisibleOwner | new | state table, invisible owner |
| new | RangeControllerTests.firstUpdateAssignsStatesFromRanges | new | first update |
| new | RangeControllerTests.scrollDirectionPassedToLayoutSource | new | scroll direction passed to layout source |
| new | RangeControllerTests.rangesFollowScrollDirection | new | ranges follow direction |
| new | RangeControllerTests.equalTuningsFetchDisplayRangeOnly | new | single query for equal tunings |
| new | RangeControllerTests.invisibleOwnerMarksNothingVisible | new | invisible owner |
| new | RangeControllerTests.nothingVisibleUsesVisibleOnlyRange | new | `.visibleOnly` |
| new | RangeControllerTests.delegateCanRefuseRangeUpdates | new | delegate refusal |
| new | RangeControllerTests.updateCurrentRangeForcesMode | new | forced mode |
| new | RangeControllerTests.updateCurrentRangeWithSameModeDoesNotSchedule | new | same mode no-op |
| new | RangeControllerTests.setNeedsUpdateRunsOnNextMainTurn | new | coalesced updates |
| new | RangeControllerTests.lowMemoryEmptiesDisplayRange | new | low-memory rule |
| new | RangeControllerTests.lowMemoryInvisibleOwnerKeepsVisibleRangeOutOfDisplay | new | low-memory, invisible owner |
| new | RangeControllerTests.memoryWarningAppliesReducedModes | new | memory warning |
| new | RangeControllerTests.backgroundAndForegroundHandlers | new | background/foreground |
| new | RangeControllerTests.backgroundCullsInvisibleOwnerToLowMemory | new | background, invisible owner |
| new | RangeControllerTests.tuningGetAndSet | new | tuning |
| new | RangeControllerTests.setTuningForUnspecifiedModeIsRejected | new | `.unspecified` rejected |
| new | RangeControllerTests.forwardsDataControllerUpdates | new | forwards change sets |
| new | RangeControllerTests.configureContentView | new | `configureContentView` |
| new | ScrollDirectionTrackerTests.initialState | new | initial state |
| new | ScrollDirectionTrackerTests.verticalOffsetChanges | new | vertical offsets |
| new | ScrollDirectionTrackerTests.horizontalOffsetChanges | new | horizontal offsets |
| new | ScrollDirectionTrackerTests.diagonalOffsetChangeReportsBothAxes | new | both axes |
| new | ScrollDirectionTrackerTests.offsetChangeRestrictedToScrollableDirections | new | restricted to scrollable directions |
| new | ScrollDirectionTrackerTests.deceleratingVelocityLifecycle | new | decelerating velocity |
| new | ScrollDirectionTrackerTests.directionForVelocity | new | velocity → direction |
| new | ScrollDirectionTrackerTests.scrollableDirections | new | scrollable directions |
| new | CollectionLayoutTests.verticalGalleryPlacesVisibleCellsInRows | new | vertical gallery cell frames by hand |
| new | CollectionLayoutTests.verticalGalleryContentSize | new | gallery content size |
| new | CollectionLayoutTests.galleryLayoutAttributesForElementsInRect | new | `layoutAttributesForElements(in:)`, `layoutAttributesForItem` |
| new | CollectionLayoutTests.horizontalGalleryPlacesVisibleCellsInColumns | new | horizontal gallery |
| new | CollectionLayoutTests.galleryWithoutProviderHasEmptyLayout | new | no provider → empty layout |
| new | CollectionLayoutTests.flowLayoutDelegateWrapsCellsIntoRows | new | `CollectionFlowLayoutDelegate` wrapping |

## Test changes

Spec pass: no upstream assertion was changed. How tests were adapted:

- Group D: OCMock-free fakes for the range controller (data source, delegate, layout source recording queries), data controller (configurable source with barrier/gate; delegate that can hold back `updates`), forwarders (recording interceptors/targets), interaction delegate and `RangeManagingNode`. Visibility tests host the nodes with `hostInWindow` and plain data sources (upstream's view controllers were the data sources). Memory-warning/background tests touch process-global controller state and restore it in `defer`; the `.unspecified` test swaps `NonFatalAssertion.handler` and restores it.
- `ScrollDirectionTracker.scrollDirection(forVelocity:)` takes UIKit's release velocity (positive y = down, positive x = right), the opposite sign of upstream's pan-gesture/`_deceleratingVelocity` input; tests encode Kime's convention.
- Collection view tests: every edit/tuning/data-source assignment upstream made on `ASCollectionView` goes through `CollectionNode`. Exception tests: single edits use a recording `invalidUpdateHandler` + `waitUntilAllUpdatesAreProcessed()`; batched ones use the async form with `#expect(throws:)`. `ASCollectionViewTestController` → fileprivate controller on `ListHostViewController` (flexible autoresizing kept for the rotation test). `ASTextCellNodeWithSetSelectedCounter` → `CollectionViewTestCellNode` with `Counter`. Batch-fetch tests use `CollectionBatchFetching`; upstream's "no fetch for 1 s" check kept as a 1 s sleep.
- Modern data source tests: strict ordered OCMock → `ModernRecordingDataSource` comparing exact call sequences per phase (stricter: also fails on missing calls); cell partial mock → `ModernTestCellNode`.
- UIKit-only tests: layout/data-source mocks → small fakes. Upstream helper `_testThatIssuingAnUpdateBeforeInitialReloadIsUnacceptable` is not a test method and is not translated.
- `prepareLayout` partial mock → `PrepareLayoutObservingFlowLayout`; KVC range-mode read → `rangeController.currentRangeMode`.
- Flow layout inspector tests: standalone `ASCollectionView`s with `asyncDataSource`/`asyncDelegate` → nodes; inspector read via `node.layoutInspector`. OCMock data source/delegate → fileprivate fake. The two "throws if implemented on data source but not delegate" tests cannot express the misconfiguration; they assert the fallback size upstream returned after its assertion, then the delegate's size.
- Thrash harness (collection): fileprivate replacements for `ASThrashTestNode`, `ASWeakSet`, `ASThrashDataSource` over `CollectionNode`; `SeededGenerator` instead of `arc4random`; waiting via `try await performBatchUpdates`; `ASExperimentalOptimizeDataControllerPipeline` setup dropped (no equivalent).
- Gallery tests set `contentInsetAdjustmentBehavior = .never` so the viewport equals the bounds.
- Table tests: `reloadData` swizzle → `TableView.superUpdateCallLog`; `ASTestDataController` → `relayoutAllNodesCount`; `ASTestTableView.willDeallocBlock` → `TableView.willDeallocate`; `ASTestTextCellNode` → fileprivate `LayoutCountingTextCellNode: TestTextCellNode` counting main-thread `calculateSizeThatFits` (upstream counted `layoutSpecThatFits`); view-level begin/end updates → `try await performBatchUpdates`; `reloadDataWithCompletion:` → `await reloadData()`.
- Table thrash harness: fileprivate `ThrashTableDataSource`, `ThrashTestNode`, weak node list for `ASWeakSet`.

Group D impl pass (no assertion weakened or removed):

- `@MainActor` tests that waited with `runRunLoop(until:)` for blocks enqueued on the main queue were
  made `async` and wait with `await waitUntil { … }`; the files' `flushMainQueue()` helpers became
  async (a continuation resumed from `DispatchQueue.main.async`). Evidence: inside a `@MainActor` test
  the body is itself a main-queue block, so spinning the run loop never drains the main queue
  (KimeUITestSupport's own `runRunLoop` documentation); the waits timed out after 10 s and failed
  (`RangeControllerTests.setNeedsUpdateRunsOnNextMainTurn`, `CellNodeTests.programmaticSelectionNotifiesDelegate`,
  `.programmaticHighlightNotifiesDelegate`, `DataControllerTests.onDidFinishProcessingUpdatesCompletionForm`)
  or silently slept 10 s (`CellNodeTests.uiKitDrivenChangesDoNotNotify`, `DataControllerTests.relayoutAllNodes`).
- `RangeControllerTests` is `.serialized`. Evidence: the memory-warning and background handlers reach
  every live range controller (upstream's class methods did the same through
  `allRangeControllersWeakSet`); once `setNeedsUpdateRunsOnNextMainTurn` suspends, the lifecycle tests
  ran in between and updated its controller too (`rangeUpdateCount` 5 instead of 1).
- `DelegateForwarderTests`: the forwarded-selector counts (21 → 55 table, 15 → 35 collection) and
  the full targets follow the impl-pass decision to forward every non-deprecated UIKit callback; the
  two "unlisted" selectors (`willBeginEditingRowAt`, `shouldBeginMultipleSelectionInteractionAt`) are
  now forwarded, so the "not forwarded" check uses drag-delegate callbacks
  (`UITableViewDragDelegate`/`UICollectionViewDragDelegate.itemsForBeginning`), which stay unlisted.
  The old table count (21) also contradicted the skeleton's own list (23 selectors; its full target
  did not implement the two section-index callbacks). Two tests cover the added callbacks.

Group T impl pass (no assertion weakened or removed):

- `TableViewTests.issue2252`: the fixture node is 44 − 1 / scale tall instead of 44; the asserted
  rect (0, 32, 375, 44) is unchanged. Evidence: a row is its node's height plus the 1 / scale
  separator (upstream `heightForRowAtIndexPath:`, asserted by `constrainedSizeForRowAtIndexPath`
  as 42 + 1 / scale), so a 44 pt node gave a 44.333 pt row and the rect check failed
  ((0, 32, 375, 44.333)). The spec pass's premise that upstream's `ASTextCellNode` rows measured 44
  did not account for the separator.

Group C impl pass (no assertion weakened or removed):

- `UICollectionViewTests.thatNestedBatchCompletionsAreCalledInOrder` is `async` and waits with
  `await waitUntil { … }` instead of `runRunLoop(until:)`. Evidence: on iOS 26 UIKit delivers
  `performBatchUpdates` completions through the main queue; probing a plain `UICollectionView` (no
  Kime code) inside the synchronous test, no completion arrived within 5 s, with or without a window,
  a flow layout or a layout pass, and all three arrive in the asserted order once the test is async
  (the main-queue rule recorded for group D above).
- `CollectionViewTests.cellNodeLayoutAttributes` scrolls to the item after the last visible index path
  instead of `IndexPath(item: nodeBatch1.count, section: 0)`. Evidence: the upstream index relied on
  fewer than 10 `ASTextCellNode`s fitting on the 480 pt screen; the 20 pt `TestTextCellNode`s (with
  the 100 pt header and 10 pt line spacing) show exactly the 10 items of section 0, so the upstream
  index was item 10 of a 10-item section and `scrollToItem` hit the invalid-index-path assertion
  (upstream `validateIndexPath:` asserts too).
- `CollectionViewTests` initial range bounds helper sets `contentInsetAdjustmentBehavior = .never` on
  the collection view. Evidence: the iOS 26.5 iPhone 17 simulator gives the test window a 62 pt top
  safe area (`adjustedContentInset.top == 62`, `contentOffset.y == -62`), so the preload range
  (bounds plus two leading screens) ended at 1378 pt and the preloaded item frames spanned 1280 pt,
  below the 1296 pt the ±10 % tolerance allows; without the inset (upstream's environment) the range
  starts at the content top. Same remedy as the gallery tests above.

## Open issues

- KimeDisplay: nothing required. KimeLists uses package API (`recursivelySetInterfaceState`,
  `pendingInterfaceState`, `enterHierarchyState`, `propagateTraitCollection`) and overrides
  `rootNodeDidInvalidateSize` / `layoutTransitionMeasurementDidFinish`.
- KimeData: `HierarchyChangeSetError` is package; KimeLists wraps it in the public
  `InvalidBatchUpdateError`. Making it public would let clients switch on the reason (a request,
  not a requirement). `CollectionLayoutState(context:layout:element:isMeasured:)` and
  `takeUnmeasuredLayoutAttributes` can stay package. Cache eviction by owner (a KimeData open issue)
  is handled by each `CollectionLayout` owning its own `CollectionLayoutCache`.
- KimeLayout: nothing required.
- KimeNodes: `ASTextCellNode` deferred until KimeNodes' text node exists (tests use `TestTextCellNode`);
  `ASEditableTextNode` in `TableViewTests.tableViewReloadDoesReloadIfEditableTextNodeIsFirstResponder`
  is stood in by a `UITextView`-backed `DisplayNode`; translate back once KimeNodes lands.
- KimeControllers: use `RangeModeUpdating.updateCurrentRange(with:)` (public, adopted by
  `CollectionNode` and `TableNode`) to force `.minimum` while a controller is off screen (upstream
  `ASRangeControllerUpdateRangeProtocol`); `CellNodeVisibilityObserving` for cell visibility;
  `PagerNode.allowsAutomaticInsetsAdjustment` for inset handling.
- `ScrollDirectionTracker.scrollDirection(forVelocity:)` takes UIKit's release velocity (positive =
  offset growing), the opposite sign of upstream's pan-gesture input.
- `TableViewForwarder` / `CollectionViewForwarder` send data-source-flavoured forwarded selectors
  (titles, editing commits, section index, prefetching) to `dataSourceTarget` when it implements
  them, otherwise to `target`; delegate ones to `target`. The prefetching callbacks reach UIKit only if
  C/T install the forwarder as `prefetchDataSource`.
- Range mode for later updates (decided in the D impl pass): upstream exactly — automatic changes only after `RangeController.contentHasBeenScrolled` (new package property). C and T must set it in `scrollViewWillBeginDragging` together with `updateCurrentRange(with: .full)` (upstream `ASCollectionView`/`ASTableView`).
- Forwarders forward an explicit selector list (D impl pass: every non-deprecated UIKit callback, see "Forwarding objects"); upstream forwarded every non-intercepted selector, so deprecated callbacks and drag-and-drop methods implemented on the list delegate are no longer delivered (tests pin this).
- Range debug overlay: KimeControllers installs `RangeController.debugObserver`; C and T call `RangeController.layoutDebugOverlayIfNeeded()` from the node's `layout()` (upstream `-[ASCollectionNode layout]` / `-[ASTableNode layout]`).
- `ListConcurrencyStressTests`, `CellVisibilityScrollEventTests`, the five node tests of `InvalidBatchUpdateTests`, all `ListAsyncAPITests` but the three `coordinator…` tests and the two pager tests of `DelegateForwarderTests` need the real collection/table/pager nodes, which groups C and T implemented; they run in the normal gate. (The D gate, which predates C and T, ran test by test without them, with `DataRangeConcurrencyStressTests` as its TSan check.) `ListAsyncAPITests.reloadDataCompletionForm` used to spin the run loop for a completion the data controller delivers through `MainThread.perform` from the editing queue (the main queue), so it timed out after 10 s and made concurrently running async tests miss their `waitUntil` deadlines; it is now `async` and waits with `waitUntil`.
- Empty hosted list: tests assume `forceCheckForBatchFetching()` starts a fetch (content smaller than the viewport).
- Impl pass: `setSelectedFromUIKit(_:)` must go through the overridable `isSelected` setter (upstream `__setSelectedFromUIKit:`); `CollectionViewTests.selection` relies on it.
- Single edits outside a batch must report to `invalidUpdateHandler` by the time `waitUntilAllUpdatesAreProcessed()` returns.
- `UICollectionViewTests` fake layout does not override `layoutAttributesForSupplementaryView(ofKind:at:)` (faithful to upstream's partial mock); if iOS 26 UIKit does not fall back to its cache, that assertion fails for UIKit reasons. Group C: it passes on iOS 26.5.
- Group C impl pass decisions:
  - API changes: `CollectionView.dataController` is a `package private(set) lazy var` (created in
    init with the view as its source, which needs `self`); `CollectionLayout.measureElements` is
    `nonisolated` (it runs on the editing queue); `PagerNode` conforms to
    `GalleryLayoutPropertiesProviding` (public; supplies the page size to `init(usingAsyncCollectionLayout:)`,
    upstream `ASPagerNode`'s conformance). Package additions on `CollectionView`:
    `waitUntilAllUpdatesAreCommitted`, `registerSupplementaryNodeOfKind`, `effectiveLayoutInspector`,
    `convertIndexPathFromCollectionNode(_:waitingIfNeeded:)`, `convertIndexPathToCollectionNode`,
    `isReorderingInteractively`, `superMoveItem`; on `CollectionNode`: `handleInvalidBatchUpdate`; on
    `CollectionViewCell`/`CollectionReusableView`: `updateLayoutAttributes(_:)`. Removed: the
    skeleton's `CollectionView.baseTraitCollectionDidChange` hook (upstream had no override).
    Added overrides: `CollectionNode.layout()` (debug overlay), `PagerFlowLayout.prepare()` and
    `invalidationContext(forBoundsChange:)` (upstream).
  - Bounds changes: `CollectionView`'s layer class is `CollectionViewLayer` (a `DisplayLayer`), whose
    `bounds` setter tells the view before UICollectionView prepares the new layout (upstream
    `-layer:didChangeBoundsWithOldValue:newValue:` from `_ASDisplayLayer`); a change of the
    non-scrolling dimension relayouts every item (`thatNodeCalculatedSizesAreUpdatedBeforeFirstPrepareLayoutAfterRotation`).
  - Batch fetching: the check scheduled after a batch update waits for the running fetch task and
    then checks only if the fetch completed (not cancelled). Upstream's fetch completed its context
    synchronously inside the batch completion that scheduled the check; an async fetch returns after
    it, so an immediate check saw the fetch in flight and fetching stopped after one batch.
  - Supplementary views clear their layout attributes in `didEndDisplayingSupplementaryView` (upstream
    relied on `prepareForReuse`, which iOS 26 calls at the next dequeue).
  - `nodeConstrainedSize(forScrollDirection:collectionViewSize:)` uses `.infinity` along the scroll
    axis (upstream `CGFLOAT_MAX`): `TestTextCellNode` and Kime layout treat only `.infinity` as
    unconstrained. The minimum is zero, as upstream (the doc comment was corrected).
  - The default layout inspector is kept strongly in `defaultLayoutInspector`; a pending inspector set
    before load is kept the same way after load (upstream's pending state held it strongly).
- A list delegate that also adopts `UIScrollViewDelegate`/`UITableViewDelegate` (interop) gets "non-@objc default does not satisfy optional requirement" warnings for the four `ListScrollDelegate` defaults; it must implement them explicitly. Revisit in the impl pass.
- Row size range upper bound: tests expect upstream's `CGFLOAT_MAX` (`.greatestFiniteMagnitude`), not `.infinity`.
- `testThatInitialDataLoadHappensInOneShot` assumes loading the view does not call `super.reloadData()` before the log is enabled.
