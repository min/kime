# Kime coverage audit

Audit of the eight module ledgers against upstream Texture (`d8aa8c7`) and against the code on
`main` at `10ee9d3`. It covers static analysis and reading only. The simulator suites were not run
for this audit.

To reproduce the numbers, run `scripts/audit.sh`. Add `--brief` for counts only, `--files` for the
module and status of each upstream file, or `--tests` for the same per upstream test. The script
exits 1 while an upstream file or an enabled upstream test is named in no ledger. It exited 1 at
the time of the audit because of the unrecorded files in [Gaps](#gaps) (G1); since G1–G5 were
resolved it exits 0.

## Headline

- **Upstream sources:** 404 of 404 files are accounted for, and all 404 have a row in some ledger's
  Sources table:
  - 347 ported, 26 adapted, 1 partial, 30 dropped.
  - At the time of the audit 8 had no row (build plumbing, out-of-scope IGListKit glue, helpers
    absorbed into other files, and `CoreGraphics+ASConvenience.h`, whose functions were inlined).
    G1 added their rows.
- **Upstream tests:** 680 test methods (661 enabled, 19 disabled upstream). All 680 have a ledger row:
  - 309 ported, 334 adapted, 37 dropped.
  - At the time of the audit 3 disabled-upstream methods had no row (G2), and one enabled test,
    `ASDisplayNodeTests.testResponderMethodsBehavior`, had been handed from KimeDisplay to KimeNodes
    and never picked up (G3). Both are resolved; no enabled test is lost.
- **Swift tests:** 1583 `@Test` functions:
  - 665 `// upstream:` markers and 932 `// new:` markers. A test can carry more than one marker.
  - 22 tests and 1 suite are `.disabled`, all because upstream disabled or skipped them.
- **Code checks:**
  - `unimplemented()` is never called. It appears only in its own definition.
  - There are 5 unsafe escapes, all on the approved allow-list, plus one Apple-framework
    `@preconcurrency import`.
  - All 20 targets build in Swift 6 language mode.
  - The client conformance target is clean.
  - There are 7 TODO/FIXME comments, all carried over from upstream.

## Summary table

Upstream files are counted once each. A file goes to the module whose Sources table gives it the best
status (ported > adapted > partial > dropped > moved), and to the first module in dependency order
on a tie. Upstream tests are counted the same way. "New" is the number of `// new:` markers in the
target. "Swift" is the target's `@Test` count.

| Module | Files ported | adapted | partial | dropped | Tests ported | adapted | dropped | New | Swift | `.disabled` |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| KimeCore | 36 | – | – | 9 | 34 | 6 | 8 | 67 | 107 | 0 |
| KimeLayout | 47 | – | – | 5 | 12 | 84 | 12 | 41 | 142 | 0 |
| KimeData | 52 | – | – | – | 14 | 3 | – | 198 | 215 | 0 |
| KimeText | 50 | 2 | – | – | 19 | 5 | – | 156 | 180 | 0 |
| KimeDisplay | 56 | – | – | 2 | 90 | 100 | 14 | 128 | 319 | 7 |
| KimeNodes | 56 | – | 1 | 4 | 111 | 54 | 2 | 139 | 304 | 7 + 1 suite |
| KimeLists | 24 | 24 | – | 8 | 24 | 80 | 1 | 126 | 232 | 8 |
| KimeControllers | 26 | – | – | 2 | 5 | 2 | – | 77 | 84 | 0 |
| **Total** | **347** | **26** | **1** | **30** | **309** | **334** | **37** | **932** | **1583** | **22 + 1** |

"Moved" rows always resolve to the module that took the file. No upstream file is left as moved
only. KimeData's four moved test rows (thrash view tests) are ported in KimeLists, and KimeLayout's
four moved baseline tests are adapted in KimeNodes, as is KimeDisplay's moved
`testResponderMethodsBehavior`. Raw row counts per ledger, including the moved
rows, are in section 4 of the script output.

## Totals against upstream

| | Upstream | Accounted for | Ported | Adapted | Partial | Dropped | Not recorded |
|---|---:|---:|---:|---:|---:|---:|---:|
| Source files (`Source/**`: 230 `.h`, 172 `.mm`, modulemap, Info.plist) | 404 | 404 | 347 | 26 | 1 | 30 | 0 (8 before G1) |
| Test methods, enabled | 661 | 661 | 303 | 326 | – | 32 | 0 |
| Test methods, disabled upstream | 19 | 19 | 6 | 8 | – | 5 | 0 (3 before G2) |
| **Test methods, total** | **680** | **680** | **309** | **334** | – | **37** | **0** |

The brief's "about 679" upstream tests is 680 by this count, which takes every argument-less
`- (void)…test…` method in `Tests/*.m` and `Tests/*.mm`. The three disabled methods that had no row
now have `dropped` rows (G2).

## Gaps

| # | Gap | Finding | Recommendation |
|---|---|---|---|
| G1 (resolved) | 8 upstream files have no Sources row | **`AsyncDisplayKit.h`**, **`AsyncDisplayKit.modulemap`** and **`Info.plist`** are the umbrella header and build plumbing; the replacement is the `Kime` umbrella target. **`ASSectionController.h`** and **`ASSupplementaryNodeSource.h`** are used only by the IGListKit glue (`ASIGListAdapterBasedDataSource`, `AsyncDisplayKit+IGListKitMethods`), so they are out of scope by decision. **`ASBlockTypes.h`** became `CellNodeBlock` (KimeLists) and the `isCancelled` closures (KimeDisplay, KimeText). **`_ASScopeTimer.h`** is absorbed into `PerformanceMeasurementOptions` timing (KimeDisplay `DisplayNodeLayout.swift`). **`CoreGraphics+ASConvenience.h`**: its functions were inlined. `ASCGFloatFromString` is in `Dimension` parsing, `CGSizeEqualToSizeWithIn` is inlined in `CollectionView`'s presented-size check and in a test helper (`textTestSizesEqual`), and `CGFLOAT_EPSILON` is stdlib. | Add one row per file: plumbing → dropped (KimeCore); the two IGListKit protocols → dropped (KimeLists, beside the other IGListKit rows); `ASBlockTypes.h` → ported (KimeLists); `_ASScopeTimer.h` → ported into the performance measurement (KimeDisplay); `CoreGraphics+ASConvenience.h` → dropped, helpers inlined (KimeLayout). |
| G2 (resolved) | 3 disabled-upstream tests have no Tests row | `ASDisplayNodeTests._testThatHavingTheSameNodeTwiceInALayoutSpecCausesExceptionOnLayoutCalculation` and `ASDisplayNodeTests.DISABLED_testThatItIsAllowedToRetrieveDebugDescriptionIncludingVCOffMainThread` are not mentioned anywhere. `ASUICollectionViewTests._testThatIssuingAnUpdateBeforeInitialReloadIsUnacceptable` is explained in prose (KimeLists.md § Tests, which names the file wrongly as ASCollectionViewTests) and in a comment in `UICollectionViewTests.swift`. | Add `dropped` rows to KimeDisplay.md: the first expected an ObjC exception (a trap in Kime, which cannot be tested without exit tests); the second is disabled upstream. Correct the file name in KimeLists.md. |
| G3 (resolved) | One enabled test lost in a hand-off | KimeDisplay drops `ASDisplayNodeTests.testResponderMethodsBehavior` as "belongs to KimeNodes (ASEditableTextNode forwards responder methods to its UITextView)". The KimeNodes ledger and tests do not contain it. | Port it into `EditableTextNodeTests` (become/resign first responder through the node reaches the text view) and change the KimeDisplay row to `moved to KimeNodes`. |
| G4 (resolved) | AssetsLibrary branch dropped silently | `ASMultiplexImageNode.mm` loaded `assets-library://` URLs through `ALAssetsLibrary`. Kime has no such branch, which CONVENTIONS allows (AssetsLibrary is not ported), but KimeNodes.md does not record it. Such URLs now go to the downloader and fail there. | Add a note to the `ASMultiplexImageNode` row. |
| G5 (resolved) | Stale prose in ledgers | Status cells were corrected (see [Ledger fixes](#ledger-fixes-made-by-this-audit)). The following prose still describes the spec pass: KimeNodes.md intro ("This is a spec pass: the bodies call `unimplemented()`"); KimeNodes.md `ASButtonNode` row ("Not run yet: needs T and I"); KimeNodes.md § Test changes ("None yet"); KimeLists.md intro ("This is the spec pass: every body is `unimplemented()`"); KimeDisplay.md § Open issues "Implementation status" ("Stubs left for the next agents"); KimeNodes.md § Group C impl status (ButtonNode tests "trap … until T and I are merged"); KimeLists.md § Open issues (suites "trap in `unimplemented()` until groups C and T land"). | Each owner deletes or rewrites these sentences. They are not substance, but they contradict the code. |
| G6 | Trap-based behaviour untested on the simulator | Exit tests exist only on macOS, so the iOS modules drop every upstream test of a trapping assertion: 9 in KimeDisplay and 1 in KimeNodes. The host modules keep theirs (36 exit-test expectations in KimeCore, KimeLayout and KimeData). | Accept, or move the checks behind `NonFatalAssertion` where upstream recovered. KimeDisplay.md already requires this for recoverable checks. |
| G7 | tvOS is built but not tested | The whole-package gate builds for the generic tvOS simulator. No test runs there. `ASImageNode+tvOS.mm` is partial and `ASControlNode+tvOS.mm` lacks focus callbacks, because DisplayNode has no focus hooks. | Add open focus hooks to DisplayNode/DisplayView (see O-N3) and a tvOS test run, or document tvOS as build-only. |

**Resolved:**

- **G1:** added Sources rows for the 8 files: `AsyncDisplayKit.h`, `AsyncDisplayKit.modulemap` and `Info.plist` dropped (KimeCore); `ASSectionController.h` and `ASSupplementaryNodeSource.h` dropped beside the other IGListKit rows and `ASBlockTypes.h` ported as `CellNodeBlock` (KimeLists); `_ASScopeTimer.h` ported into the performance measurement (KimeDisplay); `CoreGraphics+ASConvenience.h` dropped, helpers inlined (KimeLayout).
- **G2:** added the two `dropped` `ASDisplayNodeTests` rows to KimeDisplay.md, corrected the file name to `ASUICollectionViewTests` in KimeLists.md and gave `_testThatIssuingAnUpdateBeforeInitialReloadIsUnacceptable` a `dropped` row there.
- **G3:** ported as `EditableTextNodeTests.responderMethodsBehavior` (adapted: UIKit's `isFirstResponder` of the text view and of the node's view instead of the window's private `firstResponder`); it passed without a source change. The KimeDisplay row is now `moved to KimeNodes`.
- **G4:** the `ASMultiplexImageNode` row in KimeNodes.md records the dropped AssetsLibrary branch.
- **G5:** the listed spec-pass sentences in KimeNodes.md, KimeLists.md and KimeDisplay.md were rewritten or deleted to describe the implemented code; no decision or reason changed.

## Ledger fixes made by this audit

Made in a separate commit headed "Ledger fixes:". Each fix corrects a status or a name and leaves
the substance unchanged.

- **KimeDisplay.md § Sources:** 15 rows still said `skeleton` for the kernel files, which the kernel
  impl pass implemented. The status is now `ported`. The rows:
  - `ASDisplayNode.h / .mm` (×3 rows) and `ASDisplayNode+Subclasses.h`;
  - `ASDisplayNode+Beta.h`, `ASDisplayNode+InterfaceState.h`, `ASDisplayNodeInternal.h` and
    `ASDisplayNode+FrameworkPrivate.h`;
  - `ASDisplayNode+UIViewBridge.mm`, `_ASPendingState`, `ASPendingStateController` and
    `_ASDisplayView`;
  - `UIView+ASConvenience.h`, `ASMainThreadDeallocation` and `ASInternalHelpers`
    (`ASInitializeFrameworkMainThread`).
- **KimeDisplay.md:** `_ASTransitionContext.h / .m` → `.h / .mm` (the upstream file is `.mm`).
- **KimeLayout.md:** the `testAlignItemsAndJustifyContentRestrictions…` row named an empty Swift test
  (`StackLayoutSpecSnapshotTests.`). It now names the test that exists.

## Dropped items, by reason

### Sources (30 files dropped, plus parts of ported files)

**Build plumbing (G1):** `AsyncDisplayKit.h`, `AsyncDisplayKit.modulemap`, `Info.plist` (KimeCore.md
§ Sources). The `Kime` umbrella target replaces the umbrella header.

**Helpers inlined (G1):** `Details/CoreGraphics+ASConvenience.h` (KimeLayout.md § Sources).

**Out of scope by decision (CONVENTIONS):**

- Yoga:
  - `Layout/ASYogaUtilities.h/.mm` (KimeLayout.md § Sources)
  - `ASDisplayNode+Yoga.h/.mm` (KimeDisplay.md § Sources)
  - `ASButtonNode+Yoga.h/.mm` (KimeNodes.md § Sources)
  - Yoga style properties on `ASLayoutElementStyle` (KimeLayout)
  - `nodeWillCalculateLayout` and the `CalcLayoutThatFits`/`CalcSizeThatFits` flags, which only
    Yoga read (KimeDisplay.md § Design)
- IGListKit:
  - `IGListAdapter+AsyncDisplayKit.h/.mm`
  - `Private/ASIGListAdapterBasedDataSource.h/.mm`
  - `AsyncDisplayKit+IGListKitMethods.h/.mm`
  - `Layout/ASLayout+IGListDiffKit.h/.mm`
  - `ASSectionController.h`, `ASSupplementaryNodeSource.h` (recorded by G1).
  - Source: KimeLists.md and KimeLayout.md § Sources.
- PINRemoteImage: `Details/ASPINRemoteImageDownloader.h/.mm` (KimeNodes.md § Sources).
- AssetsLibrary: the `assets-library://` branch of `ASMultiplexImageNode` (KimeNodes.md § Sources, recorded by G4).

**ObjC-runtime-only mechanisms (forbidden by CONVENTIONS):**

- `Details/ASWeakProxy.h/.mm` (NSProxy) → `WeakReference` plus explicit forwarders (KimeCore).
- `ASSubclassOverrides*Selector`, `ASReplaceMethodWithBlock`, `ASGetClassFromType` (KimeCore), and
  the override-detection half of `ASInternalHelpers` (KimeDisplay).
- The `ASDisplayNodeMethodOverrides` flags, `baseDidInit`/`baseWillDealloc` and
  `checkResponderCompatibility` (KimeDisplay.md § `ASDisplayNodeMethodOverrides` replacement).
- `ASExperimentalTextNode` class swizzling (KimeNodes.md § Sources, "TextExperiment").
- `ASDelegateProxy` `forwardingTargetForSelector:` → explicit forwarders. Adapted, not dropped
  (KimeLists).
- `canPerformAction`'s `respondsToSelector:` and `forwardingTargetForSelector:` to the node
  (KimeDisplay.md § Open issues, group A).
- `ASCollections.h/.mm` (ARC retain-count transfer; KimeCore, and KimeLists also lists it).

**Superseded by Swift, the standard library or Synchronization:**

- `ASThread.h` locks, guards and macros, `ASLocking` Foundation-lock categories,
  `ASAbstractRunLoopQueue`, `ASCreatePointerBasedMutableSet`, the `ASAssert` macros, most of
  `ASBaseDefines.h`, `Base/ASAvailability.h` and `Base/ASEqualityHelpers.h` (KimeCore.md § Sources).
- `AS::map` / `AS::filter` (KimeLayout).
- `ASTwoDimensionalArrayDeepMutableCopy`, the weak-valued page table and `+elementToLayoutAttributesTable`
  (KimeData).
- The ~90 `as_` attribute accessors of `NSAttributedString+ASText` (KimeText, adapted).

**Debug and instrumentation:**

- `Private/ASDisplayNode+DebugTiming.h/.mm` (KimeControllers.md § Sources). KimeDisplay did not claim
  it; the ledger says it belongs in KimeDisplay if wanted.
- `os_activity` / `os_log` tracing in the run loop queue, the change sets and the navigation
  controller.
- Change-set descriptions (KimeData).

**Deprecated UIKit API and OS-version branches (iOS 26 only):**

- The standalone `ASCollectionView`/`ASTableView` initialisers and the deprecated view-level API,
  the deprecated `CellLayoutMode` flags, and the deprecated `collectionView:`/`tableView:` data
  source and delegate methods (KimeLists.md § Behaviour changes).
- `traitCollectionDidChange` → `registerForTraitChanges` (KimeLists, KimeControllers).
- `didRotateFromInterfaceOrientation:`, `overrideDisplayTraitsWithWindowSize` and
  `_updateNodeFallbackSafeArea` (dead code) (KimeControllers.md § Design).
- `MKPinAnnotationView` → SF Symbol pin (KimeNodes).
- `kCTParagraphStyleSpecifierLineSpacing`, `kCTCharacterShapeAttributeName`, pre-iOS 9 font
  fallbacks, and `UIGraphicsBeginImageContext` (KimeText.md § Behaviour changes).
- `FetchData`/`ClearFetchedData` (KimeDisplay).
- `ASTraitCollection` object and `ASTraitEnvironment` → `TraitCollection` value (KimeLayout,
  KimeDisplay).

**Not ported, partial or left out:**

- `tvOS/ASImageNode+tvOS.mm`: only `isDefaultFocusAppearance` is kept. The `ASControlNode+tvOS`
  focus callbacks are missing too (KimeNodes.md § Group C).
- `ASPanningOverriddenUITextView` (KimeNodes.md § Open issues).
- Photos requests no longer use the 10-wide `NSOperationQueue` or synchronous loading
  (KimeNodes.md § Group I).
- `AVPlayerItem.newErrorLogEntryNotification`, which upstream only logged (KimeNodes.md § Group V).
- CALayer attachment content, text-highlight tap and long-press actions, and `userInfo` (KimeText.md
  § Behaviour changes).
- The NSAttributedString fast path of `ASTextKitRenderer`, permanently disabled upstream (KimeText).

### Tests (37 dropped)

| Reason | Count | Tests |
|---|---:|---|
| Performance comparisons compiled out upstream (`RUN_LOCK_PERF_TESTS`) | 6 | `ASRecursiveUnfairLockTests.testNoLock{Contested,Uncontested}`, `.testPlainUnfairLock{Contested,Uncontested}`, `.testRecursiveMutex{Contested,Uncontested}` |
| True by construction in Swift | 1 | `ASRecursiveUnfairLockTests.testTheAtomicIsLockFree` |
| Tests a dropped ARC/C++ helper | 13 | `ASCollectionsTests.testTransferArray`; `ASLayoutSpecUtilitiesTests.testMap*` (7), `.testFilter*` (5) |
| Trapping assertion; exit tests unavailable on iOS | 10 | `ASDisplayNodeTests.testThatOnDidLoadThrowsIfCalledOnLoadedOffMain`, `.testThatRasterizingWrapperNodesIsNotAllowed`; `ASDisplayNodeAppearanceTests.testPreventManualAppearanceMethods`; `ASBridgedPropertiesTests.testThatReadingABridged{View,Layer}PropertyInBackgroundThrowsAnException`; `ASDisplayNodeLayoutTests.testNotAllow{Adding,Modifying}SubnodesInLayoutSpecThatFits`, `.testThatLayout{With,CreatedWith}InvalidSizeCausesException`; `ASMultiplexImageNodeTests.testThatSettingAnImageExternallyWillThrow` |
| Misuse now rejected by the compiler (`@MainActor`) | 1 | `ASBridgedPropertiesTests.testThatFlushingTheControllerInBackgroundThrows` |
| Disabled upstream and contrary to a Kime decision | 2 | `ASBridgedPropertiesTests.DISABLED_testThatDirtyNodesAreNotRetained` (nodes held strongly until flushed), `ASLayoutEngineTests.DISABLE_testASetNeedsLayoutInterferingWithTheCurrentTransition` |
| ObjC runtime (class swizzling) | 1 | `ASTextNodeTests.testThatTheExperimentWorksCorrectly` |
| Disabled upstream and not translated (G2) | 3 | `ASDisplayNodeTests._testThatHavingTheSameNodeTwiceInALayoutSpecCausesExceptionOnLayoutCalculation` (expected an ObjC exception; a trap in Kime), `ASDisplayNodeTests.DISABLED_testThatItIsAllowedToRetrieveDebugDescriptionIncludingVCOffMainThread`, `ASUICollectionViewTests._testThatIssuingAnUpdateBeforeInitialReloadIsUnacceptable` (expected an ObjC exception from UIKit) |
| **Total** | **37** | |

Each dropped test that belongs to a Swift suite also has an `// upstream: …` line followed by a
`// Dropped: …` comment in that suite, so the reason sits next to the code.

## Deviations from upstream behaviour

This is the list for review. Each line gives one deviation and points to the ledger section that
records it.

### KimeCore

- `LockSet` back-off blocks on the contended lock instead of spinning with `sched_yield`; the 32-lock limit and nil skipping are dropped. (KimeCore.md § Sources, `ASLocking.h`)
- `IntegerMap` equality tells the identity map, the empty map and a fresh map apart (upstream treated them as equal). (§ Sources, `ASIntegerMap`)
- `ConfigurationManager.activate` always reads the configuration, so one installed late takes effect (upstream cached it per call site). (§ Sources, `ASConfigurationInternal`)
- The non-fatal assertion fires its debug assert only when no handler is installed; the hook moved from `ASDisplayNode` to `NonFatalAssertion.handler`. (§ Sources, `ASAssert`)
- `RecursiveUnfairLock` tracks ownership in every build (upstream: assertion builds only). (§ Sources, `ASThread.h`)
- `RunLoopQueue` handlers and `deinit`s may re-enqueue without deadlock; the handler runs after unlocking. (§ Sources, `ASRunLoopQueue`)
- `ParallelDispatch.apply` with `threadCount == 0` runs at the caller's QoS. (§ Sources, `ASDispatch`)
- `WeakMap` is internally synchronised (upstream was not). (§ Sources, `ASWeakMap`)
- `MainSerialQueue.description` is dropped (upstream's version was buggy). (§ Sources)

### KimeLayout

- `Layout` is a value type: reuse is checked by value equality, a root layout's `frame` sits at the origin without asserting, and flattening copies layouts instead of re-running the initialiser. (KimeLayout.md § Sources, `ASLayout`)
- `minSize`/`maxSize` gained getters, and the style delegate receives a `Property` enum instead of a name string. (§ Sources, `ASLayoutElement`; § Test changes)
- Concurrent stack measurement re-establishes `ScreenScale` in each worker. Same result as serial. (§ Sources, `ASStackLayoutSpec`)

### KimeData

- `HierarchyChangeSet` computes its mappings eagerly in `markCompleted` from the original section changes, throws typed errors instead of asserting (the caller decides), and checks that every change has the type of the first. (KimeData.md § Sources; § Impl-pass behaviour notes)
- Empty index sets are ignored; reload-and-delete of the same section is an error case; `sectionMapping` is `.empty` after `reloadData()`. (§ Sources, `_ASHierarchyChangeSet`)
- `differenceDetectingMoves` takes moves from the earliest remaining old occurrence (upstream: hash-map order). (§ Impl-pass behaviour notes)
- `PageCoordinate` clamps page indexes and returns `[]` for an empty page size; both cases were undefined upstream. (§ Impl-pass behaviour notes)
- `elementsToMeasure` returns an element that spans several pages once (upstream could measure it twice). (§ Impl-pass behaviour notes)
- `ElementMap.numberOfItems(inSection:)` returns 0 out of bounds without asserting. `Section` equality is by `sectionID`. Out-of-bounds two-dimensional deletes are skipped silently. (§ Sources)
- `CollectionLayoutCache` evicts only when the owner asks, because maps are values. (§ Sources; § Open issues)

### KimeText

- Line-position modifiers run after `index`/`row` are assigned (upstream's simple modifier stacked lines on row 0). (KimeText.md § Behaviour changes)
- CoreText layout:
  - vertical form extends to the left and stays inside the container;
  - the truncation check uses `NSMaxRange(range)`;
  - a first line past the constraint gives an empty layout;
  - row-count truncation handles split rows;
  - rows are clamped;
  - `textBoundingRect` is computed after the modifier;
  - vertical rotate ranges use the intended mode;
  - the default token uses the 0.9× system font;
  - a strikethrough's shadow uses its own style.

  (§ Behaviour changes, "CoreText layout deviations")
- Sentinels become optionals; CALayer attachments, highlight actions and `userInfo` are dropped. (§ Behaviour changes)
- Line attachment rects move with a modifier-moved line. (§ Sources, `ASTextLine`)
- `TextLayoutCache` does not cache failed layouts. (§ Sources, `ASTextNode2.mm` cache)
- The word kerner changes only spaces marked for kerning; the space-width cache is dropped. (§ Sources, `ASTextNodeWordKerner`)
- The font-size adjuster no longer scales coalesced runs twice; the sizing stack is rebuilt per measurement. (§ Sources, `ASTextKitFontSizeAdjuster`)
- `lineCount` counts laid-out line fragments only. (§ Sources, `ASTextKitRenderer`)
- `frame(for:)` returns external coordinates and `.null` for out-of-range ranges. (§ Sources, `+Positioning`)
- An entity's range is the entity attribute's effective range. (§ Sources, `+TextChecking`)
- `firstVisibleRange` is `{0, 0}` when nothing is visible; the tail truncater holds its context strongly. (§ Sources, `ASTextKitTailTruncater`)
- `setAttributes` with an empty dictionary clears the range. (§ Sources, `ASMutableAttributedStringBuilder`)
- The emoji attachment always uses image content. (§ Sources, `NSAttributedString+ASText`)
- `HighlightOverlayLayer.defaultAction(forKey:)` returns nil (upstream `NSNull`), with the same effect. (§ Sources)
- TextKit components make their own TextKit-1 text view. (§ Sources, `ASTextKitComponents`)

### KimeDisplay

- `DisplayNode` is a `@MainActor` class with nonisolated members: subclass `var`s are main-actor state, and custom initialisers are `nonisolated init`. (KimeDisplay.md § Design, Isolation; § Behaviour changes)
- The default touch hooks forward to the next responder (upstream: a no-op, called only when overridden). (§ `ASDisplayNodeMethodOverrides` replacement; § Behaviour changes)
- The responder-compatibility check is gone. (§ Behaviour changes)
- `PendingStateController` holds dirty nodes strongly until it flushes. (§ Behaviour changes)
- Unlimited interface-state delegates (upstream: 4). (§ Design, Other decisions)
- Subnode moves are atomic across every involved node (`LockSet`), with a per-node `moveLock`. (§ Kernel deviations)
- `calculatedLayout` returns the pending layout while it is valid. (§ Group L deviations)
- `willCalculateLayout(_:)` is called before every calculation (upstream: Yoga path only). (§ Group L deviations)
- The `automaticallyManagesSubnodes` toggle during transition measurement is dropped. (§ Group L deviations)
- `transitionLayout(to:animated:) async` resumes only when the context completes. (§ Group L deviations)
- `cancelLayoutTransition` leaves `isTransitioningLayout == false` at once. (§ Open issues, Tests)
- Transaction completions run on the main run loop, not the main queue. (§ Group D deviations)
- Precomposited corners are drawn at node size with the radius in points, punched once; there are none inside a rasterizing ancestor. (§ Group D deviations)
- Display callbacks are called for rasterized subnodes; the background is set on a style change for view-backed nodes too. (§ Group D deviations)
- `placeholderImage()` is called outside the instance lock. (§ Group D deviations)
- `gestureRecognizerShouldBegin` follows upstream; `canPerformAction` has no `respondsToSelector:`; `DisplayLayer.debugDescription` returns its `description`. (§ Open issues, Implementation status A)
- Main-thread deallocation drops the ivar scanning and `needsMainThreadDeallocation` heuristics. (§ Design, Other decisions)

### KimeNodes

- `ImageNode`: setting an image of a different size invalidates the calculated layout. (KimeNodes.md § Sources, `ASImageNode`)
- `MultiplexImageNode` does not restart a running load on preload or display; delegate calls are main-actor and come after `loadedImageIdentifier` is published. (§ Sources; § Test changes, integrator)
- `BasicImageDownloader` reports `.httpStatus` / `.undecodableData` errors (upstream: nil image) and shares one task per URL. (§ Sources, `ASBasicImageDownloader`)
- `NetworkImageNode`:
  - delegate callbacks always on main (`useMainThreadDelegateCallbacks` dropped);
  - quality and progress set under the lock;
  - a finished load is dropped once the node has left the preload range.

  (§ Design, Delegates; § Group I)
- `animatedImageSet` arrives through `DispatchQueue.main.async` (upstream `CFRunLoopPerformBlock`). (§ Sources, `ASImageNode+AnimatedImage`)
- Image loading redesign: loaders get the node's size, scale and content mode and caches are keyed by request (two sizes of one URL are two entries); every load reports its source; retries only per `retryPolicy` (default none; `shouldRetryImageDownload` removed); animated frames are decoded ahead off the main thread, playback holds on an undecoded frame, the frame index at the end of the loop is the last frame (upstream `frameCount`), animated loads get a delegate callback and memory hits can be animated; a grown network image node loads a larger image; multiplex nodes show animated covers; `BasicImageDownloader` downsamples and plays GIF / APNG. (KimeNodes.md § Design, Image loading)
- `ControlNode`: `cancelTracking(with:)` is now called (upstream never called it); closure and stream APIs share the target-action table. (§ Decisions the implementation pass must keep; § Group C)
- `ButtonNode` subnodes are created eagerly. (§ Sources, `ASButtonNode`)
- `ScrollNode.layout()` no longer logs. (§ Group C)
- `TextNode` (CoreText) computes `rects`, `highlightRects`, `frame(for:)`, `trailingRect`, `lineCount` and `placeholderImage`, which upstream left unimplemented. (§ Sources, `ASTextNode2`)
- `TextKitTextNode`:
  - caches only its last renderer;
  - no `setNeedsDisplay` in measurement;
  - link-highlight candidates are filtered on main;
  - the long-press target is a separate object.

  (§ Sources; § Group T)
- Highlighting needs a `HighlightOverlayHost` layer (upstream: any layer). (§ Open issues; § Group T)
- `VideoNode`: notifications are handled on a main-actor task, so they are asynchronous; `.failed` fails `playWhenReady` waiters. (§ Design, Video; § Group V)
- `VideoPlayerNode`: custom controls cannot follow upstream's "both delegate methods implemented" rule; off-main layout uses the last cached spec. (§ Group V)
- `MapNode`: snapshots need a measured non-zero size; the default pin is an SF Symbol. (§ Group V; § Sources)
- tvOS focus effects and focus callbacks are not ported. (§ Sources; § Group C)
- `EditableTextNode`: traits read off main return the last value set through the node. (§ Group T)

### KimeLists

- `CellNode` UIKit-object properties are main-actor (upstream: any thread under the lock). (KimeLists.md § Design, Isolation)
- Forwarders forward an explicit list of non-deprecated UIKit callbacks, so deprecated and drag-and-drop methods on the list delegate are no longer delivered. (§ Forwarding objects; § Open issues)
- Invalid batch updates trap unless `invalidUpdateHandler` is set; the async API throws `InvalidBatchUpdateError`. (§ Invalid batch updates)
- Batch fetching is an async `fetchBatchWith`. After a batch update, the follow-up check waits for the running fetch. (§ Async API; § Open issues, group C decisions)
- `DataController`: a change set whose list went away is completed with `false`; the eager-layout and serialize questions are asked once per transaction. (§ Sources; § Data source and delegate protocols)
- `TableNode.reloadData` loads the view. (§ Sources, `ASTableNode`)
- `ScrollDirectionTracker` takes UIKit's release velocity (sign flipped). (§ Test changes; § Open issues)
- `PagerNode.indexOfPage(with:)` returns `nil`; `TableNode.style` is `tableStyle`; deprecated `CellLayoutMode` flags dropped. (§ Behaviour changes)
- Supplementary views clear their attributes on end-display; the scroll-axis constraint is `.infinity` (upstream `CGFLOAT_MAX`); the default layout inspector is held strongly. (§ Open issues, group C decisions)
- `viewControllerBlock` cells host the view in a plain `DisplayNode`. (§ Sources, `ASCellNode`)

### KimeControllers

- "Parent manages visibility depth" is evaluated every time (upstream cached it). (KimeControllers.md § Design, Visibility depth)
- The range mode is sent on every unmanaged appearance, including the first. (§ Design, Range mode; § Test changes)
- `automaticallyAdjustsRangeModeBasedOnViewEvents` is computed lazily; `rangeModeUpdaters` is overridable. (§ Design, Range mode)
- The range overlay is removed when switched off and sized for the given window, not the key window. (§ Debug tools; § Watch items)
- Tips scan the layer tree on each run-loop turn. Upstream bug fixed: `runLoopDidTick` returned at the first node with a tip. (§ Debug tools)
- `prepareForPresentation(in:)` is new. (§ Async API)

## Open issues

Collected from every ledger and deduplicated. Each item was checked against the code where that
was possible.

### Open

| # | Issue | Source | Notes |
|---|---|---|---|
| O-1 | `ScrollNode.Directions` duplicates KimeData's `ScrollDirection`, because KimeNodes does not depend on KimeData. | KimeNodes § For other modules | Still the case in `Package.swift`. |
| O-2 | `ASPanningOverriddenUITextView`: `makeTextView(frame:)` fixes the text view class. | KimeNodes § For other modules | `makeTextView(frame:)` still takes no class or configuration. |
| O-3 | Highlighting needs a `HighlightOverlayHost` layer, so plain views cannot host it. | KimeNodes, KimeText | Design gap; an opt-in host for plain layers is suggested. |
| O-N3 | No DisplayNode focus hooks, so tvOS focus behaviour is not ported. | KimeNodes § Group C | No `canBecomeFocused`/`didUpdateFocus` in KimeDisplay. |
| O-4 | `TextKitComponents`: off-main sizing must not overlap main-thread edits. This is the known residual hazard behind `TextContainerHandoff`. | KimeText § Open issues; allow-list | Same contract as upstream; not lock-enforced. |
| O-5 | `EditableTextNode`: setting text off main before `didLoad()` can race UIKit's unlocked use. | KimeNodes § Group T | Usage rule. |
| O-6 | Tab selection by tapping on iOS 26 is unverified (private tab bar gesture path). | KimeControllers § Watch items | Needs a device or UI test. |
| O-7 | `VideoPlayerNode` custom-controls rule ("both delegate methods implemented") cannot be expressed with protocol defaults. | KimeNodes § Group V | Deviation, not covered by a test. |
| O-8 | `LayoutEngineTests` cannot check upstream's on-main / off-main expectations; `LayoutTestNode.Call` records no thread. | KimeDisplay § Open issues, Tests | `LayoutTestNode.Call` still has no thread field. |
| O-9 | `LayoutFixture.apply()` cannot compare closures, so one test uses a workaround. | KimeDisplay § Test changes, L | Still open. |
| O-10 | `DisplayView.cachedAccessibilityElements` and `lastAccessibilityElementsFrame` are written but never read. | KimeDisplay § Open issues, Tests | Still present; dead state. |
| O-11 | Optional appearance hook for tips (would remove the layer-tree scan). | KimeControllers § For other modules | Not added. |
| O-12 | `HierarchyChangeSetError` is package, so clients cannot switch on the reason of an `InvalidBatchUpdateError`. | KimeLists § Open issues | A request, not a requirement. |
| O-13 | `ContentInsets` (KimeData) duplicates `EdgeInsets` (KimeLayout). | KimeData § Open issues | Still in `CollectionLayoutContext.swift`. |
| O-14 | `TableViewTests.tableViewReloadDoesReloadIfEditableTextNodeIsFirstResponder` uses a `UITextView`-backed `DisplayNode` instead of `EditableTextNode`. | KimeLists § Open issues | The test target can now reach `EditableTextNode`; translate back. |
| O-15 | List delegates that also adopt UIKit's scroll delegate get "non-@objc default does not satisfy optional requirement" warnings for the four `ListScrollDelegate` defaults. | KimeLists § Open issues | Not verified (needs a simulator build). |
| O-16 | Exit tests are vacuous under Thread Sanitizer; `assert`-based exit tests need debug builds. | KimeCore § Open issues | Gate builds debug; holds. |
| O-17 | Run-loop queue tests are timing-based, as upstream. | KimeCore § Open issues | Margins held in every recorded run. |
| O-18 | `MainThread.releaseOnMain` callers must pass `consume x`. `WeakMap` runs `Key.==` under its lock. | KimeCore § Open issues | API usage rules. |
| O-19 | Baseline-alignment code in KimeLayout is covered only through KimeNodes' TextKit baseline snapshots. `TextNode` measures 2 px shorter than the reference images. | KimeLayout, KimeNodes § Group T | Coverage exists through `TextKitTextNode`. |
| O-20 | Process-wide state in tests (`NonFatalAssertion.handler`, `DisplayLayer.displayQueue`, shared controllers): serialized suites or per-object checks. | KimeDisplay, KimeLists | Mitigated; watch for flakiness. |

### Resolved (checked in code)

| Issue | Source | Evidence |
|---|---|---|
| KimeNodes should conform `DisplayLayer` to `HighlightOverlayHost` | KimeText, KimeDisplay | `extension DisplayLayer: HighlightOverlayHost {}` in `Sources/KimeNodes/Text/TextNodeCommon.swift`. |
| `propertiesForDescription` could not be overridden across modules | KimeDisplay § For other modules | `DescriptionProperty` is public and `propertiesForDescription` / `propertiesForDebugDescription` are `nonisolated open` (`DisplayNode.swift:515`); `CellNode` overrides one. |
| `sizeToFit(_:_ size:)` measured with `0…size` | KimeDisplay § Test changes, L | `KimeUITestSupport.sizeToFit(_:_:)` now measures with the exact range. |
| Layer-backed nodes must enter and exit the hierarchy through `kCAOnOrderIn`/`Out` | KimeNodes § For other modules | KimeDisplay § Kernel deviations, "Order-in / order-out". |
| Missing `light-dark.imageset` fixture | KimeNodes | Group I: fixture present; the test passes. |
| `MultiplexImageNodeTests.uncachedDownload` flaky | KimeNodes § Group V | Integrator test change: waits for `didFinishDownloading`. |
| `ListAsyncAPITests.reloadDataCompletionForm` timed out | KimeLists § Open issues | Now `async` (`ListAsyncAPITests.swift:143`). |
| `ASTextCellNode` deferred | KimeLists § Open issues | `Data/TextCellNode.swift` with 7 tests. |
| Range overlay hook | KimeControllers | `RangeController.debugObserver`; `DebugOverlays.showsRangeOverlay` installs it. |
| KimeControllers imports KimeData and KimeText undeclared | KimeControllers § For other modules | Both are now declared dependencies in `Package.swift`. |
| Framework initialisation must call `frameworkDidInitialize()` | KimeCore § Open issues | `KimeDisplayFramework.initializeIfNeeded()`. |
| `DisplayNode` should conform to `Locking` | KimeCore § Open issues | `DisplayNode: Locking, LayoutElement`. |
| Weak proxies for display-link targets | KimeCore § Open issues | `ImageNode+AnimatedImage` uses a weak target object. |
| Range controller low-memory rule | KimeData § Open issues | KimeLists § Range controller: `.lowMemory` empties the display range. |
| Background/Overlay/Inset plain `calculateLayoutThatFits` | KimeLayout § Open issues | Marked resolved in the ledger. |
| `ParallelDispatch` and `ObjectDescription` reuse | KimeLayout, KimeData | Consolidation pass. |
| `CollectionLayoutState` builder visibility | KimeData § Open issues | Package is enough inside the package (KimeLists § Collection layout). |
| Recoverable assertions via `NonFatalAssertion.check` | KimeDisplay § Behaviour changes | Used in `DisplayNode+Loading.swift` and `DisplayNode+Display.swift`. |
| All `unimplemented()` stubs | every ledger | Script section 6: none called. |

## Unsafe-annotation budget

From `Docs/Porting/unsafe-allowlist.txt`, approved by the integrator. `scripts/check-unsafe.sh` with
`KIME_STRICT=1` (the approved list only) passes, and every allow-list entry matches a line in
`Sources/`.

| Site | Escape | Invariant |
|---|---|---|
| `Sources/KimeText/Shared/AttributedText.swift:9` | `AttributedText: @unchecked Sendable` | Holds a private immutable `NSAttributedString` copy, made at init and never mutated or exposed as mutable. Attribute values are the caller's responsibility, as upstream. |
| `Sources/KimeText/CoreText/CoreTextBox.swift:9` | `CoreTextBox: @unchecked Sendable` | Wraps only immutable CF objects (`CTLine`, `CTFrame`, `CTRunDelegate`, `CGPath`), created once and never mutated; never a mutable CF type. |
| `Sources/KimeText/TextKit/TextKitComponents.swift:127` | `TextContainerHandoff: @unchecked Sendable` (private) | Moves the `NSTextContainer` out of the Mutex-guarded stack exactly once, in `@MainActor makeTextView(frame:)`. Afterwards UIKit uses the stack on main without the lock, so off-main access must not overlap main-thread edits (same contract as upstream; known residual hazard, O-4). |
| `Sources/KimeDisplay/DisplayNode.swift:534` | `DisplayNodeStorage: @unchecked Sendable` | Owned by exactly one node and never handed out. Every field is read and written only under that node's `instanceLock`. UIKit objects are created, used and released on main only; `deinit` hands them to `MainThread.releaseOnMain`. |
| `Sources/KimeDisplay/NodeController.swift:135` | `NodeControllerStorage: @unchecked Sendable` | Owned by exactly one `NodeController` and never handed out. `strongNode`, `weakNode` and `shouldInvertStrongReference` are accessed only under its lock. |

No other escapes:

- There is no `nonisolated(unsafe)`, `unsafeBitCast` or `@preconcurrency import Kime…` anywhere in
  `Sources/`.
- The only `@preconcurrency import` is `@preconcurrency import AVFoundation` in
  `Sources/KimeNodes/Video/VideoNode.swift:1`. It is an Apple framework, which CONVENTIONS allows,
  and the KimeNodes ledger records it.
- Every per-module `Docs/Porting/unsafe/*.proposed.txt` proposes either nothing or only these five
  entries.
- Outside `Sources/`, two private `UnguardedCounter: @unchecked Sendable` test fixtures in
  `Tests/KimeCoreTests` (`LockSetTests`, `RecursiveUnfairLockTests`) are deliberate. They are the
  unguarded state that the lock under test protects, and KimeCore.md records them.
- Not an annotation, but a runtime-checked escape worth knowing about: `MainActor.assumeIsolated`
  appears 66 times in `Sources/`. Each use traps if reached off main, rather than racing. They are
  guarded by `MainThread.isCurrent` checks or reached from main-queue callbacks, per the module
  ledgers.

## Concurrency guarantees, as checked

- **Swift 6 language mode on every target.** All 20 targets in `Package.swift` take
  `swiftSettings: settings`, which is `[.swiftLanguageMode(.v6)]`. That covers 9 library targets,
  the conformance target, 2 test-support targets and 8 test targets. There are no `unsafeFlags`,
  `-strict-concurrency=minimal` or v4/v5 modes (script section 8).
- **Client conformance target.** `Sources/KimeClientConformance` has
  `KimeDisplayClient.swift`, `KimeTextClient.swift`, `KimeNodesClient.swift`, `KimeListsClient.swift`
  and `KimeControllersClient.swift`. Between them they cover a `@MainActor` type, a detached task and
  a custom actor using the public API. `check-unsafe.sh` fails on any `@unchecked`,
  `nonisolated(unsafe)`, `unsafeBitCast` or `@preconcurrency` there, and none are present. KimeCore,
  KimeLayout and KimeData have no client file, because CONVENTIONS requires one only for the
  simulator modules. The conformance target still uses them through `Kime`.
- **Thread Sanitizer in the gate.** `scripts/verify.sh <module> full` runs `build`, then `test`, then
  `tsan`:
  - host modules use `swift test --sanitize=thread`;
  - simulator modules use `xcodebuild -enableThreadSanitizer YES`;
  - both run with `halt_on_error=1`, and the gate fails on any `WARNING: ThreadSanitizer` line in
    the log, even if the run reports success;
  - `verify.sh all` also builds for the tvOS simulator.

  The audit did not run the gate. Every module ledger records a passing `full` gate.
- **Value types are checked `Sendable`.** Apart from the five allow-listed escapes, every
  `Sendable` conformance in `Sources/` is compiler-checked.

## How the script decides

- **File names in ledgers.** Shorthand is expanded first: `ASFoo.{h,mm}`, `ASFoo.h/.mm`,
  `ASFoo.h / .mm` and a trailing `, +Private.h`. A file counts as named when its full base name
  appears with no longer name around it. A stem-only mention (no extension) is reported separately.
  Four files are matched only by stem, `ASDisplayNode+Yoga` and `UIResponder+AsyncDisplayKit`
  (`.h` and `.mm` each), and the match is genuine. (At the time of the audit `AsyncDisplayKit.h` and
  `.modulemap` were false-positive stem matches on the bare word "AsyncDisplayKit"; G1 gave them rows.)
- **Upstream tests.** A test is any argument-less `- (void)…test…` method. Methods with arguments
  are helpers. A test counts as named when the ledger has `File.method` or `Class.method`, using the
  closest `@implementation` above the method; a few files (for example `ASTextKitFontSizeAdjusterTests.mm`, class `ASFontSizeAdjusterTests`) name their class differently from the file.
- **Attribution.** Only rows of tables whose header is `| Upstream file | … | Status |` or
  `| Upstream test | … | Status |` count. Prose mentions count for "named" but not for status.
