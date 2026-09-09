#!/bin/bash
# record-smoke.sh — OPT-IN: creates ONE real simulator (~2 minutes) in a
# throwaway farm, then deletes it. Needs ffmpeg for the frame-extraction checks.
set -uo pipefail

FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
export FARM="recsmoke"
SET="$HOME/Library/Developer/Farms/$FARM"
BUNDLE="com.apple.Preferences"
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
# Device-creation failure must fail loudly (matches tap-verify-smoke.sh and
# wait-smoke.sh), not silently fall through and let every later assertion in
# this script fail confusingly against a device that was never usable.
[ "$d" = "390x844" ]
check "device reached SpringBoard with the expected root frame" $?
if [ "$d" != "390x844" ]; then
  echo "FAIL: small-2 never reached SpringBoard — cannot continue" >&2
  echo
  echo "record-smoke: $fails FAILURE(S)"
  exit 1
fi

# 1. A plain recording produces a real movie, with no --frames requested the
#    JSON reports an empty array (not a bogus one-element ["[]"] — a real bug
#    caught in review: the code used to seed the accumulator with the string
#    "[]" instead of ""), and movie_duration_s comes back as a real number.
res=$("$FARM_BIN" record small-2 -o "$OUT/plain" --for 2 2>/dev/null)
printf '%s' "$res" | jq -e '.movie | endswith("out.mov")' >/dev/null
check "record returns the movie path" $?
[ -s "$OUT/plain/out.mov" ]
check "movie is non-empty" $?
printf '%s' "$res" | jq -e '.frames == []' >/dev/null
check "frames is an empty array, not [\"[]\"], when --frames is omitted" $?
printf '%s' "$res" | jq -e '.movie_duration_s | type == "number"' >/dev/null
check "movie_duration_s reported as a number" $?

# 2. The lock is released afterward, so a second recording works.
[ ! -f "$SET/.record.$udid.pid" ]
check "record lock released after finishing" $?
"$FARM_BIN" record small-2 -o "$OUT/second" --for 2 >/dev/null 2>&1
check "a second recording succeeds after the first" $?

# 3. A live lock is refused — specifically, with the "already recording"
#    message, and no movie is produced. Asserting only a non-zero exit lets
#    ANY unrelated failure (e.g. a broken simctl invocation) pass this check;
#    pin the actual refusal and its effect (or lack of one).
echo $$ > "$SET/.record.$udid.pid"      # this test's own pid: definitely alive
err=$("$FARM_BIN" record small-2 -o "$OUT/blocked" --for 2 2>&1 >/dev/null)
rc=$?
[ "$rc" -ne 0 ]
check "a live record lock is refused (non-zero exit)" $?
printf '%s' "$err" | grep -q "is already recording"
check "a live record lock names the specific refusal" $?
[ ! -e "$OUT/blocked/out.mov" ]
check "a live-lock refusal produces no movie" $?
rm -f "$SET/.record.$udid.pid"

# 4. A stale lock (dead pid) is reaped rather than blocking forever.
echo "999999" > "$SET/.record.$udid.pid"
err=$("$FARM_BIN" record small-2 -o "$OUT/reaped" --for 2 2>&1 >/dev/null)
printf '%s' "$err" | grep -q "stale record lock"
check "a stale lock is reaped with a message" $?
[ -s "$OUT/reaped/out.mov" ]
check "recording proceeded after reaping the stale lock" $?

# 5. A bogus --for leaks nothing: it's rejected before any recorder starts or
#    lock is taken (the C2 fix — --for used to reach `sleep "$secs"`
#    unvalidated, and set -e aborting there left the pidfile behind naming a
#    still-live recorder, bricking every later recording of this device).
"$FARM_BIN" record small-2 -o "$OUT/badfor" --for banana >/dev/null 2>&1
[ $? -ne 0 ]
check "a non-numeric --for is refused" $?
[ ! -f "$SET/.record.$udid.pid" ]
check "a rejected --for leaves no lock behind" $?
"$FARM_BIN" record small-2 -o "$OUT/afterbadfor" --for 2 >/dev/null 2>&1
check "recording still works after a rejected --for" $?

# 6. --tap plus --frames extracts frames relative to the tap.
#    simctl io recordVideo's video timeline is damage-driven: it only
#    advances while the screen visibly changes, first recording or fifth
#    (see docs/upstream/08-recordvideo-damage-driven-timeline.md — an
#    earlier version of this test worked around a WRONG theory here by
#    retrying on fresh devices, which happened to raise the odds of landing
#    on live post-boot settle activity without fixing the actual cause).
#    The actual fix: tap a real UI element that navigates, same pattern
#    tap-verify-smoke.sh uses, so there is guaranteed on-screen motion
#    across the tap regardless of which device or how many prior recordings
#    it's had. small-2 already has 4 recordings behind it by this point —
#    deliberately, to prove the fix holds on a reused device, not a fresh one.
"$FARM_BIN" launch --fresh "$BUNDLE" small-2 >/dev/null 2>&1
sleep 3
row=$(baguette describe-ui --udid "$udid" --device-set "$SET" 2>/dev/null \
  | jq -r '[.. | objects | select((.label // "") == "Accessibility")
           | "\((.frame.x + .frame.width/2)|round),\((.frame.y + .frame.height/2)|round)"] | .[0] // ""')
[ -n "$row" ]
check "located the Accessibility row to tap" $?

res=$("$FARM_BIN" record small-2 -o "$OUT/tapped" --tap "$row" --for 2 --frames 0,150,400,1000 2>/dev/null)
printf '%s' "$res" | jq -e '.tap_offset_s > 0' >/dev/null
check "tap offset recorded and non-zero" $?
printf '%s' "$res" | jq -e '.frames | length == 4' >/dev/null
check "four frames extracted" $?
[ -s "$OUT/tapped/f150.jpg" ]
check "the +150ms frame is a real JPEG" $?

# A frame extracted at the WRONG seek time is still a valid non-empty JPEG —
# length==4 and "-s" above pass even if the seek arithmetic (tap_offset +
# ms/1000, lib/capture.sh) is broken and every offset lands on the same
# instant. Prove the seek actually moved: the Accessibility row tap
# navigates, so the +0ms frame (at the tap itself) and the +1000ms frame
# (well into/after the navigation transition) must be BYTES-DIFFERENT.
# +400ms was measured (2026-09-08, directly against this harness) to still
# be byte-identical to +0ms/+150ms in every trial — tap delivery latency
# (baguette tap ~340ms) plus the push-navigation animation eat the first
# several hundred ms, so the transition is not yet visible in the recorded
# movie that early. +700ms differed from +0ms in 4/4 isolated trials (fresh
# and warmed-up devices) but was observed to NOT differ in one run of the
# full suite under heavier concurrent machine load — so +1000ms was chosen
# for margin, and was confirmed to differ from +0ms in every trial,
# including the reused-device case (small-2 already has several recordings
# behind it by this point in the suite). If the seek arithmetic regressed to
# a constant (or to always seeking to 0), every f*.jpg would be extracted
# from the same instant in the movie and this md5 comparison would fail —
# which is exactly what was observed at the too-early +400ms offset, for a
# timing reason rather than a seek-arithmetic one.
[ -s "$OUT/tapped/f0.jpg" ] && [ -s "$OUT/tapped/f1000.jpg" ]
check "the +0ms and +1000ms frames both extracted" $?
md5_0=$(md5 -q "$OUT/tapped/f0.jpg" 2>/dev/null)
md5_1000=$(md5 -q "$OUT/tapped/f1000.jpg" 2>/dev/null)
[ -n "$md5_0" ] && [ -n "$md5_1000" ] && [ "$md5_0" != "$md5_1000" ]
check "the +0ms and +1000ms frames differ (seek arithmetic actually moved)" $?

echo
if [ "$fails" -eq 0 ]; then echo "record-smoke: ALL OK"; else
  echo "record-smoke: $fails FAILURE(S)"; exit 1; fi
