#!/bin/bash
# wait-smoke.sh — OPT-IN: creates ONE real simulator (~2 minutes) in a
# throwaway farm, then deletes it. Drives the stock Settings app, which is
# always present, to exercise `farm wait`.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
FARM_BIN="$REPO/bin/farm"
export FARM="waitsmoke"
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

# --- 1. waiting for an element that exists returns 0 promptly, with NO
#        manual sleep between launch and wait — that hand-off is the entire
#        point of this command. ---
t0=$(date +%s)
"$FARM_BIN" launch --fresh "$BUNDLE" small-2 >/dev/null 2>&1
"$FARM_BIN" wait small-2 --a11y-id com.apple.settings.accessibility --timeout 15 >/tmp/wait-ok.$$.log 2>&1
rc=$?
t1=$(date +%s)
elapsed=$((t1 - t0))
[ "$rc" -eq 0 ]
check "wait for an existing element exits 0 (got rc=$rc, ${elapsed}s incl. launch)" $?
[ "$elapsed" -lt 15 ]
check "wait for an existing element returns well inside the 15s timeout (${elapsed}s)" $?
cat /tmp/wait-ok.$$.log
rm -f /tmp/wait-ok.$$.log

# --- 2. waiting for an element that will never appear times out (exit 1)
#        after APPROXIMATELY the requested wall-clock seconds — this is the
#        assertion that proves --timeout means seconds, not attempts x
#        nominal interval. Bound generously above (timeout + ~2 describe-ui
#        round trips + scheduling slop) since we cannot kill an in-flight
#        describe-ui call mid-flight (see lib/wait.sh's module comment). ---
REQ_TIMEOUT=6
t0=$(date +%s)
"$FARM_BIN" wait small-2 --a11y-id com.bogus.doesnotexist --timeout "$REQ_TIMEOUT" >/tmp/wait-to.$$.log 2>&1
rc=$?
t1=$(date +%s)
elapsed=$((t1 - t0))
cat /tmp/wait-to.$$.log
rm -f /tmp/wait-to.$$.log
[ "$rc" -eq 1 ]
check "wait for a nonexistent element exits 1 (timed out, valid negative)" $?
[ "$elapsed" -ge "$REQ_TIMEOUT" ]
check "timeout took at least the requested ${REQ_TIMEOUT}s wall-clock (took ${elapsed}s)" $?
[ "$elapsed" -le $((REQ_TIMEOUT + 6)) ]
check "timeout overshoot bounded (took ${elapsed}s, requested ${REQ_TIMEOUT}s, budget $((REQ_TIMEOUT + 6))s)" $?

echo
if [ "$fails" -eq 0 ]; then echo "wait-smoke: ALL OK"; else
  echo "wait-smoke: $fails FAILURE(S)"; exit 1; fi
