#!/usr/bin/env python3
"""Compare the public iOS declarations of a built Kime package. Run after verify.sh all build."""
import argparse
import difflib
import json
import platform
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
BASELINE = ROOT / "Docs" / "API" / "iOS.txt"
PRODUCTS = ROOT / ".dd/Build/Products/Debug-iphonesimulator"


def declarations():
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
    target = f"{platform.machine()}-apple-ios26.0-simulator"
    modules = sorted(path.name for path in (ROOT / "Sources").glob("Kime*")
                     if path.is_dir() and path.name != "KimeClientConformance")
    lines = set()
    with tempfile.TemporaryDirectory() as directory:
        for module in modules:
            if not (PRODUCTS / f"{module}.swiftmodule").is_dir():
                sys.exit(f"Missing {module}. Run scripts/verify.sh all build with KIME_SIM set first.")
            subprocess.run([
                "xcrun", "swift-symbolgraph-extract", "-module-name", module, "-I", str(PRODUCTS),
                "-sdk", sdk, "-target", target, "-minimum-access-level", "public",
                "-skip-synthesized-members", "-output-dir", directory,
            ], check=True)
        graphs = [json.loads(path.read_text()) for path in Path(directory).glob("*.symbols.json")]
        names = {}
        for graph in graphs:
            module = graph["module"]["name"]
            for symbol in graph["symbols"]:
                path = ".".join([module, *symbol["pathComponents"]])
                names[symbol["identifier"]["precise"]] = path
                signature = "".join(part["spelling"] for part in symbol["declarationFragments"])
                lines.add(f"{path} | {symbol['accessLevel']} {' '.join(signature.split())}")
        for graph in graphs:
            for edge in graph["relationships"]:
                if edge["kind"] not in ("inheritsFrom", "conformsTo") or edge["source"] not in names:
                    continue
                base = names.get(edge["target"], edge.get("targetFallback"))
                if base:
                    lines.add(f"{names[edge['source']]} | {edge['kind']} {base}")
    exports = (ROOT / "Sources/Kime/Kime.swift").read_text().splitlines()
    lines.update(line for line in exports if line.startswith("@_exported import "))
    return "".join(line + "\n" for line in sorted(lines))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--update", action="store_true", help="Write the new baseline for review")
    args = parser.parse_args()
    current = declarations()
    if args.update:
        BASELINE.parent.mkdir(exist_ok=True)
        BASELINE.write_text(current)
        print(f"Updated {BASELINE}")
    else:
        expected = BASELINE.read_text()
        if current != expected:
            sys.stdout.writelines(difflib.unified_diff(expected.splitlines(True), current.splitlines(True),
                                                      fromfile="baseline", tofile="built API"))
            sys.exit("Public API changed. Review the diff before updating the baseline.")
        print("Public iOS API matches the baseline.")


if __name__ == "__main__":
    main()
