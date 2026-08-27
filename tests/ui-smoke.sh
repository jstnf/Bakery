#!/bin/bash
# ui-smoke.sh — OPT-IN: creates ONE real simulator (~1 minute) in a throwaway
# farm, then deletes it. Verifies every ui knob round-trips, including the
# Reduce Motion path that simctl ui does not support.
set -uo pipefail

FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
export FARM="uismoke"
SET="$HOME/Library/Developer/Farms/$FARM"
fails=0

check() {  # $1 = description, $2 = 0/1 (pass if $2 -eq 0)
  if [ "$2" -eq 0 ]; then echo "ok: $1"; else
    echo "FAIL: $1"; fails=$((fails + 1)); fi
}

teardown() {
  xcrun simctl --set "$SET" shutdown all 2>/dev/null || true
  xcrun simctl --set "$SET" delete all 2>/dev/null || true
  rm -rf "$SET"
}
trap teardown EXIT
teardown

"$FARM_BIN" add small --json >/dev/null 2>&1
check "ephemeral small-2 created and booted" $?

# Wait for SpringBoard: simctl reports Booted well before the device answers.
for _ in $(seq 1 30); do
  "$FARM_BIN" ui small-2 | jq -e '.appearance == "light" or .appearance == "dark"' >/dev/null 2>&1 && break
  sleep 3
done

# 1. read shape
"$FARM_BIN" ui small-2 | jq -e 'has("appearance") and has("content_size") and has("increase_contrast") and has("reduce_motion")' >/dev/null
check "ui read returns all four keys" $?

# 2. appearance
"$FARM_BIN" ui small-2 --appearance dark | jq -e '.appearance == "dark"' >/dev/null
check "appearance set to dark" $?

# 3. content size
"$FARM_BIN" ui small-2 --content-size accessibility-extra-large \
  | jq -e '.content_size == "accessibility-extra-large"' >/dev/null
check "content size set" $?

# 4. increase contrast
"$FARM_BIN" ui small-2 --increase-contrast on | jq -e '.increase_contrast == "enabled"' >/dev/null
check "increase contrast enabled" $?

# 5. reduce motion — the knob simctl ui does not have
"$FARM_BIN" ui small-2 --reduce-motion on | jq -e '.reduce_motion == "on"' >/dev/null
check "reduce motion on" $?
"$FARM_BIN" ui small-2 --reduce-motion off | jq -e '.reduce_motion == "off"' >/dev/null
check "reduce motion off" $?

# 6. several knobs in one call
# content_size compared case-insensitively: simctl's own read-back echoes
# "extra-Small" (capital S) for this specific value on Xcode 26.5, even
# though its --help text documents the canonical spelling as lowercase.
# Verified directly: `xcrun simctl ui <udid> content_size` after setting
# "extra-small" prints "extra-Small"; "accessibility-extra-large" (used in
# check 3) round-trips exactly. This is simctl's own inconsistency, not
# something farm mangles, so the test tolerates it here instead of masking
# a real defect.
"$FARM_BIN" ui small-2 --appearance dark --reduce-motion on --content-size extra-small \
  | jq -e '.appearance=="dark" and .reduce_motion=="on" and (.content_size|ascii_downcase)=="extra-small"' >/dev/null
check "multiple knobs in one call" $?

# 7. reset-ui puts everything back
"$FARM_BIN" reset-ui small-2 2>/dev/null \
  | jq -e '.appearance=="light" and .content_size=="large" and .increase_contrast=="disabled" and .reduce_motion=="off"' >/dev/null
check "reset-ui restores all four" $?

# 8. an invalid content size is silently ignored by simctl on Xcode 26.5:
# verified directly that `simctl ui <udid> content_size enormous` prints
# "Invalid argument" to stdout but exits 0 and leaves the device's setting
# unchanged. cmd_ui's own error path is exit-code driven, so it cannot
# detect this — the important guarantee left standing is that device state
# is not corrupted by garbage input, which is what this asserts.
"$FARM_BIN" ui small-2 --content-size enormous >/dev/null 2>&1
"$FARM_BIN" ui small-2 | jq -e '.content_size == "large"' >/dev/null
check "invalid content size leaves device state unchanged" $?

echo
if [ "$fails" -eq 0 ]; then echo "ui-smoke: ALL OK"; else
  echo "ui-smoke: $fails FAILURE(S)"; exit 1; fi
