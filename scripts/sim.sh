#!/bin/bash
# Dedicated simulators so concurrent xcodebuild test runs never share a device.
# Always iPhone 17 / iOS 26.5: the upstream snapshot reference images were recorded there.
#
#   scripts/sim.sh create <name>   prints the UDID of a new device "kime-<name>" (reuses an existing one)
#   scripts/sim.sh delete <name>   shuts down and deletes "kime-<name>"
set -euo pipefail
cmd=${1:?usage: scripts/sim.sh create|delete <name>}
name="kime-${2:?usage: scripts/sim.sh create|delete <name>}"
runtime=com.apple.CoreSimulator.SimRuntime.iOS-26-5

existing() { xcrun simctl list devices -j | /usr/bin/python3 -I -c '
import json, sys
name = sys.argv[1]
for devices in json.load(sys.stdin)["devices"].values():
    for d in devices:
        if d["name"] == name and d.get("isAvailable", True):
            print(d["udid"]); sys.exit(0)
' "$name"; }

case $cmd in
  create)
    udid=$(existing)
    [[ -z $udid ]] && udid=$(xcrun simctl create "$name" "iPhone 17" "$runtime")
    echo "$udid" ;;
  delete)
    udid=$(existing)
    if [[ -n $udid ]]; then
      xcrun simctl shutdown "$udid" 2>/dev/null || true
      xcrun simctl delete "$udid"
    fi ;;
  *) echo "usage: scripts/sim.sh create|delete <name>" >&2; exit 2 ;;
esac
