#!/usr/bin/env python3
"""Self/inclusive call-tree tables from an xctrace Time Profiler export (used by scripts/bench-profile.sh).

    bench-profile.py EXPORT.xml --process BenchHost --binary path/to/KimeBench [--thread "Main Thread"]
                     [--under SYMBOL] [--top N]

EXPORT.xml is `xctrace export --xpath '/trace-toc/run[1]/data/table[@schema="time-profile"]'`. Device traces
come back mostly unsymbolicated, so addresses are resolved with atos: frames in the test bundle against
--binary (the local Release build, which carries the symbols), system frames against the iOS DeviceSupport
symbols in ~/Library/Developer/Xcode/iOS DeviceSupport/<device> <os>/ (Xcode copies them on first connect).
Each sample is 1 ms of CPU on one thread, so counts are milliseconds.

--under keeps only samples whose stack contains a frame matching SYMBOL (substring), e.g. the scenario's
test method; frames from the run loop, XCTest and the dispatch machinery are hidden in the inclusive table.

--updates UPDATES.xml (an export of the `hitches-updates` table of the same trace, recorded with the
"Animation Hitches" template plus the Time Profiler instrument) keeps only samples that fall inside the
process's app-update intervals of at least --min-update-ms (default 4): what the main thread did in the
slow frames. It lists those intervals first, each with its sample count and top app frames.
"""
import argparse, collections, glob, os, re, subprocess, xml.etree.ElementTree as ET

NOISE = re.compile(r"^(\?|.*\+\?|start|main|UIApplicationMain|GSEventRunModal|_?_?CFRunLoop.*|__CFRUNLOOP.*|"
                   r".*XCT.*|.*NSInvocation.*|__invoking___|_dispatch_.*|.*RunTestsFromRunLoop.*|UC::.*|"
                   r"schedulerStep.*|_UIUpdateSequence.*|__setupUpdateSequence.*|thunk for .*|<deduplicated_symbol>|"
                   r".*MXM.*|__CFMachPort.*|-\[NSRunLoop.*|_pthread_.*|thread_start|start_wqthread)$")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("export")
    ap.add_argument("--process", default="BenchHost")
    ap.add_argument("--binary", required=True, help="local build of the test bundle executable")
    ap.add_argument("--thread", default="", help="thread name substring (default: all threads)")
    ap.add_argument("--under", help="keep only samples with a frame containing this text")
    ap.add_argument("--top", type=int, default=60)
    ap.add_argument("--all-frames", action="store_true", help="do not hide run-loop/XCTest frames")
    ap.add_argument("--updates", help="hitches-updates export: keep samples inside long update intervals")
    ap.add_argument("--min-update-ms", type=float, default=4.0)
    args = ap.parse_args()

    support = sorted(glob.glob(os.path.expanduser("~/Library/Developer/Xcode/iOS DeviceSupport/*/Symbols")) +
                     glob.glob(os.path.expanduser("~/Library/Developer/Xcode/iOS DeviceSupport/*/*/Symbols")),
                     key=os.path.getmtime, reverse=True)
    root = ET.parse(args.export).getroot()
    ids = {el.get("id"): el for el in root.iter() if el.get("id")}

    def res(e):
        return ids[e.get("ref")] if e.get("ref") is not None else e

    rows, times, want = [], [], collections.defaultdict(set)
    for row in root.iter("row"):
        th = row.find("thread")
        if th is None:
            continue
        name = res(th).get("fmt", "")
        if args.thread not in name or args.process not in name:
            continue
        bt = row.find("backtrace")
        if bt is None:
            bt = row.find("tagged-backtrace")
        if bt is None:
            continue
        frames = []
        for f in res(bt).findall("frame"):
            f = res(f)
            b, key = f.find("binary"), None
            if b is not None:
                b = res(b)
                key = (b.get("name"), b.get("path", ""), b.get("load-addr"), b.get("arch"))
                want[key].add(f.get("addr"))
            frames.append((f.get("name"), f.get("addr"), key))
        rows.append(frames)
        st = row.find("sample-time")
        times.append(int(res(st).text) if st is not None else -1)

    sym = {}
    for key, addrs in want.items():
        bname, path, load, arch = key
        obj = None
        if bname == os.path.basename(args.binary):
            obj = args.binary
        else:
            for s in support:
                if path and os.path.exists(s + path):
                    obj = s + path
                    break
        if not obj or not load:
            continue
        addrs = sorted(a for a in addrs if a)
        for i in range(0, len(addrs), 500):
            chunk = addrs[i:i + 500]
            out = subprocess.run(["xcrun", "atos", "-o", obj, "-l", load, "-arch", arch or "arm64"] + chunk,
                                 capture_output=True, text=True).stdout.splitlines()
            for a, s in zip(chunk, out):
                sym[(key, a)] = s.split(" (in ")[0]

    intervals = load_updates(args.updates, args.process, args.min_update_ms) if args.updates else None
    per_interval = collections.defaultdict(list)

    selfc, incl, kept = collections.Counter(), collections.Counter(), 0
    for frames, time in zip(rows, times):
        slot = None
        if intervals is not None:
            slot = next((i for i, (start, dur) in enumerate(intervals) if start <= time < start + dur), None)
            if slot is None:
                continue
        names = []
        for fname, addr, key in frames:
            s = sym.get((key, addr))
            if not s or s.startswith("0x"):
                s = fname if fname and not fname.startswith("0x") else (f"{key[0]}+?" if key else "?")
            names.append(s)
        if args.under and not any(args.under in x for x in names):
            continue
        kept += 1
        if slot is not None:
            per_interval[slot].append(names)
        selfc[names[0]] += 1
        for x in set(names):
            incl[x] += 1

    if intervals is not None:
        print(f"{len(intervals)} update intervals of {args.min_update_ms:g} ms or more "
              "(start s, duration ms, samples, top app frames):")
        for i, (start, dur) in enumerate(intervals):
            counts = collections.Counter()
            for names in per_interval[i]:
                for x in set(names):
                    if not NOISE.match(x) and not x.startswith(("swift_", "objc_", "CA::", "-[", "_")):
                        counts[x] += 1
            top = "; ".join(f"{c} {f[:70]}" for f, c in counts.most_common(4))
            print(f"  {start / 1e9:8.3f}  {dur / 1e6:6.2f}  {len(per_interval[i]):4d}  {top}")
        print()
    scope = f"thread '{args.thread or 'all'}' of {args.process}" + (f", under '{args.under}'" if args.under else "")
    if intervals is not None:
        scope += f", inside update intervals of {args.min_update_ms:g} ms or more"
    print(f"{kept} samples (= ms of CPU) on {scope}; {len(rows)} before filtering")
    if not kept:
        return
    print("\n--- self (top 25)")
    for f, c in selfc.most_common(25):
        print(f"{100 * c / kept:5.1f}% {c:6d} ms  {f[:150]}")
    print(f"\n--- inclusive (top {args.top})")
    shown = 0
    for f, c in incl.most_common():
        if not args.all_frames and NOISE.match(f):
            continue
        print(f"{100 * c / kept:5.1f}% {c:6d} ms  {f[:150]}")
        shown += 1
        if shown >= args.top:
            break


def load_updates(path, process, min_ms):
    """(start ns, duration ns) of the process's update intervals of at least min_ms, from a hitches-updates export."""
    root = ET.parse(path).getroot()
    ids = {el.get("id"): el for el in root.iter() if el.get("id")}

    def res(e):
        return ids[e.get("ref")] if e.get("ref") is not None else e

    out = []
    for row in root.iter("row"):
        start, dur, proc = row.find("start-time"), row.find("duration"), row.find("process")
        if start is None or dur is None:
            continue
        if proc is not None and process not in res(proc).get("fmt", ""):
            continue
        s0, d = int(res(start).text), int(res(dur).text)
        if d >= min_ms * 1e6:
            out.append((s0, d))
    return sorted(out)


if __name__ == "__main__":
    main()
