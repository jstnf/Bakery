#!/bin/bash
# parallel-smoke.sh — drive all three farm devices concurrently; screenshot each
# before and after. Cross-talk (one device's gesture landing on another) would
# show as an unexpected state change on the wrong device.
set -euo pipefail
FARM="${FARM:-bakery}"; export FARM
SET="$HOME/Library/Developer/Farms/$FARM"
FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
BUNDLE="dev.justinf.NotiWindowExample"
OUT="${1:?usage: parallel-smoke.sh <output-dir>}"; mkdir -p "$OUT"

drive() {  # $1 role
  local u; u=$("$FARM_BIN" udid "$1")
  xcrun simctl --set "$SET" launch "$u" "$BUNDLE" >/dev/null 2>&1 || true
  sleep 2
  baguette screenshot --udid "$u" --device-set "$SET" -o "$OUT/$1-before.jpg" 2>/dev/null
  local rootw rooth
  read -r rootw rooth < <(baguette describe-ui --udid "$u" --device-set "$SET" 2>/dev/null \
    | jq -r '.frame | "\(.width) \(.height)"')
  # 20 center-screen taps, 0.2s apart — enough overlap to expose cross-talk
  for i in $(seq 1 20); do
    baguette tap --udid "$u" --device-set "$SET" \
      --x "$(echo "$rootw/2" | bc)" --y "$(echo "$rooth/4" | bc)" \
      --width "${rootw%.*}" --height "${rooth%.*}" 2>/dev/null
    sleep 0.2
  done
  baguette screenshot --udid "$u" --device-set "$SET" -o "$OUT/$1-after.jpg" 2>/dev/null
  echo "$1 done (root ${rootw}x${rooth})"
}

drive iphone & drive ipad & drive small &
wait
echo "screenshots in $OUT — Read before/after per device"
