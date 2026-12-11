# Machine-wide lock for the benchmark device (sourced by scripts/bench.sh and scripts/bench-profile.sh).
#
# Every worktree installs the same bundle IDs (dev.kime.bench.*) on the same phone, so only one
# install + test run may be in flight at a time. Builds (build-for-testing) happen outside the lock;
# `device_lock` is taken just before the first install (test-without-building, xctrace) and released
# by an EXIT trap.
#
#   KIME_BENCH_LOCK          lock directory (default /tmp/kime-bench-device.lock)
#   KIME_BENCH_LOCK_TIMEOUT  seconds to wait before giving up (default 7200)

KIME_BENCH_LOCK=${KIME_BENCH_LOCK:-/tmp/kime-bench-device.lock}
_kime_lock_held=0

device_lock() {
  local timeout=${KIME_BENCH_LOCK_TIMEOUT:-7200} waited=0 owner
  (( _kime_lock_held )) && return 0
  while ! mkdir "$KIME_BENCH_LOCK" 2>/dev/null; do
    owner=$(cat "$KIME_BENCH_LOCK/pid" 2>/dev/null || true)
    if [[ -n $owner ]] && ! kill -0 "$owner" 2>/dev/null; then
      echo "device lock: removing stale lock of dead PID $owner ($(cat "$KIME_BENCH_LOCK/owner" 2>/dev/null))" >&2
      rm -rf "$KIME_BENCH_LOCK"
      continue
    fi
    if [[ -z $owner ]] && (( waited >= 30 )); then
      # mkdir succeeded but the owner never wrote its PID (killed in between).
      echo "device lock: removing lock without owner PID" >&2
      rm -rf "$KIME_BENCH_LOCK"
      continue
    fi
    if (( waited % 60 == 0 )); then
      echo "device lock: waiting for PID ${owner:-?} ($(cat "$KIME_BENCH_LOCK/owner" 2>/dev/null)), ${waited}s so far" >&2
    fi
    if (( waited >= timeout )); then
      echo "device lock: gave up after ${timeout}s" >&2
      exit 3
    fi
    sleep 5
    waited=$((waited + 5))
  done
  echo $$ > "$KIME_BENCH_LOCK/pid"
  echo "$PWD: $0 $*" > "$KIME_BENCH_LOCK/owner"
  _kime_lock_held=1
  trap device_unlock EXIT
  trap 'exit 130' INT TERM
  echo "device lock: acquired ($KIME_BENCH_LOCK)" >&2
}

device_unlock() {
  if (( _kime_lock_held )) && [[ $(cat "$KIME_BENCH_LOCK/pid" 2>/dev/null) == "$$" ]]; then
    rm -rf "$KIME_BENCH_LOCK"
  fi
  _kime_lock_held=0
}
