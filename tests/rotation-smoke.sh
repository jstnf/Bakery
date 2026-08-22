#!/bin/bash
# rotation-smoke.sh <role> — rotate a farm device headlessly and check that
# observation (screenshot dims, describe-ui root frame) tracks the rotation.
set -euo pipefail
ROLE="${1:?usage: rotation-smoke.sh <role>}"
FARM="${FARM:-bakery}"; export FARM
SET="$HOME/Library/Developer/Farms/$FARM"
FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
U=$("$FARM_BIN" udid "$ROLE")
W=$(mktemp -d -t farmrot)
BUNDLE="dev.justinf.NotiWindowExample"

xcrun simctl --set "$SET" launch "$U" "$BUNDLE" >/dev/null 2>&1 || true
sleep 2

dims() {  # $1 label → "WxH" of a fresh screenshot
  baguette screenshot --udid "$U" --device-set "$SET" -o "$W/$1.jpg" 2>/dev/null
  sips -g pixelWidth -g pixelHeight "$W/$1.jpg" \
    | awk '/pixelWidth/{w=$2} /pixelHeight/{h=$2} END{printf "%sx%s", w, h}'
}

root() {  # → "WxH@x,y" of describe-ui root frame
  baguette describe-ui --udid "$U" --device-set "$SET" 2>/dev/null \
    | jq -r '.frame | "\(.width)x\(.height)@\(.x),\(.y)"'
}

echo "portrait  screenshot: $(dims portrait)   root: $(root)"
baguette orientation --udid "$U" --device-set "$SET" landscape-left
sleep 3
echo "landscape screenshot: $(dims landscape)  root: $(root)"
baguette orientation --udid "$U" --device-set "$SET" portrait
sleep 3
echo "restored  screenshot: $(dims restored)   root: $(root)"
echo "frames in $W — READ landscape.jpg before trusting any PASS"
