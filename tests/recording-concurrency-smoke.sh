#!/bin/bash
# recording-concurrency-smoke.sh [outdir]
# Record on iphone while ipad and small run tap loops. Verdict inputs:
# (a) is the movie valid and temporally correct, (b) did the tap loops stay
# responsive (acks + observable effects) while recording ran.
set -euo pipefail
OUT="${1:-$(mktemp -d -t farmrecc)}"
FARM="${FARM:-bakery}"; export FARM
SET="$HOME/Library/Developer/Farms/$FARM"
FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
BUNDLE="dev.justinf.NotiWindowExample"
mkdir -p "$OUT"

UIP=$("$FARM_BIN" udid iphone)

taploop() {  # $1 role  $2 x  $3 y  — 30 verified taps, log exits
  local i rc
  for i in $(seq 1 30); do
    rc=0; "$FARM_BIN" tap "$1" "$2" "$3" --retries 1 >/dev/null 2>&1 || rc=$?
    echo "$1 tap$i exit=$rc" >> "$OUT/taps-$1.log"
    sleep 0.3
  done
}

xcrun simctl --set "$SET" launch "$UIP" "$BUNDLE" >/dev/null 2>&1 || true
sleep 2
xcrun simctl --set "$SET" io "$UIP" recordVideo --force --codec h264 "$OUT/rec.mov" & REC=$!
sleep 1

# tap loops on the other two devices, concurrent with the recording;
# coordinates: center-x, upper-quarter (known-live from cycle-1 parallel smoke)
taploop ipad  516 344 &
taploop small 195 211 &
wait %2 %3

# relaunch on iphone mid-recording so the movie has a known state change to show
xcrun simctl --set "$SET" terminate "$UIP" "$BUNDLE" 2>/dev/null || true
xcrun simctl --set "$SET" launch "$UIP" "$BUNDLE"
sleep 2
kill -INT "$REC"; wait "$REC" 2>/dev/null || true

ls -la "$OUT/rec.mov"
swift /Users/justin/.claude/skills/inspecting-ios-simulator-animations/extract-frames.swift \
  "$OUT/rec.mov" strip 0 6 0.5 8 150 "$OUT/sheet.png" || echo "extract failed"
echo "tap exit summaries:"
for r in ipad small; do
  echo "$r: $(grep -c 'exit=0' "$OUT/taps-$r.log" || true)/30 changed, $(grep -c 'exit=2' "$OUT/taps-$r.log" || true) geometry-refused"
done
echo "artifacts: $OUT"
