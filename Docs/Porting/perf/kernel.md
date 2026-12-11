# Performance pass: kernel (KimeCore, KimeDisplay)

Agent: `perf-kernel`. Branch: `worktree-agent-a3477725479edec54`. Owned: `Sources/KimeCore/**` and
`Sources/KimeDisplay/**`, except `DisplayNode+Layout.swift` and `DisplayNodeLayout.swift`.

## Before / after (device, `scripts/bench.sh --kime-only`, medians)

"Before" is the Kime column of `BENCHMARKS.md` (`6db99f7`). "Kernel only" is `f2f740d`, before the
layout and lists branches were merged in. "Final" is this branch's HEAD, with main (layout and lists)
merged in. The Texture column is `Benchmarks/texture-baseline.json`.

| Scenario / metric | Before | Kernel only | Final | Texture | Final / Texture |
|---|--:|--:|--:|--:|--:|
| Node creation, clock (ms) | 12.04 | 9.50 | 8.01 – 11.19 | 8.46 | 0.95 – 1.32× |
| Node creation, process CPU (ms) | 12.61 | 10.25 | 8.78 – 11.96 | 9.02 | 0.97 – 1.33× |
| Display, clock (ms) | 65.36 | 63.13 | 62.78 | 60.61 | 1.04× |
| Display, main-thread CPU (ms) | 11.43 | 8.86 | 8.89 | 10.64 | 0.84× |
| Scrolling, main-thread CPU (ms) | 514.19 | 490.42 | 474.54 | 436.23 | 1.09× |
| Scrolling, process CPU (ms) | 869.34 | 846.83 | 827.21 | 765.31 | 1.08× |

Node creation is very noisy on the shared device: σ was 2.8–3.9 ms in every run against 0.47 ms for
Texture. The range shows two back-to-back runs of the same build. The scrolling σ in the final run was
27 ms for main-thread CPU and 38 ms for process CPU, against about 5 ms in the original runs, so the
final scrolling numbers are also less certain.

Memory is unchanged within noise. Node-creation heap growth is 16.79 MB, against 16.51 before and 15.17 for Texture.
An earlier instruction count on the node-creation profile went from 162.5M to 109.3M after the first commit.
`testSanityChecksums`: the Kime checksums match Texture's.

## Changes (largest effect first)

1. **Inline recursive lock** (`cee56fe`, KimeCore `RecursiveUnfairLock.swift`, `DisplayNode.instanceLock`).
   - The new `RecursiveLock` is a `~Copyable` struct built from `Mutex<Void>`'s inlinable `_unsafeLock`/`_unsafeUnlock` plus an atomic owner and depth.
   - It is stored inline in the node, so each lock no longer costs an `OSAllocatedUnfairLock` heap buffer or a non-inlinable call.
   - `RecursiveUnfairLock` is now a thin final class around it.
   - Together with change 2: node creation went from 12.0 to 9.6 ms.
2. **PendingState without a dictionary** (`cee56fe`, `f2f740d`).
   - `[Property: Any]` is replaced by a set-bit mask, an append-only array of `(property, value)`, and typed geometry fields.
   - Before, every set hashed, the storage rehashed as it grew, and every apply scanned every property with two hashes each.
   - `apply` now walks only the set bits.
   - The shadow/border colour key defaults are now one cached CGColor. Before, a CGColor was created on every read (~270 ms in the node-creation profile).
   - The first commit inserted into a dense array. The array now appends, because existential `replaceSubrange` was ~260 ms of the profile.
3. **Cached trait conversion** (`f2f740d`, `TraitBridging.swift`).
   - `TraitCollection.uiTraitCollection` used to build and merge 12 single-trait `UITraitCollection`s for every drawn node (`Graphics.makeImage`).
   - It now keeps a small Mutex-guarded cache of 4 entries. This is safe because `UITraitCollection` is immutable.
4. **Layer record stored on `DisplayLayer`** (`f2f740d`, `NodeLookup`, `AsyncTransactionContainer`).
   - Display transaction bookkeeping used to copy a `LayerRecord`, which holds weak references, in and out of a side-table dictionary on every access. `NodeLookup.withRecord` alone was 11% of the display path.
   - DisplayLayers now keep their record on the layer. Plain CALayers still use the side table.
   - The transaction completion holds the layer weakly. When the layer is gone, it drops a plain layer's stale record so its transactions are released (`weakTransactionWithSingleOperation` checks this).
5. **No `sysctl` per display operation** (`def428f`).
   - `ProcessInfo.activeProcessorCount` makes a system call on every read, and `AsyncTransactionQueue.schedule` read it once per operation (7% of the display path). It is now read once.
   - `ParallelDispatch` gets the same fix.
   - The queue's entry dictionary is now mutated in place, with no copy-out and write-back.
6. **Lock-free experiment checks** (`def428f`). `ConfigurationManager.activate` reads atomics. It takes the lock only on the first activation of a feature.
7. **`ScreenScale.current` without a task-local lookup** (`f453d27`, asked for by the layout agent).
   - A process-wide count of running `withValue` scopes. While no scope is running, `current` returns the device scale directly.
   - While any scope is running, every read takes the task-local path, as before. Overrides therefore stay exact for the scope and its child tasks.
   - Adds `flooredToPixel(scale:)`, `ceiledToPixel(scale:)` and `roundedToPixel(scale:)`, so a layout pass can read the scale once. The layout files can adopt these later.
8. **RunLoopQueue membership check** (`RunLoopQueue.swift`). Cells record their object's identity. The exclusive-membership scan compares identities and no longer takes every queued cell's lock.
9. **Cheaper node init and teardown** (`25384b8`).
   - Init now takes the lock once.
   - It checks class identity before falling back to the metatype cast.
   - Clip-corner layers are allocated lazily.
   - Deinit releases layers on main only when there are any.
   - Option-set fields are initialised without array literals.

## Rejected / not done

- **A typed main-thread fast path for `bridgedValue`/`setBridgedValue`**, to avoid `_bridgeTransfer` boxing and the nested `assumeIsolated`.
  - The profile puts the plumbing at only a few ms; most of the time is the UIKit getter itself.
  - `assumeIsolated` needs a `Sendable` result, so a typed path needs new unchecked machinery. The allow-list forbids that.
- **A set-based RunLoopQueue membership index.** The identity compare (change 8) gets most of the gain, and a set would need care when a weakly held object dies and its address is reused.

## What remains (main thread, scrolling)

The latest profile has about 3 passes in the window. For the kernel paths the lists agent pointed to:

- **`recursivelySetInterfaceState`: ~44 ms per window (~15 per pass).**
  - About a third is `didEnterPreload` → `layoutIfNeeded` → `completePendingLayoutTransition`.
  - About 7 ms is `isDisplaySuspended` → `subnodeDisplayDidFinish`.
  - The rest is the layer-tree walk and the hook calls. The code follows upstream.
- **View loading and pending state.** `PendingState.apply` (~51 ms per window) is almost all UIKit setters, for example `_setBackgroundColor` and `setBounds`. The Swift-side overhead is now only a few ms.
- **Window-move callbacks.** `_didMoveFromWindow` and `_willMoveToWindow` are mostly UIKit's own work. `DisplayView.action(for:forKey:)` is ~14 ms per window.

The rest of the gap is mostly UIKit and Core Animation work:
- `UICollectionView` cell creation
- `UIView initWithFrame`
- `addSubview`
- `CALayer actionForKey`

The kernel parts that are still visible per profile window:
- `loadViewOrLayerIfNeeded`: ~100 ms per profile window, about two-thirds of it UIKit.
- `recursivelyEnsureDisplaySynchronously` through the render queue
- `PendingState.apply`: ~47 ms per window, about equal to Texture now.
- `recursivelySetInterfaceState`

## Findings for other modules

- **Text (`Sources/KimeNodes/Text/TextNodeCommon.swift`).**
  - `updateAccessibilityAfterTextChange` sends one `MainThread.perform` block per text change. Off main, that is a `DispatchQueue.main.async` per node.
  - In node creation this is ~280-380 ms of the profile, and it keeps text nodes alive until main runs.
  - `TextNode.init` sets about 8 bridged properties and reads 4 shadow getters, and `TextNodeSupport.ascender/descender` add ~170 ms.
- **Layout.** `didEnterPreload` calls `layoutIfNeeded`, and `LayoutTransition` inserts subnodes inside `recursivelySetInterfaceState`. That cost shows up on the kernel path.
- **Display/background.** Background CPU while scrolling is dominated by text shaping and truncation (`LayoutBuilder.truncatedLine`, CoreText), which is not kernel work.
