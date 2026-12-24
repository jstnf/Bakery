#!/bin/bash
# farm-args-smoke.sh — fast checks of farm CLI argument handling and refusal
# paths. Creates NO simulators; safe to run anywhere, any time.
set -uo pipefail

FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
SCRATCH_FARM="argsmoke$$"
fails=0
out="" rc=0

run() { out=$("$@" 2>&1); rc=$?; }

check_contains() {  # $1 = description, $2 = required substring
  if printf '%s' "$out" | grep -q "$2"; then
    echo "ok: $1"
  else
    echo "FAIL: $1 — output was: $out"
    fails=$((fails + 1))
  fi
}

check_rc() {  # $1 = description, $2 = expected exit code
  if [ "$rc" -eq "$2" ]; then
    echo "ok: $1"
  else
    echo "FAIL: $1 — exit $rc, expected $2 (output: $out)"
    fails=$((fails + 1))
  fi
}

# --- Task 1 checks: identity, catalog, parsing ---

run env FARM='Bad_Name' "$FARM_BIN" status
check_contains "invalid farm name refused" "invalid farm name"
[ "$rc" -ne 0 ] || { echo "FAIL: invalid farm name accepted"; fails=$((fails + 1)); }

# Pins the locale-collation bug: under a locale where bash's bracket-range
# matching is case-insensitive (e.g. LANG=en_US.UTF-8), [a-z0-9-] alone also
# matches uppercase, so an all-uppercase name with no OTHER invalid character
# is the case that actually exercises the bug — Bad_Name above is rejected by
# its underscore regardless of locale.
run env FARM='BADNAME' "$FARM_BIN" status
check_contains "all-uppercase farm name refused" "invalid farm name"
[ "$rc" -ne 0 ] || { echo "FAIL: all-uppercase farm name accepted"; fails=$((fails + 1)); }
rm -rf "$HOME/Library/Developer/Farms/BADNAME"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" udid bogusrole
check_contains "unknown role lists catalog" "catalog: iphone ipad small"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" udid iphone-2
check_contains "missing instance says not created" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" udid "$SCRATCH_FARM-iphone-2"
check_contains "full device name is accepted and stripped" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" farms
check_rc "farms exits 0" 0

run env FARM="$SCRATCH_FARM" "$FARM_BIN" status
check_contains "status names the farm" "farm '$SCRATCH_FARM'"
check_contains "status shows standing tier" "standing"
check_rc "status exits 0 with missing standing and zero ephemerals" 0

# --- Task 2 checks: ephemeral lifecycle refusal paths ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" add bogusrole
check_contains "add unknown role lists catalog" "catalog: iphone ipad small"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" rm iphone
check_contains "rm standing refused" "refusing to rm standing"
[ "$rc" -ne 0 ] || { echo "FAIL: rm standing exited 0"; fails=$((fails + 1)); }

run env FARM="$SCRATCH_FARM" "$FARM_BIN" rm iphone-7
check_contains "rm unknown instance refused" "no device 'iphone-7' in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" clean
check_rc "clean on empty farm exits 0" 0
check_contains "clean reports zero removed" "0 ephemeral device(s) removed"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" install /nonexistent.app
check_contains "install validates app path first" "no .app bundle"

mkdir -p "$HOME/Library/Developer/Farms/$SCRATCH_FARM"
run env FARM="$SCRATCH_FARM" "$FARM_BIN" down --clean
check_rc "down --clean on empty farm exits 0" 0
check_contains "down --clean reports ephemeral cleanup" "0 ephemeral device(s) removed"
check_contains "down --clean reports shutdown" "shut down"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" launch com.example.x
check_contains "launch no-args on empty farm" "no devices in farm"
[ "$rc" -ne 0 ] || { echo "FAIL: launch on empty farm exited 0"; fails=$((fails + 1)); }

# --- Task 3 checks: tap target parsing ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap iphone-2 10 10
check_contains "tap missing instance refused" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap "$SCRATCH_FARM-iphone-2" 10 10
check_contains "tap full name stripped and refused" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap bogusrole-2 10 10
check_contains "tap unknown role refused" "catalog: iphone ipad small"

# --- Task 4 checks: status --json exit/shape regression ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" status --json
check_rc "status --json exits 0" 0
check_contains "status --json names the farm" "\"farm\":\"$SCRATCH_FARM\""

# --- boot, slim and locked: argument handling ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" boot
check_contains "boot with no target shows usage" "usage: farm boot"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" boot iphone-7
check_contains "boot of a missing ephemeral refused" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" slim sideways iphone
check_contains "slim with an unknown verb shows usage" "usage: farm slim"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" slim on
check_contains "slim on with no target shows usage" "usage: farm slim"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" slim off iphone
check_contains "slim off on a missing device refused" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" locked erase -- true
check_contains "locked with an unknown operation shows usage" "usage: farm locked"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" locked boot true
check_contains "locked without -- shows usage" "usage: farm locked"

# --- Task 2 checks: tag argument handling ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tag iphone-2
check_contains "tag on missing device refused" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tag bogusrole authed=x
check_contains "tag unknown role lists catalog" "catalog: iphone ipad small"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tag
check_contains "tag with no target shows usage" "usage: farm tag"

# --- Task 3 checks: clone argument handling ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" clone
check_contains "clone with no source shows usage" "usage: farm clone"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" clone iphone
check_contains "clone of a missing source refused" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" clone iphone --to 'Bad_Farm'
check_contains "clone rejects an invalid destination farm" "invalid farm name"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" clone iphone --as
check_contains "clone --as with no value refused" "needs an instance"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" clone iphone --bogus
check_contains "clone rejects unknown options" "unknown clone option"

# --- Task 4 checks: rm --standing guard rails ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" rm iphone
check_contains "bare rm of a standing device still refuses" "refusing to rm standing"
check_contains "refusal names the --standing escape hatch" "\-\-standing"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" rm --standing
check_contains "--standing with no instance refused" "exactly one instance"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" rm --standing iphone ipad
check_contains "--standing with two instances refused" "exactly one instance"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" rm --standing iphone-2
check_contains "--standing on an ephemeral refused" "not a standing device"

# --- Task 6 checks: launch determinism ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" launch --fresh com.example.x
check_contains "launch --fresh parses and reaches target resolution" "no devices in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" launch --fresh
check_contains "launch --fresh with no bundle shows usage" "usage: farm launch"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" install /nonexistent.app
check_contains "install still validates the app path first" "no .app bundle"

# --- Task 7 checks: ui argument handling ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" ui
check_contains "ui with no target shows usage" "usage: farm ui"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" ui iphone-2
check_contains "ui on a missing device refused" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" ui iphone --appearance sideways
check_contains "ui rejects a bad appearance" "appearance must be light or dark"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" ui iphone --reduce-motion maybe
check_contains "ui rejects a bad reduce-motion value" "reduce-motion must be on or off"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" ui iphone --bogus
check_contains "ui rejects unknown options" "unknown ui option"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" ui iphone --content-size enormous
check_contains "ui rejects a bad content-size" "content-size must be increment, decrement, or one of"
[ "$rc" -ne 0 ] || { echo "FAIL: bad content-size accepted"; fails=$((fails + 1)); }

run env FARM="$SCRATCH_FARM" "$FARM_BIN" ui iphone --content-size increment
check_contains "ui accepts content-size increment (validated, device resolution reached)" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" reset-ui
check_contains "reset-ui with no target shows usage" "usage: farm reset-ui"

# --- Task 8 checks: tap verify modes ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap iphone-2 10 10 --verify bogus
check_contains "tap rejects an unknown verify mode" "verify must be a11y, screenshot, or none"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap iphone-2 10 10 --verify
check_contains "tap --verify with no value refused" "needs a mode"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap iphone-2 10 10 --verify none
check_contains "tap --verify none still resolves the device first" "not created in farm"

# BLOCKER regression: an unvalidated --retries reaches `[ "$attempt" -gt
# "$retries" ]` in an AND-OR list, whose non-numeric `[` failure (status 2)
# `set -e` does not treat as an abort — the tap retry loop then never breaks
# and taps a live device forever. Must be refused at parse time, immediately.
run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap iphone-2 10 10 --retries abc
check_contains "tap rejects a non-numeric --retries" "must be a non-negative integer"
[ "$rc" -ne 0 ] || { echo "FAIL: tap non-numeric --retries accepted"; fails=$((fails + 1)); }

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap iphone-2 10 10 --retries ""
check_contains "tap rejects an empty --retries" "must be a non-negative integer"
[ "$rc" -ne 0 ] || { echo "FAIL: tap empty --retries accepted"; fails=$((fails + 1)); }

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap iphone-2 10 10 --retries
check_contains "tap --retries with no value refused" "needs a value"
[ "$rc" -ne 0 ] || { echo "FAIL: tap --retries with no value accepted"; fails=$((fails + 1)); }

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap iphone-2 10 10 --duration abc
check_contains "tap rejects a non-numeric --duration" "must be a non-negative number of seconds"
[ "$rc" -ne 0 ] || { echo "FAIL: tap non-numeric --duration accepted"; fails=$((fails + 1)); }

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap iphone-2 10 10 --duration ""
check_contains "tap rejects an empty --duration" "must be a non-negative number of seconds"
[ "$rc" -ne 0 ] || { echo "FAIL: tap empty --duration accepted"; fails=$((fails + 1)); }

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap iphone-2 10 10 --duration
check_contains "tap --duration with no value refused" "needs a value"
[ "$rc" -ne 0 ] || { echo "FAIL: tap --duration with no value accepted"; fails=$((fails + 1)); }

# --- wait argument handling ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" wait iphone
check_contains "wait requires --a11y-id" "requires --a11y-id"
[ "$rc" -ne 0 ] || { echo "FAIL: wait missing --a11y-id accepted"; fails=$((fails + 1)); }

run env FARM="$SCRATCH_FARM" "$FARM_BIN" wait iphone --a11y-id foo --timeout abc
check_contains "wait rejects non-numeric timeout" "must be a non-negative number"
[ "$rc" -ne 0 ] || { echo "FAIL: wait non-numeric timeout accepted"; fails=$((fails + 1)); }

run env FARM="$SCRATCH_FARM" "$FARM_BIN" wait iphone --a11y-id foo --interval abc
check_contains "wait rejects non-numeric interval" "must be a non-negative number"
[ "$rc" -ne 0 ] || { echo "FAIL: wait non-numeric interval accepted"; fails=$((fails + 1)); }

run env FARM="$SCRATCH_FARM" "$FARM_BIN" wait iphone --a11y-id foo --bogus
check_contains "wait rejects unknown options" "unknown wait option"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" wait bogusrole --a11y-id foo
check_contains "wait unknown role lists catalog" "catalog: iphone ipad small"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" wait iphone --a11y-id foo
check_contains "wait on a missing device refused" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" wait iphone --a11y-id foo --timeout
check_contains "wait --timeout with no value refused" "needs a value"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" wait iphone --a11y-id foo --interval
check_contains "wait --interval with no value refused" "needs a value"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" wait iphone --a11y-id
check_contains "wait --a11y-id with no value refused" "needs a value"

# --- Task 9 checks: record argument handling ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" record
check_contains "record with no target shows usage" "usage: farm record"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" record iphone
check_contains "record without -o refused" "record needs -o"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" record iphone -o /tmp/x --tap 100
check_contains "record --tap needs x,y" "tap needs x,y"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" record iphone -o /tmp/x --frames abc
check_contains "record --frames rejects non-numeric offsets" "frames must be a comma-separated list"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" record iphone -o /tmp/x --frames 0,007,50
check_contains "record --frames rejects leading zeros" "must not have leading zeros"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" record iphone -o /tmp/x --for abc
check_contains "record --for rejects non-numeric seconds" "must be a positive number of seconds"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" record iphone -o /tmp/x --for -1
check_contains "record --for rejects a negative value" "must be a positive number of seconds"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" record iphone -o /tmp/x --for 1.5
check_contains "record --for accepts a decimal (validated, device resolution reached)" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" record iphone -o /tmp/x
check_contains "record on a missing device refused" "not created in farm"

# --- launch-argv checks: -- passthrough, --console, flag composition ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" launch com.example.x -- --snapshot 5
check_contains "launch -- argv on empty farm still reaches target resolution" "no devices in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" launch com.example.x iphone -- --snapshot 5
check_contains "launch -- argv does not swallow a target listed before it" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" launch com.example.x iphone --
check_contains "launch accepts a trailing -- with no argv after it" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" launch --console com.example.x iphone ipad
check_contains "launch --console refuses more than one resolved target" "requires exactly one target device"
check_contains "launch --console refusal names the resolved count" "resolved 2"
[ "$rc" -ne 0 ] || { echo "FAIL: --console with two targets exited 0"; fails=$((fails + 1)); }

run env FARM="$SCRATCH_FARM" "$FARM_BIN" launch --console com.example.x iphone
check_contains "launch --console with exactly one target reaches device resolution" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" launch --fresh --console com.example.x iphone
check_contains "launch --fresh --console composes (fresh then console)" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" launch --console --fresh com.example.x iphone
check_contains "launch --console --fresh composes in reverse order" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" launch --console
check_contains "launch --console with no bundle id shows usage" "usage: farm launch"
[ "$rc" -ne 0 ] || { echo "FAIL: launch --console with no bundle id exited 0"; fails=$((fails + 1)); }

run env FARM="$SCRATCH_FARM" "$FARM_BIN" launch --fresh --console
check_contains "launch --fresh --console with no bundle id shows usage" "usage: farm launch"

# fold / posture / up <opt-in> argument handling (no simulators)
run env FARM="$SCRATCH_FARM" "$FARM_BIN" fold duo
check_contains "fold with no state shows usage" "usage: farm fold"
run env FARM="$SCRATCH_FARM" "$FARM_BIN" fold duo sideways
check_contains "fold rejects an unknown state" "must be closed, open or tall"
run env FARM="$SCRATCH_FARM" "$FARM_BIN" fold iphone open
check_contains "fold refuses a non-foldable role" "not a foldable role"
run env FARM="$SCRATCH_FARM" "$FARM_BIN" fold duo open --timeout soon
check_contains "fold --timeout must be whole seconds" "whole seconds"
run env FARM="$SCRATCH_FARM" "$FARM_BIN" fold duo open
check_contains "fold on a missing duo reaches device resolution" "not created in farm"
run env FARM="$SCRATCH_FARM" "$FARM_BIN" posture small
check_contains "posture refuses a non-foldable role" "not a foldable role"
run env FARM="$SCRATCH_FARM" "$FARM_BIN" posture
check_contains "posture with no target shows usage" "usage: farm posture"
run env FARM="$SCRATCH_FARM" "$FARM_BIN" up iphone
check_contains "up refuses a core role as an opt-in" "not an opt-in standing role"
[ "$rc" -ne 0 ] || { echo "FAIL: up iphone exited 0"; fails=$((fails + 1)); }
run env FARM="$SCRATCH_FARM" "$FARM_BIN" up nosuchrole
check_contains "up refuses an unknown role" "unknown role"
run env FARM="$SCRATCH_FARM" "$FARM_BIN" status --json
check_contains "status lists no duo until one is created" "\"farm\""
[ "$(printf '%s' "$out" | jq -c '[.devices[].instance]' 2>/dev/null)" = '["iphone","ipad","small"]' ] \
  || { echo "FAIL: status listed an uncreated opt-in role — $out"; fails=$((fails + 1)); }

# cleanup: simctl list may have materialized an empty set dir for the scratch farm
rm -rf "$HOME/Library/Developer/Farms/$SCRATCH_FARM"

echo
if [ "$fails" -eq 0 ]; then echo "farm-args-smoke: ALL OK"; else
  echo "farm-args-smoke: $fails FAILURE(S)"; exit 1; fi
