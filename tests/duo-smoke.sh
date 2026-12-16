#!/bin/bash
# duo-smoke.sh — the iPhone Duo role end to end: fold to each state, check the
# reported posture and screenshot size, and prove a verified `farm tap` lands
# in each (a11y and screenshot modes). Needs baguette >= 0.6.
#
# Runs in its own farm (default duosmoke) and creates ONLY the duo there
# (`farm up duo` also brings up the core trio — this test skips that and
# creates the device the way `farm up duo` does, so it costs one simulator).
# Pass KEEP=1 to leave the farm for inspection.
set -uo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
FARM_BIN="$REPO/bin/farm"
export FARM="${FARM:-duosmoke}"
SET="$HOME/Library/Developer/Farms/$FARM"
fails=0
check() { if [ "$2" -eq 0 ]; then echo "ok: $1"; else echo "FAIL: $1"; fails=$((fails + 1)); fi; }

cleanup() {
  [ "${KEEP:-0}" = 1 ] && { echo "kept farm $FARM"; return; }
  xcrun simctl --set "$SET" shutdown all >/dev/null 2>&1
  xcrun simctl --set "$SET" delete all >/dev/null 2>&1
  rm -rf "$SET"
}
trap cleanup EXIT

case "$(baguette --version)" in 0.[0-5].*) echo "SKIP: baguette $(baguette --version) has no hinge (needs >= 0.6)"; exit 0 ;; esac

mkdir -p "$SET"
( . "$REPO/lib/common.sh"; ensure_created duo >/dev/null ) || { echo "FAIL: create duo"; exit 1; }
U=$("$FARM_BIN" udid duo)
baguette boot --udid "$U" --device-set "$SET" >/dev/null 2>&1

# Cold boot: Booted is reported well before SpringBoard renders.
for _ in $(seq 1 60); do
  [ "$("$FARM_BIN" posture duo 2>/dev/null | jq -r .posture)" = closed ] && break
  sleep 3
done
sleep 20   # SpringBoard keeps settling after its first tree

center() {  # $1 = exact label → "x y" in tap space
  baguette describe-ui --udid "$U" --device-set "$SET" 2>/dev/null \
    | jq -r --arg l "$1" '[.. | objects | select(.label? == $l) | .frame][0]
        | "\(.x + .width/2 | floor) \(.y + .height/2 | floor)"'
}

for spec in closed:466x678:1398x2034:General open:669x951:2007x2853:About tall:669x951:2007x2853:About; do
  IFS=: read -r st pts px label <<< "$spec"
  js=$("$FARM_BIN" fold duo "$st"); rc=$?
  check "fold $st exits 0" "$rc"
  [ "$(printf '%s' "$js" | jq -r '"\(.posture) \(.points) \(.pixels)"')" = "$st $pts $px" ]
  check "fold $st reports posture/points/pixels $pts $px" $?

  shot=$(mktemp -t duoshot).png
  baguette screenshot --udid "$U" --device-set "$SET" -o "$shot" 2>/dev/null
  [ "$(sips -g pixelWidth -g pixelHeight "$shot" | awk '/pixelWidth/{w=$2} /pixelHeight/{h=$2} END{print w "x" h}')" = "$px" ]
  check "screenshot in $st is the lit panel ($px)" $?
  rm -f "$shot"

  for mode in a11y screenshot; do
    "$FARM_BIN" launch --fresh com.apple.Preferences duo >/dev/null 2>&1
    sleep 3
    read -r x y <<< "$(center "$label")"
    "$FARM_BIN" tap duo "$x" "$y" --verify "$mode" >/dev/null 2>&1
    check "farm tap --verify $mode lands in $st ($label at $x,$y)" $?
  done
done

"$FARM_BIN" fold duo open >/dev/null
"$FARM_BIN" tap duo 300 930 --verify screenshot >/dev/null 2>&1
[ $? -eq 3 ]
check "screenshot verify refuses the UI leading edge when unfolded (exit 3)" $?
"$FARM_BIN" fold duo closed >/dev/null

echo
if [ "$fails" -eq 0 ]; then echo "duo-smoke: ALL OK"; else
  echo "duo-smoke: $fails FAILURE(S)"; exit 1; fi
