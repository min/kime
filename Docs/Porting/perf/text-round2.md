# Performance pass, round 2: text measurement (perf2-text)

Scope: `Sources/KimeText/**` and the text files in `Sources/KimeNodes/Text/**`. Scenario:
`testTextMeasurement`, and through it the text share of `testLayoutConcurrent`,
`testLayoutSerial` and `testCollectionBatchUpdate`.

Branch `worktree-agent-af2e18c9bb15c54a4`, started on local `main` `63930e9`, with `main` `4c3ee48`
(round-2 scrolling) merged in before the final numbers. After that merge the coordinator passed on
three text findings from the scrolling profile; they are handled under "Scrolling findings".

## Results (iPhone Air, iOS 27.2.1)

"Before" is `BENCHMARKS.md` (Kime `e3c4e58`, 2 runs × 10 iterations). "After" is
`scripts/bench.sh --kime-only` on this branch (1 run × 10 iterations, testTextMeasurement × 20),
against the stored Texture baseline. The phone was shared with three other agents. To tell a change
from the phone's state, every text measurement run also ran `testTextMeasurementUIKit` (UIKit
`boundingRect` on the same strings): it moved between 61.5 and 62.1 ms across my runs, against
61.7 ms in the baseline.

| Scenario | Metric | Before (ms) | After (ms) | Texture (ms) | Before K/T | After K/T |
|---|---|--:|--:|--:|--:|--:|
| 3. Text measurement | clock | 66.40 | 64.23 | 64.87 | 1.02× | 0.99× |
| | CPU (process) | 66.97 | 64.79 | 65.45 | 1.02× | 0.99× |
| | main thread | 67.50 | 65.29 | 65.94 | 1.02× | 0.99× |
| 3r. UIKit `boundingRect` (drift reference) | clock | 61.7 | 61.89 | 61.06 | 1.01× | 1.01× |
| 2a. Layout, serial | clock | 91.02 | 83.95 | 92.57 | 0.98× | 0.91× |
| | CPU (process) | 91.64 | 84.57 | 93.20 | 0.98× | 0.91× |
| 2b. Layout, concurrent | clock | 66.07 | 63.96 | 66.04 | 1.00× | 0.97× |
| | CPU (process) | 195.33 | 183.38 | 198.43 | 0.98× | 0.92× |
| 5. Collection batch update | clock | 105.31 | 102.58 | 105.02 | 1.00× | 0.98× |
| | CPU (process) | 294.96 | 276.04 | 302.79 | 0.97× | 0.91× |
| | main thread | 5.66 | 5.63 | 6.15 | 0.92× | 0.92× |
| 6. Scrolling (on `main` `4c3ee48`) | CPU (process) | 810 | 728.14 | 754.29 | 1.07× | 0.97× |
| | main thread | 461 | 456.35 | 430.52 | 1.07× | 1.06× |

Text measurement by step (clock, 20 iterations, each run with its UIKit reference):

| Step | Kime | UIKit | Kime / UIKit |
|---|--:|--:|--:|
| Before | 66.40 | 61.73 | 1.076 |
| `TextLine` without the attachment scan | 64.81 | 61.70 | 1.050 |
| + plain typesetter | 64.49 | 61.74 | 1.045 |
| + frame on demand, composed truncation texts kept | 64.25 | 62.07 | 1.035 |
| + fewer arrays, typesetter stops at the row limit (final) | 64.23 | 61.89 | 1.038 |

The scrolling "before" is the coordinator's figure for `main` `4c3ee48`. Display and node creation
did not move beyond their noise: display 44.0 ms (before 43.7; an A/B run of `63930e9` against this
branch on the same phone gave 44.47 vs 44.82), node creation 9.2–10.1 ms (σ about 2; before 9.1;
the A/B run gave 9.44 vs 9.24). Scrolling clock time is set by the display link (4,105.8, unchanged).
The last full run (after the scrolling changes): text measurement 64.02 ms (UIKit 61.83), layout
concurrent 63.79, collection batch update 103.72 (CPU 273.78), display 44.03.

The checksums match Texture on the device (`feedHeight=300300.0 textHeight=105821.0`).

**`testTextMeasurement` target not met:** 0.99× (0.985× normalised by the UIKit row), not ≤ 0.97×.
The layout scenarios that depend on text measurement are now all below Texture on clock and CPU.
Why the measurement itself stops at ~0.99× is under "What remains".

## Profile (device, before)

`scripts/bench-profile.sh testTextMeasurement` (300 iterations, 15 s), main thread, samples under
the test method (8,862 ms; 406 ms of it is the per-iteration string generation, outside the
measured window):

| | Kime (before) | Texture |
|---|--:|--:|
| `CTFramesetterCreateWithAttributedString` (shaping: GPOS kerning 44%, GSUB 15%) | 65.5% | 61.4% |
| `CTFramesetterCreateFrame` (of which `SuggestLineBreak` 13.9 / 12.5%) | 17.9% | 16.2% |
| Layout code around CoreText (`LayoutBuilder` / `+[ASTextLayout layoutWithContainer:]`) | 4.4% | 4.2% |
| Node and cache around the layout | 1.5% | 3.3% |
| Releasing evicted layouts (`TextLayout.deinit` → `TLine::~TLine`) | 2.8% | — |
| `malloc_zone_statistics` (heap metric, outside the window) | — | 7.1% |

CoreText does the same work for both. Without the evictions, Kime's own code was already cheaper
than Texture's; the evictions (Kime's 1,000-text LRU replaces 500 layouts per iteration; Texture's
`NSCache` keeps everything, +21 MB per iteration) made the difference. The breakdown of Kime's own
4.4%: `TextLine.init` 2.0% (of which reading every run's attributes for attachments, through a
copied attribute dictionary, most), `composedTruncationText` 0.9%, `[CTLine]`/`[CTRun]` bridging 0.3%.

## Changes, largest effect first

Device effects are clock time, measured one change at a time against the UIKit row of the same run;
instruction counts are a Release (+testability) simulator micro-benchmark of `TextLayoutCache.layout`
over 30 × 500 benchmark strings (991.5 M instructions before).

1. **`TextLine` reads runs only when it must** (`TextLine.swift`, `TextLayout.swift`). The layout
   checks once whether the laid-out text has any `TextAttachment` attribute
   (`CFAttributedStringGetAttributeAndLongestEffectiveRange`, usually one call); without one, lines
   skip the attachment scan, which called `CTRunGetAttributes` (CoreText copies the attribute
   dictionary for it) on every run. Lines and runs are read through `CFArray` instead of being
   bridged to Swift arrays. The first glyph's position is read in place when the run stores it.
   Device: 66.4 → 64.8 ms (UIKit-normalised −2.4%); 991.5 → 975.4 MI (−1.6%).
2. **Plain layouts from the typesetter** (`TextLayout+Typesetter.swift`, `PlainTypesetter`). See
   "The typesetter path" below. Device: −0.6% on its own (64.81 → 64.49 ms, UIKit 61.70 / 61.74);
   975.4 → 965 MI. With a row limit it also stops making lines after those the layout uses, which
   is most of the gain in the layout scenarios (`testLayoutSerial` 91.0 → 84.0 ms).
3. **The frame, its path and its attributes are created on demand** (`FrameSource`): a plain layout
   allocates no `CGPath`, frame-attribute dictionary or frame unless `TextLayout.frame` is read
   (nothing in Kime reads it after layout; it stays public API). Evicting such a layout frees less
   (no frame, no framesetter, which the frame retained).
4. **Several composed truncation texts are kept** (`TextNodeCommon.swift`). The single "last
   composition" memo missed whenever consecutive nodes ended in different styles: every string in
   this benchmark (sizes 12–20, bold or not, line spacing 0–4), and every feed cell (name, time and
   body alternate). Now up to 64 compositions are kept by their inputs, hashed by the end
   attributes' values (`CFHash` of a dictionary is its count). Profile: 0.9% → below 0.1%.
   Changes 3 and 4 together: device 64.49 → 64.25 ms (UIKit 61.74 / 62.07, normalised −1%).
5. **Fewer per-layout arrays** (`LayoutBuilder`): the per-line "past the constraint" flags become the
   index of the first such line, and the reuse extents are taken from the kept lines instead of a
   copy of every line's `maxY`. About 0.2%.

## The typesetter path

`CTFramesetterCreateFrame` breaks lines with the same typesetter calls Kime can make itself
(`CTTypesetterSuggestLineBreak`, `CTTypesetterCreateLine`); what the frame adds is the line
placement, its own bookkeeping (`GetLineMetrics`, `AppendLine`, the path) and a retained framesetter.
The origins it gives were established empirically against the frame on the Mac (3,000 texts) and
then on the simulator, and hold for text in **system UI fonts**:

- each line's ascent, descent and leading are its typographic bounds, with ascent and descent
  raised to those of the line's attribute fonts (a line drawn only in a fallback font, such as a
  line of CJK, is still as tall as its attribute font);
- the first baseline is at the rounded ascent; each next baseline is the previous one + rounded
  previous descent + rounded previous leading + line spacing (not rounded) + rounded ascent;
- every line starts at x = 0.

Other fonts break the rule (Helvetica, whose `CTFontGetLeading` is 0, is placed as if its line gap
were above the line; Apple Color Emoji and Zapfino differ by a point now and then), so the path is
taken only when every precondition holds, and the frame is used otherwise:

- a rectangular container (no path, no exclusion paths), horizontal, no path line width, the whole
  text laid out;
- every run has a font, and every font is a system UI font (PostScript name starting with "."),
  without colour glyphs, with no leading;
- paragraph styles, if any, are `NSParagraphStyle`s with left or natural alignment and nothing else
  set but the line spacing, which is the same for every paragraph (no indents, line height
  limits or multiple, paragraph spacing, hyphenation, tightening, text lists, line break strategy,
  right-to-left direction; word wrapping);
- no attribute outside a list of layout-neutral ones (colours, background, link, shadow, underline,
  strikethrough, Kime's decoration and highlight attributes, backed string, the truncation-token
  marker), so kerning, baseline offsets, run delegates, ligature or font-feature settings use the frame;
- no right-to-left characters or marks (natural alignment would follow the paragraph direction), no
  tabs, no U+2028/U+2029;
- every line fits the path height (`TextContainer.maxSize`).

With a row limit and end (or no) truncation, lines after the limit are made only as far as the layout
uses them: one more line to know the text goes on, and for end truncation as many as
`truncatedLine` gathers (until, with the last kept line, they are as wide as the container). Start
and middle truncation gather from the end of the text and get every line. When lines were left out,
the layout's reuse record forbids narrower-width reuse (it would need every line's extent); for a
truncated line that reuse was already ruled out.

Equivalence is checked three ways:

- `PlainTypesetterTests.typesetLayoutsEqualFrameLayouts`: 600 generated texts × 6 widths (24 to
  1,000 pt) in system fonts of every weight, italic, monospaced, rounded, serif and text-style fonts,
  mixed sizes and bold spans, Latin, CJK, Hangul, Thai, Devanagari, Greek, Cyrillic, emoji sequences
  and flags, combining marks, ligatures, newlines including blank lines and CRLF, multiple spaces,
  line spacings including fractions, underline/link/background/Kime decorations, row limits with
  every truncation type, height limits and insets. Line ranges, origins, ascent and descent are
  compared exactly; widths, trailing whitespace, caret offsets and the bounding rect within 1e-6 pt;
  rows, row edges, truncation, visible range and the rounded bounding size exactly. More than half
  of the cases take the typesetter.
- Every plain layout made in a debug build is asserted against the frame (`LayoutBuilder`,
  `#if DEBUG`), so the whole KimeText, KimeNodes and KimeLists test suites (snapshot tests
  included) check it on whatever text they lay out.
- On the device (iOS 27.2.1, while the tests run on the iOS 26.5 simulator): `testSanityChecksums`
  matches Texture for the 1,000 feed trees and the 500 measurement strings.

Line widths differ from the frame's in the last bits (seen: 3e-9 pt): CoreText sums the advances in
a different order in the frame. Two identical frame layouts can also differ that much
(`TextLayoutReuseTests` already compares within 1e-6). `textBoundingSize` rounds the width up, so a
width within 1e-9 of a whole point could round differently; no test text did.

The risk this carries: the origin rule is CoreText's behaviour, not its documented contract. A
future iOS could place lines differently from this rule, and plain layouts would then differ from
frame layouts (and from Texture) by whole points. The debug assertion and `PlainTypesetterTests`
would catch it on the simulator runtime they run on; the device checksum on the device OS.

## Scrolling findings (from the round-2 scrolling profile)

1. **`TextNode.didLoad`, about 6 ms of main thread per pass.** Round 1 deferred the accessibility
   update of an off-main text change and applied it at the latest in `didLoad()`, where it writes the
   label and element flag through the view on the main thread. Text nodes now also apply it when
   they are measured before they load (`applyDeferredAccessibilityBeforeLoad()` in
   `calculateSizeThatFits`): the values then go into the pending state off main and reach the view
   with the rest of it when the node loads. `didLoad()` still applies whatever is left (a node never
   measured before loading). In the scroll profile after the change, `TextNode.didLoad` no longer
   appears on the main thread. Main-thread time moved 461 → 456 ms, within the run's noise (σ 3–12 ms).
   Applying it lazily instead (on read, not at load) was tried first and rejected: UIKit does not
   derive a view's `accessibilityAttributedLabel` from its forwarded `accessibilityLabel`, and the
   node's `accessibilityAttributedLabel` is not overridable, so both returned nil after load (new
   tests `TextNodeMeasuredAccessibilityTests` pin both).
2. **Text drawing, +8 ms per pass, off main.** The scroll profile showed two thirds of
   `TextNode.draw` was laying the text out again: the scenario measures 2,000 cells (about 6,000
   texts) before scrolling, and the shared cache keeps 1,000 texts, so by the time a cell is drawn its
   measured layout has been evicted (Texture's `NSCache` keeps all of them). The node now keeps its
   last measured layout (the existing, unused `lastLayout` field) and passes it with the draw
   parameters; the draw uses it when it is what the cache would return (same text, same container
   size and parameters, or a container it can be reused in, the cache's own test), and asks the
   cache otherwise. Process CPU 805 → 728 ms per pass (0.97× Texture). Cost: each text node keeps
   its last layout alive while it lives (Texture's cache keeps every layout for the whole run).
   Also, horizontal runs are drawn without reading their attributes when neither the text nor a
   custom truncation token has a glyph transform (`CTRunGetAttributes` copies the dictionary), and
   runs are read through `CFArray`; new test `drawsGlyphTransforms` covers both paths.
3. **`TextLayoutCache.Entry` deallocation, about 4 ms per pass.** That is the eviction of the
   bounded cache (see "What remains"). Plain layouts already free less (no frame or framesetter).
   Not changed further; the draw change means evicted layouts are no longer recreated, so no extra
   evictions follow from drawing.

## Tried, measured, rejected

- **CoreText-native attributes** (item 1 of the brief). `UIFont` is already a `CTFont` (toll-free),
  so only the paragraph style and colours could change form. On the Mac, framesetting the same 500
  strings with `CTParagraphStyle` and no other attributes: 58.17 vs 58.55 ms (−0.6%, within noise),
  *without* counting the conversion, which needs a new attributed string per text (copy of the
  characters and attribute runs). An immutable `CFAttributedString` copy of the input: −1 to −2%
  on the Mac, inside noise, and the copy costs the same. Not done.
- **`kCTTypesetterOptionForcedEmbeddingLevel`** (skip bidi analysis for left-to-right text): no
  measurable difference (56.9 vs 56.5 ms on the Mac); bidi on all-LTR text is already a fast path.
- **Framesetter from that typesetter** (`CTFramesetterCreateWithTypesetter`): same lines, same cost.
- **Passing the typesetter's line metrics to `TextLine`** instead of asking CoreText again: not
  measurable (the line caches them).

## What remains

After these changes (profile of the final build, main thread, under the test method): CoreText
84% (`CTTypesetterCreateWithAttributedString` 67.7%, `SuggestLineBreak` 14.0%, `CreateLine` 2.2%),
releasing evicted layouts 3.0%, `TextLine.init` 0.9%, the typesetter path's own code 1.2%, node and
cache about 1.4%.

- The CoreText share is the floor: it is the shaping (GPOS pair kerning on the variable system font,
  GSUB) and ICU line breaking that Texture and UIKit `boundingRect` also do, on the same strings.
- **Evictions, 3%.** Kime's layout cache is an LRU of 1,000 texts; this scenario adds 500 new texts
  per iteration, so from the third iteration on every measurement also frees a layout made two
  iterations earlier (`TLine::~TLine` of its lines). Texture's `NSCache` frees nothing within the
  run (its heap grows by 21 MB per iteration). Round 1 measured releasing evictions on a background
  queue as worse. A larger limit would hide the cost in this benchmark only; I did not change it.
- That leaves Kime's own code at about 3.5%, against about 7.5% for Texture's: Kime is cheaper than
  Texture everywhere except the evictions, which is where ~1.5 points of the remaining gap to 0.97×
  are.

## Gate

On the final commit (after merging `main` `4c3ee48`), iOS 26.5 simulator:
`scripts/verify.sh KimeText full` OK (191 tests), `KimeNodes full` OK (327), `KimeLists full` OK
(232); each runs the suite plainly and under Thread Sanitizer, plus the unsafe-annotation check
(OK). In those debug builds every typesetter-built layout was also asserted against the frame.

## Findings for other modules

None needed from other modules for text measurement. For the integrator:

- Scrolling: after the text changes, the scroll profile's main thread no longer shows text-node
  load work; the remaining main-thread gap to Texture (about 26 ms per pass) is outside the text
  files.
- `DisplayView` forwards `accessibilityLabel` and `isAccessibilityElement` to the node but not
  `accessibilityAttributedLabel`, and `DisplayNode.accessibilityAttributedLabel` is not `open`.
  With both, the text nodes' deferred accessibility update would never need to be written at load
  or measurement (KimeDisplay owns this).

- `testTextMeasurement` compares an LRU-bounded cache with an unbounded one. If the comparison
  should be like for like, the scenario could keep Kime's cache below its limit (e.g. 300 strings
  per iteration × 10 iterations exceeds 1,000; one cache flush per iteration outside the window,
  `TextLayoutCache.shared.removeAll()`, would make both sides measure without evictions), or note it.

## Proposals for the integrator

- No `Package.swift`, `Benchmarks/` or allow-list changes. No new `@unchecked Sendable`,
  `nonisolated(unsafe)` or `unsafeBitCast`; `CoreTextBox` now also carries the immutable
  `CFAttributedString` and `CGPath` a `FrameSource` keeps (within its documented invariant).
