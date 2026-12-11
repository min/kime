#!/bin/bash
# Time Profiler capture of one benchmark scenario on the device, symbolicated, as call-tree tables.
#
#   scripts/bench-profile.sh <testName> [kime|texture] [udid]
#
#   testName   a scenario method, e.g. testScrolling, testCollectionBatchUpdate
#   kime       profile KimeBench (default); texture: TextureBench
#
# Builds for testing (outside the device lock, unless BENCH_SKIP_BUILD=1), then under the machine-wide
# device lock (scripts/bench-lock.sh) starts the scenario with many iterations, waits until it is running,
# and records `xctrace record --template 'Time Profiler' --all-processes` (attaching to BenchHost by name is
# unreliable on device). Prints self/inclusive tables for BenchHost's main thread (samples under the test
# method) and for all BenchHost threads (scripts/bench-profile.py), and leaves the trace and tables in
# .dd-bench/profiles/.
#
# Environment:
#   BENCH_PROFILE_ITERATIONS  iterations to run while recording (default 40)
#   BENCH_PROFILE_SECONDS     recording length (default 12)
#   BENCH_PROFILE_DELAY       seconds to wait after the test starts before recording (default 4)
#   BENCH_SKIP_BUILD          1 = reuse the last build
#   BENCH_PROFILE_TEMPLATE    Instruments template (default "Time Profiler"). With another template, e.g.
#                             "Animation Hitches" (frames the render server dropped, which the scenario's
#                             own display-link metrics cannot see), only the trace is recorded: no tables.
#   BENCH_PROFILE_INSTRUMENTS extra instruments, comma-separated, each passed as `--instrument` (e.g.
#                             "Time Profiler" with the "Animation Hitches" template). With the Time Profiler
#                             recorded, the tables are printed; with the hitches template as well, also the
#                             main-thread samples inside update intervals of BENCH_PROFILE_UPDATE_MS (default 4)
#                             or more: what the slow frames did (`bench-profile.py --updates`).
#
# The tables include per-iteration setup (data generation, tree creation) that the benchmark excludes
# from its measured interval; look at the scenario's own frames.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/bench-lock.sh

TEST=${1:?usage: scripts/bench-profile.sh <testName> [kime|texture] [udid]}
TEST=${TEST%()}
case ${2:-kime} in
  kime|Kime|KimeBench) TARGET=KimeBench; SCHEME=KimeBenchmarks ;;
  texture|Texture|TextureBench) TARGET=TextureBench; SCHEME=Benchmarks ;;
  *) echo "framework must be kime or texture" >&2; exit 2 ;;
esac
DD=.dd-bench
ITER=${BENCH_PROFILE_ITERATIONS:-40}
SECONDS_=${BENCH_PROFILE_SECONDS:-12}
DELAY=${BENCH_PROFILE_DELAY:-4}
TEMPLATE=${BENCH_PROFILE_TEMPLATE:-Time Profiler}
UPDATE_MS=${BENCH_PROFILE_UPDATE_MS:-4}
instrument_args=()
has_time_profiler=0
[[ $TEMPLATE == "Time Profiler" ]] && has_time_profiler=1
IFS=',' read -r -a extra_instruments <<< "${BENCH_PROFILE_INSTRUMENTS:-}"
for instrument in ${extra_instruments[@]+"${extra_instruments[@]}"}; do
  [[ -z $instrument ]] && continue
  instrument_args+=(--instrument "$instrument")
  [[ $instrument == "Time Profiler" ]] && has_time_profiler=1
done

build_args=(--build-only)
[[ ${BENCH_SKIP_BUILD:-0} == 1 ]] && build_args+=(--skip-build)
[[ $TARGET == KimeBench ]] && build_args+=(--kime-only)
[[ -n ${3:-} ]] && build_args+=("$3")
scripts/bench.sh "${build_args[@]}"
detected=$(python3 -I -c '
import json, sys
for d in json.load(open(sys.argv[1]))["result"]["devices"]:
    hw, conn = d.get("hardwareProperties", {}), d.get("connectionProperties", {})
    if hw.get("reality") == "physical" and hw.get("deviceType") == "iPhone" and conn.get("tunnelState") == "connected":
        print(hw["udid"])
        break
' "$DD/devices.json")
UDID=${3:-$detected}

stamp=$(date +%Y%m%d-%H%M%S)
out="$DD/profiles/$stamp-$TARGET-$TEST"
mkdir -p "$DD/profiles"
BIN=$(ls -d "$DD"/Build/Products/Release-iphoneos/BenchHost.app/PlugIns/$TARGET.xctest/$TARGET)

device_lock
test_pid=
cleanup() { [[ -n $test_pid ]] && kill "$test_pid" 2>/dev/null; device_unlock; }
trap cleanup EXIT

TEST_RUNNER_BENCH_ITERATIONS=$ITER xcodebuild -project Benchmarks/Benchmarks.xcodeproj -scheme "$SCHEME" \
  -configuration Release -destination "id=$UDID" -derivedDataPath "$DD" -skipPackagePluginValidation \
  -resultBundlePath "$out.xcresult" "-only-testing:$TARGET/$TARGET/$TEST" test-without-building > "$out.test.log" 2>&1 &
test_pid=$!
for ((i = 0; i < 180; i++)); do
  grep -q "$TEST\]' started" "$out.test.log" 2>/dev/null && break
  kill -0 "$test_pid" 2>/dev/null || { echo "test run ended before the scenario started (log: $out.test.log)" >&2; exit 1; }
  sleep 1
done
sleep "$DELAY"
echo "recording ${SECONDS_}s of $TARGET/$TEST"
xcrun xctrace record --template "$TEMPLATE" ${instrument_args[@]+"${instrument_args[@]}"} --device "$UDID" \
  --all-processes --time-limit "${SECONDS_}s" \
  --output "$out.trace" > "$out.xctrace.log" 2>&1 || { cat "$out.xctrace.log" >&2; exit 1; }
wait "$test_pid" || echo "note: the test run failed (log: $out.test.log)" >&2
test_pid=
device_unlock

if [[ $has_time_profiler == 0 ]]; then
  echo "trace: $out.trace"
  exit 0
fi
xcrun xctrace export --input "$out.trace" --xpath '/trace-toc/run[1]/data/table[@schema="time-profile"]' > "$out.xml"
has_updates=0
if xcrun xctrace export --input "$out.trace" --xpath '/trace-toc/run[1]/data/table[@schema="hitches-updates"]' \
  > "$out.updates.xml" 2>/dev/null && grep -q "<row" "$out.updates.xml"; then
  has_updates=1
fi
{
  if [[ $has_updates == 1 ]]; then
    echo "# $TARGET/$TEST — main thread, samples inside update intervals of $UPDATE_MS ms or more"
    python3 -I scripts/bench-profile.py "$out.xml" --binary "$BIN" --thread "Main Thread" \
      --updates "$out.updates.xml" --min-update-ms "$UPDATE_MS" --top 60
    echo
  fi
  echo "# $TARGET/$TEST — main thread, samples under the test method"
  python3 -I scripts/bench-profile.py "$out.xml" --binary "$BIN" --thread "Main Thread" --under "$TEST" --top 60
  echo
  echo "# $TARGET/$TEST — all BenchHost threads"
  python3 -I scripts/bench-profile.py "$out.xml" --binary "$BIN" --top 60
} | tee "$out.txt"
echo
echo "trace: $out.trace"
echo "tables: $out.txt"
