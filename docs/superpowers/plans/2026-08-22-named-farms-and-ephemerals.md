# Named Farms & Ephemeral Devices Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the single hardcoded simulator farm into named, coexisting farms with a standing core trio plus agent-spawned ephemeral burst devices and a cleanup story that deletes ephemerals only.

**Architecture:** `bin/farm` stays a single bash CLI. A farm is a name (`FARM` env var, default `bakery`) that derives the CoreSimulator device set path `~/Library/Developer/Farms/<name>` and prefixes every device name (`bakery-iphone`, `bakery-iphone-2`). A role catalog table maps role → device type + measured tap-gate geometry; the standing matrix is the fixed trio; an ephemeral is structurally *any device whose name is not a standing name* — no manifest. New commands `add`/`rm`/`clean`/`farms` plus `down --clean` complete the lifecycle.

**Tech Stack:** bash 3.2 (macOS `/bin/bash`), `xcrun simctl --set`, `baguette`, `jq`, shell smoke tests (repo convention in `tests/`).

**Spec:** `docs/superpowers/specs/2026-08-22-named-farms-and-ephemerals-design.md`

## Global Constraints

- macOS bash 3.2 compatible: no associative arrays; guard empty-array expansion under `set -u` (`"${arr[@]:-}"`).
- Every simctl call goes through the `simctl()` wrapper (`xcrun simctl --set "$FARM_SET"`) — never the default Xcode set.
- Farm names must match `^[a-z0-9][a-z0-9-]*$`; default farm is `bakery`; invalid names are refused before any simctl call.
- Device sets live at `~/Library/Developer/Farms/<name>`. The `FARM_DEVICE_SET` env override is removed.
- Device names are `<farm>-<role>` (standing) and `<farm>-<role>-<n>` (ephemeral); ephemeral `n` starts at 2 and takes the lowest free integer.
- Standing matrix is fixed: `iphone` (iPhone-17-Pro, 402x874), `ipad` (iPad-Pro-13-inch-M5-12GB, 1032x1376), `small` (iPhone-16e, 390x844). Runtime: `com.apple.CoreSimulator.SimRuntime.iOS-26-5`.
- Standing devices are never deleted or erased by any path except explicit `farm reset`.
- Serve default port stays 8421 for every farm; `FARM_PORT` overrides.
- A catalog role REQUIRES measured portrait reference points (the tap geometry gate keys on them).
- Historical documents (`docs/findings/`, `docs/superpowers/`, `docs/upstream/`) are NOT rewritten; only living tooling (`bin/`, `skills/`, `tests/`) changes.
- Commits end with `Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>`.

---

### Task 1: Farm identity, role catalog, and target parsing (`bin/farm` core)

**Files:**
- Modify: `bin/farm` (header block lines 1–59, `cmd_status` lines 61–80, `resolve_or_die` lines 194–198, `cmd_udid` lines 234–238, dispatch lines 332–345)
- Create: `tests/farm-args-smoke.sh`

**Interfaces:**
- Consumes: nothing (first task).
- Produces (later tasks call these exactly as named):
  - `$FARM` (validated farm name), `$FARM_SET` (set path), `$FARMS_ROOT`
  - `CATALOG` / `STANDING` arrays
  - `devicetype_for <role>`, `reference_points_for <role>` (echo or return 1)
  - `name_for <instance>` → `<farm>-<instance>`
  - `instance_of <target>` → strips `<farm>-` prefix if present
  - `role_of <instance>` → strips trailing `-<digits>`
  - `is_standing <instance>` → exit 0/1
  - `require_role <role>`, `require_instance <instance>` (exit 1 with catalog list on unknown)
  - `udid_for <instance>`, `state_for <instance>` (echo or empty)
  - `resolve_or_die <instance>` → udid or exit 1 with "not created in farm"
  - `all_devices_tsv` → lines of `name<TAB>udid` for every device in the set

- [ ] **Step 1: Write the failing test**

Create `tests/farm-args-smoke.sh` (mode 755). It exercises argument/refusal paths only and creates NO simulators:

```bash
#!/bin/bash
# farm-args-smoke.sh — fast checks of farm CLI argument handling and refusal
# paths. Creates NO simulators; safe to run anywhere, any time.
set -uo pipefail

FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
SCRATCH_FARM="argsmoke$$"
fails=0
out="" rc=0

run() { out=$("$@" 2>&1); rc=$?; }

check_contains() {  # $1 = description, $2 = required substring
  if printf '%s' "$out" | grep -q "$2"; then
    echo "ok: $1"
  else
    echo "FAIL: $1 — output was: $out"
    fails=$((fails + 1))
  fi
}

check_rc() {  # $1 = description, $2 = expected exit code
  if [ "$rc" -eq "$2" ]; then
    echo "ok: $1"
  else
    echo "FAIL: $1 — exit $rc, expected $2 (output: $out)"
    fails=$((fails + 1))
  fi
}

# --- Task 1 checks: identity, catalog, parsing ---

run env FARM='Bad_Name' "$FARM_BIN" status
check_contains "invalid farm name refused" "invalid farm name"
[ "$rc" -ne 0 ] || { echo "FAIL: invalid farm name accepted"; fails=$((fails + 1)); }

run env FARM="$SCRATCH_FARM" "$FARM_BIN" udid bogusrole
check_contains "unknown role lists catalog" "catalog: iphone ipad small"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" udid iphone-2
check_contains "missing instance says not created" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" udid "$SCRATCH_FARM-iphone-2"
check_contains "full device name is accepted and stripped" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" farms
check_rc "farms exits 0" 0

run env FARM="$SCRATCH_FARM" "$FARM_BIN" status
check_contains "status names the farm" "farm '$SCRATCH_FARM'"
check_contains "status shows standing tier" "standing"

# cleanup: simctl list may have materialized an empty set dir for the scratch farm
rm -rf "$HOME/Library/Developer/Farms/$SCRATCH_FARM"

echo
if [ "$fails" -eq 0 ]; then echo "farm-args-smoke: ALL OK"; else
  echo "farm-args-smoke: $fails FAILURE(S)"; exit 1; fi
```

- [ ] **Step 2: Run test to verify it fails**

Run: `chmod +x tests/farm-args-smoke.sh && tests/farm-args-smoke.sh`
Expected: FAILURES — current `farm` has no name validation (`Bad_Name` is accepted), no `farms` command (usage exit 1), error text says `(roles: …)` not `(catalog: …)`, status has no farm name or tier column.

- [ ] **Step 3: Rewrite the `bin/farm` header block (lines 1–59)**

Replace everything from `#!/bin/bash` through the old `ensure_created` function with:

```bash
#!/bin/bash
# farm — admin CLI for named Bakery simulator farms.
# A farm is a name: FARM=<name> (default bakery) selects it, and every device
# lives in the dedicated CoreSimulator device set ~/Library/Developer/Farms/<name>;
# nothing here can touch the default Xcode simulators.
set -euo pipefail

FARM="${FARM:-bakery}"
case "$FARM" in
  ""|-*|*[!a-z0-9-]*)
    echo "farm: invalid farm name '$FARM' (must match ^[a-z0-9][a-z0-9-]*$)" >&2
    exit 1 ;;
esac
FARMS_ROOT="$HOME/Library/Developer/Farms"
FARM_SET="$FARMS_ROOT/$FARM"
RUNTIME="com.apple.CoreSimulator.SimRuntime.iOS-26-5"

# Role catalog: role → device type + MEASURED portrait reference geometry.
# The farm-tap geometry gate keys on reference_points_for, so adding a role
# REQUIRES a measured value: boot one device of the type, run describe-ui in
# portrait, and record the root frame here as WxH. Keep CATALOG, the two
# case tables, and this comment in sync.
CATALOG=(iphone ipad small)

# Standing matrix: always-ready devices, identical in every farm. Anything in
# a set that is NOT named <farm>-<standing role> is ephemeral by definition.
STANDING=(iphone ipad small)

devicetype_for() {
  case "$1" in
    iphone) echo com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro ;;
    ipad)   echo com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB ;;
    small)  echo com.apple.CoreSimulator.SimDeviceType.iPhone-16e ;;
    *)      return 1 ;;
  esac
}

reference_points_for() {
  case "$1" in
    iphone) echo "402x874" ;;
    ipad)   echo "1032x1376" ;;
    small)  echo "390x844" ;;
    *)      return 1 ;;
  esac
}

name_for() { echo "$FARM-$1"; }          # $1 = instance: "iphone" or "iphone-2"

instance_of() {                          # full name or instance → instance
  local t="$1"
  case "$t" in "$FARM"-*) t="${t#"$FARM"-}" ;; esac
  echo "$t"
}

role_of() { echo "$1" | sed -E 's/-[0-9]+$//'; }   # "iphone-2" → "iphone"

is_standing() {                          # $1 = instance
  local r
  for r in "${STANDING[@]}"; do [ "$1" = "$r" ] && return 0; done
  return 1
}

require_role() {
  devicetype_for "$1" >/dev/null 2>&1 \
    || { echo "farm: unknown role '$1' (catalog: ${CATALOG[*]})" >&2; exit 1; }
}

require_instance() { require_role "$(role_of "$1")"; }

simctl() { xcrun simctl --set "$FARM_SET" "$@"; }

udid_for() {
  simctl list devices -j 2>/dev/null \
    | jq -r --arg n "$(name_for "$1")" \
        '[.devices[][] | select(.name == $n) | .udid] | first // empty'
}

state_for() {
  simctl list devices -j 2>/dev/null \
    | jq -r --arg n "$(name_for "$1")" \
        '[.devices[][] | select(.name == $n) | .state] | first // empty'
}

all_devices_tsv() {   # every device in this farm's set: name<TAB>udid per line
  simctl list devices -j 2>/dev/null \
    | jq -r '.devices[][] | [.name, .udid] | @tsv'
}

ensure_created() {   # $1 = role → echoes udid
  local u; u=$(udid_for "$1")
  if [ -z "$u" ]; then
    u=$(simctl create "$(name_for "$1")" "$(devicetype_for "$1")" "$RUNTIME")
    echo "created $1 → $u" >&2
  fi
  echo "$u"
}
```

- [ ] **Step 4: Replace `cmd_status` (old lines 61–80)**

```bash
emit_device_json() {   # $1 = instance, $2 = tier
  jq -nc --arg inst "$1" --arg tier "$2" --arg role "$(role_of "$1")" \
    --arg name "$(name_for "$1")" --arg udid "$(udid_for "$1")" \
    --arg state "$(state_for "$1")" \
    '{instance:$inst, role:$role, tier:$tier, name:$name,
      udid:(if $udid=="" then null else $udid end),
      state:(if $state=="" then "missing" else $state end)}'
}

print_device_row() {   # $1 = instance, $2 = tier
  local u s; u=$(udid_for "$1"); s=$(state_for "$1")
  printf '%-12s %-10s %-22s %-38s %s\n' \
    "$1" "$2" "$(name_for "$1")" "${u:-—}" "${s:-missing}"
}

ephemeral_instances() {   # every non-standing device in the set, as instances
  local name udid
  while IFS=$'\t' read -r name udid; do
    [ -n "$name" ] || continue
    local inst; inst=$(instance_of "$name")
    is_standing "$inst" || echo "$inst"
  done < <(all_devices_tsv)
}

cmd_status() {
  local ver; ver=$(baguette --version)
  local ephemerals; ephemerals=$(ephemeral_instances)
  if [ "${1:-}" = "--json" ]; then
    {
      for inst in "${STANDING[@]}"; do emit_device_json "$inst" standing; done
      while IFS= read -r inst; do
        [ -n "$inst" ] && emit_device_json "$inst" ephemeral
      done <<< "$ephemerals"
    } | jq -sc --arg baguette "$ver" --arg farm "$FARM" --arg set "$FARM_SET" \
          '{farm:$farm, baguette:$baguette, deviceSet:$set, devices:.}'
  else
    echo "farm '$FARM' — baguette $ver — set: $FARM_SET"
    for inst in "${STANDING[@]}"; do print_device_row "$inst" standing; done
    while IFS= read -r inst; do
      [ -n "$inst" ] && print_device_row "$inst" ephemeral
    done <<< "$ephemerals"
  fi
}
```

- [ ] **Step 5: Add `cmd_farms`, update `resolve_or_die`, `cmd_udid`, rename `ROLES`→`STANDING` everywhere**

Add after `cmd_status`:

```bash
cmd_farms() {
  [ -d "$FARMS_ROOT" ] || { echo "no farms under $FARMS_ROOT" >&2; exit 0; }
  local d name js total booted marker
  for d in "$FARMS_ROOT"/*/; do
    [ -d "$d" ] || continue
    name=$(basename "$d")
    js=$(xcrun simctl --set "$d" list devices -j 2>/dev/null) || js='{"devices":{}}'
    total=$(printf '%s' "$js" | jq '[.devices[][]] | length')
    booted=$(printf '%s' "$js" | jq '[.devices[][] | select(.state=="Booted")] | length')
    marker=""; [ "$name" = "$FARM" ] && marker="   ← current"
    printf '%-24s %2d device(s), %d booted%s\n' "$name" "$total" "$booted" "$marker"
  done
}
```

Replace `resolve_or_die` with:

```bash
resolve_or_die() {   # $1 = instance
  local u; u=$(udid_for "$1")
  [ -n "$u" ] || { echo "farm: '$1' not created in farm '$FARM' — run 'farm up' (standing) or 'farm add <role>' (ephemeral)" >&2; exit 1; }
  echo "$u"
}
```

Replace `cmd_udid` with:

```bash
cmd_udid() {
  [ $# -eq 1 ] || { echo "usage: farm udid <role|instance|full-name>" >&2; exit 1; }
  local inst; inst=$(instance_of "$1")
  require_instance "$inst"
  resolve_or_die "$inst"
}
```

In `cmd_up`, `cmd_reset`, and `targets_from_args`, replace every `"${ROLES[@]}"` with `"${STANDING[@]}"` and every `${ROLES[*]}` with `${CATALOG[*]}`. In `cmd_up`, keep the `mkdir -p "$FARM_SET"` first line. Add `farms` to the dispatch case:

```bash
  farms)     cmd_farms ;;
```

Delete the old `require_role` usage message text if any still says `(roles: …)`.

- [ ] **Step 6: Run test to verify it passes**

Run: `tests/farm-args-smoke.sh`
Expected: `farm-args-smoke: ALL OK` (all six Task-1 checks). Also run `bash -n bin/farm` (syntax) and `FARM=bakery bin/farm status` (shows farm 'bakery', three standing rows, state `missing` — the set doesn't exist yet; that's correct before migration).

- [ ] **Step 7: Commit**

```bash
git add bin/farm tests/farm-args-smoke.sh
git commit -m "feat(farm): named farms — FARM env, Farms/<name> sets, role catalog, farms command

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 2: Ephemeral lifecycle — `add`, `rm`, `clean`, `down --clean`, all-device targets

**Files:**
- Modify: `bin/farm` (add `cmd_add`/`cmd_rm`/`cmd_clean`; replace `cmd_down`, `targets_from_args`; extend dispatch)
- Modify: `tests/farm-args-smoke.sh` (append refusal-path checks)

**Interfaces:**
- Consumes (from Task 1): `require_role`, `require_instance`, `instance_of`, `is_standing`, `udid_for`, `name_for`, `devicetype_for`, `all_devices_tsv`, `simctl`, `$FARM`, `$FARM_SET`, `$RUNTIME`, `STANDING`.
- Produces: commands `add <role> [N] [--json]`, `rm <instance…>`, `clean`, `down [--clean]`; `targets_from_args` now returns instances (all devices in farm when no args). Task 4's lifecycle smoke drives these; Task 5 documents them.

- [ ] **Step 1: Append failing checks to `tests/farm-args-smoke.sh`**

Insert before the `# cleanup:` line:

```bash
# --- Task 2 checks: ephemeral lifecycle refusal paths ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" add bogusrole
check_contains "add unknown role lists catalog" "catalog: iphone ipad small"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" rm iphone
check_contains "rm standing refused" "refusing to rm standing"
[ "$rc" -ne 0 ] || { echo "FAIL: rm standing exited 0"; fails=$((fails + 1)); }

run env FARM="$SCRATCH_FARM" "$FARM_BIN" rm iphone-7
check_contains "rm unknown instance refused" "no device 'iphone-7' in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" clean
check_rc "clean on empty farm exits 0" 0
check_contains "clean reports zero removed" "0 ephemeral device(s) removed"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" install /nonexistent.app
check_contains "install validates app path first" "no .app bundle"
```

- [ ] **Step 2: Run test to verify the new checks fail**

Run: `tests/farm-args-smoke.sh`
Expected: Task-1 checks still `ok`; the `add`/`rm`/`clean` checks FAIL (unknown commands → usage text). The `install` check passes already (path validation predates this task) — it's pinned here because Step 3 edits `cmd_install`.

- [ ] **Step 3: Implement the commands**

Add after `cmd_farms`:

```bash
cmd_add() {
  [ $# -ge 1 ] || { echo "usage: farm add <role> [N] [--json]" >&2; exit 1; }
  local role="$1"; shift
  require_role "$role"
  local n=1 json=0
  if [ $# -gt 0 ] && [[ "$1" =~ ^[0-9]+$ ]]; then n="$1"; shift; fi
  if [ "${1:-}" = "--json" ]; then json=1; shift; fi
  [ $# -eq 0 ] || { echo "usage: farm add <role> [N] [--json]" >&2; exit 1; }
  mkdir -p "$FARM_SET"
  if [ -z "$(udid_for "${STANDING[0]}")" ]; then
    echo "farm: warning — standing matrix not created in farm '$FARM' (run 'farm up'); is FARM='$FARM' the farm you meant?" >&2
  fi
  local i k inst u
  for i in $(seq 1 "$n"); do
    k=2
    while [ -n "$(udid_for "$role-$k")" ]; do k=$((k + 1)); done
    inst="$role-$k"
    u=$(simctl create "$(name_for "$inst")" "$(devicetype_for "$role")" "$RUNTIME")
    echo "created $inst → $u" >&2
    baguette boot --udid "$u" --device-set "$FARM_SET" >&2
    if [ "$json" -eq 1 ]; then
      jq -nc --arg inst "$inst" --arg role "$role" --arg name "$(name_for "$inst")" \
        --arg udid "$u" --arg state "$(state_for "$inst")" \
        '{instance:$inst, role:$role, name:$name, udid:$udid, state:$state}'
    fi
  done
}

cmd_rm() {
  [ $# -ge 1 ] || { echo "usage: farm rm <instance…>" >&2; exit 1; }
  local t inst u
  for t in "$@"; do
    inst=$(instance_of "$t")
    if is_standing "$inst"; then
      echo "farm: refusing to rm standing device '$inst' — only 'farm reset' deletes standing devices" >&2
      exit 1
    fi
    require_instance "$inst"
    u=$(udid_for "$inst")
    [ -n "$u" ] || { echo "farm: no device '$inst' in farm '$FARM'" >&2; exit 1; }
    simctl shutdown "$u" 2>/dev/null || true
    simctl delete "$u"
    echo "deleted $inst ($u)" >&2
  done
}

cmd_clean() {
  local count=0 name udid
  while IFS=$'\t' read -r name udid; do
    [ -n "$name" ] || continue
    is_standing "$(instance_of "$name")" && continue
    simctl shutdown "$udid" 2>/dev/null || true
    simctl delete "$udid"
    echo "cleaned $name ($udid)" >&2
    count=$((count + 1))
  done < <(all_devices_tsv)
  echo "farm '$FARM': $count ephemeral device(s) removed" >&2
}
```

Replace `cmd_down`:

```bash
cmd_down() {
  if [ "${1:-}" = "--clean" ]; then cmd_clean; fi
  simctl shutdown all
  echo "farm '$FARM' shut down (standing devices kept)" >&2
}
```

Replace `targets_from_args`:

```bash
targets_from_args() {   # echoes instances; no args = every device in the farm
  if [ $# -eq 0 ]; then
    local name udid
    while IFS=$'\t' read -r name udid; do
      [ -n "$name" ] && instance_of "$name"
    done < <(all_devices_tsv)
  else
    local t
    for t in "$@"; do
      local inst; inst=$(instance_of "$t")
      require_instance "$inst"
      echo "$inst"
    done
  fi
}
```

In `cmd_install`, `cmd_launch`, `cmd_terminate`, after `local targets; targets=$(targets_from_args "$@")` add:

```bash
  [ -n "$targets" ] || { echo "farm: no devices in farm '$FARM' — run 'farm up'" >&2; exit 1; }
```

Update dispatch:

```bash
  add)       cmd_add "$@" ;;
  rm)        cmd_rm "$@" ;;
  clean)     cmd_clean ;;
  down)      cmd_down "$@" ;;
```

(`down` previously took no args — note the `"$@"`.)

- [ ] **Step 4: Run test to verify it passes**

Run: `tests/farm-args-smoke.sh`
Expected: `farm-args-smoke: ALL OK`. Also `bash -n bin/farm`.

- [ ] **Step 5: Commit**

```bash
git add bin/farm tests/farm-args-smoke.sh
git commit -m "feat(farm): ephemeral lifecycle — add/rm/clean, down --clean, all-device targets

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 3: `tap` target forms, farm-aware `serve` messages, usage text

**Files:**
- Modify: `bin/farm` (`cmd_tap` target resolution block, `cmd_serve` messages, `usage()`)
- Modify: `tests/farm-args-smoke.sh` (append tap target checks)

**Interfaces:**
- Consumes: `instance_of`, `role_of`, `require_instance`, `reference_points_for`, `udid_for`, `is_standing` (Task 1).
- Produces: `tap <role|instance|full-name|udid> …` — instances inherit the role's geometry gate. Documented in Task 5.

- [ ] **Step 1: Append failing checks to `tests/farm-args-smoke.sh`**

Insert before the `# cleanup:` line:

```bash
# --- Task 3 checks: tap target parsing ---

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap iphone-2 10 10
check_contains "tap missing instance refused" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap "$SCRATCH_FARM-iphone-2" 10 10
check_contains "tap full name stripped and refused" "not created in farm"

run env FARM="$SCRATCH_FARM" "$FARM_BIN" tap bogusrole-2 10 10
check_contains "tap unknown role refused" "catalog: iphone ipad small"
```

- [ ] **Step 2: Run test to verify the new checks fail**

Run: `tests/farm-args-smoke.sh`
Expected: the three new checks FAIL (current `cmd_tap` treats any non-role target as a raw UDID and proceeds to `describe-ui` → wrong error path / long baguette failure).

- [ ] **Step 3: Replace `cmd_tap`'s target-resolution block**

Replace the block that begins `local udid role="" ref=""` and ends with the `else udid="$target"` branch (old lines 252–260) with:

```bash
  local udid inst="" role="" ref=""
  if [[ "$target" =~ ^[0-9A-Fa-f]{8}(-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}$ ]]; then
    udid="$target"   # raw UDID: no geometry gate (role unknown)
  else
    inst=$(instance_of "$target")
    require_instance "$inst"
    role=$(role_of "$inst")
    ref=$(reference_points_for "$role")
    udid=$(resolve_or_die "$inst")
  fi
```

Then, in the two later messages that print `${role:-$udid}`, change them to `${inst:-$udid}` so the label names the exact device instance (e.g. `iphone-2`), and update `cmd_tap`'s usage line to:

```bash
  [ $# -ge 3 ] || { echo "usage: farm tap <role|instance|full-name|udid> <x> <y> [--retries N] [--duration s]" >&2; exit 1; }
```

- [ ] **Step 4: Update `cmd_serve` messages to name the farm**

Three message edits (logic unchanged):

- `"farm: already serving this farm — …"` → `"farm: already serving farm '$FARM' — http://localhost:${port}/farm"`
- `"farm: port ${port} is serving a DIFFERENT device set (${matched}/${total} of this farm's UDIDs found)."` → `"farm: port ${port} is serving a DIFFERENT device set — not farm '$FARM' (${matched}/${total} of its UDIDs found)."`
- `"farm view: http://localhost:${port}/farm"` (both occurrences) → `"farm '$FARM' view: http://localhost:${port}/farm"`

- [ ] **Step 5: Replace `usage()`**

```bash
usage() {
  cat >&2 <<'EOF'
usage: FARM=<name> farm <command>          (farm name defaults to 'bakery')
  up                              create missing standing devices, boot all (headless, idempotent)
  status [--json]                 per-device role/tier/name/udid/state; --json for agents
  farms                           list farms under ~/Library/Developer/Farms
  udid <target>                   print one UDID (target: role | instance | full name)
  add <role> [N] [--json]         create + boot N ephemeral devices (default 1); names get -2, -3, …
  rm <instance…>                  shutdown + delete ephemerals (refuses standing devices)
  clean                           delete ALL ephemerals in this farm
  install <path/to/.app> [tgt…]   install to every device in the farm, or named targets
  launch <bundle-id> [tgt…]       launch app
  terminate <bundle-id> [tgt…]    terminate app
  tap <target> <x> <y> [--retries N] [--duration s]
                                  verified tap: a11y diff on stdout,
                                  exit 0=change 1=no-effect 2=geometry-refused 3=tool-failure
  serve [--detach|--stop]         single-window live view; --detach survives the shell, --stop kills it
  down [--clean]                  shut down all devices; --clean deletes ephemerals first
  reset                           delete EVERYTHING in the set, recreate standing (not booted)
EOF
  exit 1
}
```

- [ ] **Step 6: Run test to verify it passes**

Run: `tests/farm-args-smoke.sh`
Expected: `farm-args-smoke: ALL OK`. Also `bash -n bin/farm`.

- [ ] **Step 7: Commit**

```bash
git add bin/farm tests/farm-args-smoke.sh
git commit -m "feat(farm): instance-aware tap targets, farm-named serve messages, new usage

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 4: Opt-in lifecycle smoke on a throwaway farm

**Files:**
- Create: `tests/farm-lifecycle-smoke.sh`

**Interfaces:**
- Consumes: the full command surface from Tasks 1–3 (`add`, `rm`, `clean`, `status --json`, `farms`).
- Produces: the repo's proof that ephemeral numbering, tiering, and cleanup work against real simulators.

- [ ] **Step 1: Write the test**

Create `tests/farm-lifecycle-smoke.sh` (mode 755):

```bash
#!/bin/bash
# farm-lifecycle-smoke.sh — OPT-IN: creates and boots REAL simulators
# (~2-3 minutes, ~2 GB transient disk) in a throwaway farm, then deletes it.
# Verifies: add numbering (lowest free ≥2), tier reporting, rm, clean, farms.
set -uo pipefail

FARM_BIN="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
export FARM="smoketest"
SET="$HOME/Library/Developer/Farms/$FARM"
fails=0

check() {  # $1 = description, $2 = 0/1 (pass if $2 -eq 0)
  if [ "$2" -eq 0 ]; then echo "ok: $1"; else echo "FAIL: $1"; fails=$((fails + 1)); fi
}

teardown() {
  xcrun simctl --set "$SET" shutdown all 2>/dev/null || true
  xcrun simctl --set "$SET" delete all 2>/dev/null || true
  rm -rf "$SET"
}
trap teardown EXIT

# Start clean even if a previous run crashed
teardown

# 1. add 2 smalls to an empty farm: warns about standing, creates small-2 + small-3
err=$("$FARM_BIN" add small 2 --json 2>&1 >/tmp/farm-lifecycle-add.json)
printf '%s' "$err" | grep -q "standing matrix not created"
check "add on empty farm warns about standing matrix" $?
jq -es '[.[].instance] == ["small-2","small-3"]' /tmp/farm-lifecycle-add.json >/dev/null
check "first two ephemerals are small-2, small-3" $?

# 2. status --json reports farm name and two ephemerals
st=$("$FARM_BIN" status --json)
printf '%s' "$st" | jq -e '.farm == "smoketest"' >/dev/null
check "status --json carries farm name" $?
printf '%s' "$st" | jq -e '[.devices[] | select(.tier=="ephemeral")] | length == 2' >/dev/null
check "status shows two ephemerals" $?
printf '%s' "$st" | jq -e '[.devices[] | select(.tier=="standing" and .state=="missing")] | length == 3' >/dev/null
check "standing trio reported missing (never auto-created)" $?

# 3. rm small-2, then add 1 more: numbering reuses the lowest free slot (2)
"$FARM_BIN" rm small-2 >/dev/null 2>&1
check "rm small-2 exits 0" $?
readd=$("$FARM_BIN" add small --json 2>/dev/null)
printf '%s' "$readd" | jq -e '.instance == "small-2"' >/dev/null
check "add reuses freed slot small-2" $?

# 4. clean sweeps both remaining ephemerals
cleanout=$("$FARM_BIN" clean 2>&1)
printf '%s' "$cleanout" | grep -q "2 ephemeral device(s) removed"
check "clean removed exactly 2" $?
"$FARM_BIN" status --json | jq -e '[.devices[] | select(.tier=="ephemeral")] | length == 0' >/dev/null
check "no ephemerals after clean" $?

# 5. farms lists the throwaway farm
"$FARM_BIN" farms 2>/dev/null | grep -q "smoketest"
check "farms lists smoketest" $?

echo
if [ "$fails" -eq 0 ]; then echo "farm-lifecycle-smoke: ALL OK"; else
  echo "farm-lifecycle-smoke: $fails FAILURE(S)"; exit 1; fi
```

- [ ] **Step 2: Run it**

Run: `chmod +x tests/farm-lifecycle-smoke.sh && tests/farm-lifecycle-smoke.sh`
Expected: `farm-lifecycle-smoke: ALL OK` in ~2–3 minutes (three headless boots of iPhone 16e ephemerals). If a check fails, fix `bin/farm`, not the test, unless the test's expectation contradicts the spec.

- [ ] **Step 3: Verify the throwaway farm is gone**

Run: `ls "$HOME/Library/Developer/Farms/" 2>/dev/null; xcrun simctl --set "$HOME/Library/Developer/Farms/smoketest" list devices 2>/dev/null | grep -c smoketest || true`
Expected: no `smoketest` directory listed.

- [ ] **Step 4: Commit**

```bash
git add tests/farm-lifecycle-smoke.sh
git commit -m "test(farm): opt-in lifecycle smoke — add numbering, tiers, rm, clean, farms

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 5: Documentation — skill, agent contract, references sweep

**Files:**
- Modify: `skills/simulator-farm/SKILL.md`
- Modify: `skills/simulator-farm/references/agent-contract.md`
- Modify: `skills/simulator-farm/references/recipes.md`, `skills/simulator-farm/references/pixel-diff-bounds.md`, `tests/describe-concurrency-smoke.sh`, `tests/parallel-smoke.sh`, `tests/recording-concurrency-smoke.sh` (mechanical path sweep only, where `BaguetteFarm` appears)

**Interfaces:**
- Consumes: the final command surface (Tasks 1–3) and cleanup contract from the spec.
- Produces: the skill text agents actually follow. No code interfaces.

- [ ] **Step 1: Update `SKILL.md` — identity, session flow, device-set rule, serve note, admin reference, scale honesty**

Six edits (old text is verbatim from the current file):

1. Replace the intro paragraph ("A standing farm of three headless simulators in a dedicated device set — …") with:

```markdown
Named farms of headless simulators, each in a dedicated CoreSimulator device
set at `~/Library/Developer/Farms/<name>`. `FARM=<name>` selects the farm
(default `bakery`); device names carry the farm prefix (`bakery-iphone`).
Every farm has a standing trio — `iphone` (iPhone 17 Pro), `ipad` (iPad Pro
13" M5), `small` (iPhone 16e), all iOS 26.5 — plus optional ephemeral burst
devices (`bakery-iphone-2`, …) created with `farm add` for parallel passes
and deleted afterward. Admin is one Bash call via
`/Users/justin/dev/ios/Bakery/bin/farm`; agents spend tokens driving and
reading screens, not on device management.
```

2. In `## Session flow`, after the `farm install` / `farm launch` step, insert:

```markdown
N. Need more parallel devices? `farm add <role> [N] --json` boots ephemerals
   (`iphone-2`, `iphone-3`, …) that work with every farm command including the
   `farm tap` geometry gate. CLEANUP CONTRACT: whoever runs `add` must `farm
   rm` exactly those instances at pass end — success or failure. Agents use
   targeted `rm`, never `farm clean` (another agent may be bursting in the
   same farm); `farm clean` / `farm down --clean` is the orchestrator's
   session-end sweep for leaked ephemerals.
```

(Number it to fit the existing list and renumber the following items.)

3. Replace the bullet:
   `- Every baguette call takes `--device-set "$HOME/Library/Developer/BaguetteFarm"`.`
   with:

```markdown
- Every baguette call takes `--device-set "$HOME/Library/Developer/Farms/<farm>"`
  (default farm: `.../Farms/bakery`). Get the exact path from
  `farm status --json` → `.deviceSet`.
```

4. In `## Machine-wide state`, replace the sentence "Device names collide across farms by design (`farm-iphone` exists in every farm), so a responding server is not proof it serves *your* farm" with:

```markdown
Device names are farm-prefixed (`bakery-iphone` vs `scratch-iphone`), so name
collisions across farms are gone; `farm serve`'s pre-flight still compares
UDIDs as defense in depth — don't hand-roll port checks.
```

5. In `## Parallel safety`, append:

```markdown
Burst scale honesty: the verified claim is THREE devices at tap-scale
workloads. A burst farm of 6–8 devices is expected to work by the same
mechanism (distinct UDIDs, per-device commands) but is UNVERIFIED — first
anomaly on a bursted farm, re-run the device solo before reporting.
```

6. Replace the `## Admin reference` command list with:

```markdown
`FARM=<name>` env selects the farm (default `bakery`).
`up | status [--json] | farms | udid <target> | add <role> [N] [--json] |
rm <instance…> | clean | install <.app> [tgt…] | launch <bundle-id> [tgt…] |
terminate <bundle-id> [tgt…] |
tap <target> <x> <y> [--retries N] [--duration s] |
serve [--detach|--stop] | down [--clean] | reset`
— targets are role (`iphone`), instance (`iphone-2`), or full name; see
`/Users/justin/dev/ios/Bakery/bin/farm`.
```

- [ ] **Step 2: Update `references/agent-contract.md`**

Four edits:

1. Replace all three literal occurrences of `$HOME/Library/Developer/BaguetteFarm` with `{DEVICE_SET}` (lines 7, 31, 32). The device-set line in the header block becomes:
   `- Device set (required on every baguette call): {DEVICE_SET}`

2. Replace the constraint `- No source edits, no xcodebuild, no git, no simctl create/delete/erase/shutdown.` with:

```markdown
- No source edits, no xcodebuild, no git, no raw simctl
  create/delete/erase/shutdown. Device lifecycle only via `farm add` /
  `farm rm`, and ONLY if your instructions explicitly call for burst devices.
- If you created burst devices with `farm add`, you MUST `farm rm` exactly
  those instances before reporting — success or failure. Never run
  `farm clean` (another agent may be bursting in the same farm).
```

3. Replace the serve constraint's parenthetical "(device names collide across farms)" with "(the pre-flight UDID check exists because only UDIDs prove which farm a server serves)".

4. In the Role line of the header block, append: `{ROLE} may be an ephemeral instance like iphone-2 — farm commands accept it everywhere a role is accepted, and farm tap gates on the underlying role's geometry.`

- [ ] **Step 3: Mechanical `BaguetteFarm` sweep in living tooling**

```bash
grep -rln 'Library/Developer/BaguetteFarm' skills/ tests/ bin/
```

For each hit in `skills/simulator-farm/references/*.md` and `tests/*.sh` (NOT `docs/` — historical records stay), apply:

```bash
sed -i '' 's|Library/Developer/BaguetteFarm|Library/Developer/Farms/bakery|g' <file>
```

Then re-run `grep -rn 'BaguetteFarm' bin/ skills/ tests/` — expected: zero hits.

- [ ] **Step 4: Verify the skill renders correctly**

Run: `head -30 skills/simulator-farm/SKILL.md` and confirm the intro reads as one coherent paragraph; run `tests/farm-args-smoke.sh` once more (docs changes must not have touched behavior).

- [ ] **Step 5: Commit**

```bash
git add skills/ tests/
git commit -m "docs(farm): skill + agent contract for named farms, burst devices, cleanup contract

Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>"
```

---

### Task 6: Migration to `Farms/bakery` + memory update

**Files:**
- No repo changes (operational task + memory files outside the repo)
- Modify: `/Users/justin/.claude/projects/-Users-justin-dev-ios-Bakery/memory/simulator-farm.md`
- Modify: `/Users/justin/.claude/projects/-Users-justin-dev-ios-Bakery/memory/MEMORY.md`

**Interfaces:**
- Consumes: the finished CLI (Tasks 1–3).
- Produces: a live `bakery` farm; retired `BaguetteFarm` set; memory that matches reality.

- [ ] **Step 1: Stop any old serve and retire the old device set**

```bash
OLD="$HOME/Library/Developer/BaguetteFarm"
[ -f "$OLD/.serve.pid" ] && kill "$(cat "$OLD/.serve.pid")" 2>/dev/null || true
xcrun simctl --set "$OLD" shutdown all 2>/dev/null || true
xcrun simctl --set "$OLD" delete all
rm -rf "$OLD"
```

Expected: `$OLD` gone; `df -h /` shows ~12 GB reclaimed (APFS may free lazily — do not block on the number).

- [ ] **Step 2: Bring up the bakery farm and verify**

```bash
bin/farm up
bin/farm status --json | jq '{farm, devices: [.devices[] | {instance, tier, state}]}'
bin/farm farms
```

Expected: three standing devices (`bakery-iphone`, `bakery-ipad`, `bakery-small`) reach `Booted` (cold boot up to ~2 min; remember simctl reports Booted before SpringBoard renders); `farms` lists `bakery … ← current`. Then screenshot-verify one device is really up:

```bash
U=$(bin/farm udid iphone)
baguette screenshot --udid "$U" --device-set "$HOME/Library/Developer/Farms/bakery" --scale 2 -o /tmp/bakery-up.jpg
```

Read `/tmp/bakery-up.jpg` — expect SpringBoard (or boot bar → wait and retry).

- [ ] **Step 3: Run the fast smoke against the live default farm**

Run: `tests/farm-args-smoke.sh`
Expected: ALL OK (it uses its own scratch farm name; the live bakery farm is untouched).

- [ ] **Step 4: Update memory**

Overwrite `/Users/justin/.claude/projects/-Users-justin-dev-ios-Bakery/memory/simulator-farm.md` with:

```markdown
---
name: simulator-farm
description: Named headless iOS simulator farms (Bakery repo) — FARM env selects the farm, standing trio + ephemeral burst devices via farm add/rm/clean
metadata:
  type: project
---

Justin has named simulator farms (built 2026-08-02, named-farms rework
2026-08-22) managed by `/Users/justin/dev/ios/Bakery/bin/farm`. `FARM=<name>`
(default `bakery`) selects a farm; each is a dedicated device set at
`~/Library/Developer/Farms/<name>` with farm-prefixed device names
(`bakery-iphone`). Standing trio per farm: iphone = iPhone 17 Pro 402×874,
ipad = iPad Pro 13" M5 1032×1376, small = iPhone 16e 390×844, iOS 26.5.
Ephemeral burst devices: `farm add <role> [N] --json` (names get -2, -3, …),
`farm rm <instance…>`, `farm clean` sweeps all ephemerals. The old
`BaguetteFarm` set was retired 2026-08-22. Global skill `simulator-farm`
(symlinked into ~/.claude/skills from the Bakery repo) carries the driving
rules and agent contract.

**Why:** iOS validation across idioms in parallel without Simulator.app focus
hazards; admin is one Bash call so agents spend tokens driving/reading screens.

**How to apply:** For any iOS/iPadOS device validation, invoke the
`simulator-farm` skill and use `farm` instead of creating ad-hoc simulators.
Taps: `farm tap <target> <x> <y>` (verified tap — a11y diff, geometry gate,
exit 0/1/2/3; target = role, instance like `iphone-2`, full name, or UDID).
Cleanup contract: whoever runs `farm add` must `farm rm` exactly those
instances at pass end; only the orchestrator runs `farm clean` / `farm down
--clean`. Standing devices are never auto-deleted. Human observation:
`farm serve --detach` → localhost:8421/farm (`--stop` to kill). Key empirical
limits (findings docs in repo): rotation is UNTRUSTWORTHY for automated
observation (structural — never derive coordinates post-rotation;
keyboard-raise is the sanctioned resize trigger); headless recordVideo WORKS,
including concurrent with tap-driving on other devices; parallel tap-scale
driving verified NO-CROSS-TALK at three devices (burst farms beyond that are
unverified — first anomaly, re-run solo); describe-ui wrong-device P0 seen
once in the field, not reproduced in 900 hammer calls — dimension-check every
read.
```

Update the `MEMORY.md` index line to:

```markdown
- [Simulator farm](simulator-farm.md) — named farms (default `bakery`) under ~/Library/Developer/Farms; standing trio + ephemeral burst via farm add/rm/clean
```

- [ ] **Step 5: Final verification sweep**

```bash
grep -rn 'BaguetteFarm' bin/ skills/ tests/ || echo "clean"
bin/farm status
git log --oneline -6
```

Expected: "clean"; status shows farm 'bakery' with three Booted standing rows; five feature commits present. Report done with this evidence.

---

## Self-review notes

- Spec coverage: identity/naming (T1), migration (T6), catalog + measurement rule (T1), ephemerals + numbering (T2, proven in T4), command surface (T1–T3), cleanup contract (T2 code, T5 docs), serve/ports (T3), error handling (T1–T3 tests), scale honesty + doc updates (T5), memory (T6), both test tiers (T1–T4).
- Type consistency: `instance_of`/`role_of`/`require_instance`/`resolve_or_die`/`all_devices_tsv` are defined in Task 1 and consumed by name in Tasks 2–3; JSON keys `instance/role/tier/name/udid/state` and top-level `farm/deviceSet` are identical in `emit_device_json` (T1), `cmd_add --json` (T2), and the lifecycle assertions (T4).
