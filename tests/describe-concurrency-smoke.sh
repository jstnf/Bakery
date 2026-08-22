#!/bin/bash
# describe-concurrency-smoke.sh [iterations] [outdir]
# Hammer describe-ui concurrently on all three farm devices; assert every
# returned root frame matches its device. Targets the field report's P0:
# a describe-ui call on one UDID returning another device's geometry.
set -euo pipefail
ITER="${1:-300}"
OUT="${2:-$(mktemp -d -t farmhammer)}"
FARM="${FARM:-bakery}"; export FARM
SET="$HOME/Library/Developer/Farms/$FARM"
FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
mkdir -p "$OUT"
: > "$OUT/mismatches.log"

hammer() {  # $1 role  $2 expected WxH
  local u; u=$("$FARM_BIN" udid "$1")
  local bad=0 i dims
  for i in $(seq 1 "$ITER"); do
    dims=$(baguette describe-ui --udid "$u" --device-set "$SET" 2>/dev/null \
             | jq -r '"\(.frame.width|round)x\(.frame.height|round)"' 2>/dev/null) || dims="CALL-FAILED"
    [ -n "$dims" ] || dims="EMPTY"
    if [ "$dims" != "$2" ]; then
      bad=$((bad + 1))
      echo "$1 iter $i: got $dims expected $2 (udid $u)" >> "$OUT/mismatches.log"
    fi
  done
  echo "$1: $bad/$ITER mismatches"
}

hammer iphone 402x874 &
hammer ipad   1032x1376 &
hammer small  390x844 &
wait
echo "---"
if [ -s "$OUT/mismatches.log" ]; then cat "$OUT/mismatches.log"; else echo "no mismatches in 3x$ITER iterations"; fi
echo "log: $OUT/mismatches.log"
