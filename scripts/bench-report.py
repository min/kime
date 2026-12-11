#!/usr/bin/env python3
"""Writes Docs/Porting/BENCHMARKS.md from the .xcresult bundles produced by scripts/bench.sh.

Usage: bench-report.py --out FILE --udid UDID [--devices-json FILE] [--kime-commit SHA] [--xcode TEXT]
                       RESULT.xcresult...

Bundles are named <stamp>-run<N>-<Target>.xcresult. Every measured iteration of every run is
pooled per (framework, scenario, metric); the tables show the pooled median and sample standard
deviation, and the "run spread" column shows how far the per-run medians differ (max/min - 1).
Text below the ANALYSIS_MARKER line of an existing report is kept.
"""
import argparse
import datetime
import json
import os
import re
import statistics
import subprocess
import sys

ANALYSIS_MARKER = "<!-- Everything below this line is hand-written and kept when the report is regenerated. -->"

FRAMEWORKS = [("KimeBench", "Kime"), ("TextureBench", "Texture")]

SCENARIOS = [
    ("testNodeCreation", "1. Node creation",
     "Create and configure 1,000 feed-cell trees (cell + 3 text nodes + 2 image nodes, layout spec "
     "built in `layoutSpecThatFits`) on one background queue."),
    ("testLayoutSerial", "2a. Layout, serial",
     "`layoutThatFits` at 390 pt width (any height) for 1,000 freshly created trees, one after another "
     "on one background queue. Cold: every iteration uses new strings, so no text layout is cached."),
    ("testLayoutConcurrent", "2b. Layout, concurrent",
     "The same, split into 8 contiguous slices laid out by `DispatchQueue.concurrentPerform(iterations: 8)`."),
    ("testTextMeasurement", "3. Text measurement",
     "Set `attributedText` and call `layoutThatFits` (358 pt wide, unlimited lines) for 500 strings of "
     "1-120 words on the main thread, one fresh node per string: Kime `TextNode` vs Texture `ASTextNode2`. "
     "The UIKit row measures the same strings with `NSAttributedString.boundingRect` (no framework)."),
    ("testDisplay", "4. Display",
     "200 laid-out, view-loaded feed trees; measured: `recursivelyEnsureDisplaySynchronously(true)` on each "
     "root, which renders every node's contents on the main thread."),
    ("testCollectionBatchUpdate", "5. Collection batch update",
     "A collection node (flow layout, full width) in the window with 0 items; measured: insert 1,000 items in "
     "one non-animated batch, `waitUntilAllUpdatesAreProcessed()`, then `layoutIfNeeded()` on the collection "
     "view so that the visible cells are laid out and mounted. Cell contents display asynchronously afterwards "
     "and are not part of the measurement."),
    ("testScrolling", "6. Scrolling",
     "A collection node with 2,000 feed cells in the window (data loaded and settled before measuring); "
     "measured: a CADisplayLink (120 Hz requested) advances `contentOffset.y` by 40 pt per callback until "
     "20,000 pt are covered (about 500 frames)."),
    ("testComplexNodeCreation", "7a. Complex card creation",
     "Create 1,000 complex social-card trees (~22 leaf nodes: 5 buttons, 8 text nodes, 3 images, corner/overlay/background specs) off-main."),
    ("testComplexLayoutConcurrent", "7b. Complex card layout, concurrent",
     "Lay out 1,000 complex cards concurrently across 8 slices (Corner, Overlay, Background, Relative, Ratio, nested Stacks, Buttons)."),
    ("testComplexDisplay", "7c. Complex card display",
     "Synchronously display 200 complex cards on the main thread (round-border image modification, 5 buttons, 8 text nodes per card)."),
    ("testComplexScrolling", "7d. Complex card scrolling",
     "Scroll 20,000 pt at 120 Hz through 1,000 complex cards (~22 leaf nodes per card)."),
    ("testNetworkImagesScrolling", "8. Async/network image scrolling",
     "Scroll 20,000 pt at 120 Hz through 1,000 feed cells using `NetworkImageNode` / `ASNetworkImageNode` with bounded cache, off-thread JPEG/PNG decode, and scroll-out cancellation."),
    ("testVideoScrolling", "9. Video feed scrolling",
     "Scroll 8,000 pt at 120 Hz through 120 video cells using `VideoNode` / `ASVideoNode` with local H.264 MP4 autoplay/pause/teardown and poster images."),
    ("testMapScrolling", "10. Map feed scrolling",
     "Scroll 8,000 pt at 120 Hz through 120 map cells using `MapNode` / `ASMapNode` static snapshots (`MKMapSnapshotter` preload and cancel)."),
]
SCROLL_TESTS = {"testScrolling", "testComplexScrolling", "testNetworkImagesScrolling", "testVideoScrolling", "testMapScrolling"}

# Kime-only scenarios for the declarative API: (test, the hand-written scenario it repeats or None,
# title, description). Reported in their own section, against the hand-written Kime run and Texture.
VARIANTS = [
    ("testNodeCreationBuilder", "testNodeCreation", "Node creation, builder cell",
     "Scenario 1 with the feed cell written with the layout builder and the convenience initialisers."),
    ("testLayoutSerialBuilder", "testLayoutSerial", "Layout, serial, builder cell",
     "Scenario 2a with the builder cell: the layout spec tree is built by the result builder."),
    ("testLayoutConcurrentBuilder", "testLayoutConcurrent", "Layout, concurrent, builder cell",
     "Scenario 2b with the builder cell."),
    ("testCollectionDiffableApply", "testCollectionBatchUpdate", "Insert 1,000 items, diffable apply",
     "Scenario 5 through `CollectionDiffableDataSource`: one section, 0 items; measured: apply a snapshot "
     "with 1,000 items (no animation), wait until all updates are processed, `layoutIfNeeded()`: the "
     "same end point as scenario 5 (the apply's own completion comes one Core Animation commit later and "
     "is not waited for inside the measurement)."),
    ("testCollectionDiffableUpdate", None, "Mixed update of 1,000 items, diffable apply",
     "1,000 items on screen; measured: one apply that deletes 100, inserts 100 new and moves 100 items "
     "(moved items keep their cell nodes). No hand-written or Texture counterpart."),
]
VARIANT_METRICS = [0, 1, 2, 3]  # indexes into METRICS: clock, process CPU, main-thread CPU, heap growth

# Kime-only Markdown scenarios: (test, reference test or None, title, what the reference is, description).
# Texture has no Markdown component, so a reference row is either Apple's implementation of the same job
# or the same job done the plain way with Kime.
MARKDOWN = [
    ("testMarkdownParse", "testMarkdownParseFoundation", "Parse a 200 KB document", "Foundation",
     "`MarkdownParser.parse` on one 200 KB document with every kind of block (headings, paragraphs with "
     "inline formatting, nested and task lists, tables, fenced code, quotes, rules, math). Reference: "
     "Foundation's `AttributedString(markdown:)` with full syntax on the same text (no math, no HTML "
     "elements; it builds an attributed string, not a tree)."),
    ("testMarkdownStream", "testMarkdownStreamReparse", "Stream 40 replies in 24-byte pieces", "re-parse",
     "40 chat-sized replies (2-5 KB each), each appended to its own `MarkdownStream` 24 bytes at a time; "
     "the document is up to date after every piece. Reference: the same pieces, parsing the whole text so "
     "far with `MarkdownParser` after each one."),
    ("testMarkdownHighlight", None, "Highlight 200 KB of code", "",
     "`BuiltInCodeHighlighter.tokens` over 200 KB of generated Swift, TypeScript, Python and JSON "
     "(50 KB each)."),
    ("testMarkdownLayout", "testMarkdownLayoutTextKit", "Lay out a 200 KB document", "TextKit",
     "The 200 KB document of the parse scenario in a new `MarkdownNode`, measured at 390 pt off the main "
     "thread (parsing and building the block nodes are setup). Reference: the same text through "
     "`AttributedString(markdown:)`, with a line break between blocks and a font per run, measured with "
     "`NSAttributedString.boundingRect` at 390 pt: one TextKit layout of one string, without tables, list "
     "markers, code backgrounds or math."),
    ("testMarkdownDisplay", "testMarkdownDisplayTextKit", "Draw 50 replies", "TextKit",
     "50 chat replies in laid-out, loaded `MarkdownNode`s, drawn synchronously on the main thread "
     "(`ensureDisplay(synchronously: true)`, like scenario 4). Reference: the same replies through "
     "`AttributedString(markdown:)`, each drawn with `NSAttributedString.draw(with:)` into an image context "
     "of the size the node had: one string per reply, without code backgrounds, table grid or list markers."),
    ("testMarkdownStreaming", "testMarkdownStreamingTextView", "Stream a reply on screen, a piece a frame",
     "UITextView",
     "500 pieces of 24 bytes (about 12 KB of replies) appended to an on-screen `MarkdownNode`, one per "
     "display-link callback at 120 Hz; in each callback the node is measured, framed and laid out and the "
     "scroll view follows the bottom, so each piece is committed in its own frame. Text is drawn off the "
     "main thread, so a frame can show the previous contents of the open block. Reference: a `UITextView` "
     "that re-parses the whole text so far with `AttributedString(markdown:)` on every piece, sets "
     "`attributedText` and scrolls to the end; it draws on the main thread and renders far less (no "
     "tables, highlighting or list markers). The clock is fixed by the frame count; the main-thread time "
     "and the missed frames are the comparison."),
    ("testMarkdownStreamingContent", None, "Stream a reply on screen: text on screen", "",
     "The streaming scenario again, untimed, sampling the visible text nodes at the start of every "
     "callback (`TextContentSampler`): frames in which a visible text node had no contents (blank) or still "
     "showed contents drawn before its latest text (stale), or a visible layer showed a bitmap scaled to bounds "
     "it was not drawn for (stretched): what the previous frame's piece looked "
     "like by the next vsync."),
    ("testMarkdownStreamingLong", None, "Stream a 40 KB reply of large blocks, a piece a frame", "",
     "One 40 KB reply of large open blocks (a 2 KB paragraph, a 200-line code block, a 40-row table, a "
     "60-item nested list, 2 KB paragraphs), about 1,700 pieces of 24 bytes, one per frame as in the "
     "streaming scenario. The cost per piece should not grow with the size of the block being streamed."),
    ("testMarkdownStreamingLongContent", None, "Stream a 40 KB reply: text on screen", "",
     "The long reply again, untimed, with blank and stale text sampled on every frame."),
    ("testMarkdownChatStreaming", None, "Stream a reply into a chat list, a piece a frame", "",
     "The streaming scenario's 500 pieces into the last cell of a `CollectionNode` of 30 earlier messages "
     "(the documented chat pattern: a `MarkdownNode` in a cell, `pinsToEnd`); each callback appends and "
     "lays the collection view out, so the cell is measured again and the list follows the end in that "
     "frame."),
    ("testMarkdownChatStreamingContent", None, "Stream into a chat list: text on screen", "",
     "The chat scenario again, untimed, with blank and stale text sampled on every frame."),
    ("testMarkdownDocumentScrolling", "testMarkdownDocumentScrollingTextView",
     "Scroll a 200 KB document in a MarkdownDocumentNode", "UITextView",
     "The 200 KB document in a list-backed `MarkdownDocumentNode` (one cell per block), loaded and settled, "
     "scrolled 40 pt per frame over 20,000 pt like scenario 6. Reference: the same text through "
     "`AttributedString(markdown:)` in a non-editable `UITextView`, scrolled the same way."),
    ("testMarkdownDocumentScrollingContent", None, "Scroll a 200 KB document: text on screen", "",
     "The document scroll again, untimed: frames with visible text nodes that have no contents (or visible "
     "cells whose node is not mounted)."),
    ("testMarkdownDocumentScrollingContentFling", None, "Fling a 200 KB document: text on screen", "",
     "The same at 200 pt per frame (24,000 pt/s), as far as the document goes, up to 60,000 pt."),
    ("testMarkdownDocumentStreaming", None, "Stream a reply into a MarkdownDocumentNode, a piece a frame", "",
     "The streaming scenario's 500 pieces appended to an on-screen `MarkdownDocumentNode` with `followsTail`, "
     "one per callback; the node applies them in its own once-per-frame pass, which the main-thread time "
     "per frame includes."),
    ("testMarkdownDocumentStreamingContent", None, "Stream into a MarkdownDocumentNode: text on screen", "",
     "The document streaming scenario again, untimed, with blank and stale text sampled on every frame."),
]
# Markdown scenarios driven by a display link: their frame metrics are shown too.
MARKDOWN_FRAME_TESTS = {"testMarkdownStreaming", "testMarkdownStreamingTextView", "testMarkdownStreamingLong",
                        "testMarkdownChatStreaming", "testMarkdownDocumentScrolling",
                        "testMarkdownDocumentStreaming"}
FRAME_METRICS = [
    ("dev.kime.bench.frames.mainPerFrame", "Main thread per frame", 1, "ms", 3),
    ("dev.kime.bench.frames.mainPeakFrame", "Main thread, worst frame", 1, "ms", 2),
    ("dev.kime.bench.frames.longestCallback", "Longest callback", 1, "ms", 2),
    ("dev.kime.bench.frames.missedFrames", "Missed frames at native rate", 1, "", 1),
    ("dev.kime.bench.frames.hitches60", "Hitches over 16.7 ms", 1, "", 1),
    ("dev.kime.bench.frames.hitchTime", "Hitch time", 1, "ms", 2),
    ("dev.kime.bench.frames.frames", "Frames (display-link callbacks)", 1, "", 0),
]
# Markdown content scenarios (untimed, `TextContentSampler`): only these metrics are shown.
MARKDOWN_CONTENT_TESTS = {test for test, *_ in MARKDOWN if test.endswith("Content") or test.endswith("Fling")}
TEXT_CONTENT_METRICS = [
    ("dev.kime.bench.text.blankFrames", "Frames with blank text", 1, "", 0),
    ("dev.kime.bench.text.unmountedCellFrames", "Frames with a visible cell whose node is not mounted (also blank)", 1, "", 0),
    ("dev.kime.bench.text.staleFrames", "Frames with stale text", 1, "", 0),
    ("dev.kime.bench.text.stretchedFrames", "Frames with a stretched bitmap", 1, "", 0),
    ("dev.kime.bench.text.stretchedNodeFrames", "Stretched layers × frames", 1, "", 0),
    ("dev.kime.bench.text.peakStretched", "Stretched layers, worst frame", 1, "", 0),
    ("dev.kime.bench.text.blankNodeFrames", "Blank text nodes × frames", 1, "", 0),
    ("dev.kime.bench.text.staleNodeFrames", "Stale text nodes × frames", 1, "", 0),
    ("dev.kime.bench.text.peakBlank", "Blank text nodes, worst frame", 1, "", 0),
    ("dev.kime.bench.text.peakStale", "Stale text nodes, worst frame", 1, "", 0),
    ("dev.kime.bench.text.frames", "Frames sampled", 1, "", 0),
    ("dev.kime.bench.text.missedFrames", "Missed frames (while sampling)", 1, "", 1),
]
MARKDOWN_HEADER = ["Scenario", "Metric", "Kime", "σ", "Reference", "Reference is", "Kime / reference"]

METRICS = [
    # id, label, unit in xcresult -> (scale, unit shown), decimals
    ("com.apple.dt.XCTMetric_Clock.time.monotonic", "Clock time", 1000, "ms", 2),
    ("com.apple.dt.XCTMetric_CPU.time", "CPU time (process)", 1000, "ms", 2),
    ("dev.kime.bench.mainThreadCPU", "Main-thread CPU time", 1, "ms", 2),
    ("dev.kime.bench.heapGrowth", "Heap growth, live at stop", 1 / 1024, "MB", 2),
    ("dev.kime.bench.peakMemoryDelta", "Peak footprint growth", 1 / 1024, "MB", 2),
    ("com.apple.dt.XCTMetric_Memory.physical", "Memory retained at end", 1 / 1024, "MB", 2),
]

SCROLL_METRICS = [
    ("dev.kime.bench.scroll.duration", "Scroll duration", 1, "ms", 1),
    ("dev.kime.bench.scroll.frames", "Frames (display-link callbacks)", 1, "", 0),
    ("dev.kime.bench.scroll.frameDuration", "Display frame duration", 1, "ms", 2),
    ("dev.kime.bench.scroll.hitches60", "Hitches over 16.7 ms", 1, "", 1),
    ("dev.kime.bench.scroll.missedFrames", "Missed frames at native rate", 1, "", 1),
    ("dev.kime.bench.scroll.hitchTime", "Hitch time", 1, "ms", 2),
    ("dev.kime.bench.scroll.hitchRatio", "Hitch time ratio", 1, "ms/s", 2),
]
CONTENT_METRICS = [
    ("dev.kime.bench.scroll.blankArea", "Visible area still blank, average over the frames", 1, "%", 2),
    ("dev.kime.bench.scroll.blankAreaPeak", "Visible area still blank, worst frame", 1, "%", 1),
    ("dev.kime.bench.scroll.blankFrames", "Frames with blank content", 1, "", 0),
    ("dev.kime.bench.scroll.blankLayerFrames", "Blank layers × frames", 1, "", 0),
    ("dev.kime.bench.scroll.blankAtRest", "Blank layers before the scroll", 1, "", 0),
    ("dev.kime.bench.scroll.frames", "Frames (display-link callbacks)", 1, "", 0),
    ("dev.kime.bench.scroll.missedFrames", "Missed frames at native rate", 1, "", 1),
]
CONTENT_TESTS = [("testScrollingContent", "6b. Scrolling: content on screen"),
                 ("testScrollingContentFling", "6c. Fling (five times the speed): content on screen")]
CONTENT_DESCRIPTION = (
    "Scenario 6 again, looking at the screen instead of the clock. On every display-link callback the "
    "harness walks the layers under the collection view and adds up the visible area of leaf layers "
    "that have no contents yet (a text or image node whose asynchronous display has not finished, or a "
    "cell whose subtree is not mounted), as a share of the visible area. Not timed: the sampling "
    "itself costs main-thread time. The scroll indicator, which has no contents, appears while scrolling "
    "and accounts for a constant 0.2% on both sides. 6c scrolls 200 pt per frame (24,000 pt/s) over "
    "60,000 pt, faster than the preload and display ranges can be expected to keep ahead of.")
COUNT_METRICS = {"dev.kime.bench.scroll.hitches60", "dev.kime.bench.scroll.missedFrames"}


def xcresult_json(*args):
    out = subprocess.run(["xcrun", "xcresulttool", "get", "test-results", *args], check=True,
                         capture_output=True, text=True).stdout
    return json.loads(out)


def load(bundles):
    """data[target][test][metric] = list of per-run lists of measurements."""
    data, checksums, devices = {}, {}, []
    for bundle in bundles:
        match = re.search(r"run(\d+)-(\w+)\.xcresult$", bundle.rstrip("/"))
        if not match:
            sys.exit(f"unexpected bundle name: {bundle}")
        target = match.group(2)
        for test in xcresult_json("metrics", "--path", bundle):
            name = test["testIdentifier"].split("/")[-1].removesuffix("()")
            for run in test.get("testRuns", []):
                for metric in run.get("metrics", []):
                    data.setdefault(target, {}).setdefault(name, {}).setdefault(metric["identifier"], []).append(
                        metric["measurements"])
        try:
            acts = xcresult_json("activities", "--path", bundle, "--test-id", f"{target}/testSanityChecksums()")
            titles = re.findall(r'"title"\s*:\s*"(checksum[^"]*)"', json.dumps(acts))
            if titles:
                checksums[target] = titles[0]
        except subprocess.CalledProcessError:
            pass
        summary = xcresult_json("summary", "--path", bundle)
        devices.extend(summary.get("devicesAndConfigurations", []))
    return data, checksums, devices


def stats(runs, scale):
    pooled = [v * scale for run in runs for v in run]
    if not pooled:
        return None
    medians = [statistics.median(run) * scale for run in runs if run]
    return {
        "median": statistics.median(pooled),
        "stdev": statistics.stdev(pooled) if len(pooled) > 1 else 0.0,
        "spread": (max(medians) / min(medians) - 1) if len(medians) > 1 and min(medians) > 0 else None,
        "total": sum(pooled),
        "n": len(pooled),
        "runs": len(runs),
    }


def fmt(value, decimals):
    return "—" if value is None else f"{value:,.{decimals}f}"


def ratio(a, b):
    if a is None or b is None or b == 0:
        return "—"
    return f"{a / b:.2f}×"


def spread(s):
    return "—" if s is None or s["spread"] is None else f"{100 * s['spread']:.1f}%"


def metric_rows(data, test, metrics):
    rows = []
    for metric_id, label, scale, unit, decimals in metrics:
        k = data.get("KimeBench", {}).get(test, {}).get(metric_id)
        t = data.get("TextureBench", {}).get(test, {}).get(metric_id)
        ks, ts = (stats(k, scale) if k else None), (stats(t, scale) if t else None)
        if not ks and not ts:
            continue
        name = f"{label} ({unit})" if unit else label
        km, tm = (ks or {}).get("median"), (ts or {}).get("median")
        row = [name, fmt(km, decimals), fmt((ks or {}).get("stdev"), decimals),
               fmt(tm, decimals), fmt((ts or {}).get("stdev"), decimals), ratio(km, tm),
               f"{spread(ks)} / {spread(ts)}"]
        if metric_id in COUNT_METRICS:
            row[0] += f" — total over all passes: Kime {fmt((ks or {}).get('total'), 0)}, Texture {fmt((ts or {}).get('total'), 0)}"
        rows.append(row)
    return rows


def table(header, rows):
    lines = ["| " + " | ".join(header) + " |", "|" + "|".join("---" if i == 0 else "--:" for i in range(len(header))) + "|"]
    lines += ["| " + " | ".join(r) + " |" for r in rows]
    return "\n".join(lines)


def markdown_rows(data):
    """Rows for the Markdown section: each scenario against its reference row, both run by KimeBench."""
    rows, kime = [], data.get("KimeBench", {})
    for test, reference, title, reference_label, _ in MARKDOWN:
        if test not in kime:
            continue
        metrics = [METRICS[index] for index in VARIANT_METRICS]
        if test in MARKDOWN_FRAME_TESTS:
            metrics += FRAME_METRICS
        if test in MARKDOWN_CONTENT_TESTS:
            metrics = TEXT_CONTENT_METRICS
        for position, (metric_id, label, scale, unit, decimals) in enumerate(metrics):
            def median_of(name):
                runs = kime.get(name, {}).get(metric_id) if name else None
                return stats(runs, scale) if runs else None
            v, r = median_of(test), median_of(reference)
            if not v:
                continue
            rm = (r or {}).get("median")
            rows.append([title if position == 0 else "", f"{label} ({unit})" if unit else label,
                         fmt(v["median"], decimals), fmt(v["stdev"], decimals), fmt(rm, decimals),
                         reference_label if position == 0 and r else "", ratio(v["median"], rm)])
    return rows


def variant_rows(data):
    """Rows for the declarative-API section: each variant against the hand-written Kime scenario and Texture."""
    rows, kime, texture = [], data.get("KimeBench", {}), data.get("TextureBench", {})
    for test, base, title, _ in VARIANTS:
        if test not in kime:
            continue
        for index in VARIANT_METRICS:
            metric_id, label, scale, unit, decimals = METRICS[index]
            def median_of(source, name):
                runs = source.get(name, {}).get(metric_id) if name else None
                return stats(runs, scale) if runs else None
            v, h, t = median_of(kime, test), median_of(kime, base), median_of(texture, base)
            if not v:
                continue
            vm, hm, tm = v["median"], (h or {}).get("median"), (t or {}).get("median")
            rows.append([title if index == VARIANT_METRICS[0] else "", f"{label} ({unit})", fmt(vm, decimals),
                         fmt(v["stdev"], decimals), fmt(hm, decimals), ratio(vm, hm), fmt(tm, decimals), ratio(vm, tm)])
    return rows


VARIANT_HEADER = ["Scenario", "Metric", "Declarative", "σ", "Hand-written Kime", "Declarative / hand-written",
                  "Texture", "Declarative / Texture"]
HEADER = ["Metric", "Kime median", "Kime σ", "Texture median", "Texture σ", "Kime / Texture", "Run spread (K / T)"]


def device_line(args, devices):
    name, os_version = None, None
    if args.devices_json and os.path.exists(args.devices_json):
        for d in json.load(open(args.devices_json))["result"]["devices"]:
            hw, props = d.get("hardwareProperties", {}), d.get("deviceProperties", {})
            if hw.get("udid") == args.udid:
                name = f"{hw.get('marketingName', '?')} ({hw.get('productType', '?')})"
                os_version = f"iOS {props.get('osVersionNumber', '?')} ({props.get('osBuildUpdate', '?')})"
    if not name and devices:
        dev = devices[0].get("device", {})
        name, os_version = dev.get("modelName"), f"iOS {dev.get('osVersion')} ({dev.get('osBuildNumber')})"
    return name or "?", os_version or "?"


def texture_commit():
    try:
        return subprocess.run(["git", "-C", ".upstream/Texture", "rev-parse", "--short", "HEAD"], check=True,
                              capture_output=True, text=True).stdout.strip()
    except (subprocess.CalledProcessError, FileNotFoundError):
        return "?"


def print_tables(data, checksums, args):
    """Compact comparison for iteration: only scenarios that Kime ran in this invocation."""
    source = f"baseline {args.baseline_in}" if args.baseline_in else "this run"
    print(f"Texture numbers from {source}. Ratios above 1 mean Kime is slower.\n")
    kime = data.get("KimeBench", {})
    titles = {test: title for test, title, _ in SCENARIOS}
    titles["testTextMeasurementUIKit"] = "3r. UIKit boundingRect (reference)"
    for test in [t for t, _, _ in SCENARIOS] + ["testTextMeasurementUIKit"]:
        if test not in kime:
            continue
        print(f"## {titles[test]}\n")
        metrics = METRICS + (SCROLL_METRICS if test in SCROLL_TESTS else [])
        print(table(HEADER, metric_rows(data, test, metrics)))
        print()
    for test, title in CONTENT_TESTS:
        if test in kime:
            print(f"## {title}\n")
            print(table(HEADER, metric_rows(data, test, CONTENT_METRICS)))
            print()
    rows = variant_rows(data)
    if rows:
        print("## Declarative API (Kime only)\n")
        print(table(VARIANT_HEADER, rows).replace("|---|--:|", "|---|---|", 1))
        print()
    rows = markdown_rows(data)
    if rows:
        print("## Markdown (Kime only)\n")
        print(table(MARKDOWN_HEADER, rows).replace("|---|--:|", "|---|---|", 1))
        print()
    if "KimeBench" in checksums:
        same = checksums.get("KimeBench", "").split(" ", 1)[-1] == checksums.get("TextureBench", "").split(" ", 1)[-1]
        print(f"checksums: Kime `{checksums.get('KimeBench')}`, Texture `{checksums.get('TextureBench')}`: "
              + ("match" if same else "MISMATCH"))


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", help="write the full Markdown report here")
    parser.add_argument("--stdout", action="store_true", help="print the comparison tables instead of writing --out")
    parser.add_argument("--baseline-out", help="store the Texture measurements (full runs) in this JSON file")
    parser.add_argument("--baseline-in", help="take the Texture measurements from this JSON file")
    parser.add_argument("--udid", required=True)
    parser.add_argument("--devices-json")
    parser.add_argument("--kime-commit", default="?")
    parser.add_argument("--xcode", default="?")
    parser.add_argument("bundles", nargs="+")
    args = parser.parse_args()

    data, checksums, devices = load(args.bundles)
    if args.baseline_in:
        baseline = json.load(open(args.baseline_in))
        data["TextureBench"] = baseline["measurements"]
        if baseline.get("checksum"):
            checksums.setdefault("TextureBench", baseline["checksum"])
    if args.baseline_out and "TextureBench" in data:
        with open(args.baseline_out, "w") as f:
            json.dump({
                "comment": "Texture measurements from the last full scripts/bench.sh run; used by --kime-only. "
                           "measurements[test][metric] = per-run lists of values, in the units xcresulttool reports.",
                "date": datetime.datetime.now().strftime("%Y-%m-%d %H:%M"),
                "texture": texture_commit(),
                "kime": args.kime_commit,
                "checksum": checksums.get("TextureBench"),
                "measurements": data["TextureBench"],
            }, f, indent=1, sort_keys=True)
            f.write("\n")
    if args.stdout:
        print_tables(data, checksums, args)
        return
    if not args.out:
        sys.exit("--out or --stdout is required")
    device, os_version = device_line(args, devices)
    runs = max((len(v) for t in data.values() for s in t.values() for v in s.values()), default=0)
    iterations = max((len(r) for t in data.values() for s in t.values() for v in s.values() for r in v), default=0)

    out = []
    out.append("# Kime vs Texture: on-device benchmarks\n")
    out.append("Generated by `scripts/bench.sh` (`scripts/bench-report.py`); do not edit above the analysis marker.\n")
    out.append(table(["", ""], [
        ["Device", device],
        ["OS", os_version],
        ["Build", "Release (`-O`, whole-module, no testability; Texture `-Os`, `NS_BLOCK_ASSERTIONS`), " + args.xcode.strip()],
        ["Date", datetime.datetime.now().strftime("%Y-%m-%d %H:%M")],
        ["Kime", f"`{args.kime_commit}`"],
        ["Texture", f"`{texture_commit()}` (v3.2.0), built from source, optional integrations compiled out"],
        ["Runs", f"{runs} full runs × {iterations} measured iterations per scenario (pooled), plus one discarded warm-up iteration per run"],
    ]).replace("|---|--:|", "|---|---|", 1))
    out.append("")

    out.append("## Summary (clock time, median)\n")
    rows = []
    for test, title, _ in SCENARIOS:
        clock = METRICS[0]
        k = data.get("KimeBench", {}).get(test, {}).get(clock[0])
        t = data.get("TextureBench", {}).get(test, {}).get(clock[0])
        ks, ts = (stats(k, 1000) if k else None), (stats(t, 1000) if t else None)
        kc = data.get("KimeBench", {}).get(test, {}).get(METRICS[1][0])
        tc = data.get("TextureBench", {}).get(test, {}).get(METRICS[1][0])
        kcs, tcs = (stats(kc, 1000) if kc else None), (stats(tc, 1000) if tc else None)
        rows.append([title, fmt((ks or {}).get("median"), 1), fmt((ts or {}).get("median"), 1),
                     ratio((ks or {}).get("median"), (ts or {}).get("median")),
                     ratio((kcs or {}).get("median"), (tcs or {}).get("median")),
                     f"{spread(ks)} / {spread(ts)}"])
    out.append(table(["Scenario", "Kime (ms)", "Texture (ms)", "Clock K/T", "CPU K/T", "Run spread (K / T)"], rows))
    out.append("\nRatios above 1 mean Kime is slower. Run spread: how far apart the per-run medians are.\n")

    for test, title, description in SCENARIOS:
        out.append(f"## {title}\n")
        out.append(description + "\n")
        rows = metric_rows(data, test, METRICS)
        if test in SCROLL_TESTS:
            rows += metric_rows(data, test, SCROLL_METRICS)
        out.append(table(HEADER, rows))
        if test == "testTextMeasurement":
            ref = []
            for target, label in FRAMEWORKS:
                r = data.get(target, {}).get("testTextMeasurementUIKit", {}).get(METRICS[0][0])
                s = stats(r, 1000) if r else None
                if s:
                    ref.append([f"UIKit `boundingRect` (in {label}Bench)", fmt(s["median"], 2), fmt(s["stdev"], 2), spread(s)])
            if ref:
                out.append("\nReference (same strings, no framework):\n")
                out.append(table(["", "Clock median (ms)", "σ", "Run spread"], ref))
        out.append("")

    described = False
    for test, title in CONTENT_TESTS:
        if test in data.get("KimeBench", {}) or test in data.get("TextureBench", {}):
            out.append(f"## {title}\n")
            if not described:
                out.append(CONTENT_DESCRIPTION + "\n")
                described = True
            out.append(table(HEADER, metric_rows(data, test, CONTENT_METRICS)))
            out.append("")

    rows = variant_rows(data)
    if rows:
        out.append("## 7. Declarative API (Kime only)\n")
        out.append("The same work written with Kime's declarative layer (layout builder, diffable data source), "
                   "against the hand-written Kime scenario from this run and against Texture's. Ratios above 1 "
                   "mean the declarative form is slower.\n")
        for test, _, title, description in VARIANTS:
            if test in data.get("KimeBench", {}):
                out.append(f"- **{title}** (`{test}`): {description}")
        out.append("")
        out.append(table(VARIANT_HEADER, rows).replace("|---|--:|", "|---|---|", 1))
        out.append("")

    rows = markdown_rows(data)
    if rows:
        out.append("## 11. Markdown (Kime only)\n")
        out.append("Texture has no Markdown component. Each scenario is shown against a reference row from the "
                   "same run: Apple's implementation of the same job, or the same job done the plain way with "
                   "Kime. Ratios above 1 mean Kime's row is slower than its reference.\n")
        for test, _, title, _, description in MARKDOWN:
            if test in data.get("KimeBench", {}):
                out.append(f"- **{title}** (`{test}`): {description}")
        out.append("")
        out.append(table(MARKDOWN_HEADER, rows).replace("|---|--:|", "|---|---|", 1))
        out.append("")

    out.append("## Same work on both sides\n")
    out.append("`testSanityChecksums` (not measured) sums the laid-out heights of 1,000 feed trees and of the 500 "
               "measurement strings; identical values mean both frameworks produced the same layouts.\n")
    for target, label in FRAMEWORKS:
        out.append(f"- {label}: `{checksums.get(target, 'not recorded')}`")
    values = {v.split(" ", 1)[1] for v in checksums.values() if " " in v}
    out.append("\n" + ("Match." if len(values) == 1 and len(checksums) == 2 else "**Mismatch or missing: check the scenarios.**") + "\n")

    out.append(METHOD)

    previous = ""
    if os.path.exists(args.out):
        text = open(args.out).read()
        if ANALYSIS_MARKER in text:
            previous = text.split(ANALYSIS_MARKER, 1)[1]
    out.append(ANALYSIS_MARKER)
    out.append(previous.lstrip("\n") if previous.strip() else "\n## Analysis\n\n(none yet)\n")

    with open(args.out, "w") as f:
        f.write("\n".join(out).rstrip() + "\n")


METHOD = """## Method

- **Targets.** `Benchmarks/Benchmarks.xcodeproj` (XcodeGen, `Benchmarks/project.yml`): `BenchHost` (a minimal
  app with one full-screen window, the test host), `AsyncDisplayKit` (upstream Texture compiled from
  `.upstream/Texture/Source` as a static framework, `Benchmarks/fetch-texture.sh`), and the XCTest bundles
  `KimeBench` and `TextureBench`. Both bundles are Swift and share `Benchmarks/Shared` (data generator,
  harness, metrics); the scenario files differ only in the framework API they call.
- **Same inputs.** Strings, fonts, images and sizes come from a seeded SplitMix64 generator
  (`Shared/BenchData.swift`). Each scenario and iteration has its own seed (scenario name hashed with FNV-1a
  plus the iteration), identical in both bundles, so no iteration can hit a text layout cached by an earlier
  one: both frameworks keep a process-wide text layout cache (Texture an unbounded `NSCache`, Kime an LRU of
  1,000 texts). Strings mix Latin text with ~3% CJK, Hangul, Greek, Cyrillic and emoji words.
- **Same tree.** Feed cell: `Inset(12) { Row(10) { avatar 44×44, Column(4, grow/shrink 1) { Row(8,
  spaceBetween) { name (1 line), time (1 line) }, body (≤ 6 lines), Ratio(0.5) { photo } } } }` with Kime
  `TextNode`/`ImageNode`/`CellNode` and Texture `ASTextNode2`/`ASImageNode`/`ASCellNode`.
- **Measurement.** `measure(metrics:options:)` with `iterationCount` 10 and manual start/stop, so per-iteration
  setup (creating data and trees, adding views) is excluded. Metrics: `XCTClockMetric`, `XCTCPUMetric` (whole
  process), `XCTMemoryMetric` ("memory retained at end" = physical memory at stop − at start), and three
  custom `XCTMetric`s: main-thread CPU time (`thread_info` of the main thread); heap growth (live malloc bytes,
  `malloc_zone_statistics`, read just before start and just after stop, outside the timed interval, while the
  scenario's results are still alive); peak footprint growth (a 2 ms `task_info` sampler of `phys_footprint`,
  max − start, which also covers layer backing stores but only grows past pages already resident; XCTest's
  own "peak physical" is the process-lifetime high-water mark and useless after the first big scenario);
  and the scroll metrics. Each iteration starts after a 50 ms run-loop turn so that the previous iteration's
  objects are released (Kime keeps text nodes configured off the main thread alive until the main queue runs;
  see Analysis).
- **Runs.** `scripts/bench.sh` runs each bundle in its own `xcodebuild test-without-building` with a cool-down in
  between, and alternates which framework goes first between runs to spread thermal drift evenly.
- **Scrolling.** `XCTHitchMetric` needs an `XCUIApplication` (UI tests only), so hitches are measured in-process:
  a CADisplayLink with `preferredFrameRateRange` 120 Hz (the host sets `CADisableMinimumFrameDurationOnPhone`)
  steps the offset by a fixed 40 pt per callback and records each callback's `timestamp` (the vsync the
  frame is for). A gap between consecutive timestamps longer than the link's frame duration means the main
  thread missed vsyncs. Reported: gaps over 16.7 ms (+0.5 ms tolerance), missed frames at the native rate
  (round(gap / frame duration) − 1, summed), hitch time (gap − frame duration over those gaps) and its ratio
  to the scroll duration, plus main-thread CPU time. Render-server-side hitches (a commit too expensive for
  the render server while the main thread keeps up) are not visible to this method; cell contents are drawn
  asynchronously by both frameworks.

### Deviations

- `TextNode` takes an `AttributedText`; the Kime side wraps each `NSAttributedString` inside the measured
  region (Texture copies the string in its setter), so both measure "from `NSAttributedString` to size".
- Kime's `CollectionNode.view` is typed `UIView`; the Kime side scrolls `collectionNode.collectionView`
  (the same object), Texture `collectionNode.view` (an `ASCollectionView`).
- Texture is built with `-fno-exceptions` (as the podspec), `gnu++17` instead of the podspec's `c++11`, and
  warnings suppressed; nothing in upstream is edited.
"""

if __name__ == "__main__":
    main()
