#!/bin/bash
# On-device benchmarks: Kime vs upstream Texture, Release builds.
#
#   scripts/bench.sh [options] [udid]
#
#   udid               a connected physical iOS device (default: the first connected iPhone)
#   --only a,b         run only these scenarios (test method names, e.g. testScrolling,testDisplay)
#   --kime-only        build and run only KimeBench; compare against the Texture medians stored by the
#                      last full run in Benchmarks/texture-baseline.json
#   --no-report        print the comparison table instead of rewriting Docs/Porting/BENCHMARKS.md
#   --iterations N     measured iterations per scenario (default 10)
#   --runs N           runs per target (default 2 for a full run, 1 with --only or --kime-only)
#   --build-only       build for testing and stop (used by scripts/bench-profile.sh)
#   --skip-build       reuse the last build
#
# A full run (no --only, no --kime-only) regenerates the project, builds, runs KimeBench and TextureBench
# --runs times each (each in its own xcodebuild; the order alternates between runs so that thermal drift
# does not favour one side), extracts the metrics with xcresulttool, writes Docs/Porting/BENCHMARKS.md
# (unless --no-report) and stores the Texture measurements in Benchmarks/texture-baseline.json.
# Partial runs (--only, --kime-only) never write either file: they print the table.
#
# The build runs outside the device lock; installing and testing take the machine-wide lock in
# scripts/bench-lock.sh, so several worktrees can share one phone.
#
# Environment:
#   BENCH_COOLDOWN    seconds to idle between target invocations (default 30)
#   BENCH_TEAM        overrides DEVELOPMENT_TEAM (default: the team in Benchmarks/project.yml)
#   BENCH_OUT         report path (default Docs/Porting/BENCHMARKS.md)
#   BENCH_TEXT_PERF   1 = also run Tests/KimeNodesTests/Text/TextNodePerformanceTests.swift on the device
#                     (KimeNodesPerf scheme, Release + testability, KIME_PERF=1); 2 = run only that
#   (BENCH_RUNS, BENCH_ITERATIONS, BENCH_ONLY and BENCH_SKIP_BUILD=1 are accepted as before.)
#
# Derived data and result bundles go to .dd-bench/ (gitignored, per worktree).
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/bench-lock.sh

ONLY=${BENCH_ONLY:-}
KIME_ONLY=0
REPORT=1
ITERATIONS=${BENCH_ITERATIONS:-10}
RUNS=${BENCH_RUNS:-}
BUILD_ONLY=0
SKIP_BUILD=${BENCH_SKIP_BUILD:-0}
UDID=
while (( $# )); do
  case $1 in
    --only) ONLY=$2; shift ;;
    --only=*) ONLY=${1#*=} ;;
    --kime-only) KIME_ONLY=1 ;;
    --no-report) REPORT=0 ;;
    --iterations) ITERATIONS=$2; shift ;;
    --iterations=*) ITERATIONS=${1#*=} ;;
    --runs) RUNS=$2; shift ;;
    --runs=*) RUNS=${1#*=} ;;
    --build-only) BUILD_ONLY=1 ;;
    --skip-build) SKIP_BUILD=1 ;;
    -h|--help) sed -n '2,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 0 ;;
    -*) echo "unknown option $1" >&2; exit 2 ;;
    *) UDID=$1 ;;
  esac
  shift
done

PARTIAL=0
[[ -n $ONLY || $KIME_ONLY == 1 ]] && PARTIAL=1
RUNS=${RUNS:-$(( PARTIAL ? 1 : 2 ))}
COOLDOWN=${BENCH_COOLDOWN:-30}
OUT=${BENCH_OUT:-Docs/Porting/BENCHMARKS.md}
BASELINE=Benchmarks/texture-baseline.json
DD=.dd-bench
PROJECT=Benchmarks/Benchmarks.xcodeproj
TARGETS=(KimeBench TextureBench)
(( KIME_ONLY )) && TARGETS=(KimeBench)

step() { printf '\n== %s ==\n' "$*"; }

mkdir -p "$DD"
xcrun devicectl list devices --json-output "$DD/devices.json" >/dev/null
detected=$(python3 -I - "$DD/devices.json" <<'EOF2'
import json, sys
for d in json.load(open(sys.argv[1]))["result"]["devices"]:
    hw, conn = d.get("hardwareProperties", {}), d.get("connectionProperties", {})
    if hw.get("reality") == "physical" and hw.get("deviceType") == "iPhone" and conn.get("tunnelState") == "connected" \
            and d.get("deviceProperties", {}).get("developerModeStatus") == "enabled":
        print(hw["udid"])
        break
EOF2
)
UDID=${UDID:-$detected}
[[ -n $UDID ]] || { echo "no connected iPhone with Developer Mode found; pass a UDID" >&2; exit 2; }
echo "device: $UDID"

team=()
[[ -n ${BENCH_TEAM:-} ]] && team=(DEVELOPMENT_TEAM="$BENCH_TEAM")
SCHEME=Benchmarks
(( KIME_ONLY )) && SCHEME=KimeBenchmarks   # BenchHost + KimeBench only: no Texture build
base=(xcodebuild -project "$PROJECT" -scheme "$SCHEME" -configuration Release
      -destination "id=$UDID" -derivedDataPath "$DD" -skipPackagePluginValidation)

if [[ $SKIP_BUILD != 1 ]]; then
  step "fetch Texture"
  Benchmarks/fetch-texture.sh

  step "xcodegen"
  (cd Benchmarks && xcodegen generate --quiet)
  # XcodeGen names the local package's group after the checkout directory (a worktree name, say);
  # call it "kime" so the committed project does not depend on where it was generated.
  checkout=$(basename "$PWD")
  if [[ $checkout != kime ]]; then
    sed -i '' -e "s/\/\* $checkout \*\//\/* kime *\//g" -e "s/name = \"$checkout\";/name = kime;/g" \
      "$PROJECT/project.pbxproj"
  fi

  step "xcodebuild build-for-testing (Release, device)"
  "${base[@]}" -allowProvisioningUpdates -allowProvisioningDeviceRegistration ${team[@]+"${team[@]}"} build-for-testing > "$DD/build.log" 2>&1 || {
    grep -E "error:|Provisioning|Signing|requires a development team" "$DD/build.log" | sort -u | head -20
    echo "build failed (full log: $DD/build.log)" >&2
    exit 1
  }
  echo "build OK (log: $DD/build.log)"
fi
(( BUILD_ONLY )) && exit 0

stamp=$(date +%Y%m%d-%H%M%S)

# TextNodePerformanceTests: upstream's relative-performance ranges (TextKit node vs UIKit), on device.
text_perf() {
  step "TextNodePerformanceTests (KimeNodesPerf, KIME_PERF=1)"
  # The test uses `package` API; SwiftPM names a local package after its directory.
  local package_name
  package_name=$(basename "$PWD" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9_]/_/g')
  mkdir -p "$DD/results"
  local log="$DD/results/$stamp-textperf.log"
  device_lock
  TEST_RUNNER_KIME_PERF=1 xcodebuild test -project "$PROJECT" -scheme KimeNodesPerf -configuration Release \
    -destination "id=$UDID" -derivedDataPath "$DD/perf" -skipPackagePluginValidation -allowProvisioningUpdates \
    ${team[@]+"${team[@]}"} ENABLE_TESTABILITY=YES KIME_PACKAGE_NAME="$package_name" \
    -resultBundlePath "$DD/results/$stamp-textperf.xcresult" > "$log" 2>&1 || true
  grep -E "^(✘|✔)|↳|error:" "$log" || echo "no results (log: $log)"
}
if [[ ${BENCH_TEXT_PERF:-0} == 2 ]]; then text_perf; exit 0; fi

results=()
run_target() {
  local target=$1 run=$2
  local bundle="$DD/results/$stamp-run$run-$target.xcresult"
  local only=()
  if [[ -n $ONLY ]]; then
    local t
    IFS=, read -ra tests <<< "$ONLY"
    for t in "${tests[@]}"; do only+=("-only-testing:$target/$target/${t%()}"); done
  else
    only=("-only-testing:$target/$target")
  fi
  step "run $run/$RUNS: $target"
  mkdir -p "$DD/results"
  device_lock
  TEST_RUNNER_BENCH_ITERATIONS=$ITERATIONS \
    "${base[@]}" -resultBundlePath "$bundle" "${only[@]}" test-without-building > "$DD/results/$stamp-run$run-$target.log" 2>&1 || {
    grep -E "error|failed|Locked|unavailable" "$DD/results/$stamp-run$run-$target.log" | head -20
    echo "$target failed (log: $DD/results/$stamp-run$run-$target.log)" >&2
    exit 1
  }
  grep -E "Test Case .*(passed|failed)" "$DD/results/$stamp-run$run-$target.log" || true
  results+=("$bundle")
}

for ((run = 1; run <= RUNS; run++)); do
  if (( run % 2 == 1 )); then order=("${TARGETS[@]}"); else order=(); for ((i = ${#TARGETS[@]} - 1; i >= 0; i--)); do order+=("${TARGETS[i]}"); done; fi
  for target in "${order[@]}"; do
    if (( ${#results[@]} > 0 && COOLDOWN > 0 )); then
      echo "cooling down ${COOLDOWN}s"
      sleep "$COOLDOWN"
    fi
    run_target "$target" "$run"
  done
done

if [[ ${BENCH_TEXT_PERF:-0} == 1 ]]; then text_perf; fi
device_unlock

step "report"
report=(python3 -I scripts/bench-report.py --udid "$UDID" --devices-json "$DD/devices.json"
        --kime-commit "$(git rev-parse --short HEAD)" --xcode "$(xcodebuild -version | paste -sd ' ' -)")
if (( PARTIAL )); then
  (( KIME_ONLY )) && report+=(--baseline-in "$BASELINE")
  "${report[@]}" --stdout "${results[@]}"
elif (( REPORT )); then
  "${report[@]}" --out "$OUT" --baseline-out "$BASELINE" "${results[@]}"
  echo "wrote $OUT and $BASELINE"
else
  "${report[@]}" --stdout --baseline-out "$BASELINE" "${results[@]}"
  echo "wrote $BASELINE"
fi
