#!/bin/bash
# record-smoke.sh — OPT-IN: creates ONE real simulator (~2 minutes) in a
# throwaway farm, then deletes it. Needs ffmpeg for the frame-extraction checks.
set -uo pipefail

FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
export FARM="recsmoke"
SET="$HOME/Library/Developer/Farms/$FARM"
OUT=$(mktemp -d -t recsmoke)
fails=0

check() {  # $1 = description, $2 = 0/1 (pass if $2 -eq 0)
  if [ "$2" -eq 0 ]; then echo "ok: $1"; else
    echo "FAIL: $1"; fails=$((fails + 1)); fi
}

teardown() {
  xcrun simctl --set "$SET" shutdown all 2>/dev/null || true
  xcrun simctl --set "$SET" delete all 2>/dev/null || true
  rm -rf "$SET" "$OUT"
}
trap teardown EXIT
teardown
OUT=$(mktemp -d -t recsmoke)

command -v ffmpeg >/dev/null 2>&1
check "ffmpeg available (frame extraction checks need it)" $?

"$FARM_BIN" add small --json >/dev/null 2>&1
udid=$("$FARM_BIN" udid small-2)
for _ in $(seq 1 30); do
  d=$(baguette describe-ui --udid "$udid" --device-set "$SET" 2>/dev/null \
      | jq -r '"\(.frame.width|round)x\(.frame.height|round)"' 2>/dev/null)
  [ "$d" = "390x844" ] && break
  sleep 3
done

# 1. A plain recording produces a real movie.
res=$("$FARM_BIN" record small-2 -o "$OUT/plain" --for 2 2>/dev/null)
printf '%s' "$res" | jq -e '.movie | endswith("out.mov")' >/dev/null
check "record returns the movie path" $?
[ -s "$OUT/plain/out.mov" ]
check "movie is non-empty" $?

# 2. The lock is released afterward, so a second recording works.
[ ! -f "$SET/.record.$udid.pid" ]
check "record lock released after finishing" $?
"$FARM_BIN" record small-2 -o "$OUT/second" --for 2 >/dev/null 2>&1
check "a second recording succeeds after the first" $?

# 3. A live lock is refused.
echo $$ > "$SET/.record.$udid.pid"      # this test's own pid: definitely alive
"$FARM_BIN" record small-2 -o "$OUT/blocked" --for 2 >/dev/null 2>&1
[ $? -ne 0 ]
check "a live record lock is refused" $?
rm -f "$SET/.record.$udid.pid"

# 4. A stale lock (dead pid) is reaped rather than blocking forever.
echo "999999" > "$SET/.record.$udid.pid"
err=$("$FARM_BIN" record small-2 -o "$OUT/reaped" --for 2 2>&1 >/dev/null)
printf '%s' "$err" | grep -q "stale record lock"
check "a stale lock is reaped with a message" $?
[ -s "$OUT/reaped/out.mov" ]
check "recording proceeded after reaping the stale lock" $?

# 5. --tap plus --frames extracts frames relative to the tap.
#    simctl io recordVideo intermittently truncates a recording to a
#    fraction of a second — observed directly in this harness, reproduced
#    even with a raw xcrun/kill/wait snippet with no farm code involved, and
#    NOT reliably avoided just by using a device that has never recorded
#    before (see docs/upstream/08-recordvideo-second-recording-truncated.md).
#    Retry on a fresh device each time, same philosophy as the no-effect
#    canary loop in tap-verify-smoke.sh: bounded retries around a proven
#    external flake, not a loosened assertion — every attempt runs the exact
#    same check (tap_offset > 0, 3 frames, a real +150ms JPEG). Checks 1-4
#    above only need a movie file to exist, so the truncation doesn't affect
#    them and small-2 stays the right device there.
tap_res="" tap_ok=1 tapdir=""
for attempt in 1 2 3 4 5; do
  inst="small-$((attempt + 2))"
  "$FARM_BIN" add small --json >/dev/null 2>&1
  udidN=$("$FARM_BIN" udid "$inst")
  dN=""
  for _ in $(seq 1 30); do
    dN=$(baguette describe-ui --udid "$udidN" --device-set "$SET" 2>/dev/null \
        | jq -r '"\(.frame.width|round)x\(.frame.height|round)"' 2>/dev/null)
    [ "$dN" = "390x844" ] && break
    sleep 3
  done
  tapdir="$OUT/tapped-$attempt"
  tap_res=$("$FARM_BIN" record "$inst" -o "$tapdir" --tap 195,400 --for 2 --frames 0,150,400 2>/dev/null)
  if printf '%s' "$tap_res" | jq -e '.frames | length == 3' >/dev/null 2>&1 \
     && [ -s "$tapdir/f150.jpg" ]; then
    tap_ok=0
    break
  fi
  echo "  (attempt $attempt/5: recording truncated by the upstream simctl quirk, retrying on a fresh device)"
done

printf '%s' "$tap_res" | jq -e '.tap_offset_s > 0' >/dev/null
check "tap offset recorded and non-zero" $?
[ "$tap_ok" -eq 0 ]
check "three frames extracted (within 5 attempts on fresh devices)" $?
[ -s "$tapdir/f150.jpg" ]
check "the +150ms frame is a real JPEG" $?

echo
if [ "$fails" -eq 0 ]; then echo "record-smoke: ALL OK"; else
  echo "record-smoke: $fails FAILURE(S)"; exit 1; fi
