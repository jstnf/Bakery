#!/bin/bash
# lib-smoke.sh — fast checks that bin/farm's modules source correctly and that
# the script resolves its own lib/ through symlinks. Creates NO simulators.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
FARM_BIN="$REPO/bin/farm"
SCRATCH_FARM="libsmoke$$"
fails=0
out="" rc=0

run() { out=$("$@" 2>&1); rc=$?; }

check() {  # $1 = description, $2 = 0/1 (pass if $2 -eq 0)
  if [ "$2" -eq 0 ]; then echo "ok: $1"; else
    echo "FAIL: $1"; fails=$((fails + 1)); fi
}

check_contains() {  # $1 = description, $2 = required substring
  if printf '%s' "$out" | grep -q "$2"; then echo "ok: $1"; else
    echo "FAIL: $1 — output was: $out"; fails=$((fails + 1)); fi
}

# 1. lib/common.sh is sourceable on its own and exports the naming helpers.
( . "$REPO/lib/common.sh" >/dev/null 2>&1 && [ "$(role_of iphone-2)" = "iphone" ] )
check "lib/common.sh sources standalone and role_of works" $?

( . "$REPO/lib/common.sh" >/dev/null 2>&1 && is_standing iphone )
check "lib/common.sh exposes is_standing" $?

# 2. Every module the dispatcher sources exists and is syntactically valid.
#    Derived from bin/farm's own `for _m in ...` sourcing loop so this list
#    cannot silently drift out of sync with the dispatcher again.
modules=$(sed -n "s/^for _m in \(.*\); do$/\1/p" "$FARM_BIN")
[ -n "$modules" ]
check "bin/farm's sourcing loop is parseable" $?
for m in $modules; do
  bash -n "$REPO/lib/$m.sh"
  check "lib/$m.sh parses" $?
done

# 3. bin/farm still works when invoked through a symlink from an unrelated cwd.
#    This is the property the sourcing loop must preserve: ~/.claude/skills/
#    is a symlink into this repo, and tests invoke bin/farm by relative path.
link=$(mktemp -d -t libsmoke)/farmlink
ln -s "$FARM_BIN" "$link"
run env FARM="$SCRATCH_FARM" "$link" status
check_contains "farm works through a symlink" "farm '$SCRATCH_FARM'"
check "symlinked farm status exits 0" "$rc"
rm -rf "$(dirname "$link")"

# 4. bin/farm is a dispatcher, not an implementation.
[ "$(grep -c '' "$FARM_BIN")" -lt 200 ]
check "bin/farm is under 200 lines after the split" $?

# 5. Foldable role tables and describe-ui parsing (fixtures trimmed from real
#    baguette 0.6.0 trees on an iPhone Duo, iOS 27.2, 2026-12-16).
lib() { ( . "$REPO/lib/common.sh" >/dev/null 2>&1; "$@" ); }
fx() {  # $1 litPanel (or null), $2 orientation, $3 screen WxH, $4 root frame WxH@x,y
  local sw=${3%x*} sh=${3#*x} f=${4%@*} o=${4#*@}
  printf '{"frame":{"width":%s,"height":%s,"x":%s,"y":%s},"screen":{"width":%s,"height":%s,"orientation":"%s","target":{"litPanel":%s}},"children":[]}' \
    "${f%x*}" "${f#*x}" "${o%,*}" "${o#*,}" "$sw" "$sh" "$2" "$1"
}
closed=$(fx '"primary"' portrait 466x678 466x678@0,0)
open=$(fx '"secondary"' landscape-left 669x951 951x669@0,282)
tall=$(fx '"secondary"' portrait 669x951 669x951@0,0)
phone=$(fx null portrait 402x874 402x874@0,0)
old='{"frame":{"width":402,"height":874,"x":0,"y":0},"children":[]}'

[ "$(lib runtime_for duo)" = "com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4" ]
check "runtime_for duo is the 27.2 Duo runtime" $?
[ "$(lib runtime_for iphone)" = "com.apple.CoreSimulator.SimRuntime.iOS-26-5" ]
check "runtime_for iphone stays iOS 26.5" $?
[ "$(lib devicetype_for duo)" = "com.apple.CoreSimulator.SimDeviceType.iPhone-Duo" ]
check "devicetype_for duo" $?
! lib reference_points_for duo >/dev/null
check "reference_points_for duo refuses without a posture" $?
[ "$(lib reference_points_for duo closed) $(lib reference_points_for duo open) $(lib reference_points_for duo tall)" = "466x678 669x951 669x951" ]
check "reference_points_for duo per posture" $?
[ "$(lib reference_pixels_for duo closed) $(lib reference_pixels_for duo tall)" = "1398x2034 2007x2853" ]
check "reference_pixels_for duo per posture" $?
[ "$(lib chrome_mask_pt_for duo closed)|$(lib chrome_mask_pt_for duo open)|$(lib chrome_mask_pt_for small)" = "0 0 84|84 60 0|92 0 0" ]
check "chrome_mask_pt_for: duo columns/bands, small keeps its top band" $?
lib is_standing duo && ! lib is_standing duo-2 && lib is_optional_standing duo && ! lib is_optional_standing iphone
check "duo is opt-in standing; duo-2 is ephemeral" $?
[ "$(printf '%s' "$closed" | lib posture_of) $(printf '%s' "$open" | lib posture_of) $(printf '%s' "$tall" | lib posture_of) $(printf '%s' "$phone" | lib posture_of) $(printf '%s' "$old" | lib posture_of)" = "closed open tall none none" ]
check "posture_of reads closed/open/tall, none without a lit panel" $?
[ "$(printf '%s' "$open" | lib dims)" = "669x951" ]
check "dims takes .screen (panel space), not the sideways root frame" $?
[ "$(printf '%s' "$old" | lib dims)" = "402x874" ]
check "dims falls back to the root frame without .screen (baguette < 0.5)" $?

rm -rf "$HOME/Library/Developer/Farms/$SCRATCH_FARM"

echo
if [ "$fails" -eq 0 ]; then echo "lib-smoke: ALL OK"; else
  echo "lib-smoke: $fails FAILURE(S)"; exit 1; fi
