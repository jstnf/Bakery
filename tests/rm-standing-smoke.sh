#!/bin/bash
# rm-standing-smoke.sh — OPT-IN: creates real simulators (~3 minutes, ~4 GB
# transient disk) in two throwaway farms, then deletes both.
# Verifies the free-the-slot-then-clone two-step end to end.
set -uo pipefail

FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
SRC_FARM="rmssrc"
DST_FARM="rmsdst"
SRC_SET="$HOME/Library/Developer/Farms/$SRC_FARM"
DST_SET="$HOME/Library/Developer/Farms/$DST_FARM"
fails=0

check() {  # $1 = description, $2 = 0/1 (pass if $2 -eq 0)
  if [ "$2" -eq 0 ]; then echo "ok: $1"; else
    echo "FAIL: $1"; fails=$((fails + 1)); fi
}

teardown() {
  for s in "$SRC_SET" "$DST_SET"; do
    FARM=$(basename "$s") "$FARM_BIN" down >/dev/null 2>&1 || true
    xcrun simctl --set "$s" delete all 2>/dev/null || true
    rm -rf "$s"
  done
}
trap teardown EXIT
teardown

# A template farm with one authed-ish standing small, and a destination farm
# whose standing small is about to be declared dead.
mkdir -p "$SRC_SET" "$DST_SET"
src_udid=$(xcrun simctl --set "$SRC_SET" create "$SRC_FARM-small" \
  com.apple.CoreSimulator.SimDeviceType.iPhone-16e \
  com.apple.CoreSimulator.SimRuntime.iOS-26-5)
[ -n "$src_udid" ]
check "template standing small created" $?
FARM="$SRC_FARM" "$FARM_BIN" tag small authed=testsvc >/dev/null
check "template tagged" $?

dst_udid=$(xcrun simctl --set "$DST_SET" create "$DST_FARM-small" \
  com.apple.CoreSimulator.SimDeviceType.iPhone-16e \
  com.apple.CoreSimulator.SimRuntime.iOS-26-5)
[ -n "$dst_udid" ]
check "destination standing small created" $?

# 1. A bare rm still refuses, even though the device exists.
FARM="$DST_FARM" "$FARM_BIN" rm small >/dev/null 2>&1
[ $? -ne 0 ]
check "bare rm refuses an existing standing device" $?
[ -n "$(xcrun simctl --set "$DST_SET" list devices -j | jq -r --arg n "$DST_FARM-small" '[.devices[][]|select(.name==$n)]|length|select(.>0)')" ]
check "refused rm left the device alive" $?

# 2. clone into the occupied slot is refused.
FARM="$SRC_FARM" "$FARM_BIN" clone small --as small --to "$DST_FARM" >/dev/null 2>&1
[ $? -ne 0 ]
check "clone into an occupied standing slot refused" $?

# 3. The two-step: free the slot, then clone into it.
FARM="$DST_FARM" "$FARM_BIN" rm --standing small >/dev/null 2>&1
check "rm --standing destroys the standing device" $?
[ -z "$(xcrun simctl --set "$DST_SET" list devices -j | jq -r --arg n "$DST_FARM-small" '.devices[][]|select(.name==$n)|.udid')" ]
check "slot is now free" $?

out=$(FARM="$SRC_FARM" "$FARM_BIN" clone small --as small --to "$DST_FARM" --no-boot 2>/dev/null)
printf '%s' "$out" | jq -e '.instance == "small"' >/dev/null
check "clone refills the standing slot" $?
new_udid=$(printf '%s' "$out" | jq -r '.udid')

FARM="$DST_FARM" "$FARM_BIN" tag small | jq -e '.authed == "testsvc"' >/dev/null
check "restored standing device carries the template's tags" $?

[ "$new_udid" != "$dst_udid" ]
check "restored device is a genuinely new UDID" $?

echo
if [ "$fails" -eq 0 ]; then echo "rm-standing-smoke: ALL OK"; else
  echo "rm-standing-smoke: $fails FAILURE(S)"; exit 1; fi
