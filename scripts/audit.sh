#!/bin/bash
# Coverage audit of the Kime port against upstream Texture. Read-only and rerunnable.
#
#   scripts/audit.sh            full report
#   scripts/audit.sh --brief    counts only (no per-item lists)
#   scripts/audit.sh --files    per-file attribution only: <upstream path> <module> <status>
#   scripts/audit.sh --tests    per-test attribution only: <File.method> <module> <status>
#
# Sections:
#   1. every upstream Source/ file (.h .m .mm, plus the modulemap and Info.plist) is named in a
#      ledger; then each file is attributed to the module whose "Upstream file" table gives it the
#      best status (ported > adapted > partial > skeleton > dropped > moved)
#   2. every upstream test method (argument-less `- (void)test…` in Tests/*.m, *.mm) is named in a
#      ledger as File.method or Class.method; disabled variants (DISABLED_/DISABLE_/disabled_/
#      disable_/_test…) are a separate category; then each test is attributed to a module the same way
#   3. ledger statuses cross-checked against `// upstream:` references in Tests/
#   4. raw ledger row status counts per module
#   5. @Test functions, `// upstream:` and `// new:` markers, and .disabled tests per test target
#   6. `unimplemented()` appears only in Sources/KimeCore/Unimplemented.swift
#   7. unsafe concurrency escapes in Sources/ (listed, then scripts/check-unsafe.sh with
#      KIME_STRICT=1, i.e. against the approved allow-list only)
#   8. Swift 6 language mode on every target (Package.swift)
#   9. TODO / FIXME / XXX comments in Sources/
#
# Environment: KIME_UPSTREAM  upstream checkout (default <repo>/.upstream/Texture)
#
# Exit status: 1 when an upstream file or enabled upstream test is named in no ledger, when
# `unimplemented()` is called, when the unsafe check fails, or when a target is not in Swift 6 mode.
# Everything else (stem-only matches, disabled tests, cross-check findings, TODOs) is informational.
set -uo pipefail
cd "$(dirname "$0")/.."

UPSTREAM=${KIME_UPSTREAM:-"$PWD/.upstream/Texture"}
BRIEF=0; [[ ${1:-} == --brief ]] && BRIEF=1
MODE=${1:-}
MODULES=(KimeCore KimeLayout KimeData KimeText KimeDisplay KimeNodes KimeLists KimeControllers)
LEDGERS=(); for m in "${MODULES[@]}"; do LEDGERS+=("Docs/Porting/$m.md"); done
fail=0

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

section() { printf '\n== %s ==\n' "$*"; }
list() { [[ $BRIEF == 1 ]] && return; [[ -n ${2:-} ]] && echo "$2"; sed 's/^/  /' "$1"; }  # file [header]
count() { wc -l < "$1" | tr -d ' '; }

# Ledger text with file-name shorthands expanded (per ledger, same line structure):
#   ASFoo.{h,mm}   ASFoo.h/.mm   ASFoo.h / .mm      ->  ASFoo.h ASFoo.mm
#   ASFoo.h / .mm, +Private.h                       ->  ... ASFoo+Private.h
normalise() {
  perl -pe '
    s{([A-Za-z0-9_+]+)\.\{([a-z,]+)\}}{join(" ", map { "$1.$_" } split(/,/, $2))}ge;
    s{([A-Za-z0-9_+]+)\.(h|m|mm)((?:\s*/\s*\.(?:h|m|mm))+)}{
      my ($s, $first, $rest) = ($1, $2, $3);
      join(" ", "$s.$first", map { "$s.$_" } ($rest =~ /\.(h|m|mm)/g))
    }ge;
    # A bare "+Suffix.h" takes the stem of the closest file name before it on the line.
    { my $out = ""; my $stem = "";
      while (/\G(.*?)(?:(?<=[\s,])\+([A-Za-z0-9_]+)\.(h|m|mm)\b)/gc) {
        my ($pre, $suf, $ext) = ($1, $2, $3);
        while ($pre =~ /([A-Za-z0-9_]+)(?:\+[A-Za-z0-9_]+)?\.(?:h|m|mm)\b/g) { $stem = $1 }
        $out .= $pre . ($stem ne "" ? "$stem+$suf.$ext" : "+$suf.$ext");
      }
      $out .= substr($_, pos($_) // 0); $_ = $out; }
  ' "$1"
}
for m in "${MODULES[@]}"; do normalise "Docs/Porting/$m.md" > "$work/$m.norm"; done
cat "$work"/*.norm > "$work/ledgers.txt"

# ---------------------------------------------------------------------------------------------
# Upstream inventory.
( cd "$UPSTREAM" && find Sourc[e] -type f \( -name '*.h' -o -name '*.m' -o -name '*.mm' \
    -o -name '*.modulemap' -o -name '*.plist' \) | sort ) > "$work/sources.txt"
# "<file stem> <class> <method>": argument-less methods only (helpers take arguments); the class is
# the closest @implementation above the method (it differs from the file name in a few files).
( cd "$UPSTREAM/Tests" && for f in *.m *.mm; do
    perl -ne '
      BEGIN { $stem = shift @ARGV } $class = $1 if /^\s*\@implementation\s+(\w+)/;
      print "$stem $class $1\n" if /^\s*-\s*\(void\)\s*(\w*test\w*)\s*(\{.*)?$/i;
    ' "${f%.*}" "$f"
  done ) | sort -u > "$work/tests-all.txt"

# ---------------------------------------------------------------------------------------------
# One perl pass does the matching and attribution for sections 1–3.
perl - "$work" "${MODULES[@]}" <<'PERL'
use strict; use warnings;
my ($work, @modules) = @ARGV;
sub slurp { local $/; open my $f, '<', $_[0] or die "$_[0]: $!"; my $s = <$f>; close $f; $s }
sub lines { open my $f, '<', $_[0] or die; chomp(my @l = <$f>); close $f; @l }
sub out { open my $f, '>', "$work/$_[0]" or die; print $f map { "$_\n" } @{$_[1]}; close $f }
my $all = slurp("$work/ledgers.txt");
my %ledger = map { $_ => slurp("$work/$_.norm") } @modules;

sub named { my ($text, $tok) = @_; my $t = quotemeta $tok;
  return $text =~ /(?<![A-Za-z0-9_+])$t(?![A-Za-z0-9_])/ }
sub named_stem { my ($text, $stem) = @_; my $t = quotemeta $stem;
  return $text =~ /(?<![A-Za-z0-9_+])$t(?![A-Za-z0-9_+.])/ }

# Table rows: module => [ [first cell, status], ... ] for "Upstream file" / "Upstream test" tables.
sub rows { my ($text, $kind) = @_; my (@r, $in);
  for (split /\n/, $text) {
    if (/^\|\s*Upstream (file|test)\s*\|.*\|\s*Status\s*\|/) { $in = ($1 eq $kind); next }
    if (!/^\|/) { $in = 0; next } next if !$in || /^\|\s*-/;
    my @c = split /\|/; my $s = lc($c[3] // ''); $s =~ s/[`*]//g; ($s) = $s =~ /([a-z-]+)/;
    push @r, [$c[1] // '', $s // '(blank)'];
  } return @r }
my %srows = map { $_ => [rows($ledger{$_}, 'file')] } @modules;
my %trows = map { $_ => [rows($ledger{$_}, 'test')] } @modules;
my %rank = (ported => 6, adapted => 5, partial => 4, skeleton => 3, dropped => 2, moved => 1);
sub better { my ($a, $b) = @_; return ($rank{$a} // 0) > ($rank{$b} // 0) }

# --- sources
my (@missing, @stemonly, @untabled, %scount, @sfiles);
for my $path (lines("$work/sources.txt")) {
  (my $base = $path) =~ s{.*/}{}; (my $stem = $base) =~ s/\.[^.]+$//;
  if (!named($all, $base)) { if (named_stem($all, $stem)) { push @stemonly, $path } else { push @missing, $path } }
  my ($owner, $best) = ('', '');
  for my $m (@modules) { for my $r (@{$srows{$m}}) {
    next unless named($r->[0], $base) || named_stem($r->[0], $stem);
    if ($best eq '' || better($r->[1], $best)) { ($owner, $best) = ($m, $r->[1]) }
  } }
  if ($owner eq '') { push @untabled, $path } else { $scount{$owner}{$best}++ }
  push @sfiles, sprintf("%-70s %-16s %s", $path, $owner || '-', $best || 'unrecorded');
}
out('sources-files.txt', \@sfiles);
out('sources-missing.txt', \@missing); out('sources-stemonly.txt', \@stemonly);
out('sources-untabled.txt', \@untabled);
open my $sc, '>', "$work/sources-attrib.txt" or die;
for my $m (@modules) { my $h = $scount{$m} // {}; my $t = 0; $t += $_ for values %$h;
  printf $sc "%-16s %3d   %s\n", $m, $t, join(', ', map { "$_ $h->{$_}" } sort { $rank{$b} <=> $rank{$a} } keys %$h) }
close $sc;

# --- tests
my $code = ''; { open my $p, '-|', 'grep', '-rhoE', '//\s*upstream:.*', 'Tests', '--include=*.swift' or die;
  local $/; $code = <$p> // ''; close $p }
my $codeall = ''; { open my $p, '-|', 'grep', '-rhoE', '[A-Za-z0-9_+]*\.?(DISABLED_|DISABLE_|disabled_|disable_|_)?test[A-Za-z0-9_]*',
  'Tests', '--include=*.swift' or die; local $/; $codeall = <$p> // ''; close $p }
my (%miss, %bare, %tcount, @noref, @dropref, @nostatus, @tfiles);
for (lines("$work/tests-all.txt")) {
  my ($stem, $class, $method) = split / /; my $dis = $method !~ /^test/i ? 'disabled' : 'enabled';
  my @keys = ("$stem.$method", "$class.$method");
  if (!grep { named($all, $_) } @keys) { my $h = named($all, $method) ? \%bare : \%miss; push @{ $h->{$dis} }, "$stem.$method" }
  my ($owner, $best) = ('', '');
  for my $m (@modules) { for my $r (@{$trows{$m}}) {
    my $hit = grep { named($r->[0], $_) } @keys;
    $hit ||= $r->[0] !~ /\w\.\w*test/i && named($r->[0], $method);   # rows naming bare methods
    next unless $hit;
    if ($best eq '' || better($r->[1], $best)) { ($owner, $best) = ($m, $r->[1]) }
  } }
  my $ref = (grep { named($code, $_) } @keys) || named($codeall, $method);
  if ($owner eq '') { push @nostatus, "$stem.$method" } else { $tcount{$owner}{$best}{$dis}++ }
  push @tfiles, sprintf("%-110s %-16s %s", "$stem.$method", $owner || '-', $best || 'unrecorded');
  push @noref, "$stem.$method ($best, $owner)" if $best =~ /^(ported|adapted)$/ && !$ref;
  push @dropref, "$stem.$method" if $best eq 'dropped' && $ref;
}
for my $d (qw(enabled disabled)) { out("tests-missing-$d.txt", $miss{$d} // []); out("tests-bare-$d.txt", $bare{$d} // []) }
out('tests-files.txt', \@tfiles); out('tests-noref.txt', \@noref); out('tests-dropref.txt', \@dropref); out('tests-nostatus.txt', \@nostatus);
open my $tc, '>', "$work/tests-attrib.txt" or die;
for my $m (@modules) { my $h = $tcount{$m} // {}; my @p;
  for my $s (sort { ($rank{$b}//0) <=> ($rank{$a}//0) } keys %$h) {
    my $e = $h->{$s}{enabled} // 0; my $d = $h->{$s}{disabled} // 0;
    push @p, "$s " . ($e + $d) . ($d ? " ($d disabled upstream)" : '') }
  printf $tc "%-16s %s\n", $m, join(', ', @p) }
close $tc;
PERL

if [[ $MODE == --files ]]; then cat "$work/sources-files.txt"; exit 0; fi
if [[ $MODE == --tests ]]; then cat "$work/tests-files.txt"; exit 0; fi

# ---------------------------------------------------------------------------------------------
section "1. Upstream source files"
printf 'upstream files: %d   named in a ledger: %d   by stem only: %d   not named: %d\n' \
  "$(count "$work/sources.txt")" \
  "$(( $(count "$work/sources.txt") - $(count "$work/sources-missing.txt") - $(count "$work/sources-stemonly.txt") ))" \
  "$(count "$work/sources-stemonly.txt")" "$(count "$work/sources-missing.txt")"
if [[ -s $work/sources-stemonly.txt ]]; then list "$work/sources-stemonly.txt" " named by stem only (no extension, or another extension):"; fi
if [[ -s $work/sources-missing.txt ]]; then list "$work/sources-missing.txt" " not named in any ledger:"; fail=1; fi
echo "attribution (best status over every 'Upstream file' row naming the file):"
sed 's/^/  /' "$work/sources-attrib.txt"
printf '  in no "Upstream file" table row: %d\n' "$(count "$work/sources-untabled.txt")"
list "$work/sources-untabled.txt"

# ---------------------------------------------------------------------------------------------
section "2. Upstream test methods"
for d in enabled disabled; do
  if [[ $d == enabled ]]; then n=$(awk '$3 ~ /^[tT]est/' "$work/tests-all.txt" | wc -l | tr -d ' ')
  else n=$(awk '$3 !~ /^[tT]est/' "$work/tests-all.txt" | wc -l | tr -d ' '); fi
  printf '%s: %d   named as File.method or Class.method: %d   by bare method name only: %d   not named: %d\n' \
    "$d" "$n" "$(( n - $(count "$work/tests-bare-$d.txt") - $(count "$work/tests-missing-$d.txt") ))" \
    "$(count "$work/tests-bare-$d.txt")" "$(count "$work/tests-missing-$d.txt")"
  if [[ -s $work/tests-bare-$d.txt ]]; then list "$work/tests-bare-$d.txt" " by bare method name only:"; fi
  if [[ -s $work/tests-missing-$d.txt ]]; then list "$work/tests-missing-$d.txt" " not named:"; fi
done
[[ -s $work/tests-missing-enabled.txt ]] && fail=1
echo "attribution (best status over every 'Upstream test' row naming the test):"
sed 's/^/  /' "$work/tests-attrib.txt"
printf '  in no "Upstream test" table row: %d\n' "$(count "$work/tests-nostatus.txt")"
list "$work/tests-nostatus.txt"

# ---------------------------------------------------------------------------------------------
section "3. Ledger test status against Tests/"
printf 'ported/adapted in a ledger but not referenced in Tests/: %d\n' "$(count "$work/tests-noref.txt")"
list "$work/tests-noref.txt"
printf 'dropped in every ledger row but named in Tests/ (usually a "Dropped:" comment): %d\n' "$(count "$work/tests-dropref.txt")"
list "$work/tests-dropref.txt"

# ---------------------------------------------------------------------------------------------
section "4. Raw ledger row status counts ('Upstream file' / 'Upstream test' tables)"
statuses() { # $1 ledger, $2 file|test
  perl -ne '
    BEGIN { $kind = shift @ARGV }
    if (/^\|\s*Upstream (file|test)\s*\|.*\|\s*Status\s*\|/) { $in = ($1 eq $kind); next }
    if (!/^\|/) { $in = 0; next } next if !$in || /^\|\s*-/;
    my @c = split /\|/; my $s = lc $c[3]; $s =~ s/[`*]//g; ($s) = $s =~ /([a-z-]+)/;
    print(($s || "(blank)"), "\n");
  ' "$2" "$1" | sort | uniq -c | awk '{ printf "%s %s, ", $2, $1 }' | sed 's/, $//'
}
for m in "${MODULES[@]}"; do
  printf '%-16s sources: %s\n' "$m" "$(statuses "Docs/Porting/$m.md" file)"
  printf '%-16s tests:   %s\n' "" "$(statuses "Docs/Porting/$m.md" test)"
done

# ---------------------------------------------------------------------------------------------
section "5. Swift tests per target"
t_all=0; d_all=0
printf '%-22s %6s %10s %6s %10s %8s\n' target '@Test' 'upstream:' 'new:' '.disabled' 'suites'
for d in Tests/Kime*Tests; do
  n=$(grep -rhE '^\s*@Test\b' "$d" --include='*.swift' | wc -l | tr -d ' ')
  u=$(grep -rhE '^\s*//\s*upstream:' "$d" --include='*.swift' | wc -l | tr -d ' ')
  w=$(grep -rhE '^\s*//\s*new:' "$d" --include='*.swift' | wc -l | tr -d ' ')
  dn=$(grep -rhoE '@Test\([^)]*\.disabled' "$d" --include='*.swift' | wc -l | tr -d ' ')
  sn=$(grep -rhoE '@Suite\([^)]*\.disabled' "$d" --include='*.swift' | wc -l | tr -d ' ')
  printf '%-22s %6d %10d %6d %10d %8d\n' "$(basename "$d")" "$n" "$u" "$w" "$dn" "$sn"
  t_all=$((t_all + n)); d_all=$((d_all + dn))
done
printf '%-22s %6d %10s %6s %10d\n' total "$t_all" '' '' "$d_all"
if [[ $BRIEF == 0 ]]; then
  echo " disabled tests and suites:"
  grep -rnE '@(Test|Suite)\([^)]*\.disabled' Tests --include='*.swift' | sed 's/^/  /'
fi

# ---------------------------------------------------------------------------------------------
section "6. unimplemented() in Sources"
grep -rn 'unimplemented()' Sources --include='*.swift' > "$work/unimpl.txt" || true
grep -v '^Sources/KimeCore/Unimplemented.swift:' "$work/unimpl.txt" > "$work/unimpl-calls.txt" || true
if [[ -s $work/unimpl-calls.txt ]]; then
  echo "FAIL: $(count "$work/unimpl-calls.txt") occurrence(s) outside the definition"; list "$work/unimpl-calls.txt"; fail=1
else
  echo "OK: only Sources/KimeCore/Unimplemented.swift ($(count "$work/unimpl.txt") line(s), the definition's doc comment)"
fi

# ---------------------------------------------------------------------------------------------
section "7. Unsafe concurrency escapes in Sources"
grep -rnE '@unchecked Sendable|nonisolated\(unsafe\)|unsafeBitCast|@preconcurrency import' \
  Sources --include='*.swift' | sed 's/^/  /' || echo "  (none)"
echo "allow-list check (scripts/check-unsafe.sh, KIME_STRICT=1: approved list only; @preconcurrency"
echo "imports of Apple frameworks are allowed outside KimeClientConformance):"
if ! KIME_STRICT=1 scripts/check-unsafe.sh | sed 's/^/  /'; then fail=1; fi  # pipefail: the check's status
echo "allow-list entries without a matching line in Sources:"
stale=0
while IFS='|' read -r efile esym _; do
  efile=$(echo "$efile" | xargs); esym=$(echo "$esym" | xargs)
  [[ -z $efile || $efile == \#* ]] && continue
  if ! grep -qF -- "$esym" "$efile" 2>/dev/null; then echo "  $efile | $esym"; stale=1; fi
done < Docs/Porting/unsafe-allowlist.txt
[[ $stale == 0 ]] && echo "  (none)"

# ---------------------------------------------------------------------------------------------
section "8. Swift 6 language mode"
if grep -q 'swiftLanguageMode(.v6)' Package.swift; then
  targets=$(grep -cE '\.(target|testTarget)\(' Package.swift)
  with=$(grep -cE '\.(target|testTarget)\(.*swiftSettings: settings|^\s*swiftSettings: settings' Package.swift)
  echo "targets declared: $targets   with swiftSettings: settings (.swiftLanguageMode(.v6)): $with"
  [[ $targets != "$with" ]] && { echo "FAIL: a target does not use the Swift 6 settings"; fail=1; }
  grep -nE 'swiftLanguageMode\(\.v[45]|unsafeFlags|-strict-concurrency=minimal' Package.swift && fail=1
else
  echo "FAIL: no .swiftLanguageMode(.v6) in Package.swift"; fail=1
fi

# ---------------------------------------------------------------------------------------------
section "9. TODO / FIXME / XXX in Sources"
grep -rnE '\b(TODO|FIXME|XXX)\b' Sources --include='*.swift' > "$work/todo.txt" || true
echo "$(count "$work/todo.txt") comment(s)"
list "$work/todo.txt"

section "Result"
if [[ $fail == 0 ]]; then echo "audit: OK"; else echo "audit: GAPS FOUND (see above)"; fi
exit $fail
