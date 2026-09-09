#!/bin/bash
# lib-smoke.sh — fast checks that bin/farm's modules source correctly and that
# the script resolves its own lib/ through symlinks. Creates NO simulators.
set -uo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
FARM_BIN="$REPO/bin/farm"
SCRATCH_FARM="libsmoke$$"
fails=0
out="" rc=0

run() { out=$("$@" 2>&1); rc=$?; }

check() {  # $1 = description, $2 = 0/1 (pass if $2 -eq 0)
  if [ "$2" -eq 0 ]; then echo "ok: $1"; else
    echo "FAIL: $1"; fails=$((fails + 1)); fi
}

check_contains() {  # $1 = description, $2 = required substring
  if printf '%s' "$out" | grep -q "$2"; then echo "ok: $1"; else
    echo "FAIL: $1 — output was: $out"; fails=$((fails + 1)); fi
}

# 1. lib/common.sh is sourceable on its own and exports the naming helpers.
( . "$REPO/lib/common.sh" >/dev/null 2>&1 && [ "$(role_of iphone-2)" = "iphone" ] )
check "lib/common.sh sources standalone and role_of works" $?

( . "$REPO/lib/common.sh" >/dev/null 2>&1 && is_standing iphone )
check "lib/common.sh exposes is_standing" $?

# 2. Every module the dispatcher sources exists and is syntactically valid.
#    Derived from bin/farm's own `for _m in ...` sourcing loop so this list
#    cannot silently drift out of sync with the dispatcher again.
modules=$(sed -n "s/^for _m in \(.*\); do$/\1/p" "$FARM_BIN")
[ -n "$modules" ]
check "bin/farm's sourcing loop is parseable" $?
for m in $modules; do
  bash -n "$REPO/lib/$m.sh"
  check "lib/$m.sh parses" $?
done

# 3. bin/farm still works when invoked through a symlink from an unrelated cwd.
#    This is the property the sourcing loop must preserve: ~/.claude/skills/
#    is a symlink into this repo, and tests invoke bin/farm by relative path.
link=$(mktemp -d -t libsmoke)/farmlink
ln -s "$FARM_BIN" "$link"
run env FARM="$SCRATCH_FARM" "$link" status
check_contains "farm works through a symlink" "farm '$SCRATCH_FARM'"
check "symlinked farm status exits 0" "$rc"
rm -rf "$(dirname "$link")"

# 4. bin/farm is a dispatcher, not an implementation.
[ "$(grep -c '' "$FARM_BIN")" -lt 200 ]
check "bin/farm is under 200 lines after the split" $?

rm -rf "$HOME/Library/Developer/Farms/$SCRATCH_FARM"

echo
if [ "$fails" -eq 0 ]; then echo "lib-smoke: ALL OK"; else
  echo "lib-smoke: $fails FAILURE(S)"; exit 1; fi
