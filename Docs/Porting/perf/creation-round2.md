# Performance pass, round 2: node creation (perf2-create)

Scenario: `testNodeCreation` (1,000 feed-cell trees, each a `CellNode` with 3 `TextNode`s and 2
`ImageNode`s, created and configured on one background queue). Branch:
`worktree-agent-a1dbf0a22dd24312e`, merged with main `1deff23` (round-2 scrolling and text passes). Owned: init, stored-property layout and setter
paths in `KimeDisplay/DisplayNode*.swift`, `KimeNodes/Text`, `KimeNodes/Image`, `CellNode`,
`LayoutElementStyle` and `KimeCore`.

## Final numbers (after merging main `1deff23`)

iPhone Air, one session, both frameworks (`scripts/bench.sh --only …`, Kime from this branch):

| Scenario | Clock K / T | Process CPU K / T | Main-thread CPU K / T | Heap K / T |
|---|--:|--:|--:|--:|
| `testNodeCreation` (20 it.) | 2.55 / 6.53 (**0.39×**) | 3.61 / 7.51 (**0.48×**) | 0.03 / 0.03 (1.04×, harness only) | 13.09 / 15.24 (0.86×) |
| `testScrolling` | 4,106 / 4,108 (1.00×) | 739.0 / 767.5 (**0.96×**) | 460.0 / 441.1 (1.04×) | 0.64 / 2.23 |
| `testDisplay` | 43.31 / 60.48 (0.72×) | 44.04 / 61.27 (0.72×) | 7.91 / 10.72 (**0.74×**) | 3.30 / 9.13 |
| `testLayoutSerial` | 84.02 / 92.89 (0.90×) | 84.69 / 93.56 | 0.03 / 0.03 | 8.93 / 29.89 |
| `testSanityChecksums` | match (`feedHeight=300300.0 textHeight=105821.0`) | | | |

Kime A/B against main `1deff23` (`--kime-only --only testDisplay,testScrolling`, three interleaved
runs each, main first):

| | main | this branch |
|---|--:|--:|
| Display main-thread CPU (ms) | 8.22 / 8.14 / 8.10 | 7.90 / 7.89 / 7.91 |
| Scrolling main-thread CPU (ms) | 454.8 / 463.4 / 464.3 | 452.0 / 458.3 / 460.0 |
| Scrolling process CPU (ms) | 729.8 / 741.0 / 745.8 | 730.0 / 738.2 / 740.5 |

The Texture scrolling figures in the both-framework run are noisier than the stored baseline
(σ 15-29 ms, 12 missed frames); against the stored baseline (430.5 ms main thread) Kime is
1.05-1.07×. Scrolling main-thread CPU moves by about 1% with this branch; the rest of the gap is
not in pending state or exclusivity checks (section 3, item 5).

## Results of the first part (iPhone Air, iOS 27.2.1, before merging main)

All rows are `scripts/bench.sh --only testNodeCreation --iterations 20` with Kime and Texture
measured in the same session, except "Full run" (the last `BENCHMARKS.md`, 2 × 10 iterations, old
harness). "Harness fixed" is the harness commit alone (Kime code as on main).

| Metric | Full run (K / T) | Harness fixed (K / T) | Final (K / T) | Final ratio |
|---|--:|--:|--:|--:|
| Clock (ms) | 9.09 / 8.54, σ 2.37 / 0.83 | 3.65 / 6.46, σ 0.26 / 0.21 | 2.86 / 6.65, σ 0.11 / 0.20 | **0.43×** |
| Process CPU (ms) | 9.81 / 9.15 | 4.83 / 7.56 | 3.89 / 7.74 | **0.50×** |
| Main-thread CPU (ms) | 0.08 / 0.05 | 0.03 / 0.03 | 0.027 / 0.027 | 1.00× |
| Heap growth (MB) | 15.97 / 15.17 | 16.03 / 15.23 | 13.10 / 15.23 | **0.86×** |

Simulator instructions retired per iteration (process, `proc_pid_rusage`, Release, iPhone 17
simulator on the Mac; steady to ±1%): Kime 64.6M → 45.3M (-30%), Texture 114M. On the device
(`testNodeCreationDiag`): Kime 58.7M before, Texture 102M.

Neighbouring scenarios after all changes (`--kime-only`, against the stored Texture baseline):

| Scenario | Clock K / T | Main-thread CPU K / T | Note |
|---|--:|--:|---|
| `testLayoutSerial` | 91.29 / 92.57 (0.99×) | 0.03 / 0.03 (1.05×) | main: 91.02 |
| `testDisplay` | 44.31 / 60.17 (0.74×) | 8.18 / 10.62 (0.77×) | same-session A/B below |
| `testSanityChecksums` | match | | `feedHeight=300300.0 textHeight=105821.0` |

Display A/B in one session (main's sources, then this branch's, same harness): clock 44.88 → 44.85
ms, main-thread CPU 8.47 → 8.26 ms. The difference from `BENCHMARKS.md` (43.7) is the warm, shared
phone, not this branch. Layout serial: 91.29-91.33 ms in two runs (main: 91.02 in the full run).

Under the old harness (the diagnostic's `settle(0.05)` variant, final code, one session), the worker
lands on efficiency cores: Kime 7.40 ms against Texture 15.27 ms (Texture 9.41 ms when it gets a
performance core). On a performance core after the warm-up: Kime 2.75 ms against Texture 6.41 ms.
Instructions on the device: Kime 44.9M, Texture 101-102M (0.44×).

## 1. The variance: core placement, not Kime

Per-iteration values from the last full run (`.dd-bench/results/20261203-082952-*`):

- Kime clock, run 2: 4.1, 5.1, then 9.7-11.3 ms. Run 1: 4.5, 5.9, 6.7, then 8-10.5. Texture drifts
  slowly from 7.4 to 10.5 ms in both runs.
- Kime's main-thread CPU jumps at the same iteration (0.045 → 0.11 ms), although the main thread
  only waits on a semaphore: the whole process got slower, not the creation code.

`testNodeCreationDiag` (a diagnostic commit, since dropped from the branch) logs, per iteration, the CPU core the worker
started and ended on (`pthread_cpu_number_np`; on the iPhone Air 4-5 are performance cores, 0-3
efficiency cores), worker and process CPU time, main-thread CPU, teardown time and instructions
retired. Two device sessions, 20 iterations per variant:

| Variant (worker before the timed body) | Kime median (ms) | Texture median (ms) | Started on a P core (K / T) |
|---|--:|--:|--:|
| as the benchmark: `settle(0.05)`, `.userInitiated` | 9.73 (P: 5.0-6.2, E: 8.5-11) | 15.49 (P: 8.2-9.6, E: 13-17) | 2 / 5 of 19 |
| `settle(0.5)` | 9.7 | 15.8 | 1 / 0 of 19 |
| worker queue `.userInteractive` | 9.32 | 14.14 | 1 / 2 of 19 |
| 5 ms spin first | 8.69 | 12.38 | 0 / 9 of 19 |
| **20 ms spin first** | **3.53** | **6.39** | **19 / 19 of 19** |

- **Cause:** the creation burst is short (5 ms on a cold P core) and follows 50 ms of idle main-thread
  work. The scheduler soon places it on an efficiency core, or on a P core that has not ramped up.
  The same work then takes about 2× (E) or 1.5× (cold P) as long. The shorter a framework's burst,
  the sooner it is demoted: in the full run Kime was on E cores from iteration 3 while Texture's
  longer burst mostly stayed on P cores. That run compared Kime on E cores with Texture on P cores.
- **Ruled out:**
  - *Teardown in the window.* The trees are released on main after `Bench.end` and synchronously:
    2.5-5 ms, finished long before the next iteration. Process CPU in the window equals the
    worker's CPU (no other thread runs).
  - *Main-thread work.* Main-thread CPU in the window is the same for both frameworks (0.03-0.04
    ms). Nothing Kime does during creation runs on main, apart from one framework-initialisation
    block (see change 2).
  - *Allocator state and caches.* Instructions per iteration are constant (58.7-60.0M) while the
    time doubles.
  - *Lazy one-time initialisation.* Only the discarded warm-up iteration is affected: 87M
    instructions against 59M.
  - *Thermal state.* Not determined directly, but the 20 ms spin makes the numbers stable on a
    phone that was warm from other agents' runs, so it does not matter here.
- **Fix (harness, commit `d098278`, both frameworks):** `Bench.measureOffMain(test) { … }`.
  - The worker spins for 20 ms, then busy-waits on an atomic flag.
  - Main calls `Bench.begin` and sets the flag. The body runs at once, and `Bench.end` follows.
  - The spin is outside the measured interval, apart from the few microseconds between `begin` and
    the flag.
  - Result: σ 0.26 / 0.21 ms instead of 2.37 / 0.83, and the ratio is placement-independent.

## 2. Making creation cheaper

Profiles: Time Profiler on the simulator, `testNodeCreationLoop` (creates and releases trees for
16 s on the worker), symbolicated with a copy of `scripts/bench-profile.py` that also prints
callers. Per tree, Kime allocates the node objects, one `DisplayNodeStorage`, one
`LayoutElementStyle`, one move lock and one pending-state value array per node. It takes about 25
lock round-trips. At the start, ~100 class-property accesses per node each went through
`swift_beginAccess`.

Changes, largest effect first (simulator instructions for 1,000 feed cells unless noted):

1. **No run-time exclusivity checks on `DisplayNodeStorage` in release builds** (`2640ab3`,
   droppable, its own commit): 60.2M → 46.3M (-23%), 4.35 → 3.63 ms.
   - Every stored property is `@exclusivity(unchecked)` behind `#if !DEBUG` (SE-0367 conditional
     attribute; checked with `swiftc -emit-sil`: `begin_access [dynamic]` present with `-DDEBUG`,
     absent without). Debug builds, and so the whole gate including stress tests and TSan, keep the
     dynamic checks and trap on a violation.
   - Swift checks each access to a class's stored property at run time: `swift_beginAccess`, a
     thread-local access set and `swift_endAccess`. In creation that was ~14% of the samples,
     spread over every setter.
   - The node lock already serialises all accesses across threads. Upstream's ivars have no such
     check.
   - What the check would still catch is a same-thread overlap: holding an `inout` (or in-place
     mutating, or iterating) access to a storage property while calling code that re-enters the
     node. The rule against that is written on the class; the audit is in section 3.
   - This is an unsafe-annotation-like change. It is its own last commit so it can be dropped.
2. **Rarely used node state out of line** (`60c6d82`): 62.4M → 60.2M, 4.74 → 4.35 ms. 368 bytes
   less per node (-2.1 MB heap per 1,000 trees, 15.97 → 13.10 MB, now 0.86× Texture).
   - About twenty properties move to `DisplayNodeColdStorage`, allocated on the first write of a
     non-default value. Examples: the view and layer blocks, did-load blocks, continuations, hit-test
     slop, the unflattened layout, transition defaults, performance measurements, context modifiers
     and the node controller.
   - The properties keep their names and defaults as computed accessors, so no call site changes.
   - Writing a default to a node without cold storage is a no-op. For example,
     `invalidateCalculatedLayout` clears the unflattened layout on every call.
   - Optionals are tested with a pattern, not `!= nil`: on `Layout?` an `Equatable` `!= nil`
     copied and compared the whole layout, 5% of creation in the first version.
   - Why it is faster: the 1,360-byte storage allocation was the single largest cost of creating
     a node (16% of samples, against 3% for the 632-byte `TextNode` object). At 992 bytes it is 10%.
3. **Storage created with its initial values; one initialisation dispatch** (`77aa5c9`): 64.6M →
   62.4M.
   - `DisplayNodeStorage(viewClass:layerClass:contentsScale:)` replaces four locked writes after
     init.
   - The default `TraitCollection` is built inline instead of copied from the global.
   - Off-main framework initialisation queues one main-queue block. Before, every node created
     before main ran queued one: 6,000 blocks for the first 1,000 feed cells built while main
     waited. Upstream initialised once.
4. **One font lookup for the text setters' ascender and descender** (`eca8d15`): 46.3M → 45.3M.
   - `TextNodeSupport.baselineMetrics(of:)` serves both values.
   - When the first font run covers the string, the last character's font is the same object, so
     it is not looked up and retained again. `-[UICTFont retain]` was visible in the setter.
   - Tested against the separate functions (`TextNodeBaselineMetricsTests`).

Device effect of 1-4 together, same session as Texture: clock 3.65 → 2.86 ms.

### Where the time goes now (simulator profile, Kime)

- Allocation: ~30%.
  - `DisplayNodeStorage` (992 B), 16%.
  - The pending-state value array (8 × 40 B, reserved on the first bridged write), 7% (gone with the typed pending state, section 3; creation is 2.86 → 2.55 ms after it and the merge).
  - `LayoutElementStyle`, 6%.
  - The node objects.
  - The move lock (`RecursiveUnfairLock`), 2%.
- Bridged setters into the pending state: ~17%.
- `attributedText` setter: ~21%, of which ascender/descender (font lookups) 9%, and invalidation,
  setNeedsDisplay and the deferred accessibility record.
- Texture, for contrast (same loop): its `pthread_setspecific`/autorelease traffic, the
  `_ASPendingState` object, `setUserInteractionEnabled:` (13% alone) and accessibility setters.
  Its teardown schedules ivars for main-thread deallocation. Throughput of the loop (create +
  release): Kime 2,637 rounds in 16 s, Texture 1,184.

## 3. Pending state, re-entrancy audit (after the coordinator's scroll findings)

Commits, in order: `6fc60f6` (take the pending state out before applying), `5aed14b` (typed pending
state; its message still says "WIP numbers", the numbers are here), `2640ab3` (exclusivity, above),
the merge of main, then `0102a2b` (direct single reads/writes of loaded nodes).

1. **Typed `PendingState`, apply as a switch** (`5aed14b`). The `Any` values array and the closure
   table (`BridgedPropertyTable` entries with `(CALayer, Any) -> Void` closures) are gone.
   - Storage: a set-bit mask; the 16 Boolean properties packed into a second `UInt64`; bounds,
     position, frame, contents scale, background colour and content mode (one byte) inline; every
     other property in a copy-on-write `RareBox` allocated by the first rare write. Inline size
     ≤ 128 bytes and `DisplayNodeStorage` ≤ 1,024 bytes (a test checks both: the first version, with
     alpha, anchor point, corner radius and gravity inline, pushed the storage past the 1,024-byte
     size class, and `testDisplay` main-thread CPU went up 4%).
   - `apply(to:)` walks the set bits in `Property` order and calls `applyValue(of:view:layer:)`,
     one `case` per property with the UIKit/CA statement and a typed field read. Order, targets
     (layer / view-or-layer / view-only) and defaults are unchanged; `BridgedKey` and the subscript
     are unchanged. `BridgedPropertyTable` stays as a thin facade (tests use it).
   - One deliberate carry-over: a pending `contents = nil` is still passed boxed (`Any` holding
     nil, which CALayer receives as `NSNull`), as before.
2. **Single reads and writes of loaded nodes** (`0102a2b`). The first version served
   `bridgedValue`/`setBridgedValue` on loaded nodes (main thread) through a temporary
   `PendingState`; `testDisplay` reads `contentsScale` of every displayed node on main and its
   main-thread CPU rose 8.10 → 8.36 ms (three interleaved runs each). `PendingState.readValue` /
   `writeValue` now go straight to the view or layer in one switch, with the value as an `Any` (the
   `_bridgeTransfer` hand-over across `MainActor.assumeIsolated` needs one; small values fit the
   existential's inline buffer). Display main-thread CPU: 8.15 (main) → 7.90 ms.
3. **`applyPendingViewState`** (`6fc60f6`) no longer calls `apply` on `storage._pendingViewState`
   in place: the value is taken out and reset first, then applied from the local. Same calls in the
   same order.
4. **Audit of in-place accesses held across calls** (KimeDisplay, KimeNodes, KimeLists,
   KimeControllers):
   - `DisplayNodeStorage` (all `storage._…` uses, including `CollectionView`, `TableViewCell`,
     `NodeController`, `DisplayView+Accessibility`): no `for … in storage._x`, no `&storage._x`
     except `setAccessibilityValue`'s `setNodeValue(&storage._accessibility)` (all callers are
     one-field assignments). Mutating calls in place (`_subnodes.insert/removeAll { $0 === x }`,
     `_interfaceStateDelegates.append/removeAll { $0.delegate == nil }`, `_pendingDisplayNodes`
     insert/remove, `_onDidLoadBlocks.append`, `_loadContinuations` subscript/removeValue,
     `_clipCornerLayers[i] =`, `_pendingViewState[key] =`) have predicates and bodies that do not
     call out. Assignments that could drop the last reference to a view, layer or node inside the
     access: `baseDeinit` and `lockedTakeLayers` take the values out first; `_placeholderImage`,
     `_layoutSpecBlock`, `_pendingLayoutTransition(Context)` releases cannot reach this node.
   - Mutex-guarded state in the other modules (every `withLock` closure, 314 one-line and 177
     multi-line, every `inout` argument and `for … in` over a stored property): pure apart from the
     items under Findings. KimeControllers has no locks or in-place accesses. `for … in` over a
     class property iterates a copy (the access ends at `makeIterator`).
   - The full debug gate (dynamic exclusivity checks on, stress tests, TSan) passes.
5. **Exclusivity and isolation checks in the scroll profile now.** With the release-only
   attribute, `swift_beginAccess` is not among the top 25 self-time symbols of the scrolling main
   thread (Time Profiler, this branch). `MainActor.assumeIsolated` (a dynamic executor check) runs
   once per bridged read/write of a loaded node and per layout callback; it is needed to call UIKit
   from the nonisolated bridged accessors, and it does not show as self time either.

## Tried, measured, rejected

- **Lazy move lock** (`AtomicLazyReference`). It would save one allocation per node at creation,
  but every subnode takes its move lock when the cell lays out (`automaticallyManagesSubnodes`). The
  allocation would only move into `testLayoutSerial`'s window. Not done.
- **Lazy `LayoutElementStyle`** (upstream allocates `_style` lazily). Every node's style is read
  during layout, so this would also only move the cost. Not done.
- **`settle(0.5)`, `.userInteractive` worker QoS, a 5 ms spin** as harness fixes. None keeps the
  worker on a performance core (table above).

## Findings for other modules

- **`KimeLists/Data/CellElement.swift:72-83` (`CellElementPayload.node`), re-entrancy risk.** The
  user's node block, `setCollectionElement` and `propagateTraitCollection` (which calls the open
  `asyncTraitCollectionDidChange(previous:)` on the node and its subnodes) run inside the element's
  non-recursive `Mutex`. A block or override that touches the same element again (`element.node`,
  `traitCollection`, `nodeForItem(at:)` for the same item) traps on the second lock. Running the
  block under the lock is upstream's behaviour; the trait propagation under it is new. Fix: a
  separate allocate-once lock, or propagate traits after unlocking. Not in my files.
- **`KimeNodes/Image/ImageProtocols.swift:237, 242` (`DefaultImageLoading.downloader` / `.cache`).**
  The user-supplied provider closure is called inside the `providers` Mutex; a provider that reads
  the other provider or creates a `NetworkImageNode` re-enters and traps. Fix: copy the closure out,
  call after the lock (and drop replaced closures after the lock in `setProviders`).
- **Lower risk, objects released inside a lock:** `DataController.swift:255, 308, 836-839` (map
  assignments can deinit removed `CellElement`s and their nodes inside `maps`), `VideoNode.swift:538`
  (`playerNode = nil` inside `videoStorage`), `ControlNode.swift:215-222, 266-276` (a target loaded
  strongly inside `controlStorage` could deinit there if another thread drops it). Safe today;
  taking the old value out and dropping it after the lock would make it unconditional.
- **Allocation size.** `TextNode` is 632 bytes, mostly `TextNode.State` (368, with a 144-byte
  `TextContainer`). The same out-of-line treatment for rarely used text state (highlight, link and
  truncation customisation) would shrink it. That is KimeNodes/Text, shared with perf2-text, and it
  is not needed for the target.

## Proposals for the integrator

1. **Take the harness commit (`d098278`)** and re-baseline Texture with it. The stored baseline
   (8.54 ms) is a P-core figure from the old harness; with the warm-up Texture measures 6.4-6.5 ms.
   `Bench.measureOffMain` could also replace `begin` / `offMain` / `end` in `testLayoutSerial` and
   `testLayoutConcurrent` for consistency. Those bursts are long (66-92 ms), ramp up within
   themselves, and were already stable (0.4-0.6% spread), so it is optional there.
2. **Optionally add instructions retired as a metric.** It does not depend on core or frequency.
   `proc_pid_rusage` is not in the iOS SDK headers, but it resolves with `dlsym` (which needs an
   `unsafeBitCast` of the symbol in the harness). The diagnostic commit is dropped from this branch;
   the metric needs a sampler in `BenchHarness` plus a column in `bench-report.py`, so it is left to
   the integrator.
3. **Exclusivity checking package-wide.** Change 1 removes the checks for one class. Building the
   whole package with `-enforce-exclusivity=unchecked` in Release (tried locally, not committed) gave
   64.6M → 49.2M instructions in creation (-24%) before any other change. It would apply to
   layout, display and scrolling too. It is an unsafe flag, and SwiftPM refuses unsafe flags in
   packages consumed as remote dependencies. The per-class annotation is the shippable form. Other
   hot classes could get the same treatment where a lock guards every access.
4. **Main-thread CPU in this scenario** is XCTest's own metric start/stop on the main thread, 0.03
   ms for both frameworks. Kime runs nothing there during creation. The ratio moves between 1.02×
   and 1.12× at 1 µs resolution and cannot reach 0.95× by changing either framework.

5. **Allow-list entry** for `Docs/Porting/unsafe-allowlist.txt` (proposed text):
   `Sources/KimeDisplay/DisplayNode.swift  @exclusivity(unchecked) on DisplayNodeStorage stored
   properties, release builds only (#if !DEBUG). Invariant: every access holds the node's
   instanceLock; no inout, in-place or iterating access to a storage property is held across a call
   that can re-enter the node, and no last reference to a view/layer/node is dropped inside one.
   Debug builds keep dynamic enforcement.` `scripts/check-unsafe.sh` should flag
   `@exclusivity(unchecked)` like the other unsafe annotations, so a new use needs an entry.

## Gate

`KIME_SIM=… scripts/verify.sh all full` on `0102a2b` (merged main; debug, so dynamic exclusivity
checks on): OK. Build (iOS and tvOS simulators), all test suites, the Thread Sanitizer run (no reports), and `check-unsafe` all pass. No new warnings in Sources.
