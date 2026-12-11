#!/bin/bash
# Builds and tests the integration packages (the image loaders Integrations/KimeNuke and
# Integrations/KimeKingfisher, and the macros in Integrations/KimeMacros) on an iOS simulator, and
# builds them for tvOS.
#
#   scripts/verify-integrations.sh [sim-udid]
#
# Without a UDID, a dedicated simulator "kime-integrations" is created (scripts/sim.sh) and deleted
# afterwards. Fails on any compiler warning in the integration packages' own sources and tests (the
# builds are clean builds, so every file is compiled).
#
# Environment:
#   KIME_INTEGRATIONS_TSAN=1   also run the tests under Thread Sanitizer
#   KIME_INTEGRATIONS          space-separated subset of packages
#                              (default: "KimeNuke KimeKingfisher KimeMacros")
#
# Fetches Nuke, Kingfisher and swift-syntax from GitHub through SwiftPM on first use. Build output goes to
# .dd-integrations/ in the repository.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(pwd)

packages=${KIME_INTEGRATIONS:-"KimeNuke KimeKingfisher KimeMacros"}

if [[ $# -ge 1 ]]; then
  sim=$1
else
  sim=$(scripts/sim.sh create integrations)
  trap 'scripts/sim.sh delete integrations' EXIT
fi

step() { printf '\n== %s ==\n' "$*"; }

# Result lines only; the full log stays on disk.
summarise() {
  tee "$1" | { grep -E '^(✘|✔ Test run|◇ Test run started|\*\* |.*error:|.*Fatal error|.*crashed)' || true; }
  echo "(full log: $1)"
}

# Warnings in the package's own files (dependencies, including Kime itself, are not checked here).
no_warnings() {
  local log=$1 package=$2
  local hits
  hits=$(grep -E "^$root/Integrations/$package/(Sources|Tests)/.*: warning:" "$log" | sort -u || true)
  if [[ -n $hits ]]; then
    echo "$hits"
    echo "warnings in $package"
    exit 1
  fi
}

no_races() {
  if grep -q "WARNING: ThreadSanitizer" "$1"; then
    grep -A12 -m3 "WARNING: ThreadSanitizer" "$1"
    echo "Thread Sanitizer reported issues (see $1)"
    exit 1
  fi
}

for package in $packages; do
  dir="$root/Integrations/$package"
  dd="$root/.dd-integrations/$package"
  mkdir -p "$dd"
  # A package with several targets (KimeMacros) gets a "<name>-Package" scheme that includes its
  # tests; a single-library package's scheme is named after the library.
  scheme=$package
  (cd "$dir" && xcodebuild -list 2>/dev/null | grep -q "^ *$package-Package$") && scheme="$package-Package"
  base=(xcodebuild -scheme "$scheme" -skipPackagePluginValidation -skipMacroValidation)

  step "$package: build-for-testing (iOS simulator)"
  (cd "$dir" && "${base[@]}" -destination "id=$sim" -derivedDataPath "$dd" clean build-for-testing) > "$dd/build.log" 2>&1 \
    || { grep -E "error:" "$dd/build.log" | sort -u; echo "(full log: $dd/build.log)"; exit 1; }
  no_warnings "$dd/build.log" "$package"
  echo "OK"

  step "$package: build (generic tvOS simulator)"
  (cd "$dir" && "${base[@]}" -destination "generic/platform=tvOS Simulator" -derivedDataPath "$dd-tvos" clean build) > "$dd/build-tvos.log" 2>&1 \
    || { grep -E "error:" "$dd/build-tvos.log" | sort -u; echo "(full log: $dd/build-tvos.log)"; exit 1; }
  no_warnings "$dd/build-tvos.log" "$package"
  echo "OK"

  step "$package: test (iOS simulator)"
  (cd "$dir" && "${base[@]}" -destination "id=$sim" -derivedDataPath "$dd" test-without-building 2>&1) | summarise "$dd/test.log"
  grep -q '\*\* TEST EXECUTE SUCCEEDED \*\*\|\*\* TEST SUCCEEDED \*\*' "$dd/test.log" || { echo "$package: tests failed"; exit 1; }

  if [[ ${KIME_INTEGRATIONS_TSAN:-0} == 1 ]]; then
    step "$package: test (iOS simulator, Thread Sanitizer)"
    (cd "$dir" && TEST_RUNNER_TSAN_OPTIONS=halt_on_error=1 \
      "${base[@]}" -destination "id=$sim" -derivedDataPath "$dd-tsan" -enableThreadSanitizer YES test 2>&1) | summarise "$dd/test-tsan.log"
    grep -q '\*\* TEST SUCCEEDED \*\*' "$dd/test-tsan.log" || { echo "$package: tests failed under Thread Sanitizer"; exit 1; }
    no_races "$dd/test-tsan.log"
  fi
done

printf '\nverify-integrations (%s): OK\n' "$packages"
