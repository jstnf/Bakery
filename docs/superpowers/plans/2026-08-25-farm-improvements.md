# Farm Improvements Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give the simulator farm the ability to preserve and move device state (clone/tag), control accessibility UI settings, capture timed frames, and verify taps the a11y tree can't see — plus the doc corrections two multi-day sessions paid for.

**Architecture:** `bin/farm` is a bash CLI wrapping `xcrun simctl` (scoped to a per-farm CoreSimulator device set) and `baguette` (headless gestures/screenshots). It is split into sourced `lib/*.sh` modules, then extended with `clone`, `tag`, `ui`, `reset-ui`, `record`, `rm --standing`, `tap --verify`, and `.farmrc` farm resolution. Tests are bash smoke scripts in two tiers: fast argument/refusal checks that create no simulators, and opt-in device tests that create real ones in a throwaway farm.

**Tech Stack:** bash 3.2 (macOS system bash — no associative arrays, no `${var,,}`), `xcrun simctl` (Xcode 26.5), `baguette` 0.1.85, `jq`, `plutil`, `ffmpeg`.

**Spec:** `docs/superpowers/specs/2026-08-24-farm-improvements-design.md`

## Global Constraints

- **Target bash is macOS system bash 3.2.** No associative arrays (`declare -A`), no `${var,,}`/`${var^^}`, no `readarray`/`mapfile`. The existing `bin/farm` obeys this; keep obeying it.
- **There is no `timeout(1)` binary on macOS.** Never write it into a script or a test.
- **Every `simctl` call goes through the `simctl()` wrapper** in `lib/common.sh`, which pins `--set "$FARM_SET"`. The single sanctioned exception is `cmd_farms`, which enumerates every farm's set read-only and carries a comment saying so. A new exception appears in Task 3 (`clone` writing into a *destination* farm's set) and must carry the same kind of comment.
- **Every `baguette` call passes `--device-set "$FARM_SET"`.** `--udid booted` does not exist here.
- **Farm names match `^[a-z0-9][a-z0-9-]*$`.** Tag keys match `^[a-z][a-z0-9_-]*$`.
- **Exit-code contract for `farm tap` is fixed:** 0 = observable change, 1 = no observable effect, 2 = geometry-refused, 3 = tool failure. Never let a child process's exit code masquerade as one of these.
- **Runtime and role catalog are pinned:** `com.apple.CoreSimulator.SimRuntime.iOS-26-5`; roles `iphone` (iPhone 17 Pro, 402x874 pt), `ipad` (iPad Pro 13" M5, 1032x1376 pt), `small` (iPhone 16e, 390x844 pt).
- **Tests never touch a real farm.** Fast tests use a `$$`-suffixed scratch farm name and create no devices. Device tests use `FARM=smoketest` and tear it down on `EXIT`, including at start in case a previous run crashed.
- **Standing devices are `iphone ipad small`.** Anything else in a set is ephemeral by definition.

## File Structure

| File | Responsibility |
|---|---|
| `bin/farm` | Shebang, `set -euo pipefail`, symlink-resolved lib sourcing, `usage()`, dispatch `case`. Nothing else. |
| `lib/common.sh` | Farm name resolution and validation, `FARM_SET`/`RUNTIME`, role catalog + geometry tables, `name_for`/`instance_of`/`role_of`/`is_standing`, `require_role`/`require_instance`, `simctl()`, `udid_for`/`state_for`/`all_devices_tsv`, `targets_from_args`, `resolve_or_die`. |
| `lib/lifecycle.sh` | `cmd_up` `cmd_down` `cmd_reset` `cmd_add` `cmd_rm` `cmd_clean` `cmd_farms` `cmd_status` `cmd_udid` `cmd_serve` |
| `lib/app.sh` | `cmd_install` `cmd_launch` `cmd_terminate` |
| `lib/state.sh` | `cmd_tag` `cmd_clone` + tag storage helpers |
| `lib/ui.sh` | `cmd_ui` `cmd_reset_ui` |
| `lib/capture.sh` | `cmd_record` + record-lock helpers |
| `lib/tap.sh` | `cmd_tap` + verify-mode helpers |
| `tests/farm-args-smoke.sh` | Fast, no simulators. Grows with each task's refusal paths. |
| `tests/lib-smoke.sh` | New. Fast. Module sourcing, symlink resolution, `.farmrc` resolution. |
| `tests/tag-smoke.sh` | New. Opt-in, one real device. |
| `tests/clone-smoke.sh` | New. Opt-in, real devices, cross-set. |
| `tests/rm-standing-smoke.sh` | New. Opt-in, real devices. |
| `tests/ui-smoke.sh` | New. Opt-in, one real device. |
| `tests/tap-verify-smoke.sh` | New. Opt-in, one real device. |
| `tests/record-smoke.sh` | New. Opt-in, one real device, needs `ffmpeg`. |

**Task order note:** the spec sequences `clone` (§2) before `tag` (§3), but `clone` copies the source's tag file as step 4 of its boot-state dance. Tag therefore lands first. This is the only intentional deviation from the spec's stated sequencing.

---

### Task 1: Split `bin/farm` into sourced lib modules

Pure refactor. No behavior change. Every existing test must pass unchanged before and after.

**Files:**
- Create: `lib/common.sh`, `lib/lifecycle.sh`, `lib/app.sh`, `lib/tap.sh`
- Modify: `bin/farm` (reduce to sourcing + `usage()` + dispatch)
- Test: `tests/lib-smoke.sh` (create)

**Interfaces:**
- Consumes: nothing.
- Produces: every helper named in the File Structure table above, sourceable from `lib/common.sh`. Later tasks add `lib/state.sh`, `lib/ui.sh`, `lib/capture.sh` and rely on `bin/farm`'s sourcing loop picking them up automatically. `$FARM_ROOT` is exported by `bin/farm` and is the repo root.

- [ ] **Step 1: Write the failing test**

Create `tests/lib-smoke.sh`:

```bash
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
for m in common lifecycle app tap; do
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
```

Make it executable: `chmod +x tests/lib-smoke.sh`

- [ ] **Step 2: Run test to verify it fails**

Run: `./tests/lib-smoke.sh`
Expected: FAIL on the `lib/common.sh` checks and on the `bin/farm is under 200 lines` check — `lib/` does not exist yet and `bin/farm` is 530 lines. The symlink check should already pass (the monolith has nothing to resolve); that one is a guard against regressing during the split, not a red test.

- [ ] **Step 3: Create `lib/common.sh`**

Move these verbatim out of `bin/farm` (lines 8–120 and 348–368 of the current file), in this order: the `FARM`/farm-name validation block, `FARMS_ROOT`, `FARM_SET`, `RUNTIME`, the `CATALOG`/`STANDING` arrays with their comments, `devicetype_for`, `reference_points_for`, `name_for`, `instance_of`, `role_of`, `is_standing`, `require_role`, `require_instance`, `simctl`, `udid_for`, `state_for`, `all_devices_tsv`, `ensure_created`, `emit_device_json`, `print_device_row`, `ephemeral_instances`, `targets_from_args`, `resolve_or_die`.

Header:

```bash
# common.sh — farm identity, role catalog, device lookup. Sourced by bin/farm.
# Sourced, never executed: no shebang, no `set -euo pipefail` (bin/farm owns
# shell options; setting them here would also apply to any test that sources
# this module directly).
```

Keep the existing comment above `CATALOG` about `reference_points_for` requiring a measured value — Task 8 adds a second table under the same rule.

- [ ] **Step 4: Create the remaining modules**

`lib/lifecycle.sh` — move `cmd_status`, `cmd_farms`, `cmd_add`, `cmd_rm`, `cmd_clean`, `cmd_up`, `cmd_down`, `cmd_reset`, `cmd_serve`, `cmd_udid` verbatim.

`lib/app.sh` — move `cmd_install`, `cmd_launch`, `cmd_terminate` verbatim.

`lib/tap.sh` — move `cmd_tap` verbatim.

Each gets the same two-line header as `common.sh`, naming its own responsibility.

- [ ] **Step 5: Reduce `bin/farm` to a dispatcher**

```bash
#!/bin/bash
# farm — admin CLI for named Bakery simulator farms.
# A farm is a name: FARM=<name> (default bakery) selects it, and every device
# lives in the dedicated CoreSimulator device set ~/Library/Developer/Farms/<name>;
# nothing here can touch the default Xcode simulators.
set -euo pipefail

# Resolve this script through symlinks before deriving lib/. bin/farm is
# invoked by absolute path by the skill, by relative path from tests/, and
# ~/.claude/skills/simulator-farm is a symlink into this repo — so $0 and $PWD
# are both unreliable here.
_src="${BASH_SOURCE[0]}"
while [ -L "$_src" ]; do
  _dir=$(cd -P "$(dirname "$_src")" && pwd)
  _src=$(readlink "$_src")
  case "$_src" in /*) ;; *) _src="$_dir/$_src" ;; esac
done
FARM_ROOT=$(cd -P "$(dirname "$_src")/.." && pwd)
unset _src _dir

for _m in common lifecycle app state ui capture tap; do
  [ -f "$FARM_ROOT/lib/$_m.sh" ] && . "$FARM_ROOT/lib/$_m.sh"
done
unset _m
```

Then `usage()` verbatim from the current file, then the dispatch `case` verbatim.

The `[ -f ... ] &&` guard lets `state`, `ui`, and `capture` land in later tasks without touching this loop again. Note it does **not** make missing modules silent failures: a missing module surfaces immediately as `farm: unknown command` from `usage()`, because the dispatch case only routes commands whose `cmd_*` function was sourced.

- [ ] **Step 6: Run the full fast suite**

Run: `./tests/lib-smoke.sh && ./tests/farm-args-smoke.sh`
Expected: both print `ALL OK`. `farm-args-smoke.sh` is unmodified — it is the characterization test proving the split changed no behavior.

- [ ] **Step 7: Run the opt-in device suite**

Run: `./tests/farm-lifecycle-smoke.sh`
Expected: `farm-lifecycle-smoke: ALL OK`. Takes 2–3 minutes and creates real simulators in farm `smoketest`. This is the only task that must run it before the split is trusted; later tasks run their own.

- [ ] **Step 8: Commit**

```bash
git add bin/farm lib/ tests/lib-smoke.sh
git commit -m "refactor(farm): split bin/farm into sourced lib modules

Pure move, no behavior change. bin/farm keeps shell options, symlink-resolved
lib sourcing, usage, and dispatch; everything else moves to lib/. The sourcing
loop tolerates modules that do not exist yet so state/ui/capture can land
later without touching it.

tests/lib-smoke.sh guards the property the split risks: bin/farm must resolve
its own lib/ through a symlink, since ~/.claude/skills/simulator-farm is one."
```

---

### Task 2: `farm tag` — device state annotations

Tags are how an agent learns "this device has a live AniList session" without launching the app and navigating to a Profile tab. Storage primitives live in `lib/common.sh` (because `status` renders them); the command lives in `lib/state.sh`.

**Files:**
- Create: `lib/state.sh`, `tests/tag-smoke.sh`
- Modify: `lib/common.sh` (tag helpers, `emit_device_json`, `print_device_row`, `instance_of`), `lib/lifecycle.sh` (`cmd_rm`, `cmd_clean`, `cmd_reset` delete tag files; `cmd_status` header), `bin/farm` (dispatch `tag`), `tests/farm-args-smoke.sh`
- Test: `tests/tag-smoke.sh`, `tests/farm-args-smoke.sh`

**Interfaces:**
- Consumes: `resolve_or_die`, `require_instance`, `instance_of`, `udid_for`, `FARM_SET` from Task 1.
- Produces: `tags_dir()`, `tags_file(udid) → path`, `tags_read(udid) → JSON object on stdout`, `tags_flat(udid) → "k=v,k=v" or "—"`, `tags_delete(udid)`, `instance_of_in_farm(farm, name) → instance`, and `cmd_tag`. `farm status --json` gains `.devices[].tags` as an object, `{}` when unset. Task 3 relies on `tags_file` and on `instance_of_in_farm`.

- [ ] **Step 1: Write the failing fast test**

Append to `tests/farm-args-smoke.sh`, immediately before the `# cleanup:` line at the end:

```bash
# --- Task 2 checks: tag argument handling ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tag iphone-2
check_contains "tag on missing device refused" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tag bogusrole authed=x
check_contains "tag unknown role lists catalog" "catalog: iphone ipad small"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tag
check_contains "tag with no target shows usage" "usage: farm tag"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `./tests/farm-args-smoke.sh`
Expected: FAIL — the first two report `farm: unknown command` style output from `usage()` rather than the expected substrings, and the third fails the same way.

- [ ] **Step 3: Add tag storage helpers to `lib/common.sh`**

Add after `resolve_or_die`:

```bash
# --- tags: free-form per-device annotations, keyed by UDID -------------------
# Keyed by UDID, not name, so a clone copies state explicitly (see farm clone)
# rather than inheriting whatever a reused name used to mean.

tags_dir()  { echo "$FARM_SET/.tags"; }
tags_file() { echo "$FARM_SET/.tags/$1.json"; }   # $1 = udid

tags_read() {   # $1 = udid → JSON object on stdout; {} when unset or unknown
  local f
  [ -n "$1" ] || { echo '{}'; return 0; }
  f=$(tags_file "$1")
  if [ -f "$f" ]; then cat "$f"; else echo '{}'; fi
}

tags_flat() {   # $1 = udid → "k=v,k=v" for the table, or "—" when empty
  local s
  s=$(tags_read "$1" | jq -r 'to_entries | map("\(.key)=\(.value)") | join(",")')
  if [ -n "$s" ]; then echo "$s"; else echo "—"; fi
}

tags_delete() { [ -n "$1" ] && rm -f "$(tags_file "$1")"; return 0; }   # $1 = udid
```

- [ ] **Step 4: Generalize `instance_of` and surface tags in `status`**

Replace `instance_of` in `lib/common.sh` with:

```bash
instance_of_in_farm() {                  # $1 = farm, $2 = full name or instance
  local t="$2"
  case "$t" in "$1"-*) t="${t#"$1"-}" ;; esac
  echo "$t"
}

instance_of() { instance_of_in_farm "$FARM" "$1"; }   # full name or instance → instance
```

Replace `emit_device_json`:

```bash
emit_device_json() {   # $1 = instance, $2 = tier
  local u; u=$(udid_for "$1")
  jq -nc --arg inst "$1" --arg tier "$2" --arg role "$(role_of "$1")" \
    --arg name "$(name_for "$1")" --arg udid "$u" \
    --arg state "$(state_for "$1")" \
    --argjson tags "$(tags_read "$u")" \
    '{instance:$inst, role:$role, tier:$tier, name:$name,
      udid:(if $udid=="" then null else $udid end),
      state:(if $state=="" then "missing" else $state end),
      tags:$tags}'
}
```

Replace `print_device_row`:

```bash
print_device_row() {   # $1 = instance, $2 = tier
  local u s; u=$(udid_for "$1"); s=$(state_for "$1")
  printf '%-12s %-10s %-22s %-38s %-10s %s\n' \
    "$1" "$2" "$(name_for "$1")" "${u:-—}" "${s:-missing}" "$(tags_flat "$u")"
}
```

- [ ] **Step 5: Create `lib/state.sh` with `cmd_tag`**

```bash
# state.sh — device state: tags and cloning. Sourced by bin/farm.
# Sourced, never executed: no shebang, no `set -euo pipefail`.

cmd_tag() {
  [ $# -ge 1 ] || { echo "usage: farm tag <target> [k=v…] [--rm <key>]" >&2; exit 1; }
  local target="$1"; shift
  local inst; inst=$(instance_of "$target")
  require_instance "$inst"
  local u; u=$(resolve_or_die "$inst")

  if [ $# -eq 0 ]; then tags_read "$u"; return 0; fi

  local json k v
  json=$(tags_read "$u")
  while [ $# -gt 0 ]; do
    case "$1" in
      --rm)
        [ $# -ge 2 ] || { echo "farm: --rm needs a key" >&2; exit 1; }
        json=$(printf '%s' "$json" | jq --arg k "$2" 'del(.[$k])')
        shift 2 ;;
      *=*)
        k="${1%%=*}"; v="${1#*=}"
        case "$k" in
          ""|[!a-z]*|*[!a-z0-9_-]*)
            echo "farm: invalid tag key '$k' (must match ^[a-z][a-z0-9_-]*\$)" >&2; exit 1 ;;
        esac
        json=$(printf '%s' "$json" | jq --arg k "$k" --arg v "$v" '.[$k]=$v')
        shift ;;
      *)
        echo "farm: bad tag argument '$1' (want k=v or --rm <key>)" >&2; exit 1 ;;
    esac
  done

  mkdir -p "$(tags_dir)"
  printf '%s\n' "$json" > "$(tags_file "$u")"
  printf '%s\n' "$json"
}
```

- [ ] **Step 6: Delete tag files when devices die**

In `lib/lifecycle.sh`, `cmd_rm` — after the existing `simctl delete "$u"`, add `tags_delete "$u"`.

In `cmd_clean` — after the existing `simctl delete "$udid"`, add `tags_delete "$udid"`.

In `cmd_reset` — after `simctl delete all`, add `rm -rf "$FARM_SET/.tags"`.

In `cmd_status`'s non-JSON branch, widen the header so the new column is labelled. Add this line immediately after the `echo "farm '$FARM' — baguette $ver — set: $FARM_SET"` line:

```bash
    printf '%-12s %-10s %-22s %-38s %-10s %s\n' INSTANCE TIER NAME UDID STATE TAGS
```

- [ ] **Step 7: Wire dispatch**

In `bin/farm`'s `usage()` heredoc, add after the `rm` line:

```
  tag <target> [k=v…] [--rm <k>]  read or set device tags (authed=…, dead=…, owner=…)
```

In the dispatch `case`, add after `rm)`:

```bash
  tag)       cmd_tag "$@" ;;
```

- [ ] **Step 8: Run the fast tests**

Run: `./tests/farm-args-smoke.sh && ./tests/lib-smoke.sh`
Expected: both `ALL OK`.

- [ ] **Step 9: Write the opt-in device test**

Create `tests/tag-smoke.sh`:

```bash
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
```

`chmod +x tests/tag-smoke.sh`

- [ ] **Step 10: Run the device test**

Run: `./tests/tag-smoke.sh`
Expected: `tag-smoke: ALL OK`. Takes about a minute and creates one real simulator in farm `tagsmoke`.

- [ ] **Step 11: Commit**

```bash
git add lib/ bin/farm tests/tag-smoke.sh tests/farm-args-smoke.sh
git commit -m "feat(farm): device tags surfaced in status

farm tag <target> [k=v…] [--rm <key>] stores free-form annotations per UDID
under \$FARM_SET/.tags, surfaced as .devices[].tags in status --json and as a
column in the table. Keyed by UDID so a clone copies state explicitly.

This replaces the launch-the-app-and-check round trip agents were paying to
learn whether their device had a live session: whoever provisions the device
records the fact once (authed=anilist), and every agent reads it from the JSON
it already parses for UDIDs."
```

---

### Task 3: `farm clone` — duplicate a device with its keychain

The spec's headline change. `simctl clone` preserves the keychain database byte-identically and accepts a destination device set, so an authed device can be duplicated in ~3 s, including into another farm.

**Files:**
- Modify: `lib/state.sh` (`cmd_clone`), `lib/common.sh` (`udid_in_set`), `bin/farm` (dispatch), `tests/farm-args-smoke.sh`
- Test: `tests/clone-smoke.sh` (create)

**Interfaces:**
- Consumes: `tags_file`, `instance_of_in_farm` (Task 2); `resolve_or_die`, `require_instance`, `role_of`, `is_standing`, `state_for`, `devicetype_for`, `FARMS_ROOT`, `FARM_SET` (Task 1).
- Produces: `udid_in_set(set_path, full_device_name) → udid or empty`, `cmd_clone`, and `clone_cleanup` (an `EXIT` trap handler). No later task consumes these.

- [ ] **Step 1: Write the failing fast test**

Append to `tests/farm-args-smoke.sh`, before the `# cleanup:` line:

```bash
# --- Task 3 checks: clone argument handling ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" clone
check_contains "clone with no source shows usage" "usage: farm clone"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" clone iphone
check_contains "clone of a missing source refused" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" clone iphone --to 'Bad_Farm'
check_contains "clone rejects an invalid destination farm" "invalid farm name"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" clone iphone --as
check_contains "clone --as with no value refused" "needs an instance"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" clone iphone --bogus
check_contains "clone rejects unknown options" "unknown clone option"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `./tests/farm-args-smoke.sh`
Expected: FAIL on all five — `clone` is not a command yet, so `usage()` runs and none of the substrings appear.

Note the ordering these tests pin down: the destination farm name and the option syntax are validated **before** the source device is resolved for `--to`/`--bogus`, but `clone iphone` alone must fail on the missing source. Implement the argument loop first, then resolve.

- [ ] **Step 3: Add `udid_in_set` to `lib/common.sh`**

Add after `all_devices_tsv`:

```bash
udid_in_set() {   # $1 = device set path, $2 = full device name → udid or empty
  # Intentionally bypasses the simctl() wrapper (scoped to $FARM_SET): clone
  # has to look into a DESTINATION farm's set, which by definition is not ours.
  xcrun simctl --set "$1" list devices -j 2>/dev/null \
    | jq -r --arg n "$2" '[.devices[][] | select(.name == $n) | .udid] | first // empty' || true
}
```

- [ ] **Step 4: Implement `cmd_clone` in `lib/state.sh`**

```bash
# Set by cmd_clone for the EXIT trap below. The trap is what guarantees the
# source comes back up even if the clone itself fails partway.
_CLONE_LOCK="" _CLONE_SRC_INST="" _CLONE_SRC_UDID="" _CLONE_SRC_STATE=""

clone_cleanup() {
  if [ "$_CLONE_SRC_STATE" = "Booted" ] && [ -n "$_CLONE_SRC_INST" ] \
     && [ "$(state_for "$_CLONE_SRC_INST")" != "Booted" ]; then
    echo "farm: restoring source $_CLONE_SRC_INST to Booted…" >&2
    baguette boot --udid "$_CLONE_SRC_UDID" --device-set "$FARM_SET" >&2 || true
  fi
  [ -n "$_CLONE_LOCK" ] && rmdir "$_CLONE_LOCK" 2>/dev/null
  return 0
}

cmd_clone() {
  [ $# -ge 1 ] || { echo "usage: farm clone <source> [--as <instance>] [--to <farm>] [--no-boot]" >&2; exit 1; }
  local source="$1"; shift
  local as="" to="" boot=1
  while [ $# -gt 0 ]; do
    case "$1" in
      --as)      [ $# -ge 2 ] || { echo "farm: --as needs an instance" >&2; exit 1; }; as="$2"; shift 2 ;;
      --to)      [ $# -ge 2 ] || { echo "farm: --to needs a farm name" >&2; exit 1; }; to="$2"; shift 2 ;;
      --no-boot) boot=0; shift ;;
      *) echo "farm: unknown clone option '$1'" >&2; exit 1 ;;
    esac
  done

  local dst_farm="${to:-$FARM}"
  case "$dst_farm" in
    ""|-*|*[!a-z0-9-]*)
      echo "farm: invalid farm name '$dst_farm' (must match ^[a-z0-9][a-z0-9-]*\$)" >&2; exit 1 ;;
  esac
  local dst_set="$FARMS_ROOT/$dst_farm"

  local src_inst; src_inst=$(instance_of "$source")
  require_instance "$src_inst"
  local src_udid; src_udid=$(resolve_or_die "$src_inst")
  local role; role=$(role_of "$src_inst")

  mkdir -p "$dst_set"
  if [ -z "$(udid_in_set "$dst_set" "$dst_farm-${STANDING[0]}")" ]; then
    echo "farm: warning — standing matrix not created in farm '$dst_farm' (run 'FARM=$dst_farm farm up'); is '$dst_farm' the farm you meant?" >&2
  fi

  # Take the destination farm's add-lock: the free-slot scan below and
  # `farm add` in that farm are both non-atomic and would race onto one slot.
  _CLONE_LOCK="$dst_set/.add.lock"
  local tries=0
  until mkdir "$_CLONE_LOCK" 2>/dev/null; do
    tries=$((tries + 1))
    if [ "$tries" -ge 60 ]; then
      echo "farm: timed out waiting for the add-lock at $_CLONE_LOCK — if no 'farm" >&2
      echo "      add' or 'farm clone' is running in farm '$dst_farm', clear it with:" >&2
      echo "      rmdir '$_CLONE_LOCK'" >&2
      _CLONE_LOCK=""   # not ours; do not remove it in the trap
      exit 3
    fi
    sleep 0.5
  done
  _CLONE_SRC_INST="$src_inst"; _CLONE_SRC_UDID="$src_udid"
  _CLONE_SRC_STATE=$(state_for "$src_inst")
  trap clone_cleanup EXIT

  local dst_inst
  if [ -n "$as" ]; then
    dst_inst=$(instance_of_in_farm "$dst_farm" "$as")
    require_instance "$dst_inst"
    if [ -n "$(udid_in_set "$dst_set" "$dst_farm-$dst_inst")" ]; then
      echo "farm: '$dst_inst' already exists in farm '$dst_farm'." >&2
      echo "      farm clone never deletes a device. Free the slot first:" >&2
      if is_standing "$dst_inst"; then
        echo "        FARM=$dst_farm farm rm --standing $dst_inst" >&2
      else
        echo "        FARM=$dst_farm farm rm $dst_inst" >&2
      fi
      exit 1
    fi
  else
    local k=2
    while [ -n "$(udid_in_set "$dst_set" "$dst_farm-$role-$k")" ]; do k=$((k + 1)); done
    dst_inst="$role-$k"
  fi

  if [ "$_CLONE_SRC_STATE" = "Booted" ]; then
    echo "farm: shutting down source $src_inst — simctl cannot clone a booted device; it will be re-booted afterward" >&2
    simctl shutdown "$src_udid" 2>/dev/null || true
  fi

  local new_udid
  if [ "$dst_set" = "$FARM_SET" ]; then
    new_udid=$(simctl clone "$src_udid" "$dst_farm-$dst_inst") \
      || { echo "farm: clone failed" >&2; exit 1; }
  else
    # Intentionally bypasses the simctl() wrapper on the third argument: it is
    # the DESTINATION device set, which by definition is not $FARM_SET.
    new_udid=$(xcrun simctl --set "$FARM_SET" clone "$src_udid" "$dst_farm-$dst_inst" "$dst_set") \
      || { echo "farm: clone failed" >&2; exit 1; }
  fi
  echo "cloned $src_inst → $dst_farm-$dst_inst ($new_udid)" >&2

  # Tags describe the state, and the state is what we just copied.
  local srcf; srcf=$(tags_file "$src_udid")
  if [ -f "$srcf" ]; then
    mkdir -p "$dst_set/.tags"
    cp "$srcf" "$dst_set/.tags/$new_udid.json"
  fi

  if [ "$boot" -eq 1 ]; then
    baguette boot --udid "$new_udid" --device-set "$dst_set" >&2
  fi

  jq -nc --arg inst "$dst_inst" --arg role "$role" --arg farm "$dst_farm" \
    --arg name "$dst_farm-$dst_inst" --arg udid "$new_udid" \
    '{instance:$inst, role:$role, farm:$farm, name:$name, udid:$udid}'
}
```

- [ ] **Step 5: Wire dispatch**

In `usage()`, after the `tag` line:

```
  clone <src> [--as <inst>] [--to <farm>] [--no-boot]
                                  copy a device (keychain included) to a new instance or farm
```

In the dispatch `case`, after `tag)`:

```bash
  clone)     cmd_clone "$@" ;;
```

- [ ] **Step 6: Run the fast tests**

Run: `./tests/farm-args-smoke.sh && ./tests/lib-smoke.sh`
Expected: both `ALL OK`.

- [ ] **Step 7: Write the opt-in device test**

Create `tests/clone-smoke.sh`:

```bash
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
```

`chmod +x tests/clone-smoke.sh`

- [ ] **Step 8: Run the device test**

Run: `./tests/clone-smoke.sh`
Expected: `clone-smoke: ALL OK`. Takes about 3 minutes.

If check 4 fails, the `EXIT` trap is not firing before the shell exits — verify `trap clone_cleanup EXIT` is set *after* `_CLONE_SRC_STATE` is assigned, and that no `exit` path runs before it.

- [ ] **Step 9: Commit**

```bash
git add lib/ bin/farm tests/clone-smoke.sh tests/farm-args-smoke.sh
git commit -m "feat(farm): farm clone copies a device with its keychain

simctl clone preserves the keychain database byte-identically and accepts a
destination device set, so an authed device can be duplicated in ~3s (APFS
copy-on-write), including into another farm. Tags travel with the clone.

Clones default to the next free ephemeral slot, so they inherit the existing
cleanup contract. The command never deletes a device: an occupied --as target
is refused outright and the error names the two-step instead.

Because simctl refuses a booted source, the command shuts it down and restores
it from an EXIT trap, so a clone that fails partway still leaves the source up.

This is the answer to the auth wall both handoff sessions hit: a sign-out test
runs on a clone, and an auth-dead standing device is restorable from a template
in another farm."
```

---

### Task 4: `farm rm --standing` — the delete half of the two-step

**Files:**
- Modify: `lib/lifecycle.sh` (`cmd_rm`), `bin/farm` (usage), `tests/farm-args-smoke.sh`
- Test: `tests/rm-standing-smoke.sh` (create)

**Interfaces:**
- Consumes: `is_standing`, `instance_of`, `require_instance`, `udid_for`, `tags_delete`.
- Produces: no new functions. `cmd_rm` gains a leading `--standing` flag.

- [ ] **Step 1: Write the failing fast test**

Append to `tests/farm-args-smoke.sh`, before the `# cleanup:` line:

```bash
# --- Task 4 checks: rm --standing guard rails ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" rm iphone
check_contains "bare rm of a standing device still refuses" "refusing to rm standing"
check_contains "refusal names the --standing escape hatch" "\-\-standing"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" rm --standing
check_contains "--standing with no instance refused" "exactly one instance"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" rm --standing iphone ipad
check_contains "--standing with two instances refused" "exactly one instance"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" rm --standing iphone-2
check_contains "--standing on an ephemeral refused" "not a standing device"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `./tests/farm-args-smoke.sh`
Expected: FAIL on four of the five. The existing bare-`rm` refusal still passes, but "refusal names the --standing escape hatch" fails because the current message points at `farm reset` only.

- [ ] **Step 3: Implement**

Replace `cmd_rm` in `lib/lifecycle.sh`:

```bash
cmd_rm() {
  local standing=0
  if [ "${1:-}" = "--standing" ]; then standing=1; shift; fi

  if [ "$standing" -eq 1 ] && [ $# -ne 1 ]; then
    echo "farm: --standing takes exactly one instance — it destroys a standing" >&2
    echo "      device, so name it explicitly." >&2
    exit 1
  fi
  [ $# -ge 1 ] || { echo "usage: farm rm <instance…>   |   farm rm --standing <instance>" >&2; exit 1; }

  local t inst u
  for t in "$@"; do
    inst=$(instance_of "$t")
    require_instance "$inst"
    if is_standing "$inst"; then
      if [ "$standing" -eq 0 ]; then
        echo "farm: refusing to rm standing device '$inst' — pass --standing to destroy" >&2
        echo "      it (then 'farm clone' or 'farm up' to refill the slot), or use" >&2
        echo "      'farm reset' to empty the whole set." >&2
        exit 1
      fi
    elif [ "$standing" -eq 1 ]; then
      echo "farm: '$inst' is not a standing device — drop --standing" >&2
      exit 1
    fi
    u=$(udid_for "$inst")
    [ -n "$u" ] || { echo "farm: no device '$inst' in farm '$FARM'" >&2; exit 1; }
    simctl shutdown "$u" 2>/dev/null || true
    simctl delete "$u"
    tags_delete "$u"
    echo "deleted $inst ($u)" >&2
  done
}
```

Note the added `require_instance "$inst"` in the loop: the old code only validated the role for non-standing instances, so `farm rm bogusrole-2` reached the UDID lookup and reported "no device" instead of "unknown role".

- [ ] **Step 4: Update usage**

In `bin/farm`'s `usage()`, replace the `rm` line:

```
  rm <instance…>                  shutdown + delete ephemerals
  rm --standing <instance>        destroy ONE standing device (orchestrator only)
```

- [ ] **Step 5: Run the fast tests**

Run: `./tests/farm-args-smoke.sh && ./tests/lib-smoke.sh`
Expected: both `ALL OK`.

- [ ] **Step 6: Write the opt-in device test**

Create `tests/rm-standing-smoke.sh`:

```bash
#!/bin/bash
# rm-standing-smoke.sh — OPT-IN: creates real simulators (~3 minutes, ~4 GB
# transient disk) in two throwaway farms, then deletes both.
# Verifies the free-the-slot-then-clone two-step end to end.
set -uo pipefail

FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
SRC_FARM="rmssrc"
DST_FARM="rmsdst"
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

# A template farm with one authed-ish standing small, and a destination farm
# whose standing small is about to be declared dead.
mkdir -p "$SRC_SET" "$DST_SET"
src_udid=$(xcrun simctl --set "$SRC_SET" create "$SRC_FARM-small" \
  com.apple.CoreSimulator.SimDeviceType.iPhone-16e \
  com.apple.CoreSimulator.SimRuntime.iOS-26-5)
[ -n "$src_udid" ]
check "template standing small created" $?
FARM="$SRC_FARM" "$FARM_BIN" tag small authed=testsvc >/dev/null
check "template tagged" $?

dst_udid=$(xcrun simctl --set "$DST_SET" create "$DST_FARM-small" \
  com.apple.CoreSimulator.SimDeviceType.iPhone-16e \
  com.apple.CoreSimulator.SimRuntime.iOS-26-5)
[ -n "$dst_udid" ]
check "destination standing small created" $?

# 1. A bare rm still refuses, even though the device exists.
FARM="$DST_FARM" "$FARM_BIN" rm small >/dev/null 2>&1
[ $? -ne 0 ]
check "bare rm refuses an existing standing device" $?
[ -n "$(xcrun simctl --set "$DST_SET" list devices -j | jq -r --arg n "$DST_FARM-small" '[.devices[][]|select(.name==$n)]|length|select(.>0)')" ]
check "refused rm left the device alive" $?

# 2. clone into the occupied slot is refused.
FARM="$SRC_FARM" "$FARM_BIN" clone small --as small --to "$DST_FARM" >/dev/null 2>&1
[ $? -ne 0 ]
check "clone into an occupied standing slot refused" $?

# 3. The two-step: free the slot, then clone into it.
FARM="$DST_FARM" "$FARM_BIN" rm --standing small >/dev/null 2>&1
check "rm --standing destroys the standing device" $?
[ -z "$(xcrun simctl --set "$DST_SET" list devices -j | jq -r --arg n "$DST_FARM-small" '.devices[][]|select(.name==$n)|.udid')" ]
check "slot is now free" $?

out=$(FARM="$SRC_FARM" "$FARM_BIN" clone small --as small --to "$DST_FARM" --no-boot 2>/dev/null)
printf '%s' "$out" | jq -e '.instance == "small"' >/dev/null
check "clone refills the standing slot" $?
new_udid=$(printf '%s' "$out" | jq -r '.udid')

FARM="$DST_FARM" "$FARM_BIN" tag small | jq -e '.authed == "testsvc"' >/dev/null
check "restored standing device carries the template's tags" $?

[ "$new_udid" != "$dst_udid" ]
check "restored device is a genuinely new UDID" $?

echo
if [ "$fails" -eq 0 ]; then echo "rm-standing-smoke: ALL OK"; else
  echo "rm-standing-smoke: $fails FAILURE(S)"; exit 1; fi
```

`chmod +x tests/rm-standing-smoke.sh`

- [ ] **Step 7: Run the device test**

Run: `./tests/rm-standing-smoke.sh`
Expected: `rm-standing-smoke: ALL OK`. Takes about 3 minutes.

- [ ] **Step 8: Commit**

```bash
git add lib/lifecycle.sh bin/farm tests/rm-standing-smoke.sh tests/farm-args-smoke.sh
git commit -m "feat(farm): farm rm --standing destroys one standing device

The delete half of the free-the-slot-then-clone two-step. Requires an explicit
instance, never fires from a bare farm rm, and refuses a non-standing target.
The flag names the protection being overridden rather than reading as 'push
past whatever error appeared', so it cannot be typed reflexively.

Orchestrator-only: it can destroy a device another agent is driving, so the
agent contract forbids it (Task 11).

Also tightens cmd_rm to validate the role for standing instances too, which the
old early-refusal path skipped."
```

---

### Task 5: Documentation — the code-independent half

Everything here corrects a claim or states a rule that needed no new command. It is the highest value-per-risk work in the plan and does not depend on Tasks 6–10.

**Constraint for this task: do not name a command or flag that does not exist yet.** `clone`, `tag`, and `rm --standing` are fair game (Tasks 2–4 shipped them). `ui`, `reset-ui`, `record`, `launch --fresh`, and `tap --verify` are NOT — they land in Tasks 6–9, and Task 11 comes back to upgrade the wording here once they do. A skill that advertises a flag `bin/farm` does not have is worse than one that says nothing.

**Files:**
- Create: `docs/upstream/07-stream-emits-no-frames.md`, `docs/findings/2026-08-24-farm-latency-and-clone.md`
- Modify: `skills/simulator-farm/SKILL.md`, `skills/simulator-farm/references/recipes.md`, `docs/upstream/README.md`

**Interfaces:**
- Consumes: nothing. Produces: nothing consumed by later tasks.

- [ ] **Step 1: Verify every claim before writing it down**

These commands establish the facts this task documents. Run them and confirm the stated output; do not write a claim whose command disagrees.

```bash
baguette --version                          # expect 0.1.85
baguette --help | grep -c ' launch '        # expect 0 — there is no launch subcommand
baguette install --help | head -3           # expect a POSITIONAL <path>, not --path
xcrun simctl ui | grep -cE '^    reduce'    # expect 0 — no Reduce Motion option
which timeout                               # expect: not found
which ffmpeg                                # expect: /opt/homebrew/bin/ffmpeg
```

- [ ] **Step 2: Add the hard-rules block to `SKILL.md`**

Insert immediately after the `# Simulator Farm` intro paragraph, before `## Session flow`:

```markdown
## Hard rules — read these before planning anything

- **Do not rotate.** Post-rotation observation is untrustworthy on this build;
  a rotation-dependent check can only be COULD-NOT-TEST. Full signature in
  `## Rotation` below. Design the check around rotation from the start.
- **`xcodebuild` cannot target farm-set devices.** They never appear in
  `-showdestinations`. Unit tests run on a DEFAULT-set simulator; farm devices
  install and launch prebuilt products only. Agents keep trying this.
- **Any check that destroys app auth or state runs on a clone or an ephemeral,
  never on a standing role.** `farm clone <role>` copies a device with its
  keychain in ~3s; `farm add <role>` makes a pristine one. A sign-out test on a
  standing device cost one session every signed-in check it had left, because
  re-auth was a human-only web form.
- **`farm install` and `farm launch` ARE sanctioned `simctl` wrappers.** The
  "no raw simctl" rule is about device LIFECYCLE — `create`, `delete`, `erase`,
  `shutdown`. Installing and launching apps through `farm` is the intended path.
- **A plain `farm launch` against a running app does not restart it.** It is a
  no-op that leaves the previous screen up, so a setting you just changed can
  look like it never applied. `farm terminate <bundle-id>` first when you need
  a clean process.
```

- [ ] **Step 3: Add the new driving rules to `SKILL.md`**

Append these bullets to the `## Driving rules` list:

```markdown
- **There is no `timeout(1)` binary on macOS.** Prompt-level `timeout 540 …`
  advice fails, and an agent discovered that the hard way. Bound every farm and
  `xcodebuild` call with your harness's own per-call tool timeout, and write
  your report progressively so a stall leaves diagnosable evidence rather than
  600 seconds of silence followed by a watchdog kill.
- **A "Busy / failed preflight checks" launch failure gets one plain retry**
  before you diagnose anything. Seen once, cleared on retry.
- **Reading state is not free.** Measured per-call: `baguette screenshot`
  ~300 ms, `tap` ~340 ms, `describe-ui` ~1.8 s. A verified `farm tap` spends
  ~3.6 s in describe-ui alone, before any retry.
- **A tap followed by a screenshot cannot sample a transition under ~600 ms.**
  Two processes, ~300 ms of connect latency each; a 300 ms morph is over before
  the second one attaches. Mid-transition evidence needs a recording and frame
  extraction — never a hopefully-timed screenshot.
```

- [ ] **Step 4: Correct the two false claims in `SKILL.md`**

In `## Animation checks`, replace the sentence beginning "For timed gesture sequences use `baguette input`" with:

```markdown
For timed gesture sequences use `baguette input` (newline-delimited JSON) —
separate CLI invocations add startup jitter that smears timing.

Note: `baguette stream` looks like the right tool for single-frame capture and
is NOT — at 0.1.85 it emits its multipart header and then zero frames. See
`docs/upstream/07-stream-emits-no-frames.md`.
```

In `## Machine-wide state`, append:

```markdown
- Accessibility UI settings are per-device, NOT machine-wide: appearance,
  content size, increase contrast, and Reduce Motion affect only the device you
  set them on, and all four propagate to a RUNNING app with no relaunch
  (verified: a Settings row went 28pt → 96pt on a content-size change, and the
  Reduce Motion toggle flipped live in the foregrounded app). If a setting
  appears not to have applied, suspect a stale screen from a no-op `launch`
  before suspecting preference caching.
```

- [ ] **Step 5: Add the recipes**

Append to `skills/simulator-farm/references/recipes.md`, under `## Known-good interaction recipes`:

```markdown
**Typing into a system `.searchable` bar:** tap the collapsed search field,
wait ~1s for the keyboard, then `baguette type --udid $U --device-set … --text
"your query"`. Do NOT drive it per-character through `baguette input` — one
session burned several attempts rediscovering that a naive single call typed
nothing, when `baguette type` (and `baguette paste`, for non-ASCII) have
existed all along. `type` rejects non-ASCII and dead-key characters; use
`paste` for those.

**Cloning an authed device before a destructive pass:** any check that signs
out, wipes state, or reinstalls runs on a copy.

```
FARM=glass farm clone iphone            # → glass-iphone-2, keychain included
FARM=glass farm tag iphone-2 owner=task9
… run the destructive check on iphone-2 …
FARM=glass farm rm iphone-2
```

The clone shuts the source down for ~3s and re-boots it — expect a brief blip
if a human is watching that device in `farm serve`.

**Restoring an auth-dead standing device from another farm's template:**

```
FARM=glass  farm rm --standing iphone
FARM=bakery farm clone iphone --as iphone --to glass
```

Orchestrator-only. `farm clone` never deletes anything, so freeing the slot is
a deliberate separate act.

**Toggling Reduce Motion.** `simctl ui` has no Reduce Motion option; this pair
does the job and propagates live to a running app:

```
xcrun simctl --set "$SET" spawn $U defaults write com.apple.Accessibility ReduceMotionEnabled -bool true
xcrun simctl --set "$SET" spawn $U notifyutil -p com.apple.Accessibility.ReduceMotionEnabledChanged
```

Static screenshots under-prove motion claims regardless — "no spring overshoot"
is not visible in a still. Use the inspecting-ios-simulator-animations skill for
motion assertions, and report a screenshot-only motion check as qualitative.
```

Append a new section to `recipes.md`:

```markdown
## Choosing verification fixtures

**Pick fixtures by PROPERTY at run time, never by hardcoded ID.** Live data
drifts under you: inside 48 hours of one plan being written, Chainsaw Man went
FINISHED (215+ → 232 chapters), Frieren finished airing, and Cowboy Bebop's
display title shortened below the 3-line threshold a test depended on. Three
fixture IDs, three drifts, each costing an agent a discovery loop.

Write the brief as "a currently-airing title", "a finished title with a title
long enough to wrap to 3 lines" — then find one through Discover or Search at
the start of the pass and report which one you used. The property is the
requirement; the ID is an implementation detail with an expiry date.

## Environmental limits (not bugs — do not debug these)

- **WKWebView media playback does not complete headlessly.** YouTube embeds
  never reach playback on the farm even with host network confirmed reachable
  and an app-side origin fix in place. The farm can verify wiring and fallback
  UI; a playback claim needs a physical device. Report it COULD-NOT-TEST, not
  FAIL.
- **Share-sheet consumers are thin on the simulator image.** There is no Notes
  app, so "share to Notes and confirm the PNG and URL land" degrades to the
  Print previewer — which shows the PNG but leaves the URL payload
  unverifiable. Check what the share sheet actually offers before writing a
  check that depends on a specific target.
- **AX/HID fatigue after ~20 minutes** of continuous driving on one device: see
  the entry under `## Session hygiene`.
```

- [ ] **Step 6: Write the upstream finding**

Create `docs/upstream/07-stream-emits-no-frames.md`:

```markdown
# `baguette stream` emits no frames (0.1.85)

**Status:** reproduced 2026-08-24, iOS 26.5 runtime, Xcode 26.5, baguette 0.1.85.

`baguette stream` writes its `multipart/x-mixed-replace; boundary=frame` HTTP
header to stdout and then nothing. No JPEG SOI marker (`FF D8 FF`) ever
appears.

## Reproduction

```bash
SET=/tmp/spikeset
U=$(xcrun simctl --set "$SET" list devices -j | jq -r '.devices[][][0].udid')
baguette stream --udid "$U" --device-set "$SET" --format mjpeg --fps 30 --scale 2 > out.mjpeg &
SP=$!
sleep 1
baguette press --udid "$U" --device-set "$SET" --button swipe-to-app-switcher
sleep 1.5
baguette press --udid "$U" --device-set "$SET" --button swipe-to-home
sleep 1.5
kill -INT $SP
wc -c out.mjpeg     # 76 bytes: the header, nothing else
```

## What was ruled out

- **Not a static screen.** The presses genuinely changed the framebuffer:
  `baguette screenshot` before and after the same `swipe-to-app-switcher`
  returned different md5s.
- **Not a missing stdin start command.** `--help` says the subcommand "Reads
  runtime config commands from stdin". Feeding `start` and `{"type":"start"}`
  both produced `[baguette] control: invalid line …` on stderr; feeding
  `{"command":"start"}` was accepted silently — so the control protocol is
  `{"command":…}`-shaped and the line was well-formed. Frame output was zero in
  all three cases.
- **Not fps- or scale-specific.** Reproduced at `--fps 30 --scale 2` and
  `--fps 20 --scale 4`.
- `baguette serve` streams to the browser successfully on the same devices, so
  the underlying framebuffer path works; the standalone subcommand does not.

## Why it matters here

`stream` is the natural backend for mid-transition capture: one process, no
per-frame connect latency, and no host-level lock. Measured alternatives are
worse — a separate `screenshot` process costs ~300 ms to attach, so a tap and a
screenshot cannot bracket a 300 ms animation, and `simctl io recordVideo` takes
a host-wide lock that is not farm-scoped.

Until this is fixed, the farm's recording wrapper has to drive `simctl io
recordVideo` instead, and carry its own pidfile discipline to make that
host-wide lock safe to share. If `stream` starts producing frames, that wrapper
can switch backends behind an unchanged interface.
```

Add a line for it in `docs/upstream/README.md`, matching that file's existing format.

- [ ] **Step 7: Write the findings document**

Create `docs/findings/2026-08-24-farm-latency-and-clone.md`:

```markdown
# Farm latency floor and `simctl clone` behavior

Probed 2026-08-24 on a throwaway device set. iPhone 16e / iOS 26.5,
Xcode 26.5, baguette 0.1.85, Apple silicon.

## Per-call latency

Wall clock per invocation, measured over repeated calls on one booted device
with SpringBoard idle:

| Call | Median | Notes |
|---|---|---|
| `baguette --version` | ~45 ms | Process startup floor. |
| `baguette screenshot --scale 2` | ~300 ms | 284–314 ms over 5 calls. |
| `baguette tap` | ~340 ms | 331–361 ms over 3 calls. |
| `baguette describe-ui` | ~1.8 s | 1737–1989 ms over 3 calls. |

Consequences:

- A verified `farm tap` (pre-snapshot + post-snapshot) spends **~3.6 s in
  `describe-ui` alone**, before any retry. Two screenshots cost ~600 ms for the
  same structural guarantee wherever pixels can answer the question — a 6x
  saving, on top of being the only option for controls the a11y tree cannot
  see.
- Startup is only ~45 ms of a screenshot's ~300 ms, so **pre-warming processes
  would not help**: the cost is attach-and-capture, not `exec`.
- **A tap followed by a screenshot cannot sample a transition under ~600 ms.**
  This is why mid-transition evidence needs a recording, not a hopeful
  screenshot.

## `simctl clone`

```
xcrun simctl clone <device> <new name> [<destination device set>]
```

- **~3 s for a ~950 MB device.** That is APFS copy-on-write, not a byte copy.
- **The keychain database is preserved byte-identically.**
  `data/Library/Keychains/keychain-2-debug.db` had the same md5 on the source,
  a same-set clone, and a cross-set clone. This is what makes an authed device
  duplicable.
- **App containers and preferences survive.** A `defaults write` marker planted
  before the clone read back correctly on the booted clone.
- **Device type and runtime are preserved** in the destination set.
- **The destination set argument works**, so farm-to-farm cloning is real.
- **The source must be Shutdown.** Cloning a booted device fails with
  `domain=com.apple.CoreSimulator.SimError, code=405: Unable to clone device in
  current state: Booted`. The shutdown also flushes the keychain WAL, which is
  what makes the copy consistent rather than merely fast.

## Reduce Motion

`simctl ui` on Xcode 26.5 offers only `appearance`, `content_size`, and
`increase_contrast` — there is no Reduce Motion option. This pair works:

```bash
xcrun simctl --set "$SET" spawn "$U" defaults write com.apple.Accessibility ReduceMotionEnabled -bool true
xcrun simctl --set "$SET" spawn "$U" notifyutil -p com.apple.Accessibility.ReduceMotionEnabledChanged
```

Verified by reading the Settings app's own toggle through `describe-ui`:
`AXCheckBox | Reduce Motion | value=1`, then `value=0` after flipping it back
**with Settings still foregrounded and never relaunched**. So it propagates
live.

## Correction: `content_size` does NOT require a relaunch

A field report claimed `simctl ui <udid> content_size` does not reach a
foregrounded app and that only `terminate` + `launch` applied it. Not
reproducible: setting `content_size accessibility-extra-large` with Settings
foregrounded took a row from **28 pt to 96 pt with no relaunch**.

The reported symptom is better explained by `simctl launch` being a **no-op
against an already-running app** — it does not restart the process, so a
"relaunch" that changed nothing left the previous screen up and the setting
looked unapplied. Terminate before launching whenever you need the app to
actually restart.

## Correction: the `exit 148` report from `baguette install`/`launch`

Not reproducible, and the reported invocations could not have worked:
`baguette launch` **does not exist** at 0.1.85, and `baguette install` takes a
**positional** path, not `--path`. Separately, `farm install` and `farm launch`
have always been `simctl` wrappers, so the skill's "no raw simctl" rule never
forbade them — the agent's hesitation was caused by our own wording, now fixed
in SKILL.md's hard-rules block.
```

- [ ] **Step 8: Verify the docs against reality one more time**

Run: `bash -c 'baguette --help | grep -q " launch " && echo "STALE: baguette gained a launch subcommand" || echo "ok: no baguette launch"'`
Expected: `ok: no baguette launch`.

Run: `grep -n 'timeout' skills/simulator-farm/SKILL.md`
Expected: only the new rule saying the binary does not exist.

- [ ] **Step 9: Commit**

```bash
git add skills/simulator-farm/ docs/upstream/ docs/findings/
git commit -m "docs(farm): hard rules, latency findings, and two corrections

Promotes the rules agents kept rediscovering to a first-screen block: no
rotation, xcodebuild cannot target farm devices, destructive state goes on a
clone or ephemeral, and farm install/launch are sanctioned simctl wrappers.

Corrects two claims from the field reports. content_size propagates live (a
row went 28pt to 96pt with no relaunch); the real trap is that simctl launch
is a no-op on a running app. The exit-148 report does not reproduce: baguette
has no launch subcommand and install takes a positional path.

Adds measured latency (screenshot ~300ms, tap ~340ms, describe-ui ~1.8s) which
is why a tap-then-screenshot cannot sample a 300ms transition, files the
baguette stream no-frames bug upstream, and replaces the per-character search
typing workaround with baguette type."
```

---

### Task 6: Launch determinism

**Files:**
- Modify: `lib/app.sh`, `bin/farm` (usage), `tests/farm-args-smoke.sh`
- Test: `tests/farm-args-smoke.sh`

**Interfaces:**
- Consumes: `targets_from_args`, `resolve_or_die`, `simctl`.
- Produces: `cmd_launch` gains a leading `--fresh` flag. `cmd_install` terminates the installed bundle on each target.

- [ ] **Step 1: Write the failing fast test**

Append to `tests/farm-args-smoke.sh`, before the `# cleanup:` line:

```bash
# --- Task 6 checks: launch determinism ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" launch --fresh com.example.x
check_contains "launch --fresh parses and reaches target resolution" "no devices in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" launch --fresh
check_contains "launch --fresh with no bundle shows usage" "usage: farm launch"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" install /nonexistent.app
check_contains "install still validates the app path first" "no .app bundle"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `./tests/farm-args-smoke.sh`
Expected: FAIL on the first two — `--fresh` is currently treated as the bundle id, so the first reports a different message and the second does not print usage.

- [ ] **Step 3: Implement**

Replace `cmd_install` in `lib/app.sh`:

```bash
cmd_install() {
  [ $# -ge 1 ] || { echo "usage: farm install <path/to/.app> [tgt…]" >&2; exit 1; }
  local app="$1"; shift
  [ -d "$app" ] || { echo "farm: no .app bundle at '$app'" >&2; exit 1; }

  # Terminate after installing so "install then launch" is deterministic:
  # simctl leaves the app running on some devices and not others, and a plain
  # launch against a running app is a no-op that leaves a stale screen up.
  local bundle=""
  bundle=$(plutil -extract CFBundleIdentifier raw "$app/Info.plist" 2>/dev/null) || bundle=""
  if [ -z "$bundle" ]; then
    echo "farm: warning — could not read CFBundleIdentifier from '$app/Info.plist';" >&2
    echo "      installing without terminating (install-then-launch is not deterministic)" >&2
  fi

  local targets; targets=$(targets_from_args "$@")
  [ -n "$targets" ] || { echo "farm: no devices in farm '$FARM' — run 'farm up'" >&2; exit 1; }
  local role u
  for role in $targets; do
    u=$(resolve_or_die "$role")
    simctl install "$u" "$app"
    if [ -n "$bundle" ]; then
      simctl terminate "$u" "$bundle" 2>/dev/null || true
    fi
    echo "installed on $role" >&2
  done
  [ -n "$bundle" ] && echo "farm: $bundle terminated on all targets — 'farm launch $bundle' now starts a fresh process" >&2
  return 0
}
```

Replace `cmd_launch`:

```bash
cmd_launch() {
  local fresh=0
  if [ "${1:-}" = "--fresh" ]; then fresh=1; shift; fi
  [ $# -ge 1 ] || { echo "usage: farm launch [--fresh] <bundle-id> [tgt…]" >&2; exit 1; }
  local bundle="$1"; shift
  local targets; targets=$(targets_from_args "$@")
  [ -n "$targets" ] || { echo "farm: no devices in farm '$FARM' — run 'farm up'" >&2; exit 1; }
  local role u
  for role in $targets; do
    u=$(resolve_or_die "$role")
    if [ "$fresh" -eq 1 ]; then
      simctl terminate "$u" "$bundle" 2>/dev/null || true
    fi
    simctl launch "$u" "$bundle" >&2
    echo "launched on $role" >&2
  done
}
```

- [ ] **Step 4: Update usage**

In `bin/farm`'s `usage()`, replace the `launch` line:

```
  launch [--fresh] <bundle-id> [tgt…]
                                  launch app; --fresh terminates first (a plain
                                  launch against a RUNNING app is a no-op)
```

- [ ] **Step 5: Run the fast tests**

Run: `./tests/farm-args-smoke.sh && ./tests/lib-smoke.sh`
Expected: both `ALL OK`.

- [ ] **Step 6: Commit**

```bash
git add lib/app.sh bin/farm tests/farm-args-smoke.sh
git commit -m "feat(farm): deterministic install-then-launch

farm install reads CFBundleIdentifier from the bundle and terminates the app on
each target after installing, so the app is always in a known state. farm launch
gains --fresh (terminate, then launch).

simctl leaves an app running after install on some devices and not others, and
a plain launch against a running app is a no-op that leaves the previous screen
up — which is what made a content_size change look like it had not applied.
Agents were re-launching defensively in every prompt to work around this."
```

---

### Task 7: `farm ui` and `farm reset-ui`

**Files:**
- Create: `lib/ui.sh`, `tests/ui-smoke.sh`
- Modify: `bin/farm` (dispatch, usage), `tests/farm-args-smoke.sh`

**Interfaces:**
- Consumes: `instance_of`, `require_instance`, `resolve_or_die`, `simctl`.
- Produces: `ui_read(udid) → JSON {appearance, content_size, increase_contrast, reduce_motion}`, `cmd_ui`, `cmd_reset_ui`. No later task consumes these.

- [ ] **Step 1: Write the failing fast test**

Append to `tests/farm-args-smoke.sh`, before the `# cleanup:` line:

```bash
# --- Task 7 checks: ui argument handling ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" ui
check_contains "ui with no target shows usage" "usage: farm ui"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" ui iphone-2
check_contains "ui on a missing device refused" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" ui iphone --appearance sideways
check_contains "ui rejects a bad appearance" "appearance must be light or dark"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" ui iphone --reduce-motion maybe
check_contains "ui rejects a bad reduce-motion value" "reduce-motion must be on or off"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" ui iphone --bogus
check_contains "ui rejects unknown options" "unknown ui option"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" reset-ui
check_contains "reset-ui with no target shows usage" "usage: farm reset-ui"
```

Note these validate flag VALUES before resolving the device, so they pass without any simulator existing. Implement the argument loop before the device lookup.

- [ ] **Step 2: Run test to verify it fails**

Run: `./tests/farm-args-smoke.sh`
Expected: FAIL on all six — neither command exists, so `usage()` runs.

- [ ] **Step 3: Create `lib/ui.sh`**

```bash
# ui.sh — per-device accessibility and appearance settings. Sourced by bin/farm.
# Sourced, never executed: no shebang, no `set -euo pipefail`.

# simctl ui on Xcode 26.5 handles appearance / content_size / increase_contrast
# but has NO Reduce Motion option. RM goes through the preference plus the
# darwin notification UIKit listens on; verified to propagate LIVE to a
# foregrounded app (docs/findings/2026-08-24-farm-latency-and-clone.md).
RM_DOMAIN="com.apple.Accessibility"
RM_KEY="ReduceMotionEnabled"
RM_NOTIFY="com.apple.Accessibility.ReduceMotionEnabledChanged"

ui_reduce_motion_set() {   # $1 = udid, $2 = true|false
  simctl spawn "$1" defaults write "$RM_DOMAIN" "$RM_KEY" -bool "$2" 2>/dev/null || return 1
  simctl spawn "$1" notifyutil -p "$RM_NOTIFY" >/dev/null 2>&1 || return 1
  return 0
}

ui_read() {   # $1 = udid → JSON on stdout
  local app cs ic rm
  app=$(simctl ui "$1" appearance 2>/dev/null | tr -d '\n')
  cs=$(simctl ui "$1" content_size 2>/dev/null | tr -d '\n')
  ic=$(simctl ui "$1" increase_contrast 2>/dev/null | tr -d '\n')
  rm=$(simctl spawn "$1" defaults read "$RM_DOMAIN" "$RM_KEY" 2>/dev/null | tr -d '\n')
  [ -n "$rm" ] || rm=0
  jq -nc --arg a "$app" --arg c "$cs" --arg i "$ic" --arg r "$rm" \
    '{appearance:$a, content_size:$c, increase_contrast:$i,
      reduce_motion:(if $r == "1" then "on" else "off" end)}'
}

cmd_ui() {
  [ $# -ge 1 ] || { echo "usage: farm ui <target> [--appearance light|dark] [--content-size <size>] [--reduce-motion on|off] [--increase-contrast on|off]" >&2; exit 1; }
  local target="$1"; shift
  local appearance="" content_size="" reduce_motion="" increase_contrast=""

  while [ $# -gt 0 ]; do
    case "$1" in
      --appearance)
        [ $# -ge 2 ] || { echo "farm: --appearance needs a value" >&2; exit 1; }
        case "$2" in light|dark) appearance="$2" ;;
          *) echo "farm: appearance must be light or dark (got '$2')" >&2; exit 1 ;; esac
        shift 2 ;;
      --content-size)
        [ $# -ge 2 ] || { echo "farm: --content-size needs a value" >&2; exit 1; }
        content_size="$2"; shift 2 ;;
      --reduce-motion)
        [ $# -ge 2 ] || { echo "farm: --reduce-motion needs a value" >&2; exit 1; }
        case "$2" in on|off) reduce_motion="$2" ;;
          *) echo "farm: reduce-motion must be on or off (got '$2')" >&2; exit 1 ;; esac
        shift 2 ;;
      --increase-contrast)
        [ $# -ge 2 ] || { echo "farm: --increase-contrast needs a value" >&2; exit 1; }
        case "$2" in on|off) increase_contrast="$2" ;;
          *) echo "farm: increase-contrast must be on or off (got '$2')" >&2; exit 1 ;; esac
        shift 2 ;;
      *) echo "farm: unknown ui option '$1'" >&2; exit 1 ;;
    esac
  done

  local inst; inst=$(instance_of "$target")
  require_instance "$inst"
  local u; u=$(resolve_or_die "$inst")

  [ -n "$appearance" ] && simctl ui "$u" appearance "$appearance"
  [ -n "$content_size" ] && { simctl ui "$u" content_size "$content_size" \
    || { echo "farm: simctl rejected content size '$content_size' — run 'xcrun simctl ui' for the valid list" >&2; exit 1; }; }
  [ -n "$increase_contrast" ] && {
    if [ "$increase_contrast" = "on" ]; then simctl ui "$u" increase_contrast enabled
    else simctl ui "$u" increase_contrast disabled; fi; }
  [ -n "$reduce_motion" ] && {
    if [ "$reduce_motion" = "on" ]; then ui_reduce_motion_set "$u" true
    else ui_reduce_motion_set "$u" false; fi \
      || { echo "farm: could not set reduce-motion on $inst" >&2; exit 1; }; }

  ui_read "$u"
}

cmd_reset_ui() {
  [ $# -ge 1 ] || { echo "usage: farm reset-ui <target> [--terminate <bundle-id>]" >&2; exit 1; }
  local target="$1"; shift
  local bundle=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --terminate)
        [ $# -ge 2 ] || { echo "farm: --terminate needs a bundle id" >&2; exit 1; }
        bundle="$2"; shift 2 ;;
      *) echo "farm: unknown reset-ui option '$1'" >&2; exit 1 ;;
    esac
  done

  local inst; inst=$(instance_of "$target")
  require_instance "$inst"
  local u; u=$(resolve_or_die "$inst")

  simctl ui "$u" appearance light
  simctl ui "$u" content_size large
  simctl ui "$u" increase_contrast disabled
  ui_reduce_motion_set "$u" false || echo "farm: warning — could not clear reduce-motion on $inst" >&2
  [ -n "$bundle" ] && simctl terminate "$u" "$bundle" 2>/dev/null
  echo "reset-ui: $inst restored to light / large / contrast off / motion on${bundle:+, $bundle terminated}" >&2
  ui_read "$u"
}
```

- [ ] **Step 4: Wire dispatch**

`usage()` gains:

```
  ui <target> [--appearance light|dark] [--content-size <s>]
     [--reduce-motion on|off] [--increase-contrast on|off]
                                  read (no flags) or set per-device UI settings
  reset-ui <target> [--terminate <bundle-id>]
                                  light / large / contrast off / motion on
```

Dispatch case gains:

```bash
  ui)        cmd_ui "$@" ;;
  reset-ui)  cmd_reset_ui "$@" ;;
```

- [ ] **Step 5: Run the fast tests**

Run: `./tests/farm-args-smoke.sh && ./tests/lib-smoke.sh`
Expected: both `ALL OK`.

- [ ] **Step 6: Write the opt-in device test**

Create `tests/ui-smoke.sh`:

```bash
#!/bin/bash
# ui-smoke.sh — OPT-IN: creates ONE real simulator (~1 minute) in a throwaway
# farm, then deletes it. Verifies every ui knob round-trips, including the
# Reduce Motion path that simctl ui does not support.
set -uo pipefail

FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
export FARM="uismoke"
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

"$FARM_BIN" add small --json >/dev/null 2>&1
check "ephemeral small-2 created and booted" $?

# Wait for SpringBoard: simctl reports Booted well before the device answers.
for _ in $(seq 1 30); do
  "$FARM_BIN" ui small-2 | jq -e '.appearance == "light" or .appearance == "dark"' >/dev/null 2>&1 && break
  sleep 3
done

# 1. read shape
"$FARM_BIN" ui small-2 | jq -e 'has("appearance") and has("content_size") and has("increase_contrast") and has("reduce_motion")' >/dev/null
check "ui read returns all four keys" $?

# 2. appearance
"$FARM_BIN" ui small-2 --appearance dark | jq -e '.appearance == "dark"' >/dev/null
check "appearance set to dark" $?

# 3. content size
"$FARM_BIN" ui small-2 --content-size accessibility-extra-large \
  | jq -e '.content_size == "accessibility-extra-large"' >/dev/null
check "content size set" $?

# 4. increase contrast
"$FARM_BIN" ui small-2 --increase-contrast on | jq -e '.increase_contrast == "enabled"' >/dev/null
check "increase contrast enabled" $?

# 5. reduce motion — the knob simctl ui does not have
"$FARM_BIN" ui small-2 --reduce-motion on | jq -e '.reduce_motion == "on"' >/dev/null
check "reduce motion on" $?
"$FARM_BIN" ui small-2 --reduce-motion off | jq -e '.reduce_motion == "off"' >/dev/null
check "reduce motion off" $?

# 6. several knobs in one call
"$FARM_BIN" ui small-2 --appearance dark --reduce-motion on --content-size extra-small \
  | jq -e '.appearance=="dark" and .reduce_motion=="on" and .content_size=="extra-small"' >/dev/null
check "multiple knobs in one call" $?

# 7. reset-ui puts everything back
"$FARM_BIN" reset-ui small-2 2>/dev/null \
  | jq -e '.appearance=="light" and .content_size=="large" and .increase_contrast=="disabled" and .reduce_motion=="off"' >/dev/null
check "reset-ui restores all four" $?

# 8. an invalid content size is refused by simctl and reported, not swallowed
"$FARM_BIN" ui small-2 --content-size enormous >/dev/null 2>&1
[ $? -ne 0 ]
check "invalid content size refused" $?

echo
if [ "$fails" -eq 0 ]; then echo "ui-smoke: ALL OK"; else
  echo "ui-smoke: $fails FAILURE(S)"; exit 1; fi
```

`chmod +x tests/ui-smoke.sh`

- [ ] **Step 7: Run the device test**

Run: `./tests/ui-smoke.sh`
Expected: `ui-smoke: ALL OK`.

- [ ] **Step 8: Commit**

```bash
git add lib/ui.sh bin/farm tests/ui-smoke.sh tests/farm-args-smoke.sh
git commit -m "feat(farm): farm ui and reset-ui

Per-device appearance, content size, increase contrast, and Reduce Motion.
simctl ui on Xcode 26.5 has no Reduce Motion option, so RM goes through
defaults write plus the darwin notification UIKit listens on — verified to
propagate live to a foregrounded app with no relaunch.

reset-ui restores light / large / contrast off / motion on, optionally
terminating the app, making the clean-handoff contract mechanical instead of
four things every agent had to remember and assert in prose."
```

---

### Task 8: `farm tap --verify a11y|screenshot|none`

**Files:**
- Modify: `lib/tap.sh`, `lib/common.sh` (two catalog tables), `bin/farm` (usage), `tests/farm-args-smoke.sh`
- Test: `tests/tap-verify-smoke.sh` (create)

**Interfaces:**
- Consumes: `reference_points_for`, `resolve_or_die`, `require_instance`, `role_of`, `FARM_SET`.
- Produces: `reference_pixels_for(role) → WxH`, `status_band_for(role) → points`, `crop_below_band(in, out, band_px)`. `cmd_tap` gains `--verify`.

- [ ] **Step 1: Measure the two new catalog tables**

The geometry gate in screenshot mode compares *pixels*, and the comparison must mask the status bar — the clock ticks once a minute and would read as a change, exactly the reason the a11y mode already filters clock-pattern labels. Both values are measured per role, under the same rule as `reference_points_for`.

For each role, with a booted device showing SpringBoard:

```bash
U=$(FARM=<farm> ./bin/farm udid <role>)
SET="$HOME/Library/Developer/Farms/<farm>"
baguette screenshot --udid "$U" --device-set "$SET" --scale 1 -o /tmp/r.jpg
sips -g pixelWidth -g pixelHeight /tmp/r.jpg          # → reference_pixels_for
baguette describe-ui --udid "$U" --device-set "$SET" 2>/dev/null \
  | jq -r '[.. | objects | select(has("role"))
            | select((.label // "") | test("^[0-9]{1,2}:[0-9]{2}([\\s ]?[AP]M)?$"))
            | ((.frame.y + .frame.height) | ceil)] | max'
```

The second command prints the bottom edge of the status-bar clock in points. Round **up to the next multiple of 2** and use that for `status_band_for` — a little slack costs nothing, since nothing under test lives in the status bar.

Expected values to check against (`iphone` and `ipad` pixel dims are already recorded in SKILL.md's rotation section; `small` follows from 390x844 at 3x). If a measurement disagrees with these, trust the measurement and say so in the commit:

| role | reference_pixels | status band (pt) |
|---|---|---|
| `iphone` | 1206x2622 | measure — expect ~62 |
| `ipad` | 2064x2752 | measure — expect ~24 |
| `small` | 1170x2532 | measure — expect ~44 |

- [ ] **Step 2: Verify `sips` can crop**

Run: `sips -c 100 100 --cropOffset 10 0 /tmp/r.jpg --out /tmp/c.jpg && sips -g pixelHeight /tmp/c.jpg`
Expected: exits 0 and reports `pixelHeight: 100`. `sips` is a macOS built-in, so there is no dependency to add — but confirm `--cropOffset` before building on it.

- [ ] **Step 3: Write the failing fast test**

Append to `tests/farm-args-smoke.sh`, before the `# cleanup:` line:

```bash
# --- Task 8 checks: tap verify modes ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap iphone-2 10 10 --verify bogus
check_contains "tap rejects an unknown verify mode" "verify must be a11y, screenshot, or none"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap iphone-2 10 10 --verify
check_contains "tap --verify with no value refused" "needs a mode"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap iphone-2 10 10 --verify none
check_contains "tap --verify none still resolves the device first" "not created in farm"
```

- [ ] **Step 4: Run test to verify it fails**

Run: `./tests/farm-args-smoke.sh`
Expected: FAIL on the first two — `--verify` is currently an unknown tap option, so the message is `unknown tap option '--verify'`.

- [ ] **Step 5: Add the catalog tables to `lib/common.sh`**

Directly below `reference_points_for`, using the values measured in Step 1:

```bash
# Native screenshot pixel dimensions at --scale 1. Used by `farm tap --verify
# screenshot` for its geometry gate, which cannot afford a 1.8s describe-ui.
# Same rule as reference_points_for: adding a role REQUIRES a measurement.
reference_pixels_for() {
  case "$1" in
    iphone) echo "1206x2622" ;;
    ipad)   echo "2064x2752" ;;
    small)  echo "1170x2532" ;;
    *)      return 1 ;;
  esac
}

# Status-bar band height in POINTS, masked out before comparing screenshots:
# the clock ticks once a minute and would register as a spurious change. This
# is the pixel-mode equivalent of the clock-label filter in the a11y diff.
status_band_for() {
  case "$1" in
    iphone) echo 62 ;;
    ipad)   echo 24 ;;
    small)  echo 44 ;;
    *)      return 1 ;;
  esac
}
```

Add both to the "Keep CATALOG, the two case tables, and this comment in sync" comment above `CATALOG` — it is now four case tables.

- [ ] **Step 6: Implement the verify modes in `lib/tap.sh`**

Add above `cmd_tap`:

```bash
crop_below_band() {   # $1 = in.jpg, $2 = out.jpg, $3 = band height in PIXELS
  local w h
  w=$(sips -g pixelWidth "$1" 2>/dev/null | awk '/pixelWidth:/{print $2}')
  h=$(sips -g pixelHeight "$1" 2>/dev/null | awk '/pixelHeight:/{print $2}')
  [ -n "$w" ] && [ -n "$h" ] || return 1
  sips -c $((h - $3)) "$w" --cropOffset "$3" 0 "$1" --out "$2" >/dev/null 2>&1
}
```

In `cmd_tap`, add `verify=a11y` to the option defaults and this case to the option loop:

```bash
      --verify)
        [ $# -ge 2 ] || { echo "farm: --verify needs a mode" >&2; exit 1; }
        case "$2" in a11y|screenshot|none) verify="$2" ;;
          *) echo "farm: verify must be a11y, screenshot, or none (got '$2')" >&2; exit 1 ;; esac
        shift 2 ;;
```

After the existing target resolution (which yields `udid`, `inst`, `role`, `ref`), branch before the a11y snapshot block:

```bash
  if [ "$verify" = "none" ]; then
    # No gate and no comparison: only 0 (delivered) or 3 (tool failure).
    local tapargs=(--udid "$udid" --device-set "$FARM_SET" --x "$x" --y "$y")
    if [ -n "$ref" ]; then
      tapargs+=(--width "${ref%x*}" --height "${ref#*x}")
    else
      echo "farm: --verify none with a raw UDID cannot know the coordinate space — pass a role" >&2
      exit 1
    fi
    [ -n "$duration" ] && tapargs+=(--duration "$duration")
    baguette tap "${tapargs[@]}" >/dev/null 2>&1 \
      || { echo "farm: baguette tap failed" >&2; exit 3; }
    echo "farm: tap delivered at ($x,$y) on $inst — NOT verified (--verify none)" >&2
    exit 0
  fi

  if [ "$verify" = "screenshot" ]; then
    [ -n "$role" ] || { echo "farm: --verify screenshot needs a role, not a raw UDID (no pixel reference)" >&2; exit 3; }
    local pxref band
    pxref=$(reference_pixels_for "$role")
    band=$(status_band_for "$role")

    local w; w=$(mktemp -d -t farmtapshot)
    trap 'rm -rf "$w"' EXIT

    baguette screenshot --udid "$udid" --device-set "$FARM_SET" --scale 1 -o "$w/pre.jpg" 2>/dev/null \
      || { echo "farm: screenshot failed pre-tap" >&2; exit 3; }
    local predims
    predims=$(sips -g pixelWidth -g pixelHeight "$w/pre.jpg" 2>/dev/null \
      | awk '/pixelWidth:/{ww=$2} /pixelHeight:/{hh=$2} END{print ww "x" hh}')
    if [ "$predims" != "$pxref" ]; then
      echo "farm: geometry sanity FAILED for $role: screenshot $predims, expected $pxref — refusing to tap" >&2
      exit 2
    fi
    # Band is in points; the screenshot is native pixels. Derive the scale from
    # the reference tables rather than hardcoding 2x/3x per role.
    local ptref; ptref=$(reference_points_for "$role")
    local dev_scale=$(( ${pxref%x*} / ${ptref%x*} ))
    local band_px=$(( band * dev_scale ))
    crop_below_band "$w/pre.jpg" "$w/pre-crop.jpg" "$band_px" \
      || { echo "farm: sips crop failed" >&2; exit 3; }

    local attempt=0
    while :; do
      attempt=$((attempt + 1))
      local tapargs=(--udid "$udid" --device-set "$FARM_SET" --x "$x" --y "$y" \
                     --width "${ptref%x*}" --height "${ptref#*x}")
      [ -n "$duration" ] && tapargs+=(--duration "$duration")
      baguette tap "${tapargs[@]}" >/dev/null 2>&1 \
        || { echo "farm: baguette tap failed (attempt $attempt)" >&2; exit 3; }
      sleep 0.4
      baguette screenshot --udid "$udid" --device-set "$FARM_SET" --scale 1 -o "$w/post.jpg" 2>/dev/null \
        || { echo "farm: screenshot failed post-tap" >&2; exit 3; }
      crop_below_band "$w/post.jpg" "$w/post-crop.jpg" "$band_px" \
        || { echo "farm: sips crop failed post-tap" >&2; exit 3; }
      if [ "$(md5 -q "$w/pre-crop.jpg")" != "$(md5 -q "$w/post-crop.jpg")" ]; then
        echo "farm: pixels changed below the status bar after $attempt tap(s) at ($x,$y) on $inst" >&2
        exit 0
      fi
      [ "$attempt" -gt "$retries" ] && break
    done
    echo "farm: no pixel change after $attempt taps at ($x,$y) on $inst" >&2
    exit 1
  fi
```

Leave the existing a11y path untouched below this.

- [ ] **Step 7: Update usage**

Replace the `tap` block in `usage()`:

```
  tap <target> <x> <y> [--verify a11y|screenshot|none] [--retries N] [--duration s]
                                  verified tap; a11y (default) diffs the
                                  accessibility tree, screenshot diffs pixels
                                  below the status bar (~6x faster, and the
                                  only mode that sees a11y-invisible controls),
                                  none just delivers.
                                  exit 0=change 1=no-effect 2=geometry-refused 3=tool-failure
```

- [ ] **Step 8: Run the fast tests**

Run: `./tests/farm-args-smoke.sh && ./tests/lib-smoke.sh`
Expected: both `ALL OK`.

- [ ] **Step 9: Write the opt-in device test**

Create `tests/tap-verify-smoke.sh`:

```bash
#!/bin/bash
# tap-verify-smoke.sh — OPT-IN: creates ONE real simulator (~2 minutes) in a
# throwaway farm, then deletes it. Drives the stock Settings app, which is
# always present, to exercise all three verify modes.
set -uo pipefail

FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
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
set -- $row; rx="$1"; ry="$2"

# 1. screenshot mode sees a real navigation.
"$FARM_BIN" tap small-2 "$rx" "$ry" --verify screenshot >/dev/null 2>&1
check "screenshot mode reports a change on a real navigation (exit 0)" $?

# 2. A tap into dead space changes nothing. Retries are what make this slow,
#    so ask for none. Exit 1 is the expected verdict, not a failure.
"$FARM_BIN" tap small-2 5 400 --verify screenshot --retries 0 >/dev/null 2>&1
[ $? -eq 1 ]
check "screenshot mode reports no-effect on dead space (exit 1)" $?

# 3. The mask must actually cover the clock, or a minute rollover reads as a
#    change. Repeating the no-op proves nothing here — the clock only ticks
#    once a minute — so check the geometry directly: the clock's bottom edge in
#    PIXELS must sit inside the masked band.
clock_pt=$(baguette describe-ui --udid "$udid" --device-set "$SET" 2>/dev/null \
  | jq -r '[.. | objects | select(has("role"))
            | select((.label // "") | test("^[0-9]{1,2}:[0-9]{2}([\\s ]?[AP]M)?$"))
            | ((.frame.y + .frame.height) | ceil)] | max // 0')
band_pt=44        # status_band_for small, from lib/common.sh
[ "$clock_pt" -gt 0 ] && [ "$clock_pt" -le "$band_pt" ]
check "status-bar clock sits inside the masked band ($clock_pt pt <= $band_pt pt)" $?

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
```

`chmod +x tests/tap-verify-smoke.sh`

- [ ] **Step 10: Run the device test**

Run: `./tests/tap-verify-smoke.sh`
Expected: `tap-verify-smoke: ALL OK`. About 2 minutes.

If check 3 fails, the status band is too small for this role — re-measure it per Step 1 and raise the value.

- [ ] **Step 11: Commit**

```bash
git add lib/ bin/farm tests/tap-verify-smoke.sh tests/farm-args-smoke.sh
git commit -m "feat(farm): farm tap --verify screenshot|none

The a11y-diff gate cannot see some SwiftUI controls — a floating search FAB and
a media page's back/search overlay were both absent from the tree, so landed
taps reported as unconfirmed and agents fell back to raw baguette taps.

--verify screenshot diffs pixels instead, masking the status-bar band so the
clock tick does not read as a change (the pixel-mode equivalent of the existing
clock-label filter). It keeps the geometry gate by comparing pixel dimensions,
which costs ~300ms instead of describe-ui's ~1.8s, making the whole mode ~6x
faster than the default.

--verify none delivers without verifying, for callers doing their own checks.
Adds measured reference_pixels_for and status_band_for to the role catalog."
```

---

### Task 9: `farm record` — timed capture with farm-scoped locking

**Files:**
- Create: `lib/capture.sh`, `tests/record-smoke.sh`
- Modify: `bin/farm` (dispatch, usage), `tests/farm-args-smoke.sh`

**Interfaces:**
- Consumes: `instance_of`, `require_instance`, `resolve_or_die`, `reference_points_for`, `role_of`, `FARM_SET`.
- Produces: `record_lockfile(udid) → path`, `cmd_record`. No later task consumes these.

- [ ] **Step 1: Write the failing fast test**

Append to `tests/farm-args-smoke.sh`, before the `# cleanup:` line:

```bash
# --- Task 9 checks: record argument handling ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" record
check_contains "record with no target shows usage" "usage: farm record"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" record iphone
check_contains "record without -o refused" "record needs -o"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" record iphone -o /tmp/x --tap 100
check_contains "record --tap needs x,y" "tap needs x,y"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" record iphone -o /tmp/x --frames abc
check_contains "record --frames rejects non-numeric offsets" "frames must be a comma-separated list"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" record iphone -o /tmp/x
check_contains "record on a missing device refused" "not created in farm"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `./tests/farm-args-smoke.sh`
Expected: FAIL on all five — `record` is not a command.

- [ ] **Step 3: Create `lib/capture.sh`**

```bash
# capture.sh — screen recording and timed frame extraction. Sourced by bin/farm.
# Sourced, never executed: no shebang, no `set -euo pipefail`.
#
# Why this wraps simctl io recordVideo rather than baguette stream: at baguette
# 0.1.85 `stream` emits its multipart header and then zero frames
# (docs/upstream/07-stream-emits-no-frames.md). recordVideo works, but takes a
# HOST-level lock that is not farm-scoped — hence the pidfile discipline below.

record_lockfile() { echo "$FARM_SET/.record.$1.pid"; }   # $1 = udid

now_s() { python3 -c 'import time; print(time.time())'; }

cmd_record() {
  [ $# -ge 1 ] || { echo "usage: farm record <target> -o <dir> [--for <seconds>] [--tap <x,y>] [--frames <ms,…>]" >&2; exit 1; }
  local target="$1"; shift
  local outdir="" secs=3 tapxy="" frames=""

  while [ $# -gt 0 ]; do
    case "$1" in
      -o|--output)
        [ $# -ge 2 ] || { echo "farm: -o needs a directory" >&2; exit 1; }
        outdir="$2"; shift 2 ;;
      --for)
        [ $# -ge 2 ] || { echo "farm: --for needs a number of seconds" >&2; exit 1; }
        secs="$2"; shift 2 ;;
      --tap)
        [ $# -ge 2 ] || { echo "farm: --tap needs x,y" >&2; exit 1; }
        case "$2" in
          [0-9]*,[0-9]*) tapxy="$2" ;;
          *) echo "farm: --tap needs x,y (got '$2')" >&2; exit 1 ;;
        esac
        shift 2 ;;
      --frames)
        [ $# -ge 2 ] || { echo "farm: --frames needs a list of millisecond offsets" >&2; exit 1; }
        case "$2" in
          *[!0-9,]*|""|,*|*,) echo "farm: --frames must be a comma-separated list of millisecond offsets (got '$2')" >&2; exit 1 ;;
          *) frames="$2" ;;
        esac
        shift 2 ;;
      *) echo "farm: unknown record option '$1'" >&2; exit 1 ;;
    esac
  done
  [ -n "$outdir" ] || { echo "farm: record needs -o <dir>" >&2; exit 1; }

  local inst; inst=$(instance_of "$target")
  require_instance "$inst"
  local role; role=$(role_of "$inst")
  local u; u=$(resolve_or_die "$inst")

  mkdir -p "$outdir"
  local mov="$outdir/out.mov"
  local lock; lock=$(record_lockfile "$u")

  # Our own lock: alive means this farm is already recording this device;
  # dead means a previous run of ours died and left the pidfile behind.
  if [ -f "$lock" ]; then
    local old; old=$(cat "$lock" 2>/dev/null)
    if [ -n "$old" ] && kill -0 "$old" 2>/dev/null; then
      echo "farm: farm '$FARM' is already recording $inst (pid $old) — refusing" >&2
      exit 1
    fi
    echo "farm: reaping our own stale record lock (pid ${old:-?} is gone)" >&2
    rm -f "$lock"
  fi

  local t0; t0=$(now_s)
  simctl io "$u" recordVideo --force --codec h264 "$mov" >"$outdir/record.log" 2>&1 &
  local rpid=$!
  echo "$rpid" > "$lock"

  # recordVideo needs ~1s of spin-up, and it captures whatever is already on
  # screen during it — expect lead-in frames from before your trigger.
  sleep 1.2

  if ! kill -0 "$rpid" 2>/dev/null; then
    rm -f "$lock"
    if grep -qi "already in progress" "$outdir/record.log" 2>/dev/null; then
      echo "farm: the HOST recording lock is held and it is NOT ours — another" >&2
      echo "      session or farm is recording. Not force-clearing it. Wait, or" >&2
      echo "      ask the human who owns that session." >&2
      exit 1
    fi
    echo "farm: recorder exited immediately — see $outdir/record.log" >&2
    exit 3
  fi

  local tap_offset=0
  if [ -n "$tapxy" ]; then
    local x="${tapxy%,*}" y="${tapxy#*,}"
    local ptref; ptref=$(reference_points_for "$role")
    local t1; t1=$(now_s)
    baguette tap --udid "$u" --device-set "$FARM_SET" --x "$x" --y "$y" \
      --width "${ptref%x*}" --height "${ptref#*x}" >/dev/null 2>&1 \
      || echo "farm: warning — baguette tap failed mid-recording" >&2
    tap_offset=$(python3 -c "print(f'{$t1 - $t0:.3f}')")
  fi

  sleep "$secs"
  kill -INT "$rpid" 2>/dev/null || true
  wait "$rpid" 2>/dev/null || true
  rm -f "$lock"

  [ -s "$mov" ] || { echo "farm: recording produced no movie — see $outdir/record.log" >&2; exit 3; }

  local extracted="[]"
  if [ -n "$frames" ]; then
    if ! command -v ffmpeg >/dev/null 2>&1; then
      echo "farm: ffmpeg not found — movie kept at $mov, frame extraction SKIPPED" >&2
    else
      local ms sec out
      extracted=""
      for ms in $(printf '%s' "$frames" | tr ',' ' '); do
        sec=$(python3 -c "print(f'{$tap_offset + $ms/1000.0:.3f}')")
        out="$outdir/f${ms}.jpg"
        ffmpeg -nostdin -loglevel error -ss "$sec" -i "$mov" -frames:v 1 -q:v 2 -y "$out" 2>/dev/null
        if [ -s "$out" ]; then
          extracted="$extracted $out"
        else
          echo "farm: warning — no frame at +${ms}ms (${sec}s into the movie); the recording may be shorter than that" >&2
        fi
      done
    fi
  fi

  jq -nc --arg movie "$mov" --arg inst "$inst" --arg offset "$tap_offset" \
    --arg frames "$(echo $extracted)" \
    '{instance:$inst, movie:$movie, tap_offset_s:($offset|tonumber),
      frames:($frames | split(" ") | map(select(length > 0)))}'
}
```

Note the `--frames` offsets are relative to the tap when `--tap` is given, and to the start of the recording otherwise — `tap_offset` is 0 in that case, which makes both behaviors fall out of the same arithmetic.

- [ ] **Step 4: Wire dispatch**

`usage()` gains:

```
  record <target> -o <dir> [--for <s>] [--tap <x,y>] [--frames <ms,…>]
                                  record the screen; --tap taps mid-recording and
                                  --frames extracts JPEGs at offsets RELATIVE to
                                  that tap (the only way to see a <600ms transition)
```

Dispatch case gains:

```bash
  record)    cmd_record "$@" ;;
```

- [ ] **Step 5: Run the fast tests**

Run: `./tests/farm-args-smoke.sh && ./tests/lib-smoke.sh`
Expected: both `ALL OK`.

- [ ] **Step 6: Write the opt-in device test**

Create `tests/record-smoke.sh`:

```bash
#!/bin/bash
# record-smoke.sh — OPT-IN: creates ONE real simulator (~2 minutes) in a
# throwaway farm, then deletes it. Needs ffmpeg for the frame-extraction checks.
set -uo pipefail

FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
export FARM="recsmoke"
SET="$HOME/Library/Developer/Farms/$FARM"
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

# 1. A plain recording produces a real movie.
res=$("$FARM_BIN" record small-2 -o "$OUT/plain" --for 2 2>/dev/null)
printf '%s' "$res" | jq -e '.movie | endswith("out.mov")' >/dev/null
check "record returns the movie path" $?
[ -s "$OUT/plain/out.mov" ]
check "movie is non-empty" $?

# 2. The lock is released afterward, so a second recording works.
[ ! -f "$SET/.record.$udid.pid" ]
check "record lock released after finishing" $?
"$FARM_BIN" record small-2 -o "$OUT/second" --for 2 >/dev/null 2>&1
check "a second recording succeeds after the first" $?

# 3. A live lock is refused.
echo $$ > "$SET/.record.$udid.pid"      # this test's own pid: definitely alive
"$FARM_BIN" record small-2 -o "$OUT/blocked" --for 2 >/dev/null 2>&1
[ $? -ne 0 ]
check "a live record lock is refused" $?
rm -f "$SET/.record.$udid.pid"

# 4. A stale lock (dead pid) is reaped rather than blocking forever.
echo "999999" > "$SET/.record.$udid.pid"
err=$("$FARM_BIN" record small-2 -o "$OUT/reaped" --for 2 2>&1 >/dev/null)
printf '%s' "$err" | grep -q "stale record lock"
check "a stale lock is reaped with a message" $?
[ -s "$OUT/reaped/out.mov" ]
check "recording proceeded after reaping the stale lock" $?

# 5. --tap plus --frames extracts frames relative to the tap.
res=$("$FARM_BIN" record small-2 -o "$OUT/tapped" --tap 195,400 --for 2 --frames 0,150,400 2>/dev/null)
printf '%s' "$res" | jq -e '.tap_offset_s > 0' >/dev/null
check "tap offset recorded and non-zero" $?
printf '%s' "$res" | jq -e '.frames | length == 3' >/dev/null
check "three frames extracted" $?
[ -s "$OUT/tapped/f150.jpg" ]
check "the +150ms frame is a real JPEG" $?

echo
if [ "$fails" -eq 0 ]; then echo "record-smoke: ALL OK"; else
  echo "record-smoke: $fails FAILURE(S)"; exit 1; fi
```

`chmod +x tests/record-smoke.sh`

- [ ] **Step 7: Run the device test**

Run: `./tests/record-smoke.sh`
Expected: `record-smoke: ALL OK`. About 2 minutes.

If check 3 or 4 fails, confirm no other session on this machine holds the host `recordVideo` lock — `farm record` deliberately refuses rather than clearing a lock it does not own, so a foreign lock will make these fail by design.

- [ ] **Step 8: Commit**

```bash
git add lib/capture.sh bin/farm tests/record-smoke.sh tests/farm-args-smoke.sh
git commit -m "feat(farm): farm record with tap-relative frame extraction

--tap starts the recorder, waits out spin-up, taps, then --frames extracts
JPEGs at millisecond offsets RELATIVE to the tap. A tap and a screenshot are
separate processes with ~300ms of connect latency each, so a 300ms transition
is over before the second one attaches — this is the only way to get
mid-transition evidence, and a popover-morph question cost a full agent pass
for want of it.

Also makes the host recordVideo lock safe: a pidfile scopes recordings per
farm, our own stale locks are reaped, and a lock we do not own is reported and
left alone rather than force-cleared."
```

---

### Task 10: Sticky farm selection

**Files:**
- Modify: `lib/common.sh` (resolution), `lib/lifecycle.sh` (`cmd_use`), `bin/farm` (announcement, dispatch, usage), `tests/lib-smoke.sh`

**Interfaces:**
- Consumes: nothing new.
- Produces: `farm_from_rc() → farm name on stdout, sets $FARMRC_PATH`, `$FARM_SOURCE` (one of `env`, a `.farmrc` path, or `default`), `cmd_use`.

- [ ] **Step 1: Write the failing test**

Append to `tests/lib-smoke.sh`, before the `rm -rf "$HOME/Library/...` cleanup line:

```bash
# --- Task 10 checks: .farmrc resolution ---

rcdir=$(mktemp -d -t farmrc)
mkdir -p "$rcdir/nested/deeper"

printf '# a comment\n\n  rctest \n' > "$rcdir/.farmrc"
out=$(cd "$rcdir/nested/deeper" && env -u FARM "$FARM_BIN" status 2>&1); rc=$?
check_contains ".farmrc found by walking up from cwd" "farm 'rctest'"

out=$(cd "$rcdir/nested/deeper" && env FARM="envwins" "$FARM_BIN" status 2>&1); rc=$?
check_contains "FARM env beats .farmrc" "farm 'envwins'"

printf '\n# only comments\n' > "$rcdir/.farmrc"
out=$(cd "$rcdir" && env -u FARM "$FARM_BIN" status 2>&1); rc=$?
check "an empty .farmrc fails loudly rather than defaulting" "$([ $rc -ne 0 ] && echo 0 || echo 1)"
check_contains "empty .farmrc error names the file" ".farmrc"

printf 'Bad_Name\n' > "$rcdir/.farmrc"
out=$(cd "$rcdir" && env -u FARM "$FARM_BIN" status 2>&1); rc=$?
check "a malformed .farmrc fails loudly" "$([ $rc -ne 0 ] && echo 0 || echo 1)"

out=$(cd "$rcdir" && env -u FARM "$FARM_BIN" use usetest 2>&1)
[ "$(cat "$rcdir/.farmrc")" = "usetest" ]
check "farm use writes .farmrc" $?

out=$(cd "$rcdir" && env -u FARM "$FARM_BIN" status 2>&1)
check_contains "farm use takes effect immediately" "farm 'usetest'"

out=$(cd "$rcdir" && env -u FARM "$FARM_BIN" clean 2>&1)
check_contains "mutating commands announce the resolved farm" "farm 'usetest'"

rm -rf "$rcdir" "$HOME/Library/Developer/Farms/rctest" \
       "$HOME/Library/Developer/Farms/usetest" "$HOME/Library/Developer/Farms/envwins"
```

- [ ] **Step 2: Run test to verify it fails**

Run: `./tests/lib-smoke.sh`
Expected: FAIL — `.farmrc` is not read at all, so every check falls through to `bakery`, and `farm use` is not a command.

**Do not let the `bakery` fallthrough go unnoticed:** if the first check somehow passes, you are reading a real `~/Library/Developer/Farms/rctest`. Confirm it does not exist before trusting the result.

- [ ] **Step 3: Implement resolution in `lib/common.sh`**

Replace the current `FARM="${FARM:-bakery}"` block and its validation `case` with:

```bash
# FARM resolves: environment → nearest .farmrc walking up from cwd → bakery.
# The environment always wins, so every `FARM=<name> farm …` invocation in the
# agent contract keeps working untouched; .farmrc just removes ~30 repetitions
# per session for an orchestrator that writes it once at worktree setup.
FARMRC_PATH=""

farm_from_rc() {
  local d="$PWD"
  while [ -n "$d" ] && [ "$d" != "/" ]; do
    if [ -f "$d/.farmrc" ]; then
      FARMRC_PATH="$d/.farmrc"
      awk '{sub(/#.*/, ""); gsub(/[[:space:]]/, ""); if (length($0)) {print; exit}}' "$FARMRC_PATH"
      return 0
    fi
    d=$(dirname "$d")
  done
  return 1
}

FARM_SOURCE="env"
if [ -z "${FARM:-}" ]; then
  if _rc=$(farm_from_rc) && [ -n "$FARMRC_PATH" ]; then
    FARM="$_rc"; FARM_SOURCE="$FARMRC_PATH"
  else
    FARM="bakery"; FARM_SOURCE="default"
  fi
  unset _rc
fi

case "$FARM" in
  ""|-*|*[!a-z0-9-]*)
    if [ "$FARM_SOURCE" = "env" ] || [ "$FARM_SOURCE" = "default" ]; then
      echo "farm: invalid farm name '$FARM' (must match ^[a-z0-9][a-z0-9-]*\$)" >&2
    else
      echo "farm: invalid farm name '$FARM' from $FARM_SOURCE (must match ^[a-z0-9][a-z0-9-]*\$)" >&2
      echo "      Fix that .farmrc, or set FARM= explicitly to override it." >&2
    fi
    exit 1 ;;
esac
```

An empty `.farmrc` yields an empty name, which this `case` rejects with the file path named — that is the "fails loudly rather than falling through" behavior the test pins.

- [ ] **Step 4: Add `cmd_use` to `lib/lifecycle.sh`**

```bash
cmd_use() {
  [ $# -eq 1 ] || { echo "usage: farm use <name>" >&2; exit 1; }
  case "$1" in
    ""|-*|*[!a-z0-9-]*)
      echo "farm: invalid farm name '$1' (must match ^[a-z0-9][a-z0-9-]*\$)" >&2; exit 1 ;;
  esac
  printf '%s\n' "$1" > .farmrc
  echo "farm: $PWD/.farmrc now selects farm '$1'" >&2
  echo "      FARM= in the environment still overrides it." >&2
}
```

- [ ] **Step 5: Announce the resolved farm on mutating commands**

In `bin/farm`, between the `cmd="${1:-}"; [ $# -gt 0 ] && shift` line and the dispatch `case` — it needs `$cmd` to exist and must not run for an unknown command that falls through to `usage()`:

```bash
# A wrong-farm action should be visible, not silent. Read-only commands stay
# quiet so `status --json` and `udid` remain cleanly parseable.
case "$cmd" in
  up|down|reset|add|rm|clean|clone|tag|install|launch|terminate|tap|ui|reset-ui|record)
    echo "farm: $cmd → farm '$FARM' ($FARM_SOURCE)" >&2 ;;
esac
```

Add `use)  cmd_use "$@" ;;` to the dispatch case and this line to `usage()`:

```
  use <name>                      write .farmrc here so FARM= is not needed per command
```

- [ ] **Step 6: Run the full fast suite**

Run: `./tests/lib-smoke.sh && ./tests/farm-args-smoke.sh`
Expected: both `ALL OK`. The announcement goes to stderr, so `status --json` output is unaffected — `farm-args-smoke.sh`'s JSON checks passing is the proof.

- [ ] **Step 7: Commit**

```bash
git add lib/ bin/farm tests/lib-smoke.sh
git commit -m "feat(farm): .farmrc and farm use for sticky farm selection

FARM resolves: environment, then the nearest .farmrc walking up from cwd, then
bakery. The environment always wins, so every FARM=<name> farm … invocation in
the agent contract keeps working untouched.

An orchestrator writes .farmrc once at worktree setup and ~30 env prefixes per
session go away, along with the silent wrong-farm footgun they existed to
prevent. A malformed or empty .farmrc fails loudly and names the file rather
than falling through to bakery.

Mutating commands now echo the resolved farm and where it came from, on stderr
so JSON output stays parseable."
```

---

### Task 11: Documentation — command reference and agent contract

The half of §9 that describes commands, now that they all exist.

**Files:**
- Modify: `skills/simulator-farm/SKILL.md`, `skills/simulator-farm/references/agent-contract.md`, `README.md`

**Interfaces:** none.

- [ ] **Step 1: Update the admin reference in `SKILL.md`**

Replace the command list under `## Admin reference` with the current surface:

```markdown
`FARM=<name>` env selects the farm; failing that, the nearest `.farmrc` walking
up from cwd; failing that, `bakery`. `farm use <name>` writes `.farmrc`.

```
up | status [--json] | farms | use <name> | udid <target> |
add <role> [N] [--json] | rm <instance…> | rm --standing <instance> |
clone <src> [--as <inst>] [--to <farm>] [--no-boot] |
tag <target> [k=v…] [--rm <key>] | clean |
install <.app> [tgt…] | launch [--fresh] <bundle-id> [tgt…] |
terminate <bundle-id> [tgt…] |
tap <target> <x> <y> [--verify a11y|screenshot|none] [--retries N] [--duration s] |
ui <target> [--appearance light|dark] [--content-size <s>] [--reduce-motion on|off] [--increase-contrast on|off] |
reset-ui <target> [--terminate <bundle-id>] |
record <target> -o <dir> [--for <s>] [--tap <x,y>] [--frames <ms,…>] |
serve [--detach|--stop] | down [--clean] | reset
```

Targets are role (`iphone`), instance (`iphone-2`), or full name; `tap` also
accepts a raw UDID, without the geometry gate. See
`/Users/justin/dev/ios/Bakery/bin/farm`.
```

- [ ] **Step 2: Add the state-management section to `SKILL.md`**

Insert after `## Session flow`:

```markdown
## Device state: clones, tags, and what agents may destroy

A farm boots pristine. Onboarding and login are NOT reproducible by an agent
when the service gates sign-in behind a human-only form — one session lost a
standing device to a sign-out test for the rest of its life, and another shipped
ten of thirty matrix rows as PENDING-SIGNIN because nothing was ever signed in.
So treat authenticated state as a scarce resource:

- **Provision it once, then copy it.** `farm clone <role>` duplicates a device
  with its keychain intact in ~3s, including into another farm
  (`--to <farm>`). A cloned device is an ephemeral by default and carries the
  same cleanup contract as `farm add`.
- **Record what a device holds.** `farm tag iphone authed=anilist`. It shows up
  in `farm status --json` as `.devices[].tags`, so an agent learns its device
  is signed in without launching the app and navigating to a profile screen.
  Conventions: `authed=<service>`, `dead=<reason>`, `owner=<agent>`.
- **Destructive checks go on a clone or an ephemeral.** Anything that signs
  out, wipes state, or reinstalls. Never on a standing role.
- **Restoring an auth-dead standing device is an orchestrator two-step:**
  `farm rm --standing <inst>` then `farm clone <src> --as <inst> --to <farm>`.
  Agents never run either half.
```

- [ ] **Step 3: Update `references/agent-contract.md`**

In **Hard constraints**, replace the device-lifecycle bullet:

```markdown
- No source edits, no xcodebuild, no git, no raw simctl
  create/delete/erase/shutdown. Device lifecycle only via `farm add` /
  `farm rm`, and ONLY if your instructions explicitly call for burst devices.
- `farm rm --standing`, `farm clone`, and `farm use` are ORCHESTRATOR-ONLY. Do
  not run them. `--standing` can destroy a device another agent is driving.
- Any check that destroys app auth or state (sign-out, reset, reinstall) runs
  on an ephemeral or a clone, never on a standing role. If your instructions
  ask you to destroy state on a standing device, STOP and report that instead.
- A plain `farm launch` against a RUNNING app is a no-op — it does not restart
  it and you will be reading a stale screen. Use `farm launch --fresh`.
```

In **Your device**, after the App line:

```markdown
- Tags on your device (from `farm status --json` → `.devices[].tags`): {TAGS}.
  `authed=<service>` means a live signed-in session is already present — do not
  sign out. Absent or `{}` means assume signed out.
```

In **Procedure** step 4, after the exit-code paragraph:

```markdown
   If a control is INVISIBLE to the accessibility tree (a floating action
   button, a decorative overlay), `farm tap` will report exit 1 even when the
   tap landed. Use `farm tap {ROLE} <x> <y> --verify screenshot`: it diffs
   pixels below the status bar instead, and is faster than the default. Reach
   for `--verify none` only when you are verifying the effect yourself.
```

In **Procedure**, add a step 6:

```markdown
6. Leave the device clean: `farm reset-ui {ROLE}` restores light appearance,
   large content size, contrast off, and Reduce Motion off in one call. If you
   changed any of those for a check, run it before you report. Say in your
   report that you did.
```

In **Reporting**:

```markdown
- For a motion or transition claim, static screenshots are not evidence. Use
  `farm record {ROLE} -o <dir> --tap <x,y> --frames <ms,…>` and name the frames
  you read. A tap-then-screenshot round trip cannot sample anything under
  ~600ms, so "the screenshot looks right" for a 300ms animation is a guess.
```

- [ ] **Step 4: Upgrade the wording Task 5 left generic**

Task 5 deliberately avoided naming commands that did not exist yet. They exist now — go back and point the prose at them:

In `SKILL.md`'s hard-rules block, replace "`farm terminate <bundle-id>` first when you need a clean process." with "Use `farm launch --fresh` when you need a clean process."

In the `## Driving rules` latency bullet, append: "For controls the a11y tree cannot see, `farm tap --verify screenshot` is both correct AND ~6x faster than the default."

In the `## Driving rules` transition bullet, replace "Mid-transition evidence needs a recording and frame extraction — never a hopefully-timed screenshot." with "Use `farm record --tap <x,y> --frames <ms,…>` for mid-transition evidence, never a hopefully-timed screenshot."

In `## Animation checks`, append after the `baguette input` sentence: "For a single mid-transition frame, prefer `farm record --tap <x,y> --frames <ms,…>`, which taps and extracts frames at offsets relative to the tap in one call."

In `## Machine-wide state`, change "affect only the device you set them on" to "all go through `farm ui <target>` and affect only the device you set them on".

In `references/recipes.md`, replace the two raw `simctl spawn … ReduceMotionEnabled` lines in the **Toggling Reduce Motion** recipe with `farm ui <target> --reduce-motion on|off`, and replace "Use the inspecting-ios-simulator-animations skill for motion assertions" with "Pair it with `farm record --tap … --frames …` or the inspecting-ios-simulator-animations skill".

In `docs/upstream/07-stream-emits-no-frames.md`, change "the farm's recording wrapper has to drive" to "`farm record` drives".

In `docs/findings/2026-08-24-farm-latency-and-clone.md`, replace "Terminate before launching whenever you need the app to actually restart." with "`farm install` now terminates after installing, and `farm launch --fresh` exists, so both halves of that trap are closed."

- [ ] **Step 5: Update `README.md`**

Add to the Usage list, after item 2:

```markdown
3. Authenticated state is copied, never re-created: `bin/farm clone <role>`
   duplicates a device with its keychain (`--to <farm>` crosses farms), and
   `bin/farm tag <target> authed=<service>` records what it holds so agents can
   read it out of `bin/farm status --json`.
```

Renumber the existing item 3 to 4, and add to the findings line:

```markdown
Measured latency, `simctl clone` behavior, and two corrections to earlier field
reports: `docs/findings/2026-08-24-farm-latency-and-clone.md`.
```

- [ ] **Step 6: Verify every documented flag exists**

Run:

```bash
for f in "clone" "tag" "use" "record" "reset-ui" "rm --standing" "launch --fresh" "tap .* --verify"; do
  grep -q -- "$f" <(./bin/farm 2>&1) && echo "ok: $f in usage" || echo "MISSING FROM USAGE: $f"
done
```

Expected: every line reports `ok`. `./bin/farm` with no arguments prints usage and exits 1, which is why the output is captured rather than piped directly.

- [ ] **Step 7: Run the full fast suite one last time**

Run: `./tests/lib-smoke.sh && ./tests/farm-args-smoke.sh`
Expected: both `ALL OK`.

- [ ] **Step 8: Commit**

```bash
git add skills/simulator-farm/ README.md docs/upstream/ docs/findings/
git commit -m "docs(farm): document clone, tag, ui, record, and verify modes

Adds the state-management section the skill was missing entirely: a farm boots
pristine, authenticated state is scarce, so provision it once and clone it,
tag what a device holds, and keep destructive checks off standing roles.

The agent contract gains the tags line agents read to learn they are signed in,
the --verify screenshot fallback for a11y-invisible controls, a reset-ui step
in the clean-handoff procedure, and an explicit orchestrator-only list so a
dispatched agent never runs rm --standing."
```

---

## Verification

After Task 11, the full suite:

```bash
./tests/lib-smoke.sh          # fast
./tests/farm-args-smoke.sh    # fast
./tests/farm-lifecycle-smoke.sh   # opt-in, ~3 min
./tests/tag-smoke.sh              # opt-in, ~1 min
./tests/clone-smoke.sh            # opt-in, ~3 min
./tests/rm-standing-smoke.sh      # opt-in, ~3 min
./tests/ui-smoke.sh               # opt-in, ~1 min
./tests/tap-verify-smoke.sh       # opt-in, ~2 min
./tests/record-smoke.sh           # opt-in, ~2 min
```

Every one must print `ALL OK`. The opt-in suites create real simulators in
throwaway farms (`tagsmoke`, `clonesrc`/`clonedst`, `rmssrc`/`rmsdst`,
`uismoke`, `tapsmoke`, `recsmoke`) and tear them down on exit — none of them
touch `bakery`, `glass`, or `media`. Confirm with `./bin/farm farms` afterward
that only the real farms remain.

The existing `describe-concurrency-smoke.sh`, `parallel-smoke.sh`,
`recording-concurrency-smoke.sh`, and `rotation-smoke.sh` are unmodified by
this plan and are not part of its verification.
