# Benchmarks

On-device performance comparison of Kime with upstream Texture (d8aa8c7, built from source). Results and
method: [`Docs/Porting/BENCHMARKS.md`](../Docs/Porting/BENCHMARKS.md).

- `project.yml`: XcodeGen spec. `scripts/bench.sh` regenerates `Benchmarks.xcodeproj` (committed) on every build.
- `BenchHost/`: the test host app (one full-screen window).
- `KimeBench/`, `TextureBench/`: the scenarios, one file per framework, same names, parameters and data.
- `Shared/`: seeded data generator (`BenchData.swift`) and harness, custom metrics, scroll driver (`BenchHarness.swift`).
- `KimeNodesPerf/`: hosts `Tests/KimeNodesTests/Text/TextNodePerformanceTests.swift` on the device.
- `fetch-texture.sh`: makes `.upstream/Texture` available (worktrees reuse the main checkout's copy; otherwise clones and checks out d8aa8c7).
- `texture-baseline.json`: Texture measurements from the last full run, the comparison for `--kime-only`.

## Reproducing a release measurement

Start with a clean checkout of the release tag and install XcodeGen with `brew install xcodegen`. Record `git rev-parse HEAD`, the Xcode version, and the device model and OS. Set `BENCH_TEAM` for automatic signing. Run `scripts/bench.sh --only testSanityChecksums` first, then `scripts/bench.sh` for a fresh comparison on the same phone. The checked-in baseline is historical. A partial run compares against that older baseline when using `--kime-only`.

## Signing and device

Automatic signing (pass `BENCH_TEAM=<YOUR_TEAM_ID>` to `scripts/bench.sh`). Bundle IDs are
`dev.kime.bench.*`, and xcodebuild runs with `-allowProvisioningUpdates`. The device must be unlocked, trusted,
and have Developer Mode on. With no UDID argument, the scripts pick the first connected iPhone.

## Running

```sh
scripts/bench.sh                                   # full run: both frameworks, 2 runs × 10 iterations,
                                                   # rewrites Docs/Porting/BENCHMARKS.md and texture-baseline.json
scripts/bench.sh --no-report                       # full run, table on stdout (still refreshes the baseline)
scripts/bench.sh --kime-only                       # Kime only, against texture-baseline.json (no Texture build)
scripts/bench.sh --kime-only --only testScrolling  # one scenario
scripts/bench.sh --only testDisplay,testLayoutSerial --iterations 20 --runs 2
scripts/bench.sh --skip-build --kime-only --only testCollectionBatchUpdate
BENCH_TEXT_PERF=2 scripts/bench.sh                 # only TextNodePerformanceTests (KIME_PERF=1)
```

Scenario names: `testNodeCreation`, `testLayoutSerial`, `testLayoutConcurrent`, `testTextMeasurement`,
`testTextMeasurementUIKit` (reference), `testDisplay`, `testCollectionBatchUpdate`, `testScrolling`,
`testSanityChecksums` (not measured: layout checksums that must match between the frameworks).

`testScrollingContent` and `testScrollingContentFling` (both frameworks, not timed) repeat the scroll at
normal speed and at five times the speed and report, per frame, how much of the visible area is covered by
layers whose contents have not arrived: the measure of cells showing up empty, which frame timing cannot see.

Kime-only scenarios for the declarative API, reported in their own section against the hand-written
Kime scenario and Texture: `testNodeCreationBuilder`, `testLayoutSerialBuilder` and
`testLayoutConcurrentBuilder` (scenarios 1, 2a and 2b with `KimeFeedCellBuilder`, the feed cell written with
the layout builder; `testSanityChecksums` asserts it lays out exactly as the hand-written cell),
`testCollectionDiffableApply` (scenario 5 through `CollectionDiffableDataSource`)
and `testCollectionDiffableUpdate` (one apply that deletes, inserts and moves 100 items each in 1,000).

Markdown scenarios (Kime only, `KimeBench/KimeMarkdownBench.swift`, data from `Shared/BenchMarkdown.swift`),
reported in their own section, each against a reference row from the same run:
`testMarkdownParse` (a 200 KB document; reference `testMarkdownParseFoundation`, Foundation's
`AttributedString(markdown:)`), `testMarkdownStream` (40 replies appended 24 bytes at a time; reference
`testMarkdownStreamReparse`, a full parse after every piece), `testMarkdownHighlight` (200 KB of code
through the built-in highlighter), `testMarkdownLayout` (the 200 KB document in a `MarkdownNode`, measured
at 390 pt off the main thread; reference `testMarkdownLayoutTextKit`, `NSAttributedString.boundingRect`),
`testMarkdownDisplay` (50 replies drawn synchronously; reference `testMarkdownDisplayTextKit`,
`NSAttributedString.draw(with:)` into contexts of the same size) and `testMarkdownStreaming` (500 pieces of
24 bytes appended to an on-screen node, one per frame at 120 Hz; reference `testMarkdownStreamingTextView`, a
`UITextView` that re-parses the text with `AttributedString(markdown:)` on every piece). The TextKit
references go through `KimeBench/TextKitMarkdown.swift`, which adds the block breaks and fonts that Foundation
leaves out; they still render much less than the node (no tables, list markers, code highlighting or math).

The frame-driven Markdown scenarios (worst cases and the list-backed document), each with its expected frame
count; they run 3 to 5 iterations so the whole Markdown set takes a few minutes:

| Scenario | What | Frames |
|---|---|--:|
| `testMarkdownStreamingLong` | a 40 KB reply of large blocks (`BenchMarkdown.longReply`: 2 KB paragraphs, a 200-line code block, a 40-row table, a 60-item nested list), a 24-byte piece per frame into an on-screen `MarkdownNode` | ≈ 1,700 |
| `testMarkdownChatStreaming` | the 500 pieces of `testMarkdownStreaming` into the last cell of a `CollectionNode` of 30 earlier messages with `pinsToEnd` (`MarkdownChatCellNode`, the pattern of `Docs/Markdown/DocumentView.md`) | 500 |
| `testMarkdownDocumentScrolling` | the 200 KB document in a `MarkdownDocumentNode`, scrolled 40 pt per frame over 20,000 pt; reference `testMarkdownDocumentScrollingTextView` (the same text in a non-editable `UITextView`) | 500 |
| `testMarkdownDocumentStreaming` | the 500 pieces appended to an empty `MarkdownDocumentNode` with `followsTail`, one per frame | 500 |

Every frame-driven scenario reports, besides missed frames and hitches, the main thread's CPU time per frame
(the difference of its CPU time between consecutive display-link callbacks: the callback, the commit and any
other main-queue work), its worst frame, and the longest callback.

The `…Content` variants (`testMarkdownStreamingContent`, `testMarkdownStreamingLongContent`,
`testMarkdownChatStreamingContent`, `testMarkdownDocumentStreamingContent`,
`testMarkdownDocumentScrollingContent`, and `testMarkdownDocumentScrollingContentFling` at 200 pt per frame)
run the same passes untimed and look at the screen (`KimeBench/TextContentSampler.swift`). At the start of
every callback, before that frame's change, they walk the layers under the scroll view and consider each
visible layer of a `TextNode` with text: it is **blank** if it has no contents, and **stale** if its node's
text changed (a new `attributedText` object) and the layer still holds the contents it had when the change
was first seen. Any visible node layer is **stretched** if Core Animation scales its bitmap (a scaling
`contentsGravity`, the whole image as `contentsCenter`) and the bitmap's size in points differs from the
layer's bounds by more than a point: an old drawing squashed or stretched to new bounds. A visible cell whose
node is not mounted counts as blank. They report frames with blank, stale and stretched content, node × frame
sums and the worst frame (`dev.kime.bench.text.*`).

`Shared/FrameDriver.swift` runs a display link at 120 Hz and counts hitches and missed frames;
`ScrollDriver` and the Markdown streaming scenarios both use it (`ScrollHitchMetric` and
`FrameHitchMetric` report the same numbers under `dev.kime.bench.scroll.*` and `dev.kime.bench.frames.*`).

Partial runs (`--only`, `--kime-only`) print the comparison and write nothing. Compare like with like:
the baseline is 2 runs × 10 iterations, taken after a cool-down. Back-to-back runs on a warm phone can
come out a few percent slower. Derived data and result bundles go to `.dd-bench/` in each worktree.

## Device lock

All worktrees install the same bundle IDs on the same phone, so installing and testing are serialised by a
machine-wide lock (`scripts/bench-lock.sh`): the directory `/tmp/kime-bench-device.lock` holding the
owner's PID and command. Builds run outside the lock. The lock is taken before the first install and held
until the last test run ends. It is released on exit (an EXIT trap), and a lock whose PID is dead is removed
by the next waiter. Waiters poll every 5 s and give up after `KIME_BENCH_LOCK_TIMEOUT` seconds (default 7200).
To see who holds it: `cat /tmp/kime-bench-device.lock/owner`.

## Profiling

```sh
scripts/bench-profile.sh testScrolling             # Kime
scripts/bench-profile.sh testScrolling texture     # Texture, for contrast
BENCH_PROFILE_SECONDS=20 BENCH_SKIP_BUILD=1 scripts/bench-profile.sh testCollectionBatchUpdate
```

It builds, then takes the device lock, runs the scenario with 40 iterations, and records a Time Profiler
trace (`xctrace --all-processes`). The trace is symbolicated with atos (`scripts/bench-profile.py`), using
the local Release build and the iOS DeviceSupport symbols. It prints self and inclusive tables (1 sample
= 1 ms of CPU) for BenchHost's main thread under the test method, and for all BenchHost threads. Traces
and tables stay in `.dd-bench/profiles/`. Open the `.trace` in Instruments for the full call tree. The
tables include per-iteration setup that the benchmark itself does not time.
