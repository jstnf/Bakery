#!/bin/bash
# slim-smoke.sh — fast checks of bin/farm-slim: what it writes, against fixtures
# taken from a real iPhone 17 Pro on iOS 26.5 (stock after a boot, and slimmed by
# simslim 0.19.0). Creates NO simulators and writes only to a temporary folder.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
SLIM="$REPO/bin/farm-slim"
FIXTURES="$REPO/tests/fixtures"
export FARM_SLIM_ROOT; FARM_SLIM_ROOT=$(mktemp -d -t slimsmoke)
trap 'rm -rf "$FARM_SLIM_ROOT"' EXIT
U=00000000-0000-4000-8000-000000000001
FILE="$FARM_SLIM_ROOT/com.apple.CoreSimulator.SimDevice.$U/disabled.plist"
fails=0
check() { if [ "$2" -eq 0 ]; then echo "ok: $1"; else echo "FAIL: $1"; fails=$((fails + 1)); fi; }
same() { python3 -c 'import plistlib,sys; a,b=(plistlib.load(open(p,"rb")) for p in sys.argv[1:]); sys.exit(a!=b)' "$1" "$2"; }

[ "$("$SLIM" state $U)" = stock ]; check "a device with no file is stock" $?
"$SLIM" off $U >/dev/null && [ ! -e "$FILE" ]; check "off on an untouched device writes nothing" $?

mkdir -p "$(dirname "$FILE")"; cp "$FIXTURES/overrides-stock.plist" "$FILE"
"$SLIM" on $U >/dev/null; check "on exits 0" $?
same "$FILE" "$FIXTURES/overrides-slim.plist"; check "on writes what simslim writes, entry for entry" $?
[ "$("$SLIM" state $U)" = slim ]; check "state says slim" $?
before=$(stat -f '%i %m' "$FILE"); "$SLIM" on $U >/dev/null; [ "$(stat -f '%i %m' "$FILE")" = "$before" ]
check "a second on leaves the file alone" $?
"$SLIM" off $U >/dev/null; same "$FILE" "$FIXTURES/overrides-stock.plist"
check "off restores the stock file, Apple's own entries kept" $?

rm "$FILE"; "$SLIM" on $U >/dev/null
[ "$("$SLIM" status $U --json | jq -c '[.state,.booted,.listed,.disabled]')" = '["slim",false,173,173]' ]
check "status --json of a never-booted slim device" $?
python3 - "$FILE" <<'P'
import plistlib, sys
d = plistlib.load(open(sys.argv[1], "rb")); d.popitem(); plistlib.dump(d, open(sys.argv[1], "wb"))
P
[ "$("$SLIM" state $U)" = partial ]; check "a file missing some labels is partial" $?

"$SLIM" on booted >/dev/null 2>&1; [ $? -eq 1 ]; check "anything but a UDID is refused" $?
PATH="$REPO/tests/fakes:$PATH" FAKE_BOOTED_UDID=$U "$SLIM" on $U >/dev/null 2>&1; [ $? -eq 2 ]
check "a booted simulator is refused with exit 2" $?
echo garbage > "$FILE"; "$SLIM" on $U >/dev/null 2>&1; [ $? -eq 1 ] && [ "$(cat "$FILE")" = garbage ]
check "an unreadable file is reported, not overwritten" $?

echo
if [ "$fails" -eq 0 ]; then echo "slim-smoke: ALL OK"; else echo "slim-smoke: $fails FAILURE(S)"; exit 1; fi
