#!/bin/bash
# Gate for the Kime port.
#
#   scripts/verify.sh <Module|pure|all> [build|test|tsan|full]
#
#   Module  one of KimeCore KimeLayout KimeData KimeMarkdown (run on the macOS host)
#           or KimeText KimeDisplay KimeNodes KimeLists KimeControllers (iOS simulator)
#   pure    all four host modules
#   all     the whole package on the simulator (includes the host modules' tests)
#
#   build   compile sources and tests, then the unsafe-annotation check  (spec-pass gate)
#   test    run the module's tests
#   tsan    run the module's tests under Thread Sanitizer
#   full    build + test + tsan                                          (impl-pass gate, default)
#
# Environment:
#   KIME_SIM     simulator UDID, required for simulator modules (see scripts/sim.sh)
#   KIME_STRICT  1 = accept only the approved unsafe allow-list (used on main)
#   KIME_ONLY    comma-separated suite names; restricts test/tsan to those suites of the module
#                (for agents sharing a module: KIME_ONLY=TextLayoutTests,TextInputTests)
set -euo pipefail
cd "$(dirname "$0")/.."

MODULE=${1:?usage: scripts/verify.sh <Module|pure|all> [build|test|tsan|full]}
MODE=${2:-full}
PURE_MODULES=" KimeCore KimeLayout KimeData KimeMarkdown "
UI_MODULES=" KimeText KimeDisplay KimeNodes KimeLists KimeControllers KimeMarkdownUI KimeSwiftUI "

step() { printf '\n== %s ==\n' "$*"; }

# A data race must fail the gate even if the test run itself reported success.
no_races() {
  if grep -q "WARNING: ThreadSanitizer" "$1"; then
    echo "Thread Sanitizer reported issues (see $1):"
    grep -A12 -m3 "WARNING: ThreadSanitizer" "$1"
    exit 1
  fi
}

pure() {
  local module=$1 mode=$2 filter=()
  # Swift 6.3 runs all host suites in one process. Under TSan, the parser stress
  # tests can starve the main-thread tests on smaller CI runners.
  if [[ $module == pure && $mode == tsan ]]; then
    local target
    for target in $PURE_MODULES; do
      KIME_ONLY= pure "$target" tsan
    done
    return
  fi
  [[ $module != pure ]] && filter=(--filter "^${module}Tests\\.")
  [[ $module != pure && -n ${KIME_ONLY:-} ]] && filter=(--filter "^${module}Tests\\.(${KIME_ONLY//,/|})[./]")
  case $mode in
    build) step "swift build --build-tests (host)"
           KIME_PURE=1 swift build --build-tests ;;
    test)  step "swift test $module (host)"
           KIME_PURE=1 swift test ${filter[@]+"${filter[@]}"} ;;
    tsan)  step "swift test $module (host, Thread Sanitizer)"
           mkdir -p .build-tsan
           KIME_PURE=1 TSAN_OPTIONS=halt_on_error=1 swift test --sanitize=thread --scratch-path .build-tsan \
             ${filter[@]+"${filter[@]}"} 2>&1 | tee ".build-tsan/verify-$module-tsan.log"
           no_races ".build-tsan/verify-$module-tsan.log" ;;
  esac
}

# Full xcodebuild output goes to a log; only result lines are echoed.
summarise() {
  tee "$1" | { grep -E '^(✘|✔ Test run|◇ Test run started|\*\* |.*error:|.*Fatal error|.*crashed|Restarting after|\t Executed)' || true; }
  echo "(full log: $1)"
}

sim() {
  local module=$1 mode=$2 only=()
  : "${KIME_SIM:?set KIME_SIM to a simulator UDID (scripts/sim.sh create <name>)}"
  [[ $module != all ]] && only=(-only-testing:"${module}Tests")
  if [[ $module != all && -n ${KIME_ONLY:-} ]]; then
    only=()
    local suite
    for suite in ${KIME_ONLY//,/ }; do only+=(-only-testing:"${module}Tests/${suite}"); done
  fi
  local base=(xcodebuild -scheme Kime-Package -destination "id=$KIME_SIM" -skipPackagePluginValidation)
  case $mode in
    build) step "xcodebuild build-for-testing (simulator)"
           "${base[@]}" -quiet -derivedDataPath .dd build-for-testing
           if [[ $module == all ]]; then
             step "xcodebuild build (generic tvOS simulator)"
             xcodebuild -scheme Kime-Package -destination "generic/platform=tvOS Simulator" \
               -skipPackagePluginValidation -quiet -derivedDataPath .dd-tvos build
           fi ;;
    test)  step "xcodebuild test $module (simulator)"
           mkdir -p .dd
           "${base[@]}" -derivedDataPath .dd ${only[@]+"${only[@]}"} test 2>&1 | summarise .dd/verify-test.log ;;
    tsan)  step "xcodebuild test $module (simulator, Thread Sanitizer)"
           mkdir -p .dd-tsan
           TEST_RUNNER_TSAN_OPTIONS=halt_on_error=1 \
             "${base[@]}" -derivedDataPath .dd-tsan -enableThreadSanitizer YES ${only[@]+"${only[@]}"} test 2>&1 | summarise .dd-tsan/verify-tsan.log
           no_races .dd-tsan/verify-tsan.log ;;
  esac
}

run() {
  local mode=$1
  if [[ $MODULE == pure || $PURE_MODULES == *" $MODULE "* ]]; then
    pure "$MODULE" "$mode"
  elif [[ $MODULE == all || $UI_MODULES == *" $MODULE "* ]]; then
    sim "$MODULE" "$mode"
  else
    echo "unknown module: $MODULE" >&2; exit 2
  fi
}

case $MODE in
  build) run build ;;
  test)  run test ;;
  tsan)  run tsan ;;
  full)  run build; run test; run tsan ;;
  *) echo "unknown mode: $MODE" >&2; exit 2 ;;
esac

step "unsafe-annotation check"
scripts/check-unsafe.sh

printf '\nverify %s %s: OK\n' "$MODULE" "$MODE"
