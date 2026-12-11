# Performance pass: layout (perf-layout)

Scope: `Sources/KimeLayout/**`, `Sources/KimeDisplay/DisplayNode+Layout.swift`,
`Sources/KimeDisplay/DisplayNodeLayout.swift`. Scenarios: `testLayoutSerial`, `testLayoutConcurrent`.

## Results (iPhone Air, Kime ÷ stored Texture baseline)

`scripts/bench.sh --kime-only --only testLayoutSerial,testLayoutConcurrent,testSanityChecksums` (1 run ×
10 iterations, compared with the stored Texture baseline). "Before" is the baseline in `BENCHMARKS.md`
(Kime `6db99f7`). "After" was measured on a phone the other agents had kept busy, which runs a few percent
slow, so the gain is if anything understated.

| Scenario | Metric | Texture | Kime before | Kime after |
|---|---|--:|--:|--:|
| `testLayoutSerial` | Clock (ms) | 94.94 | 106.50 (1.12×) | **102.97 (1.08×)** |
| | Process CPU (ms) | 95.79 | 107.24 (1.12×) | **103.70 (1.08×)** |
| | Main-thread CPU (ms) | 2.70 | 1.26 (0.47×) | 1.31 (0.48×) |
| | Peak footprint growth (MB) | 27.98 | 0.02 | 0.06 |
| `testLayoutConcurrent` | Clock (ms) | 68.33 | 70.72 (1.04×) | **68.71 (1.01×)** |
| | Process CPU (ms) | 200.20 | 225.90 (1.13×) | **215.64 (1.08×)** |
| | Main-thread CPU (ms) | 3.17 | 1.48 (0.47×) | 0.73 (0.23×, σ 0.75) |
| | Peak footprint growth (MB) | 27.92 | 0.03 | 0.18 |

Checksums identical (`feedHeight=300300.0 textHeight=105821.0`, matching Texture). An intermediate run after
changes 1-3 (before change 4) gave 102.64 ms serial and 68.91 / 215.19 ms concurrent: change 4 is not
measurable on the device (it is about 5% of the spec engine on the host).

**Target not met:** both scenarios are still above 1.00×. The remaining gap is text measurement, which is
outside this agent's modules (next section).

## Where the time goes

Profiles of `testLayoutSerial` on the device (`scripts/bench-profile.sh`, 1 sample = 1 ms CPU), before any
change:

| | Kime | Texture |
|---|--:|--:|
| `layoutThatFits` of the cell (all samples) | 855 | 563 |
| … of which text measurement (`TextNode.calculateSizeThatFits` / `-[ASTextNode2 calculateSizeThatFits:]`) | 746 (87.2%) | 482 (85.6%) |
| … of which everything else (spec engine, node glue, flattening) | 109 (12.8%) | 81 (14.4%) |

Scaled to the benchmark's clock (Kime 106.5 ms, Texture 94.9 ms per iteration), text measurement is
about 92.9 ms for Kime against 81.2 ms for Texture, and the rest about 13.6 ms for both. **The whole
1.12× gap was text measurement**; the layout engine and node glue were already on par with Texture.
The layout-side changes below cut the non-text part, but the scenarios cannot reach 0.95× without the
text-measurement work (see "Findings for other modules").

Non-text breakdown before (109 samples): `DisplayNode.isRightToLeft` 22 (a `CFBundle` localization lookup
and `Locale.Language` resolution per layout-spec evaluation), stack spec 52 (of which item copies ~23:
`initializeWithCopy for StackLayoutSpecItem`, weak-reference copies of `Layout.element`), spec
deallocation ~14, `filteredNodeLayoutTree` 11, `propagateTraitCollectionDown` 4, the child nodes' own
`layoutThatFits` glue 9.

## Changes (largest effect first)

1. **Cache the application layout direction** (`DisplayNode+Layout.swift`). `isRightToLeft(.unspecified)`
   resolved `Bundle.main.preferredLocalizations` and a `Locale.Language` on every node whose layout comes
   from a spec. The localization is fixed at launch (as UIKit's `UIApplication.userInterfaceLayoutDirection`),
   so it is now read once into a `static let`. About 20% of the non-text time; it also takes CFBundle's
   global locks off the concurrent path.
2. **Stack engine copies** (`StackPositionedLayout.swift`, `StackUnpositionedLayout.swift`,
   `StackLayoutSpec.swift`). The positioned layout builds the positioned sublayouts directly instead of
   copying every item three times (COW copy of the line, append to the item list, `map(\.measuredLayout)`);
   the flex step reads the line's items in place instead of holding a copy that forced a COW copy when
   items were relaid out; the item array is handed to the lines with `consume`; `useOptimizedFlexing`
   counts without building a filtered array; the never-read `style.size` snapshot in
   `StackLayoutSpecChild` is gone (one lock and 96 bytes per item copy).
3. **Flattening** (`Layout.swift`). `filteredNodeLayoutTree()` recurses over the sublayout arrays in place
   (same order, same arithmetic) instead of copying every layout-spec layout into a work stack, and sets
   the retained element while building the result instead of a second `map` over it. Each absolute
   position is ceiled once instead of twice.
4. **Style reads are atomic** (`LayoutElementStyle.swift`). `spacingBefore/After`, `flexGrow/Shrink`,
   `alignSelf`, `ascender/descender` are `Atomic` (exchange on set, load on get), as upstream's
   `std::atomic` fields; the stack engine reads them 15-20 times per child. `size`, `flexBasis`,
   `layoutPosition`, extensions and the delegate stay under the mutex.

Host micro-benchmark of the spec engine alone (1,000 feed-cell spec trees with fake leaf elements,
`swift build -c release`, best of 60, same-window A/B): main 7.7 ms → 5.3-5.5 ms (−30%).

## Gate

- `scripts/verify.sh KimeLayout full`: OK (142 tests, TSan clean).
- `KIME_SIM=… scripts/verify.sh all full`: build (iOS and tvOS simulator) OK; tests: all suites passed;
  TSan: no ThreadSanitizer reports, all suites passed except one timeout in
  `ListAsyncAPITests.coordinatorCancel` (KimeLists, a 23 s `waitUntil`), which passes when re-run
  (`KIME_ONLY=ListAsyncAPITests scripts/verify.sh KimeLists tsan`: OK). An earlier full run had timeouts
  in `MultiplexImageNodeTests` / `MultiplexImageNodeCancellationTests` (KimeNodes, async image-download
  waits) that pass on re-run. Both are timing-sensitive tests on a machine shared by four agents, in code
  this change does not touch. `check-unsafe`: OK, with no new unsafe annotations.

## Tried and rejected

- Passing only the child and the measured size to the `relayoutItems` closure instead of the item, to
  avoid copying the item: 8-10% *slower* on the host micro-benchmark (the original call already passed
  the item borrowed; reading `items[index].child` and `items[index].layout?.size` separately copied more).

## Concurrent scenario: contention

The concurrent profile (150 iterations, 12 s window) shows 25.8% of all CPU samples in `__ulock_wait2`.
Every one of them sits inside CoreText shaping and positioning (`TOpenTypeMorph::ShapeGlyphs`,
`TOpenTypePositioningEngine::PositionRuns` under `CTFramesetterCreateWithAttributedString` and
`CTLineCreateWithAttributedString`), called from `TextNode.calculateSizeThatFits`. None of it comes from a
Kime lock. Texture's concurrent profile shows the same: 29.0% in `__ulock_wait2` (4,983 vs 4,970 samples
for Kime), so this is CoreText's internal font-table locking, paid equally by both frameworks. The
layout side has no shared lock, global cache or atomic on the hot path: `Layout.shouldRetainSublayoutElements`
is one relaxed load per `Layout`. The CFBundle lookup removed in change 1 was the only process-wide
state it touched. In the concurrent run the non-text part is 6.5% of CPU for Kime and 9.1% for Texture.

What remains of it: weak-reference machinery around `Layout.element` (`formWeakReference`, weak
copy/assign/destroy, and slow-path retain/release on objects that now have a side table) is about 23% of
the non-text samples; spec deallocation (spec + `LayoutSpecCore` + `LayoutElementStyle` + children arrays)
about 11%; `ScreenScale.current` task-local reads in pixel rounding about 4%.

## Findings for other modules

**Text (KimeText / KimeNodes): the whole remaining gap.** Text measurement is 87% of `testLayoutSerial`
(Kime about 92.9 ms vs Texture 81.2 ms per iteration) and about 93% of `testLayoutConcurrent`. Under
`TextNode.calculateSizeThatFits` (746 samples, serial, before):

| Symbol | Samples | Note |
|---|--:|---|
| `TextLayoutCache.layout(container:text:)` → `LayoutBuilder.init` | 594 | CoreText framesetter work, as Texture's `+[ASTextLayout layoutWithContainer:text:]` |
| `TextNodeSupport.composedTruncationText(truncation:additionalMessage:text:cleansingCoreText:)` | 91 | per measurement; includes `NSLocalizedString` 23 (truncation token looked up every time) and `Dictionary` bridging of attribute dictionaries ~28. Suggest caching the default token and building it once per attribute set |
| `LayoutBuilder.truncatedLine(…)` | 80 | `CTLineCreateWithAttributedString` 60; check whether the truncation line is built for texts that fit |
| `TextLayoutCache.Entry` / `TextLayout` deinit, `[(constrainedSize:, layout:)]` destroy | ~23-45 | LRU eviction frees layouts on the measuring thread (Texture's unbounded `NSCache` never evicts here and keeps 28 MB instead) |
| `TextNode.prepared(_:truncationMode:shadow:isForIntrinsicSize:)` | 16 | |

**Kernel (KimeCore):** `ScreenScale.current` reads a `@TaskLocal` on every `ceiledToPixel` /
`flooredToPixel` call (`TaskLocal.get` + `swift_task_localValueGetImpl` ≈ 3-4% of the non-text layout
samples; `Layout.init` alone does two reads per layout). A `ceiledToPixel(scale:)` variant (or reading the
scale once per layout pass) would let `Layout.init` and the flattening read it once.

## Proposals for the integrator

- `scripts/bench-profile.sh`: with the default 40 iterations `testLayoutConcurrent` finishes in about 5.6 s,
  and after the 4 s delay plus xctrace start-up the 12 s recording caught none of it (0 samples). It
  worked with `BENCH_PROFILE_ITERATIONS=150 BENCH_PROFILE_DELAY=3`. Consider a per-scenario default.
- `scripts/bench-profile.py`: an `--exclude SYMBOL` filter (drop samples whose stack contains it) made it
  easy to separate the layout engine from text measurement (`--under DisplayNode.layoutThatFits
  --exclude TextNode.calculateSizeThatFits`). It is a 3-line change; I used a scratch copy.
- Not done (semantic change): `Layout` holds its element weakly (as upstream `ASLayout`), which gives
  every layout spec a Swift side table and slow-path refcounting. `unowned` would avoid that, but reading
  `element` after the element is released would trap instead of returning `nil`.
