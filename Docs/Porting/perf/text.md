# Performance pass: text (perf-text)

Scope: `Sources/KimeText/**` and `Sources/KimeNodes/**`. Scenarios:
- `testTextMeasurement`;
- the text and image node share of `testNodeCreation`;
- text measurement inside `testLayoutSerial` and `testLayoutConcurrent`;
- text and image drawing in `testDisplay`.

Branch `worktree-agent-a43ccd9b122a9559f`, merged with main `f3f092f` (the layout, kernel and lists
passes).

## Results (iPhone Air, iOS 27.2.1)

"Before" is the baseline in `BENCHMARKS.md`, Kime against the stored Texture baseline. "After" is
`scripts/bench.sh --only testTextMeasurement,testNodeCreation,testDisplay,testLayoutSerial,testLayoutConcurrent,testSanityChecksums`,
with Kime and Texture measured in the same session (1 run × 10 iterations each). It is taken after
merging main, so the layout, node creation and display rows include the other passes. The text
measurement and display gains are this pass's.

| Scenario | Metric | Before: Kime / Texture | After: Kime / Texture (same session) |
|---|---|--:|--:|
| `testTextMeasurement` | Clock (ms) | 69.67 / 65.45 (1.06×) | **66.18 / 65.45 (1.01×)** |
| | Process CPU (ms) | 70.21 / 65.99 (1.06×) | **66.50 / 66.01 (1.01×)** |
| | Main-thread CPU (ms) | 70.82 / 66.44 (1.07×) | **67.01 / 66.53 (1.01×)** |
| | Peak footprint growth (MB) | 0.34 / 21.05 | 0.29 / 21.31 |
| `testDisplay` | Clock (ms) | 65.36 / 60.61 (1.08×) | **43.91 / 60.29 (0.73×)** |
| | Process CPU (ms) | 65.96 / 61.30 (1.08×) | **44.60 / 61.01 (0.73×)** |
| | Main-thread CPU (ms) | 11.43 / 10.64 (1.07×) | **8.52 / 10.69 (0.80×)** |
| | Peak footprint growth (MB) | 17.77 / 23.11 | 17.15 / 23.35 |
| `testLayoutSerial` | Clock (ms) | 106.50 / 94.94 (1.12×) | **93.36 / 95.48 (0.98×)** |
| | Process CPU (ms) | 107.24 / 95.79 (1.12×) | **94.08 / 96.38 (0.98×)** |
| | Main-thread CPU (ms) | 1.26 / 2.70 | 2.31 / 2.74 (0.84×), see Findings |
| `testLayoutConcurrent` | Clock (ms) | 70.72 / 68.33 (1.04×) | **66.91 / 68.91 (0.97×)** |
| | Process CPU (ms) | 225.90 / 200.20 (1.13×) | **194.04 / 197.38 (0.98×)** |
| | Main-thread CPU (ms) | 1.48 / 3.17 | 1.27 / 3.13 (0.41×) |
| `testNodeCreation` | Clock (ms) | 12.04 / 8.46 (1.42×) | 10.60 / 10.41 (1.02×), σ 2.4 / 1.7 |
| | Process CPU (ms) | 12.61 / 9.02 (1.40×) | 11.63 / 11.10 (1.05×) |
| | Heap growth (MB) | 16.51 / 15.17 | 15.97 / 15.17 (1.05×) |

The checksums match Texture (`feedHeight=300300.0 textHeight=105821.0`).

The device was shared with three other agents and ran noisy, node creation most of all: σ 2-3 ms in
every run for both frameworks, and Texture's own median moved from 8.46 to 12.78 ms between sessions.
Simulator instructions retired are steadier for node creation: 159.8 kI before, 119.2 kI after this
pass's changes (-25%; kernel changes not included).

**Not met:** `testTextMeasurement` is at 1.01×, not ≤0.95×. About 95% of its samples are inside
CoreText (`CTFramesetterCreateWithAttributedString` ≈65%, `CTFramesetterCreateFrame` ≈19%). Those are
the same calls with the same input that Texture makes. Kime's own frames under the measurement are
about 3% (`TextLine.init` 2%, node and cache 1%). See "Tried, measured, rejected" for the attempts to
make fewer CoreText calls.

## Changes, largest effect first

Effects are simulator instructions retired (Release, perf-text simulator) unless marked as device.

1. **Layout reuse across container sizes** (`TextLayout.reused(in:)`, `TextLayoutCache`). A cached
   layout now serves another container size when laying out again would give the same result:
   - **same width, other height:** the frame is always `TextContainer.maxSize` tall, so the lines
     are the same. The kept lines must still fit, and a line the height hid must still not fit.
   - **narrower width:** every line, without its trailing whitespace, must still fit.
     CoreText breaks at the last opportunity that fits, so every break stays. It is ruled out for:
     non-left alignment, right-to-left runs, negative tail indent, non-word-wrapping line breaks,
     hyphenation, truncated lines, paths, exclusion paths, vertical form, and line-position modifiers.

   Upstream required an equal size, so the draw at the measured bounds always laid the text out again.
   `TextLayoutReuseTests` checks the rule: about 20 texts in several scripts, fonts and paragraph
   styles, 6 widths, 4 row and truncation settings, 2 heights, 16 candidate sizes each. Every reused
   layout is compared with a fresh one: lines, positions, rows, truncation, bounds, attachments and
   row edges. The tests caught two unsafe cases, and both are now excluded:
   - character wrapping is not monotonic in width;
   - an end-truncated line can keep a different prefix at a narrower width.
2. **Natural alignment kept when the text runs left to right** (`TextNode.prepared`). Upstream forced
   `.left` on every non-left paragraph style when measuring the intrinsic size. For natural alignment
   that only changes anything for right-to-left paragraphs, so text without right-to-left characters
   or marks (and without an RTL base direction) keeps its style. The measured text is then the drawn
   text, so the draw finds the measured layout in the cache (change 1); the measurement also skips one
   copy. Tests: `TextNodePreparedTextTests`, including natural vs left giving identical layouts.
   Changes 1 and 2 together: `testDisplay` 867.4 → 588.9 kI (-32%); on the device 64.3 → 43.9 ms.
3. **Swift-backed strings are copied before CoreText** (`LayoutBuilder.typesettingString`). An
   `NSAttributedString` made from a Swift `String` is backed by `Swift.__StringStorage`, and CoreText
   reads it about 10% slower in `testLayoutSerial`. Upstream copied every text before measuring. Kime
   stopped doing that (change 6), so this regressed until strings without direct UTF-16 storage were
   copied once per layout build. `testLayoutSerial`: 1600 → 1462 kI with change 2 in place.
4. **Off-main accessibility updates deferred, not queued** (`TextNodeCommon.swift`, known issue 1). An
   off-main `attributedText` set used to queue one main-queue block that retained the node. Now it
   records the pending update in the node's text state. The update is applied when:
   - accessibility is read or written through the node;
   - the node loads (`didLoad`);
   - for a loaded node, by one main flush per batch of changes.

   Observable values are those of upstream's synchronous update (`TextNodeDeferredAccessibilityTests`,
   13 tests including "does not retain the node"). Node creation:
   - old main-queue hop: 159.8 kI;
   - a synchronous update under the node lock (tried first): 172.9 kI;
   - deferred: 154.9 kI.
5. **Node initialisers** (`TextNode`, `TextKitTextNode`, `ImageNode`):
   - the defaults are written in one node-lock section;
   - the inherited shadow defaults are cached in a static: `BridgedKey.shadowColor.defaultValue`
     created a CGColor on every read, which was ~20% of `TextNode.init`;
   - one shared default placeholder `UIColor`, as upstream's `ASDisplayNodeDefaultPlaceholderColor()`;
   - ascender and descender are read through `CFAttributedStringGetAttribute` with constant keys:
     `attribute(_:at:)` returned `Any`, and its cast was most of the cost.

   Node creation: 128.8 → 119.2 kI for the last three items.
6. **Measurement without copies** (`TextNode.prepared`): the text is copied only when an attribute must
   change. The paragraph style is copied only after the early return.
7. **Truncation text**: the default token is a static (it was rebuilt with `NSLocalizedString` on every
   measurement). The end-of-text attributes are merged through CoreFoundation instead of Swift
   dictionary bridging, and the last composition is memoised by its inputs (truncation, message, end
   attributes). Device text measurement profile: 2.2% → 1.0%.
8. **`TextLayoutCache` LRU in O(1)**: an array-backed doubly linked list replaces a scan of all 1,000
   entries for the oldest on every insertion once full. Evicted slots are released outside the table
   lock. Tests: `evictsLeastRecentlyUsedText`, `entryLimitOfOne`.
9. **Layout scans through CoreFoundation**: the drawing-needs scan and the attachment lookup use
   `CFAttributedStringGetAttributes` and constant `CFString` keys. The final attachments loop skips
   lines without attachments.
10. **Perf test fixture** (known issue 2): `TextNodePerformanceTests.realisticDataSet()` decodes with a
    non-secure `NSKeyedUnarchiver`. The iOS 27 secure decoder rejects the fixture's nesting depth.
    `performanceRealisticData` now passes on the device.

Device text measurement after changes 4-9, before 1-3: 66.93 ms against Texture's 66.23 ms in the
same session (1.01×). Changes 1-3 do not affect this scenario: each text is measured once, at one size.

## Known issue 2: `performanceOneParagraphLatinWithTruncation`

The relative performance is UIKit time ÷ node time, so higher means faster. Kime's `TextKitTextNode`
measures 0.50 (about 2× UIKit), and upstream's range 0.1...0.3 expects 3.3-10× UIKit. The test fails
because the node is faster than expected; `TextKitTailTruncater` is a faithful port. As approved by
the coordinator, the upper bound is widened to 0.7 and the lower bound is kept. Recorded in
`Docs/Porting/KimeNodes.md` (Test changes).

## Tried, measured, rejected

- **Releasing evicted layouts on a background queue**, in batches of 64. On the measuring thread
  this was 3-6% (freeing CoreText frames; Texture's unbounded `NSCache` never evicts). On the device:
  - text measurement process CPU got worse, 67.2 → 73.3 ms, and clock did not improve;
  - layout serial CPU 98.7 → 110.0 ms.

  Reverted.
- **Synchronous accessibility update** under the node lock (instead of change 4). It was correct, but
  node creation cost +8% instructions (pending-state dictionary writes).
- **Typesetter instead of framesetter for the plain case** (coordinator item 2). This was measured
  before writing the line-origin reproduction: `CTTypesetterSuggestLineBreak`/`CreateLine` over 500
  feed-like strings, against `CTFramesetterCreateFrame`, on the host. The two were within 2-4% of
  each other, inside the run-to-run noise: line breaking (ICU) dominates both, and the frame's own
  overhead is small. Reproducing the frame's origins (paragraph spacing, line height limits, indents)
  exactly is not worth that.
- **Stopping at the line limit** (coordinator item 1). Shaping (`CTFramesetterCreateWithAttributedString`
  → `TTypesetterAttrString::Initialize`) shapes the whole string up front, and it is 65% of a layout. A
  line limit can only save part of the breaking (`CreateFrame`, 19%) for text past the limit. In the
  feed, most bodies need fewer than the 6 allowed lines.
  - The only large saving would be shaping a prefix of the string. Line breaks near the prefix end can
    change (break-iterator context, shaping across the cut). End truncation also needs the text after
    the last line, so identical output cannot be guaranteed.
  - Not done.
- **Shaping reuse across widths** (coordinator item 3). This is done at the layout level instead
  (change 1): a reused layout needs no CoreText work at all. A cached `CTTypesetter` per text would also
  serve widths where the breaks change. However, the frame path (paragraph styles, origins) would then
  have to be rebuilt from lines (item 2).

## Remaining

- `testTextMeasurement` ≈1.01×: the CoreText floor, see above.
- In `testDisplay`, text drawing is now mostly glyph rasterisation (`ripc_DrawGlyphs` →
  `CGSColorMaskCopyARGB8888`, ~70% of `TextNode.draw`). `TextLayoutCache.layout` is down to 5.5% of
  it: the draws that still miss are narrower than the measured width with a truncated line, or not
  left-aligned.
- `ImageNode.displayImage` is 266 of 6,545 samples. Most of it is UIKit image drawing and context
  clearing.

## Findings for other modules

- **Benchmarks (integrator).** The `testLayoutSerial` main-thread CPU (1.26 → 2.31 ms) is a harness
  artefact:
  - Swift may release `nodes` after its last use, and that use is the closure passed to `Bench.offMain`.
  - The previous iteration's trees are therefore deallocated inside the measured window. Instrumented
    on the simulator, the extra time sits between the end of the `offMain` wait and `Bench.end`.
  - Before change 4, queued accessibility blocks kept the trees alive until the next `settle`.
  - Proposal: `withExtendedLifetime(nodes)` after `Bench.end(self)` in the layout scenarios. The same
    applies to `testNodeCreation` (main-thread CPU 0.10 vs 0.06 ms).
- **KimeLists (lists).** `ListAsyncAPITests.coordinatorCancel` is load-sensitive under TSan. Before
  the merge of main, it failed in 3 of 3 whole-module TSan runs of this branch and passed in 2 of 2 on
  main; after the merge it passes. It always passed alone.
  - Under TSan every test in that run takes ~20 s.
  - The test waits 10 s (`waitUntil`) for a cancellation delivered on the main actor.
  - On main it passed at 21.2 s, so it is close to the limit there too.
- **KimeDisplay (kernel).** `+[UIGraphicsImageRenderer prepareCGContext:]` → `CGContextClearRect`
  (`__bzero`) is 37% of the display background CPU. A context known to be fully overdrawn (opaque
  nodes) could skip the clear.
- **KimeDisplay (kernel).** `BridgedKey<CGColor?>.shadowColor` (and the other shadow keys) are
  computed statics whose `defaultValue` creates a CGColor on every access. A `static let` would make
  this pass's cache unnecessary.
- **KimeDisplay (kernel).** `accessibilityAttributedLabel` cannot be overridden by subclasses. With an
  open property, text nodes could also flush the deferred accessibility update when it is read (today
  that read returns the previous label until a trigger runs; see the KimeNodes ledger).

## Proposals for the integrator

- `withExtendedLifetime(nodes)` past `Bench.end` in `testLayoutSerial`, `testLayoutConcurrent` and
  `testNodeCreation`, as above.
- No `Package.swift` or allow-list changes, and no new `@unchecked Sendable`, `nonisolated(unsafe)` or
  `unsafeBitCast`. The allow-listed `CoreTextBox` now also carries immutable values:
  - constant `CFString` attribute keys (static key tables in KimeText and KimeNodes);
  - the memoised truncation composition's end-of-text attribute dictionary (a `CFDictionary` from
    `CFAttributedStringGetAttributes`, never mutated).

  Both fit its documented invariant (immutable CF objects).
