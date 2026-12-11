#!/bin/bash
# Fails when Sources/ contains an unsafe concurrency escape that is not on the allow-list.
#
# Checked everywhere in Sources/:
#   @unchecked Sendable, nonisolated(unsafe), unsafeBitCast, @exclusivity(unchecked),
#   @preconcurrency import Kime*
# Sources/KimeClientConformance may contain none of those, and no @preconcurrency at all.
#
# Allow-list entry (one per line, '#' starts a comment):
#   <path relative to repo root> | <symbol that appears on the offending line> | <locking invariant>
#
# Approved entries: Docs/Porting/unsafe-allowlist.txt        (edited only by the integrator)
# Proposed entries: Docs/Porting/unsafe/<Module>.proposed.txt (written by the module's agent;
#                   ignored when KIME_STRICT=1)
set -euo pipefail
cd "$(dirname "$0")/.."

trim() { local s=$1; s="${s#"${s%%[![:space:]]*}"}"; s="${s%"${s##*[![:space:]]}"}"; printf '%s' "$s"; }

entries=$(mktemp)
trap 'rm -f "$entries"' EXIT
cat Docs/Porting/unsafe-allowlist.txt > "$entries"
if [[ ${KIME_STRICT:-0} != 1 ]]; then
  for f in Docs/Porting/unsafe/*.proposed.txt; do [[ -e $f ]] && cat "$f" >> "$entries"; done
fi

fail=0

while IFS= read -r hit; do
  [[ -z $hit ]] && continue
  echo "forbidden in KimeClientConformance: $hit"; fail=1
done < <(grep -rnE '@unchecked|nonisolated\(unsafe\)|unsafeBitCast|@exclusivity|@preconcurrency' \
           Sources/KimeClientConformance --include='*.swift' || true)

while IFS= read -r hit; do
  [[ -z $hit ]] && continue
  file=${hit%%:*}; rest=${hit#*:}; text=${rest#*:}
  [[ $file == Sources/KimeClientConformance/* ]] && continue
  ok=0
  while IFS='|' read -r efile esym einv; do
    efile=$(trim "$efile"); esym=$(trim "$esym"); einv=$(trim "$einv")
    [[ -z $efile || $efile == \#* ]] && continue
    if [[ -z $esym || -z $einv ]]; then echo "malformed allow-list entry: $efile"; fail=1; continue; fi
    if [[ $efile == "$file" && $text == *"$esym"* ]]; then ok=1; break; fi
  done < "$entries"
  if [[ $ok == 0 ]]; then echo "not on the unsafe allow-list: $hit"; fail=1; fi
done < <(grep -rnE '@unchecked Sendable|nonisolated\(unsafe\)|unsafeBitCast|@exclusivity\(unchecked\)|@preconcurrency import Kime' \
           Sources --include='*.swift' || true)

if [[ $fail != 0 ]]; then echo "check-unsafe: FAILED"; exit 1; fi
echo "check-unsafe: OK"
