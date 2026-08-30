#!/bin/bash
# tap-verify-smoke.sh — OPT-IN: creates ONE real simulator (~2 minutes) in a
# throwaway farm, then deletes it. Drives the stock Settings app, which is
# always present, to exercise all three verify modes.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
FARM_BIN="$REPO/bin/farm"
export FARM="tapsmoke"
SET="$HOME/Library/Developer/Farms/$FARM"
BUNDLE="com.apple.Preferences"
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
udid=$("$FARM_BIN" udid small-2)

# Wait for SpringBoard, then open Settings at its root.
for _ in $(seq 1 30); do
  d=$(baguette describe-ui --udid "$udid" --device-set "$SET" 2>/dev/null \
      | jq -r '"\(.frame.width|round)x\(.frame.height|round)"' 2>/dev/null)
  [ "$d" = "390x844" ] && break
  sleep 3
done
[ "$d" = "390x844" ]
check "device reached SpringBoard with the expected root frame" $?

"$FARM_BIN" launch --fresh "$BUNDLE" small-2 >/dev/null 2>&1
sleep 3

# Find the Accessibility row, which navigates on tap — a guaranteed change.
row=$(baguette describe-ui --udid "$udid" --device-set "$SET" 2>/dev/null \
  | jq -r '[.. | objects | select((.label // "") == "Accessibility")
           | "\((.frame.x + .frame.width/2)|round) \((.frame.y + .frame.height/2)|round)"] | .[0] // ""')
[ -n "$row" ]
check "located the Accessibility row" $?
if [ -z "$row" ]; then
  # set -- $row on an empty $row leaves $1/$2 unset, and this script runs
  # under set -u — referencing them would abort with "$1: unbound variable",
  # masking the real failure (no Accessibility row found) behind a shell
  # error instead of reporting it. Fail cleanly here instead.
  echo "FAIL: no Accessibility row coordinates — cannot continue" >&2
  echo
  echo "tap-verify-smoke: $fails FAILURE(S)"
  exit 1
fi
set -- $row; rx="$1"; ry="$2"

# 1. screenshot mode sees a real navigation.
"$FARM_BIN" tap small-2 "$rx" "$ry" --verify screenshot >/dev/null 2>&1
check "screenshot mode reports a change on a real navigation (exit 0)" $?

# 2. A tap at x=5 sits inside iOS's leading-edge interactive-pop-gesture
#    zone (x<=44pt — see lib/tap.sh) where a system recognizer animates
#    nav-bar chrome for any touch, transient and with no measured upper
#    bound. --verify screenshot now refuses to compare pixels there up
#    front, exit 3, rather than risk reading that animation as a change (or,
#    worse, having it settle back before the compare and read as no-effect
#    by luck). This used to be this suite's dead-space no-op canary; it is
#    now the canary for the refusal itself. Loop it 5x and require exit 3
#    every time — the refusal must be unconditional, not a coin flip.
#    Settle first: check 1's navigation push transition is still finishing
#    its large-title/nav-bar layout a beat after the 0.4s farm-tap already
#    waited (observed directly: capturing immediately here catches a few
#    dozen still-settling rows near the nav bar, unrelated to this tap,
#    confirmed to vanish with a short wait) — without this, check 2 measures
#    check 1's leftover animation, not its own tap. (farm tap's own
#    quiescence gate now also guards against this in general use; the sleep
#    here removes the confound so this canary isolates the refusal path
#    specifically, rather than exercising the quiescence gate instead.)
sleep 1.5
refusal_ok=0
for i in 1 2 3 4 5; do
  "$FARM_BIN" tap small-2 5 400 --verify screenshot --retries 0 >/dev/null 2>&1
  rc=$?
  if [ "$rc" -ne 3 ]; then
    echo "  (loop $i/5: exit $rc, expected 3)"
    refusal_ok=1
  fi
done
check "screenshot mode refuses the leading-edge gesture zone, 5/5 loops (exit 3)" "$refusal_ok"

# 2b. A tap into genuine dead space OUTSIDE the gesture zone changes nothing.
#     (200,340) sits on this same Accessibility screen, in the gap between
#     the intro paragraph (ends y~=326) and the "Vision" section heading
#     (starts y~=359), with x=200 clear of every element's horizontal span
#     at that height — confirmed empty by walking the describe-ui tree for
#     any frame overlapping the point (2026-08-30 check: only the whole-
#     screen AXApplication/AXGroup containers matched). Retries are what
#     make this slow, so ask for none. Exit 1 is the expected verdict, not a
#     failure. This is now the ONLY check in this suite that can catch a
#     false exit 0 from noise OUTSIDE the gesture zone — home-indicator
#     band, brightness/settle flips, or anything else — since the (5,400)
#     probe above no longer taps at all. A genuine change fails EVERY
#     iteration, but an intermittent flip can pass a single run by luck
#     while the defect still ships. Loop it 5x and require exit 1 every
#     time.
noeffect_ok=0
for i in 1 2 3 4 5; do
  "$FARM_BIN" tap small-2 200 340 --verify screenshot --retries 0 >/dev/null 2>&1
  rc=$?
  if [ "$rc" -ne 1 ]; then
    echo "  (loop $i/5: exit $rc, expected 1)"
    noeffect_ok=1
  fi
done
check "screenshot mode reports no-effect on dead space outside the gesture zone, 5/5 loops (exit 1)" "$noeffect_ok"

# 3. The merged top-chrome mask must actually cover the clock (or a minute
#    rollover reads as a change) AND the nav bar's own chrome (back button +
#    title — the nav-bar-title-fade noise class this mask exists to exclude
#    by construction). Repeating the no-op proves nothing for the clock — it
#    only ticks once a minute — so check the geometry directly: both the
#    clock's bottom edge and the back button's bottom edge, in POINTS, must
#    sit inside the masked band. band_pt comes from top_chrome_band_pt_for in
#    lib/common.sh, not a hardcoded literal, so this test tracks whatever the
#    top-chrome-mask measurement actually recorded.
clock_pt=$(baguette describe-ui --udid "$udid" --device-set "$SET" 2>/dev/null \
  | jq -r '[.. | objects | select(has("role"))
            | select((.label // "") | test("^[0-9]{1,2}:[0-9]{2}([\\s  ]?[AP]M)?$"))
            | ((.frame.y + .frame.height) | ceil)] | max // 0')
navbar_pt=$(baguette describe-ui --udid "$udid" --device-set "$SET" 2>/dev/null \
  | jq -r '[.. | objects | select(.identifier? == "BackButton")
            | ((.frame.y + .frame.height) | ceil)] | max // 0')
band_pt=$( . "$REPO/lib/common.sh" >/dev/null 2>&1; top_chrome_band_pt_for small )
[ "$clock_pt" -gt 0 ] && [ "$clock_pt" -le "$band_pt" ]
check "status-bar clock sits inside the merged top-chrome band ($clock_pt pt <= $band_pt pt)" $?
[ "$navbar_pt" -gt 0 ] && [ "$navbar_pt" -le "$band_pt" ]
check "nav-bar back button sits inside the merged top-chrome band ($navbar_pt pt <= $band_pt pt)" $?

# 4. none mode always exits 0 and says it did not verify.
out=$("$FARM_BIN" tap small-2 5 400 --verify none 2>&1)
[ $? -eq 0 ]
check "none mode exits 0" $?
printf '%s' "$out" | grep -q "NOT verified"
check "none mode says it did not verify" $?

# 5. a11y mode still works unchanged.
"$FARM_BIN" tap small-2 "$rx" "$ry" --verify a11y >/dev/null 2>&1
rc=$?
[ "$rc" -eq 0 ] || [ "$rc" -eq 1 ]
check "a11y mode returns a verdict, not a tool failure" $?

echo
if [ "$fails" -eq 0 ]; then echo "tap-verify-smoke: ALL OK"; else
  echo "tap-verify-smoke: $fails FAILURE(S)"; exit 1; fi
