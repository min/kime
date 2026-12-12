#!/bin/bash
# Use the same upstream binaries on developer Macs and GitHub runners.
set -euo pipefail
destination=${1:?usage: scripts/install-lint-tools.sh <bin-directory>}
mkdir -p "$destination"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

install_tool() {
  local tool=$1 url=$2 digest=$3
  curl --fail --silent --show-error --location --retry 3 "$url" -o "$work/tool.zip"
  echo "$digest  $work/tool.zip" | shasum -a 256 --check
  unzip -oq "$work/tool.zip" "$tool" -d "$work"
  install -m 755 "$work/$tool" "$destination/$tool"
  "$destination/$tool" --version
}

install_tool swiftformat \
  https://github.com/nicklockwood/SwiftFormat/releases/download/0.61.1/swiftformat.zip \
  b990400779aceb7d7020796eb9ba814d4480543f671d38fc0ff48cb72f04c584
install_tool swiftlint \
  https://github.com/realm/SwiftLint/releases/download/0.63.2/portable_swiftlint.zip \
  c59a405c85f95b92ced677a500804e081596a4cae4a6a485af76065557d6ed29
