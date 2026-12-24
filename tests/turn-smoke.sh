#!/bin/bash
# turn-smoke.sh — fast checks of the lock every farm shares, and of slim by
# default, against stand-ins for xcrun and baguette (tests/fakes). Creates NO
# simulators: HOME, the override files and every device set are temporary, and
# each part has its own, so the parts run side by side.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
FARM_BIN="$REPO/bin/farm"
TMP=$(mktemp -d -t turnsmoke); trap 'rm -rf "$TMP"' EXIT
export PATH="$REPO/tests/fakes:$PATH"
check() { if [ "$2" -eq 0 ]; then echo "ok: $1"; else echo "FAIL: $1"; fi; }

fresh() {   # $1 = test name: a home of its own, gaps of 0
  export HOME="$TMP/$1" FARM_SLIM_ROOT="$TMP/$1/overrides" FAKE_LOG="$TMP/$1/log" FAKE_BOOT_SECONDS=0
  export FARM_SLIM_BOOT_GAP=0 FARM_STOCK_BOOT_GAP=0 FARM_SLIM_SHUTDOWN_GAP=0 FARM_STOCK_SHUTDOWN_GAP=0
  mkdir -p "$HOME"; : > "$FAKE_LOG"
}
farm() { FARM="$1" "$FARM_BIN" "${@:2}"; }
events() { cut -d' ' -f2- "$FAKE_LOG" | tr '\n' ';'; }
slim_of() { farm "$1" status --json 2>/dev/null | jq -r --arg i "$2" '.devices[] | select(.instance == $i) | .slim'; }

# 1. Two farms brought up together boot one device at a time.
serialize() {
  fresh serialize; export FAKE_BOOT_SECONDS=0.5
  farm one up >/dev/null 2>"$TMP/one.err" & a=$!
  farm two up >/dev/null 2>"$TMP/two.err" & b=$!
  wait $a && wait $b; check "two concurrent 'farm up' both succeed" $?
  [ "$(grep -c boot-start "$FAKE_LOG")" -eq 6 ]; check "six devices booted" $?
  awk '$2=="boot-start"{if(open)bad=1;open=1} $2=="boot-end"{open=0} $2=="create"&&open{bad=1} END{exit bad}' "$FAKE_LOG"
  check "no boot or create overlapped a boot" $?
  [ "$(grep boot-start "$FAKE_LOG" | sed -E 's/.* (one|two)-.*/\1/' | uniq | wc -l)" -gt 2 ]
  check "the farms took turns device by device" $?
  farm one up >/dev/null 2>&1; [ "$(grep -c boot-start "$FAKE_LOG")" -eq 6 ]; check "a second up boots nothing" $?
}

# 2. The gap after a boot is waited out by whoever comes next.
gap() {
  fresh gap; export FARM_SLIM_BOOT_GAP=2 FARM_STOCK_BOOT_GAP=4
  farm one boot iphone >/dev/null 2>&1; start=$SECONDS
  farm two boot iphone >/dev/null 2>"$TMP/gap.err"
  [ $((SECONDS - start)) -ge 1 ]; check "the next farm waits for the last boot to settle" $?
  grep -q "to let the last boot or shutdown settle" "$TMP/gap.err"; check "and says so" $?
}

# 3. A holder killed outright does not wedge the next caller.
killed() {
  fresh killed
  FARM=one "$FARM_BIN" locked create -- sleep 3 & p=$!
  until [ -s "$HOME/Library/Developer/Farms/.turn.holder" ]; do sleep 0.1; done
  FARM=two "$FARM_BIN" boot iphone >/dev/null 2>"$TMP/killed.err" & q=$!
  sleep 1.5; kill -9 $p; wait $p 2>/dev/null
  wait $q; check "the next caller boots after the holder is killed" $?
  grep -q "waiting for a turn, creating two-iphone — held by farm 'one' (pid $p), create sleep" "$TMP/killed.err"
  check "while waiting it named the holder" $?
}

# 4. Nor does one killed while it waits out the gap.
orphan() {
  fresh orphan; export FARM_STOCK_BOOT_GAP=30
  mkdir -p "$HOME/Library/Developer/Farms"
  echo $(( $(date +%s) + 30 )) > "$HOME/Library/Developer/Farms/.turn.next"
  FARM=one "$FARM_BIN" locked create -- true 2>/dev/null & p=$!
  until [ -s "$HOME/Library/Developer/Farms/.turn.holder" ]; do sleep 0.1; done
  kill -9 $p; wait $p 2>/dev/null; echo 0 > "$HOME/Library/Developer/Farms/.turn.next"; start=$SECONDS
  farm two locked create -- true 2>/dev/null; [ $((SECONDS - start)) -lt 5 ]
  check "a holder killed while waiting out the gap leaves nothing behind" $?
}

# 5. A command that hangs is ended, and its exit status reported.
limit() {
  fresh hang; FARM_OPERATION_LIMIT=1 farm one locked boot -- sleep 20 2>/dev/null; [ $? -ne 0 ]
  check "a hung command is ended at the limit" $?
  farm one locked shutdown -- sh -c 'exit 7'; [ $? -eq 7 ]; check "locked passes the exit status on" $?
}

# 6. farm boot boots only what it is given.
boot_one() {
  fresh boot
  [ "$(farm one boot ipad 2>/dev/null)" = "$(farm one udid ipad)" ]; check "boot prints the UDID" $?
  [ "$(events)" = "create one-ipad;boot-start one-ipad;boot-end one-ipad;" ]; check "boot creates and boots one device" $?
  farm one boot small iphone-7 >/dev/null 2>&1; [ $? -ne 0 ] && ! grep -q one-small "$FAKE_LOG"
  check "a missing ephemeral is refused before anything is created" $?
}

# 7. Slim by default, before the first boot; stock on request; kept across a lost file.
slim_default() {
  fresh slim; farm one boot ipad >/dev/null 2>&1
  [ "$(slim_of one ipad)" = slim ]; check "a created device is slim" $?
  FARM_STOCK=1 farm one add small >/dev/null 2>&1; [ "$(slim_of one small-2)" = stock ]; check "FARM_STOCK=1 makes a stock one" $?
  farm one clone small-2 --no-boot >/dev/null 2>&1; [ "$(slim_of one small-3)" = slim ]; check "a clone is slim, even of a stock device" $?
  [ "$(farm one status --json | jq -r '.devices[] | select(.instance == "small-2").state')" = Booted ]
  check "the clone's booted source is booted again" $?
  farm one clone ipad --as ipad --to two --no-boot >/dev/null 2>&1; [ "$(slim_of two ipad)" = slim ]; check "a clone into another farm is slim" $?
  FARM_STOCK=1 farm one clone ipad --no-boot >/dev/null 2>&1; [ "$(slim_of one ipad-2)" = stock ]; check "FARM_STOCK=1 clones stock" $?
  rm -rf "$FARM_SLIM_ROOT"
  [ "$(slim_of one small-3)" = pending ]; check "a lost override file shows as pending" $?
  farm one boot small-3 >/dev/null 2>&1; [ "$(slim_of one small-3)" = slim ]; check "the next boot writes it again" $?
  farm one slim off small-3 2>/dev/null; farm one rm small-2 >/dev/null 2>&1
  farm one down >/dev/null 2>&1; farm one boot small-3 >/dev/null 2>&1
  [ "$(slim_of one small-3)" = stock ]; check "slim off on a booted device holds from its next boot" $?
  [ "$(farm one slim status small-3 --json | jq -r '.instance + " " + .state')" = "small-3 stock" ]; check "slim status --json names the instance" $?
}

# 8. A device farm did not make is left as it is.
existing() {
  fresh existing
  u=$(xcrun simctl --set "$HOME/Library/Developer/Farms/old" create old-iphone type runtime)
  farm old boot iphone >/dev/null 2>&1; [ ! -e "$FARM_SLIM_ROOT/com.apple.CoreSimulator.SimDevice.$u" ]
  check "an existing device boots untouched" $?
  farm old down >/dev/null 2>&1; farm old slim on iphone 2>/dev/null; [ "$(slim_of old iphone)" = slim ]
  check "until farm slim on" $?
}

parts="serialize gap killed orphan limit boot_one slim_default existing"
for part in $parts; do ( "$part" ) > "$TMP/$part.out" 2>&1 & done
wait
for part in $parts; do cat "$TMP/$part.out"; done
fails=$(for part in $parts; do cat "$TMP/$part.out"; done | grep -vc '^ok: ')

echo
if [ "$fails" -eq 0 ]; then echo "turn-smoke: ALL OK"; else echo "turn-smoke: $fails FAILURE(S)"; exit 1; fi
