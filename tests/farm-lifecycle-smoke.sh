#!/bin/bash
# farm-lifecycle-smoke.sh — OPT-IN: creates and boots REAL simulators
# (~2-3 minutes, ~2 GB transient disk) in a throwaway farm, then deletes it.
# Verifies: add numbering (lowest free ≥2), tier reporting, rm, clean, farms.
set -uo pipefail

FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
export FARM="smoketest"
SET="$HOME/Library/Developer/Farms/$FARM"
fails=0

check() {  # $1 = description, $2 = 0/1 (pass if $2 -eq 0)
  if [ "$2" -eq 0 ]; then echo "ok: $1"; else echo "FAIL: $1"; fails=$((fails + 1)); fi
}

teardown() {
  xcrun simctl --set "$SET" shutdown all 2>/dev/null || true
  xcrun simctl --set "$SET" delete all 2>/dev/null || true
  rm -rf "$SET"
}
trap teardown EXIT

# Start clean even if a previous run crashed
teardown

# 1. add 2 smalls to an empty farm: warns about standing, creates small-2 + small-3
err=$("$FARM_BIN" add small 2 --json 2>&1 >/tmp/farm-lifecycle-add.json)
printf '%s' "$err" | grep -q "standing matrix not created"
check "add on empty farm warns about standing matrix" $?
jq -es '[.[].instance] == ["small-2","small-3"]' /tmp/farm-lifecycle-add.json >/dev/null
check "first two ephemerals are small-2, small-3" $?

# 2. status --json reports farm name and two ephemerals
st=$("$FARM_BIN" status --json)
printf '%s' "$st" | jq -e '.farm == "smoketest"' >/dev/null
check "status --json carries farm name" $?
printf '%s' "$st" | jq -e '[.devices[] | select(.tier=="ephemeral")] | length == 2' >/dev/null
check "status shows two ephemerals" $?
printf '%s' "$st" | jq -e '[.devices[] | select(.tier=="standing" and .state=="missing")] | length == 3' >/dev/null
check "standing trio reported missing (never auto-created)" $?

# 3. rm small-2, then add 1 more: numbering reuses the lowest free slot (2)
"$FARM_BIN" rm small-2 >/dev/null 2>&1
check "rm small-2 exits 0" $?
readd=$("$FARM_BIN" add small --json 2>/dev/null)
printf '%s' "$readd" | jq -e '.instance == "small-2"' >/dev/null
check "add reuses freed slot small-2" $?

# 4. clean sweeps both remaining ephemerals
cleanout=$("$FARM_BIN" clean 2>&1)
printf '%s' "$cleanout" | grep -q "2 ephemeral device(s) removed"
check "clean removed exactly 2" $?
# simctl's device-list index can lag a beat behind a just-completed
# shutdown+delete of freshly-booted devices; poll briefly before failing.
ephemerals_left=1
for _ in 1 2 3 4 5; do
  n=$("$FARM_BIN" status --json | jq '[.devices[] | select(.tier=="ephemeral")] | length')
  if [ "$n" = "0" ]; then ephemerals_left=0; break; fi
  sleep 1
done
check "no ephemerals after clean" $ephemerals_left

# 5. farms lists the throwaway farm
"$FARM_BIN" farms 2>/dev/null | grep -q "smoketest"
check "farms lists smoketest" $?

echo
if [ "$fails" -eq 0 ]; then echo "farm-lifecycle-smoke: ALL OK"; else
  echo "farm-lifecycle-smoke: $fails FAILURE(S)"; exit 1; fi
