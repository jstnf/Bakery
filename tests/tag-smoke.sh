#!/bin/bash
# tag-smoke.sh — OPT-IN: creates ONE real simulator (~1 minute, ~1 GB transient
# disk) in a throwaway farm, then deletes it.
# Verifies: tag set/read/unset, key validation, status --json surfacing,
# and that tag files die with their device.
set -uo pipefail

FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
export FARM="tagsmoke"
SET="$HOME/Library/Developer/Farms/$FARM"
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

inst=$("$FARM_BIN" add small --json 2>/dev/null | jq -r '.instance')
[ "$inst" = "small-2" ]
check "created ephemeral small-2" $?
udid=$("$FARM_BIN" udid small-2)

# 1. no tags yet
"$FARM_BIN" tag small-2 | jq -e '. == {}' >/dev/null
check "untagged device reads {}" $?

# 2. set two tags
"$FARM_BIN" tag small-2 authed=anilist owner=agent3 >/dev/null
"$FARM_BIN" tag small-2 | jq -e '.authed == "anilist" and .owner == "agent3"' >/dev/null
check "two tags set and read back" $?

# 3. tags land in status --json
"$FARM_BIN" status --json | jq -e \
  '[.devices[] | select(.instance=="small-2") | .tags.authed] == ["anilist"]' >/dev/null
check "status --json carries tags" $?

# 4. untagged standing devices report {} not null
"$FARM_BIN" status --json | jq -e \
  '[.devices[] | select(.tier=="standing") | .tags] | all(. == {})' >/dev/null
check "untagged devices report {} in json" $?

# 5. --rm removes one key, leaves the other
"$FARM_BIN" tag small-2 --rm owner >/dev/null
"$FARM_BIN" tag small-2 | jq -e 'has("owner") | not' >/dev/null
check "--rm removes the key" $?
"$FARM_BIN" tag small-2 | jq -e '.authed == "anilist"' >/dev/null
check "--rm leaves other keys intact" $?

# 6. values with spaces and '=' survive the round trip
"$FARM_BIN" tag small-2 "dead=signed out 2026-08-24 (a=b)" >/dev/null
"$FARM_BIN" tag small-2 | jq -e '.dead == "signed out 2026-08-24 (a=b)"' >/dev/null
check "values with spaces and = survive" $?

# 7. invalid keys refused
"$FARM_BIN" tag small-2 "Bad=x" >/dev/null 2>&1
[ $? -ne 0 ]
check "uppercase key refused" $?
"$FARM_BIN" tag small-2 "2bad=x" >/dev/null 2>&1
[ $? -ne 0 ]
check "leading-digit key refused" $?

# 8. tag file dies with the device
[ -f "$SET/.tags/$udid.json" ]
check "tag file exists before rm" $?
"$FARM_BIN" rm small-2 >/dev/null 2>&1
[ ! -f "$SET/.tags/$udid.json" ]
check "tag file deleted by farm rm" $?

echo
if [ "$fails" -eq 0 ]; then echo "tag-smoke: ALL OK"; else
  echo "tag-smoke: $fails FAILURE(S)"; exit 1; fi
