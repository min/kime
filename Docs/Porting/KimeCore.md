# KimeCore porting ledger

Spec pass, then impl pass. Upstream: `.upstream/Texture` @ `d8aa8c7`. Paths below are
relative to its `Source/`.

## Sources

| Upstream file | Swift file(s) | Status | Notes |
|---|---|---|---|
| `Details/ASThread.h` — `AS::Mutex` (plain) | — (`Synchronization.Mutex`) | dropped | Use `Synchronization.Mutex` wherever a plain lock is enough. It has no owner tracking; nothing upstream asserted ownership of a non-recursive mutex in a way that matters. |
| `Details/ASThread.h` — `AS::RecursiveMutex`, `AssertHeld`/`AssertNotHeld` | `RecursiveUnfairLock.swift` | ported | One recursive lock type: `lock`/`unlock`/`tryLock` (noasync), `withLock`, `isHeldByCurrentThread`, `assertHeld()`/`assertNotHeld()`. Built on `OSAllocatedUnfairLock` + two `Atomic`s, so it is checked `Sendable` with no unsafe annotation. Ownership tracked in all builds (upstream: assertion builds only). |
| `Details/ASThread.h` — `MutexLocker`, `UniqueLock` | `RecursiveUnfairLock.withLock` | dropped | RAII guards → `withLock` closures; for hand-over-hand code call `lock()`/`unlock()` directly. |
| `Details/ASThread.h` — `ASLockScope*`, `ASLocked*`, `ASLockedSelfCompareAssign*`, `ASUnlockScope`, `ASSynthesizeLockingMethods*` | `Locking.swift`, `BaseDefines.swift` | dropped | Scope macros → `withLock`; compare-assign → `compareAssign(_:_:)` inside `withLock`; synthesized locking methods → conform to `Locking` and forward. `ASUnlockScope` (temporarily unlock) has no helper: call `unlock()`/`lock()` explicitly. |
| `Details/ASThread.h` — `ASDisplayNodeThreadIsMain` | `MainThread.swift` (`MainThread.isCurrent`) | ported | `pthread_main_np`. |
| `ASLocking.h` — `ASLocking` protocol | `Locking.swift` (`Locking`) | ported | `AnyObject & Sendable`, requirements are `noasync`. |
| `ASLocking.h` — `ASLockSet`, `ASLockSequence`, `ASScopedLockSet`, `ASUnlockSet` | `Locking.swift` (`LockSet.withLocks`, `LockSet.tryLockAll`) | ported | Takes an array of locks instead of an idempotent block (every upstream caller added a fixed list). Back-off: try all; on failure release all. Behaviour change: instead of upstream's `sched_yield` spin, the thread then blocks on the contended lock (holding nothing), releases it at once and retries, so the owner inherits its priority and no CPU is burnt spinning. Deadlock freedom is unchanged (nothing is held while blocked, except locks the caller already held before the call, exactly the case upstream also left unprotected). Upstream's 32-lock capacity and nil-lock skipping dropped (callers `compactMap`). |
| `ASLocking.h` — `NSLock`/`NSRecursiveLock`/`NSConditionLock` categories | — | dropped | Kime code uses `RecursiveUnfairLock` or `Mutex`; no Foundation lock needs to join a lock set. |
| `Details/ASRecursiveUnfairLock.{h,mm}` | `RecursiveUnfairLock.swift` | ported | See above. |
| `ASRunLoopQueue.{h,mm}` — `ASRunLoopQueue` | `RunLoopQueue.swift` | ported | Generic over `AnyObject`; `enqueue(_: sending Element)` from any thread; handler `@MainActor @Sendable (Element, isQueueDrained)`. Run loop parameter dropped: always the main run loop (every upstream caller passed it). `ensureExclusiveMembership` → `ensuresExclusiveMembership`. `ASLocking` conformance dropped: it existed only for `ASPerformMainThreadDeallocation`'s retain-transfer trick, which `consuming sending` replaces. os_activity logging dropped. Impl: each queued object lives in a private `Sendable` cell (`Mutex<Slot?>`) created from the `sending` object outside the queue lock, so non-`Sendable` elements cross threads with checked region isolation and no unsafe annotation; `processQueue` takes objects out of their cells under the lock and runs the handler and releases objects after unlocking (upstream used a recursive mutex; here a handler or a `deinit` may re-enqueue without deadlock). Observer and source are invalidated in `deinit` (thread-safe CF calls). |
| `ASRunLoopQueue.{h,mm}` — `ASAbstractRunLoopQueue` | — | dropped | Empty abstract base class. |
| `ASRunLoopQueue.{h,mm}` — `ASCATransactionQueue`, `ASCATransactionQueueObserving`, `ASCATransactionQueueGet` | `CATransactionQueue.swift` | ported | `@MainActor` class (upstream asserted main in `enqueue`'s callers, `processQueue` and `dealloc`); `CATransactionQueue.shared`. Takes a `ConfigurationManager` (default `.shared`) so `isEnabled` is testable without global state. Being `@MainActor`, its queue needs no lock; `isolated deinit` removes the observer and source on main. |
| (no `ASDeallocQueue` in this upstream revision) | — | — | The dealloc queue was removed upstream before `d8aa8c7`; main-thread deallocation is `ASPerformMainThreadDeallocation` below. |
| `ASDisplayNodeExtras.mm` — `ASPerformMainThreadDeallocation` | `MainThread.swift` (`MainThread.releaseOnMain`) | ported | Lives in KimeCore because it is pure queue plumbing (shared strong `RunLoopQueue`, no handler, batch size 10). `consuming sending AnyObject` replaces the pointer-to-strong parameter; the object is moved into its queue cell before the cell is published, so the queue's reference is the only one the call received (callers should pass `consume x` or a temporary). The rest of `ASDisplayNodeExtras` is KimeDisplay's. |
| `Details/ASMainSerialQueue.{h,mm}` | `MainSerialQueue.swift` | ported | `perform(_: @MainActor @Sendable () -> Void)`, `numberOfScheduledBlocks`. Keeps upstream's synchronous, re-entrant drain when called on main. `description` dropped (it was buggy: discarded its result). |
| `Private/ASDispatch.{h,mm}` | `ParallelDispatch.swift` | ported | `ParallelDispatch.apply(iterations:threadCount:qos:_:)` (blocks until done) and `.async(...)` (fire and forget). Takes a QoS class instead of a queue (all callers used global queues). Renamed: a bare `Dispatch` collides with the module. `package` access, as upstream was a private header. With `threadCount == 0`, `apply` uses `DispatchQueue.concurrentPerform`, which has no queue/QoS parameter, so it runs at the caller's QoS and `qos` only applies to explicit thread counts. |
| `ASInternalHelpers.{h,mm}` — `ASPerformBlockOnMainThread`, `ASPerformBlockOnBackgroundThread` | `MainThread.swift` (`MainThread.perform`, `MainThread.performInBackground`) | ported | `@MainActor @Sendable` / `@Sendable` closures. |
| `ASInternalHelpers.{h,mm}` — `ASScreenScale`, `ASFloor/Ceil/RoundPixelValue`, size/point variants | `ScreenScale.swift` | ported | Fixed contract written before this pass; tests added here. |
| `ASInternalHelpers.{h,mm}` — `ASCreatePointerBasedMutableSet` | — | dropped | Use `Set<ObjectIdentifier>` / `[ObjectIdentifier: T]`. |
| `ASInternalHelpers.{h,mm}` — `ASSubclassOverrides*Selector`, `ASReplaceMethodWithBlock`, `ASGetClassFromType` | — | dropped | ObjC runtime tricks, forbidden by CONVENTIONS. |
| `ASInternalHelpers.{h,mm}` — framework init, `ASDefaultAllowsGroupOpacity/EdgeAntialiasing`, `ASPerformBlockWithoutAnimation`, `ASBoundsAndPositionForFrame`, `ASConcatInsets`, `ASImageAlphaInfoIsOpaque`, `ASImageDownloaderPriorityWithInterfaceState`, `NSIndexPath (ASInverseComparison)` | — | moved to KimeDisplay / KimeNodes | UIKit/node specific. Framework init should call `ConfigurationManager.shared.frameworkDidInitialize()` on main. |
| `ASCollections.{h,mm}` | — | dropped | `+arrayByTransferring:count:` is an ARC retain-count optimisation; Swift arrays move. |
| `Details/ASWeakSet.{h,mm}` | `WeakSet.swift` | ported | Value type (`insert`/`remove`/`removeAll`/`contains`/`count`/`isEmpty`/`allObjects`, `Sequence`), `Sendable` when `Element: Sendable`. Not internally synchronised; owners keep it under their lock. Identity compared with `===` on the live object so reused addresses never alias a dead member. |
| `Private/ASWeakMap.{h,mm}` | `WeakMap.swift` | ported | `WeakMap<Key: Hashable & Sendable, Value: Sendable>` with `Entry` (`key`, `value`); `entry(forKey:)`, `set(_:forKey:)`. Internally synchronised (upstream was not; its only user is a static cache in `ASImageNode`, which Swift 6 requires to be `Sendable`). Buckets by hash with weak entries so keys are never retained by the map. |
| `Details/ASWeakProxy.{h,mm}` | `WeakReference.swift` | dropped | `NSProxy` is forbidden. Replacement: `WeakReference<Object>` (a weak box) inside an explicit forwarding object written where needed (display link targets in KimeDisplay/KimeNodes). |
| `Details/ASHashing.{h,mm}` | `ByteHashing.swift` | ported | `ByteHashing.hash(_: UnsafeRawBufferPointer)` and `hash(bitsOf:)`. Same ELF hash, so values match upstream. Prefer `Hashable` in new code. |
| `Details/ASIntegerMap.{h,mm}` | `IntegerMap.swift` | ported | Value type; `nil` instead of `NSNotFound`; `forUpdate(oldCount:deleted:inserted:)` with Foundation `IndexSet`; `.identity` / `.empty`; `inverse`; `set(_:forKey:)`. `NSCopying` dropped (value semantics). Behaviour change: upstream `-isEqual:` compared only the backing `unordered_map`, so the identity map, the empty map and a fresh map were all equal; Kime's synthesized `==` distinguishes them. |
| `ASConfiguration.{h,mm}` | `Configuration.swift` | ported | Struct; `init(experimentalFeatures:delegate:)`, `init(dictionary:)`, `.default`, `currentSchemaVersion`. The `+textureConfiguration` category hook and `AS_FIXED_CONFIG_JSON` → `ConfigurationManager.shared.install(_:)`. The old-schema warning goes to `Log.node` (`warning` level) instead of `NSLog`. |
| `ASConfigurationDelegate.h` | `Configuration.swift` (`ConfigurationDelegate`) | ported | `didActivateExperimentalFeatures(_:)` (serial background queue), `@MainActor frameworkDidInitialize()` (default no-op). `texture` prefix dropped. |
| `ASConfigurationInternal.{h,mm}` | `ConfigurationManager.swift` | ported | Instantiable `Sendable` class with `.shared`; `activate(_:)` (`ASActivateExperimentalFeature`), `frameworkDidInitialize()` (`ASNotifyInitialized`), `install(_:)`, `resetForTesting(with:)` (`+test_resetWithConfiguration:`). Behaviour change: upstream cached activation per call site in release builds (`dispatch_once`); Kime always reads (one atomic op), so a configuration installed late takes effect. |
| `ASExperimentalFeatures.{h,mm}` | `ExperimentalFeatures.swift` | ported | `OptionSet`; `names`, `init(names:)`, `allNames`, `.all`. `ASExperimentalDidEnterPreloadSkipASMLayout` → `didEnterPreloadSkipAutomaticLayout` (string name unchanged). |
| `Base/ASAssert.{h,mm}` — main / off-main asserts, assertion disabling | `Assertions.swift` | ported | `assertMainThread()` / `assertNotMainThread()` (`package`); `MainThreadAssertions.withDisabled {}` / `.areDisabled` replace push/pop with a task-local scope. |
| `Base/ASAssert.{h,mm}` — `ASDisplayNodeAssertNonFatal`, `nonFatalErrorBlock` | `Assertions.swift` (`NonFatalAssertion`, `NonFatalError`) | ported | Hook moved from `ASDisplayNode` to KimeCore (`NonFatalAssertion.handler`). Behaviour change: the debug assertion fires only when no handler is installed. |
| `Base/ASAssert.h` — remaining `ASDisplayNode(C)Assert*` macros, error domain | — | dropped | Swift `assert`/`precondition`/`assertionFailure`. |
| `Base/ASBaseDefines.h` | `BaseDefines.swift` | ported | Only `ASCompareAssign*` survives, as `compareAssign(_:_:)` / `compareAssign(_:_:by:)`. Dropped: `ASDK_EXTERN`, `unowned`, inline/deprecation/attribute macros (Swift attributes), `ASCreateOnce` (`static let`), `ASDynamicCast*` (`as?`), flat-mapping macros (`compactMap`), `ASTransferStrong` (`consume`), `AS_ARRAY_SIZE`. |
| `Base/ASAvailability.h` | — | dropped | Compile-time OS/feature switches. OS-version branches are gone (iOS 26+). `AS_ENABLE_TEXTNODE`, `AS_USE_*`, Yoga, PINRemoteImage, IGListKit flags are module-level decisions for the owning modules. |
| `Base/ASLog.{h,mm}` | `Log.swift` | ported | `os.Logger` per category (`node`, `layout`, `display`, `collection`, `imageLoading`; `package`); `Log.disable()`/`enable()`/`isEnabled`. The always-off `MainThreadDeallocation` and `Locking` categories and all `os_activity` helpers dropped. Subsystem `Kime`. |
| `Base/ASSignpost.h` | `Signpost.swift` | ported | `Signpost.interval(_:_:)` with `OSSignposter`, always available (upstream: `PROFILE` builds only). kdebug fallback dropped (OS-version path). `DeallocQueueDrain` and `OrientationChange` names dropped (no dealloc queue; orientation observers are UIKit). |
| `Base/ASEqualityHelpers.h` | — | dropped | `ASObjectIsEqual` → `==` on optionals. |
| `AsyncDisplayKit.h` | — | dropped | Umbrella header; replaced by the `Kime` umbrella target (`Sources/Kime`), which re-exports the modules. |
| `AsyncDisplayKit.modulemap` | — | dropped | Build plumbing; SwiftPM generates the module maps. |
| `Info.plist` | — | dropped | Build plumbing for the framework bundle; SwiftPM targets need none. |
| `Details/ASObjectDescriptionHelpers.{h,mm}` | `ObjectDescription.swift` | ported | `package`: `ObjectDescription.make/makeWithoutObject/tiny/valueString/quotedIfMultiword`, `DescriptionProperty` (`any Sendable` value), `DebugNameProvider`, `DescriptionProvider`, `DebugDescriptionProvider`. `NSIndexSet` short description (KimeData's `as_smallDescription`) not handled by `valueString`. |

## Tests

| Upstream test | Swift test | Status | Notes |
|---|---|---|---|
| `ASRecursiveUnfairLockTests.testTheAtomicIsLockFree` | — | dropped | `Synchronization.Atomic<UInt>` is lock-free by construction. |
| `ASRecursiveUnfairLockTests.testRelockingFromSameThread` | `RecursiveUnfairLockTests.relockingFromSameThread` | ported | |
| `ASRecursiveUnfairLockTests.testThatUnlockingWithoutHoldingMakesAssertion` | `RecursiveUnfairLockTests.unlockingWithoutHoldingTraps` | adapted | Exit test (`#expect(processExitsWith: .failure)`) instead of `XCTAssertThrows`. |
| `ASRecursiveUnfairLockTests.testRecursiveUnfairLockContested` | `RecursiveUnfairLockTests.contested` | ported | No `measureBlock`; one run. |
| `ASRecursiveUnfairLockTests.testRecursiveUnfairLockUncontested` | `RecursiveUnfairLockTests.uncontested` | ported | Same. |
| `ASRecursiveUnfairLockTests.testNoLockContested` | — | dropped | Performance comparison, compiled out upstream (`RUN_LOCK_PERF_TESTS`). |
| `ASRecursiveUnfairLockTests.testPlainUnfairLockContested` | — | dropped | Same. |
| `ASRecursiveUnfairLockTests.testRecursiveMutexContested` | — | dropped | Same. |
| `ASRecursiveUnfairLockTests.testNoLockUncontested` | — | dropped | Same. |
| `ASRecursiveUnfairLockTests.testPlainUnfairLockUncontested` | — | dropped | Same. |
| `ASRecursiveUnfairLockTests.testRecursiveMutexUncontested` | — | dropped | Same. |
| `ASDispatchTests.testDispatchApply` | `DispatchTests.dispatchApply` | ported | |
| `ASDispatchTests.testDispatchAsync` | `DispatchTests.dispatchAsync` | ported | Awaits a continuation instead of an expectation. |
| `ASRunLoopQueueTests.testEnqueueNilObjectsToQueue` | `RunLoopQueueTests.newQueueIsEmpty` | adapted | `enqueue` takes a non-optional; checks a queue with nothing added is empty. |
| `ASRunLoopQueueTests.testEnqueueSameObjectTwiceToDefaultQueue` | `RunLoopQueueTests.enqueueSameObjectTwiceToDefaultQueue` | ported | |
| `ASRunLoopQueueTests.testEnqueueSameObjectTwiceToNonExclusiveMembershipQueue` | `RunLoopQueueTests.enqueueSameObjectTwiceToNonExclusiveMembershipQueue` | ported | |
| `ASRunLoopQueueTests.testDefaultQueueProcessObjectsOneAtATime` | `RunLoopQueueTests.defaultQueueProcessesObjectsOneAtATime` | ported | Timing-based as upstream (handler sleeps 2× the run time). |
| `ASRunLoopQueueTests.testQueueProcessObjectsInBatchesOfSpecifiedSize` | `RunLoopQueueTests.processesObjectsInBatchesOfSpecifiedSize` | ported | Same. |
| `ASRunLoopQueueTests.testQueueOnlySendsIsDrainedForLastObjectInBatch` | `RunLoopQueueTests.onlySendsIsDrainedForLastObjectInBatch` | ported | |
| `ASRunLoopQueueTests.testStrongQueueRetainsObjects` | `RunLoopQueueTests.strongQueueRetainsObjects` | ported | |
| `ASRunLoopQueueTests.testWeakQueueDoesNotRetainsObjects` | `RunLoopQueueTests.weakQueueDoesNotRetainObjects` | ported | |
| `ASRunLoopQueueTests.testWeakQueueWithAllDeallocatedObjectsIsDrained` | `RunLoopQueueTests.weakQueueWithAllDeallocatedObjectsIsDrained` | ported | |
| `ASRunLoopQueueTests.testASCATransactionQueueDisable` | `RunLoopQueueTests.transactionQueueDisabled` | adapted | Private `ConfigurationManager` instead of `test_resetWithConfiguration:` on the shared one (parallel-safe). |
| `ASRunLoopQueueTests.testASCATransactionQueueProcess` | `RunLoopQueueTests.transactionQueueProcess` | adapted | Same; `ASCATransactionQueueWait` → `runMainRunLoop(until:)`. |
| `ASConfigurationTests.testExperimentalFeatureConfig` | `ConfigurationTests.experimentalFeatureConfig` | adapted | Private manager; "exactly two callbacks" checked by re-activating and awaiting a third distinct callback on the serial delegate queue. |
| `ASConfigurationTests.testMappingNamesToFlags` | `ConfigurationTests.mappingNamesToFlags` | ported | |
| `ASConfigurationTests.testMappingFlagsFromNames` | `ConfigurationTests.mappingFlagsFromNames` | ported | |
| `ASConfigurationTests.testFlagMatchName` | `ConfigurationTests.flagMatchName` | ported | |
| `ASConfigurationTests.testNameMatchFlag` | `ConfigurationTests.nameMatchFlag` | ported | |
| `ASIntegerMapTests.testIsEqual` | `IntegerMapTests.isEqual` | ported | |
| `ASIntegerMapTests.testEmptyChange` | `IntegerMapTests.emptyChange` | ported | Pointer identity → `== .identity`. |
| `ASIntegerMapTests.testChangeOnNoData` | `IntegerMapTests.changeOnNoData` | ported | Pointer identity → `== .empty`. |
| `ASIntegerMapTests.testBasicChange1` | `IntegerMapTests.basicChange1` | ported | `NSNotFound` → `nil`. |
| `ASIntegerMapTests.testBasicChange2` | `IntegerMapTests.basicChange2` | ported | |
| `ASIntegerMapTests.testChange1` | `IntegerMapTests.change1` | ported | |
| `ASIntegerMapTests.testChange2` | `IntegerMapTests.change2` | ported | |
| `ASIntegerMapTests.testChange3` | `IntegerMapTests.change3` | ported | |
| `ASIntegerMapTests.testChange4` | `IntegerMapTests.change4` | ported | |
| `ASWeakSetTests.testAddingACoupleRetainedObjects` | `WeakSetTests.addingACoupleRetainedObjects` | adapted | Upstream's two equal literals were one interned object; the same object is inserted twice. |
| `ASWeakSetTests.testThatCountIncorporatesDeallocatedObjects` | `WeakSetTests.countIncorporatesDeallocatedObjects` | ported | `@autoreleasepool` → scope + `withExtendedLifetime`. |
| `ASWeakSetTests.testThatIsEmptyIncorporatesDeallocatedObjects` | `WeakSetTests.isEmptyIncorporatesDeallocatedObjects` | ported | Same. |
| `ASWeakSetTests.testThatContainsObjectWorks` | `WeakSetTests.containsObjectWorks` | ported | |
| `ASWeakSetTests.testThatRemoveObjectWorks` | `WeakSetTests.removeObjectWorks` | ported | |
| `ASWeakSetTests.testThatFastEnumerationWorks` | `WeakSetTests.enumerationWorks` | ported | |
| `ASWeakSetTests.testThatRemoveAllObjectsWorks` | `WeakSetTests.removeAllObjectsWorks` | ported | |
| `ASWeakMapTests.testKeyAndValueAreReleasedWhenEntryIsReleased` | `WeakMapTests.keyAndValueAreReleasedWhenEntryIsReleased` | ported | Also checks the entry is gone. |
| `ASWeakMapTests.testKeyEquality` | `WeakMapTests.keyEquality` | ported | Equal-but-distinct class keys instead of a copied `NSString`. |
| `ASCollectionsTests.testTransferArray` | — | dropped | Tests ARC retain counts of `arrayByTransferring`, which is dropped. |

New tests:

| Swift test | Covers |
|---|---|
| `RecursiveUnfairLockTests.withLockIsRecursiveAndBalancedOnThrow`, `.tryLockIsRecursiveOnOwner` | `withLock` recursion and throw balance; recursive `tryLock`. |
| `LockOwnershipTests` (5) | `isHeldByCurrentThread` per depth and per thread; `assertHeld`/`assertNotHeld` pass and trap (exit tests). |
| `LockSetTests` (7) | All locks held in body and released after (also on throw); empty list; lock already held by caller; `tryLockAll` backs off completely; waiter does not sit on free locks; 4 threads with opposite orders × 10 000 iterations (deadlocks with naive nesting). |
| `DispatchTests.dispatchApplyHonoursThreadCount`, `.dispatchApplyZeroIterations` | Explicit thread limit; zero iterations. |
| `RunLoopQueueTests.enqueueFromBackgroundThreadsProcessesOnMain`, `.transactionQueueCoalescesDuplicates` | Cross-thread enqueue, handler on main; CA queue de-duplication. |
| `MainSerialQueueTests` (4) | Synchronous drain on main; re-entrant nested order; single-producer FIFO on main; per-producer order with 4 producers. |
| `MainThreadTests` (6) | `isCurrent`; `perform` sync on main / async to main; `performInBackground` sync off main / async off main; `releaseOnMain` deallocates on main. |
| `AssertTests` (6) | `assertMainThread` pass/trap; suppression scope and nesting; `assertNotMainThread` ignores suppression; non-fatal handler reporting; trap without handler. |
| `ConfigurationTests.allMapsToAllNames`, `.dictionaryInitialiser`, `.defaultConfiguration`, `.resetForTesting`, `.install`, `.activatingSeveralFeaturesTraps` | Full name table; dictionary parsing incl. old schema and bad types; defaults; reset hook; install; single-feature assertion. |
| `IntegerMapTests.specialMaps`, `.inverse`, `.valueSemantics`, `.mutatingIdentityTraps`, `.description` | Identity/empty lookups and inverses; inverse; copies; immutability assertion; description format. |
| `WeakSetTests.identityNotReusedAfterDeallocation` | Reused addresses don't alias dead members. |
| `WeakMapTests.setUpdatesExistingEntry`, `.hashCollisions` | In-place update; colliding hashes. |
| `HashingTests` (3, 7 reference arguments) | ELF hash reference values from upstream's `ASHashBytes` compiled verbatim; `hash(bitsOf:)`; 32-bit range. |
| `ScreenScaleTests` (9) | Host default scale; scoped/nested/async `withValue`; upstream's 3× floor and ceil worked examples; 2× values; rounding direction and negatives; FLT_EPSILON boundaries; size/point variants. |
| `ObjectDescriptionTests` (5) | `make`, `makeWithoutObject`, `tiny`, value strings, multi-word quoting. |
| `BaseDefinesTests` (2) | `compareAssign` with `==` and with custom equality. |

## Test changes

Impl pass:

- `ScreenScaleTests.floorAbsorbsFloatGarbage`, `.ceilAbsorbsFloatGarbage`: the expected value
  `302.0 / 3.0` moved out of the `#expect` into a typed `CGFloat` constant. Same expected value;
  written inline, `#expect(x == 302.0 / 3.0)` failed although both operands printed (and, outside
  the macro, compared) bit-identical — a macro / literal type-inference quirk, not an
  implementation difference.
- `AssertTests.nonFatalAssertionReportsToHandler`: the body moved into a private helper that also
  restores the previous handler. Normally it still runs in an exit-test child; under Thread
  Sanitizer it runs in-process instead, because exit-test children abort with SIGABRT before
  running their body under TSan (even a bare `exit(0)`), so an exit test expecting `.success` can
  never pass there. Same assertions in both paths. `isRunningUnderThreadSanitizer` added to
  `TestHelpers.swift` (looks up `__tsan_init`).

## Open issues

- **For KimeDisplay (instance lock):** use `RecursiveUnfairLock`; it conforms to `Locking`. Make
  `DisplayNode` itself conform to `Locking` by forwarding, so node controllers can use
  `LockSet.withLocks([node, self])` (upstream `ASNodeController+Beta`). `lock()`/`unlock()`/`tryLock()`
  are `noasync`; async code uses `withLock`.
- **Framework initialisation:** whoever replaces `ASInitializeFrameworkMainThread` (KimeDisplay)
  must call `ConfigurationManager.shared.frameworkDidInitialize()` once on main.
- **Experiments:** components read experiments through `ConfigurationManager.activate(_:)`; prefer
  taking a `ConfigurationManager` parameter defaulting to `.shared` (as `CATransactionQueue` does)
  so tests never touch global state. `resetForTesting(with:)` exists for the cases that can't.
- **Non-fatal assertions:** the hook moved from `ASDisplayNode.nonFatalErrorBlock` to
  `NonFatalAssertion.handler`; `DisplayNode` may re-expose it if public API parity is wanted.
- **Weak proxies:** `ASWeakProxy` users (CADisplayLink targets in `ASDisplayNode` and
  `ASImageNode+AnimatedImage`) need a small explicit forwarding class holding a `WeakReference`.
- **Object descriptions of `IndexSet`:** `ObjectDescription.valueString` falls back to
  `String(describing:)`; KimeData can add its short form at the call site.
- **Run loop tests are timing-based** (`RunLoopQueueTests.defaultQueueProcessesObjectsOneAtATime`,
  `.processesObjectsInBatchesOfSpecifiedSize`), exactly as upstream. Upstream's margins held in
  every impl-pass run, including under TSan and with four TSan runs at once, so they were not widened.
- **Exit tests under TSan are vacuous:** the child process aborts before running its body, so every
  `#expect(processExitsWith: .failure)` passes under TSan without testing anything. They are
  meaningful only in the plain `test` step. (See Test changes for the one `.success` exit test.)
- **`MainThread.releaseOnMain` callers** should pass `consume object` (or a temporary). If the caller
  keeps its own binding alive past the call, that reference may be the last one and be released
  off main; the API cannot prevent that.
- **`WeakMap` runs `Key.==` under its internal lock;** a key whose `==` touches the same map would
  deadlock (no such key upstream or in Kime).
- **Tests that use `@unchecked Sendable`:** `RecursiveUnfairLockTests` and `LockSetTests` each define a
  private `UnguardedCounter: @unchecked Sendable`, a deliberately unprotected counter whose every
  access is under the lock being tested (that is the point of the test). These are in `Tests/`, so
  `check-unsafe.sh` does not count them; listed here for the integrator.
- Exit tests (`#expect(processExitsWith: .failure)`) that check `assert`-based traps rely on debug
  builds; `scripts/verify.sh` builds debug, so they hold there but would fail under `-c release`.
