#!/bin/bash
# clone-smoke.sh — OPT-IN: creates real simulators (~3 minutes, ~4 GB transient
# disk) across TWO throwaway farms, then deletes both.
# Verifies: keychain preserved byte-identically, tags travel with the clone,
# occupied targets refused with no override, cross-farm cloning, and that a
# booted source is restored to Booted afterward.
set -uo pipefail

FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
SRC_FARM="clonesrc"
DST_FARM="clonedst"
SRC_SET="$HOME/Library/Developer/Farms/$SRC_FARM"
DST_SET="$HOME/Library/Developer/Farms/$DST_FARM"
fails=0

check() {  # $1 = description, $2 = 0/1 (pass if $2 -eq 0)
  if [ "$2" -eq 0 ]; then echo "ok: $1"; else
    echo "FAIL: $1"; fails=$((fails + 1)); fi
}

teardown() {
  for s in "$SRC_SET" "$DST_SET"; do
    xcrun simctl --set "$s" shutdown all 2>/dev/null || true
    xcrun simctl --set "$s" delete all 2>/dev/null || true
    rm -rf "$s"
  done
}
trap teardown EXIT
teardown

# Source device: one ephemeral small, booted, tagged, with a marker preference.
src_inst=$(FARM="$SRC_FARM" "$FARM_BIN" add small --json 2>/dev/null | jq -r '.instance')
[ "$src_inst" = "small-2" ]
check "source ephemeral created" $?
src_udid=$(FARM="$SRC_FARM" "$FARM_BIN" udid small-2)

FARM="$SRC_FARM" "$FARM_BIN" tag small-2 authed=testsvc >/dev/null
check "source tagged" $?

xcrun simctl --set "$SRC_SET" spawn "$src_udid" \
  defaults write com.bakery.clonesmoke marker proof-42 2>/dev/null
check "marker preference written to source" $?

src_keychain_md5=$(md5 -q "$SRC_SET/$src_udid/data/Library/Keychains/keychain-2-debug.db")
[ -n "$src_keychain_md5" ]
check "source keychain db present" $?

# 1. Same-farm clone lands in the next free ephemeral slot.
out=$(FARM="$SRC_FARM" "$FARM_BIN" clone small-2 --no-boot 2>/dev/null)
printf '%s' "$out" | jq -e '.instance == "small-3"' >/dev/null
check "same-farm clone takes the next free slot" $?
clone_udid=$(printf '%s' "$out" | jq -r '.udid')

# 2. Keychain is byte-identical — this is the whole point of the command.
[ "$(md5 -q "$SRC_SET/$clone_udid/data/Library/Keychains/keychain-2-debug.db")" = "$src_keychain_md5" ]
check "clone keychain is byte-identical to source" $?

# 3. Tags travelled.
FARM="$SRC_FARM" "$FARM_BIN" tag small-3 | jq -e '.authed == "testsvc"' >/dev/null
check "tags travel with the clone" $?

# 4. The source came back up (it was Booted before the clone).
[ "$(FARM="$SRC_FARM" "$FARM_BIN" status --json | jq -r '.devices[]|select(.instance=="small-2").state')" = "Booted" ]
check "booted source restored to Booted after clone" $?

# 5. An occupied target is refused, with no flag able to override it.
FARM="$SRC_FARM" "$FARM_BIN" clone small-2 --as small-3 >/dev/null 2>&1
[ $? -ne 0 ]
check "occupied target refused" $?
err=$(FARM="$SRC_FARM" "$FARM_BIN" clone small-2 --as small-3 2>&1)
printf '%s' "$err" | grep -q "never deletes a device"
check "refusal explains the two-step" $?

# 6. Cross-farm clone into a farm that does not exist yet.
out=$(FARM="$SRC_FARM" "$FARM_BIN" clone small-2 --as small --to "$DST_FARM" --no-boot 2>/dev/null)
printf '%s' "$out" | jq -e --arg f "$DST_FARM" '.farm == $f and .instance == "small"' >/dev/null
check "cross-farm clone into a standing slot" $?
cross_udid=$(printf '%s' "$out" | jq -r '.udid')

[ "$(md5 -q "$DST_SET/$cross_udid/data/Library/Keychains/keychain-2-debug.db")" = "$src_keychain_md5" ]
check "cross-farm clone keychain is byte-identical" $?

# 7. The marker preference survives a boot of the clone.
baguette boot --udid "$cross_udid" --device-set "$DST_SET" >/dev/null 2>&1
marker=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
  marker=$(xcrun simctl --set "$DST_SET" spawn "$cross_udid" \
    defaults read com.bakery.clonesmoke marker 2>/dev/null)
  [ -n "$marker" ] && break
  sleep 3
done
[ "$marker" = "proof-42" ]
check "marker preference readable on the booted clone" $?

echo
if [ "$fails" -eq 0 ]; then echo "clone-smoke: ALL OK"; else
  echo "clone-smoke: $fails FAILURE(S)"; exit 1; fi
