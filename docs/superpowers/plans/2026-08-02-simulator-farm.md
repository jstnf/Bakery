# Simulator Farm Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A standing multi-device simulator farm (`farm` CLI + `simulator-farm` skill) in a dedicated CoreSimulator device set, driven headlessly by baguette, observable in one browser window.

**Architecture:** `bin/farm` is a bash CLI whose every underlying call carries `--set`/`--device-set $FARM_SET`, making the device-set boundary the safety guard. Devices boot headlessly (`baguette boot`) so no Simulator.app window exists. A skill carries the driving/validation knowledge; two empirical smoke tests (rotation, recording) gate what the skill is allowed to claim.

**Tech Stack:** bash, `xcrun simctl`, `baguette` 0.1.85 (`/opt/homebrew/bin/baguette`), `jq` (`/usr/bin/jq`), Xcode 26.5.

## Global Constraints

- Device set: `FARM_SET="${FARM_DEVICE_SET:-$HOME/Library/Developer/BaguetteFarm}"`. Every `simctl` call uses `--set "$FARM_SET"`; every `baguette` call uses `--device-set "$FARM_SET"`. No exceptions.
- Runtime: `com.apple.CoreSimulator.SimRuntime.iOS-26-5`.
- Matrix: `iphone` → `com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro`; `ipad` → `com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB`; `small` → `com.apple.CoreSimulator.SimDeviceType.iPhone-16e`. Device names are `farm-<role>`.
- Never target `booted`. Never touch the default device set (verification steps diff it).
- Script conventions: `set -euo pipefail`; data → stdout, status/errors → stderr; unknown role = error, never "all".
- `describe-ui` always with `2>/dev/null` (stderr corrupts JSON).
- Verification against real devices happens in the REAL farm set (that's the deliverable); logic-only checks use a temp set via `FARM_DEVICE_SET`.
- Commit after every task from `/Users/justin/dev/ios/Bakery` with an absolute `cd`.
- Demo app for smoke tests: NotiWindow example, built from `/Users/justin/dev/ios/NotiWindow` (scheme `NotiWindowExample`, bundle id `dev.justinf.NotiWindowExample`).

---

### Task 1: `bin/farm` skeleton — config, roles, `status`, `udid`

**Files:**
- Create: `bin/farm` (executable)
- Create: `README.md` (stub: one paragraph + pointer to spec)

**Interfaces:**
- Produces: `farm status [--json]` → JSON `{baguette, deviceSet, devices:[{role,name,udid,state}]}` (udid `null`, state `"missing"` when not created); `farm udid <role>` → single UDID line on stdout, exit 1 with message if missing/unknown; internal helpers `devicetype_for`, `name_for`, `udid_for`, `state_for`, `simctl` (set-scoped wrapper), `require_role` used by all later tasks.

- [ ] **Step 1: Write `bin/farm` with config, helpers, dispatch, `status`, `udid`**

```bash
#!/bin/bash
# farm — admin CLI for the Bakery simulator farm.
# Every device lives in a dedicated CoreSimulator device set; nothing here
# can touch the default Xcode simulators.
set -euo pipefail

FARM_SET="${FARM_DEVICE_SET:-$HOME/Library/Developer/BaguetteFarm}"
RUNTIME="com.apple.CoreSimulator.SimRuntime.iOS-26-5"
ROLES=(iphone ipad small)

devicetype_for() {
  case "$1" in
    iphone) echo com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro ;;
    ipad)   echo com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB ;;
    small)  echo com.apple.CoreSimulator.SimDeviceType.iPhone-16e ;;
    *)      return 1 ;;
  esac
}

name_for() { echo "farm-$1"; }

require_role() {
  devicetype_for "$1" >/dev/null 2>&1 \
    || { echo "farm: unknown role '$1' (roles: ${ROLES[*]})" >&2; exit 1; }
}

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

cmd_status() {
  local ver; ver=$(baguette --version)
  if [ "${1:-}" = "--json" ]; then
    for role in "${ROLES[@]}"; do
      jq -nc --arg role "$role" --arg name "$(name_for "$role")" \
        --arg udid "$(udid_for "$role")" --arg state "$(state_for "$role")" \
        '{role:$role, name:$name,
          udid:(if $udid=="" then null else $udid end),
          state:(if $state=="" then "missing" else $state end)}'
    done | jq -sc --arg baguette "$ver" --arg set "$FARM_SET" \
             '{baguette:$baguette, deviceSet:$set, devices:.}'
  else
    echo "baguette $ver — set: $FARM_SET"
    for role in "${ROLES[@]}"; do
      local u s; u=$(udid_for "$role"); s=$(state_for "$role")
      printf '%-8s %-12s %-38s %s\n' \
        "$role" "$(name_for "$role")" "${u:-—}" "${s:-missing}"
    done
  fi
}

cmd_udid() {
  [ $# -eq 1 ] || { echo "usage: farm udid <role>" >&2; exit 1; }
  require_role "$1"
  local u; u=$(udid_for "$1")
  [ -n "$u" ] || { echo "farm: '$1' not created — run 'farm up'" >&2; exit 1; }
  echo "$u"
}

usage() {
  cat >&2 <<'EOF'
usage: farm <command>
  up                              create missing devices, boot all (headless, idempotent)
  status [--json]                 per-role name/udid/state; --json for agents
  udid <role>                     print one UDID (roles: iphone ipad small)
  install <path/to/.app> [role…]  install to all farm devices, or named roles
  launch <bundle-id> [role…]      launch app
  terminate <bundle-id> [role…]   terminate app
  serve                           single-window live view of all devices (blocks)
  down                            shut down all farm devices (keeps them)
  reset                           delete + recreate all farm devices (not booted)
EOF
  exit 1
}

cmd="${1:-}"; [ $# -gt 0 ] && shift
case "$cmd" in
  status)    cmd_status "$@" ;;
  udid)      cmd_udid "$@" ;;
  *)         usage ;;
esac
```

- [ ] **Step 2: Make executable; verify unknown-role failure and empty-set status in a temp set**

```bash
cd /Users/justin/dev/ios/Bakery && chmod +x bin/farm
T=$(mktemp -d -t farmtest)
FARM_DEVICE_SET="$T" bin/farm status --json | jq .
FARM_DEVICE_SET="$T" bin/farm udid iphone; echo "exit=$?"
FARM_DEVICE_SET="$T" bin/farm udid watch; echo "exit=$?"
rm -rf "$T"
```

Expected: JSON with three devices, all `"udid": null, "state": "missing"`; `udid iphone` prints the not-created message, exit 1; `udid watch` prints unknown-role message listing valid roles, exit 1. (Run with `|| true` around the failing calls since `set -e` isn't active in your shell — expect nonzero exits.)

- [ ] **Step 3: Write `README.md` stub**

```markdown
# Bakery

Simulator-farm tooling for agent-driven iOS/iPadOS validation.

- `bin/farm` — admin CLI (dedicated CoreSimulator device set; headless boots via baguette).
- `skills/simulator-farm/` — the skill agents load to drive and validate on the farm.

Design: `docs/superpowers/specs/2026-08-02-simulator-farm-design.md`.
```

- [ ] **Step 4: Commit**

```bash
cd /Users/justin/dev/ios/Bakery && git add -A && git commit -m "feat: farm CLI skeleton with status and udid"
```

---

### Task 2: `farm up` and `farm down`

**Files:**
- Modify: `bin/farm` (add `cmd_up`, `cmd_down`; register in dispatch)

**Interfaces:**
- Consumes: `udid_for`, `state_for`, `devicetype_for`, `name_for`, `simctl`, `ROLES`, `RUNTIME` from Task 1.
- Produces: `farm up` (idempotent create+headless boot, per-role progress on stderr), `farm down`.

- [ ] **Step 1: Add commands**

```bash
cmd_up() {
  mkdir -p "$FARM_SET"
  for role in "${ROLES[@]}"; do
    local u; u=$(udid_for "$role")
    if [ -z "$u" ]; then
      u=$(simctl create "$(name_for "$role")" "$(devicetype_for "$role")" "$RUNTIME")
      echo "created $role → $u" >&2
    fi
    if [ "$(state_for "$role")" != "Booted" ]; then
      echo "booting $role (headless)…" >&2
      baguette boot --udid "$u" --device-set "$FARM_SET" >&2
    fi
  done
  if baguette lifetime 2>/dev/null | grep -q "shuts the device down"; then
    echo "note: Simulator.app lifetime would shut devices down on quit;" >&2
    echo "      run 'baguette lifetime --detach' (machine-wide) to keep the farm up." >&2
  fi
  cmd_status
}

cmd_down() { simctl shutdown all; echo "farm shut down (devices kept)" >&2; }
```

Dispatch: add `up) cmd_up ;;` and `down) cmd_down ;;` above `*)`.

- [ ] **Step 2: Snapshot the default device set, then bring the real farm up**

```bash
xcrun simctl list devices > /private/tmp/claude-501/-Users-justin-dev-ios-Bakery/fa53a34b-62ab-4642-9725-d86f8acd339e/scratchpad/default-before.txt
cd /Users/justin/dev/ios/Bakery && bin/farm up
```

Expected: three `created` + three `booting` lines, then a status table with all roles `Booted`. If `baguette boot` fails for iPhone 16e vs the runtime, that's a matrix bug to surface, not to paper over.

- [ ] **Step 3: Verify idempotency and default-set isolation**

```bash
cd /Users/justin/dev/ios/Bakery && bin/farm up
xcrun simctl list devices > /private/tmp/claude-501/-Users-justin-dev-ios-Bakery/fa53a34b-62ab-4642-9725-d86f8acd339e/scratchpad/default-after.txt
diff /private/tmp/claude-501/-Users-justin-dev-ios-Bakery/fa53a34b-62ab-4642-9725-d86f8acd339e/scratchpad/default-before.txt /private/tmp/claude-501/-Users-justin-dev-ios-Bakery/fa53a34b-62ab-4642-9725-d86f8acd339e/scratchpad/default-after.txt && echo DEFAULT-SET-UNTOUCHED
```

Expected: second `up` creates/boots nothing (status only); diff empty → `DEFAULT-SET-UNTOUCHED`.

- [ ] **Step 4: Verify a farm device answers headlessly**

```bash
U=$(cd /Users/justin/dev/ios/Bakery && bin/farm udid iphone)
baguette screenshot --udid "$U" --device-set "$HOME/Library/Developer/BaguetteFarm" \
  -o /private/tmp/claude-501/-Users-justin-dev-ios-Bakery/fa53a34b-62ab-4642-9725-d86f8acd339e/scratchpad/farm-iphone-boot.jpg
```

Then **Read the JPEG**. Expected: SpringBoard (home screen), not black. A black frame = boot not actually serving frames; stop and investigate before continuing.

- [ ] **Step 5: Commit**

```bash
cd /Users/justin/dev/ios/Bakery && git add -A && git commit -m "feat: farm up/down with headless boot and lifetime warning"
```

---

### Task 3: `farm install`, `launch`, `terminate`

**Files:**
- Modify: `bin/farm` (add `cmd_install`, `cmd_launch`, `cmd_terminate`, shared `targets_from_args`)

**Interfaces:**
- Consumes: helpers from Task 1; booted farm from Task 2.
- Produces: `farm install <.app> [role…]`, `farm launch <bundle-id> [role…]`, `farm terminate <bundle-id> [role…]` — default all roles; each requires the device to exist (clear error otherwise).

- [ ] **Step 1: Add commands**

```bash
targets_from_args() {   # echoes roles; validates each
  if [ $# -eq 0 ]; then echo "${ROLES[@]}"; else
    for r in "$@"; do require_role "$r"; done; echo "$@"
  fi
}

resolve_or_die() {
  local u; u=$(udid_for "$1")
  [ -n "$u" ] || { echo "farm: '$1' not created — run 'farm up'" >&2; exit 1; }
  echo "$u"
}

cmd_install() {
  [ $# -ge 1 ] || { echo "usage: farm install <path/to/.app> [role…]" >&2; exit 1; }
  local app="$1"; shift
  [ -d "$app" ] || { echo "farm: no .app bundle at '$app'" >&2; exit 1; }
  for role in $(targets_from_args "$@"); do
    simctl install "$(resolve_or_die "$role")" "$app"
    echo "installed on $role" >&2
  done
}

cmd_launch() {
  [ $# -ge 1 ] || { echo "usage: farm launch <bundle-id> [role…]" >&2; exit 1; }
  local bundle="$1"; shift
  for role in $(targets_from_args "$@"); do
    simctl launch "$(resolve_or_die "$role")" "$bundle" >&2
    echo "launched on $role" >&2
  done
}

cmd_terminate() {
  [ $# -ge 1 ] || { echo "usage: farm terminate <bundle-id> [role…]" >&2; exit 1; }
  local bundle="$1"; shift
  for role in $(targets_from_args "$@"); do
    simctl terminate "$(resolve_or_die "$role")" "$bundle" 2>/dev/null || true
    echo "terminated on $role" >&2
  done
}
```

Dispatch: `install) cmd_install "$@" ;;`, `launch) cmd_launch "$@" ;;`, `terminate) cmd_terminate "$@" ;;`.

- [ ] **Step 2: Build the demo app once (simulator build serves all idioms)**

```bash
cd /Users/justin/dev/ios/NotiWindow && xcodebuild build \
  -project Example/NotiWindowExample.xcodeproj -scheme NotiWindowExample \
  -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /private/tmp/claude-501/-Users-justin-dev-ios-Bakery/fa53a34b-62ab-4642-9725-d86f8acd339e/scratchpad/dd \
  2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)"
```

Expected: `BUILD SUCCEEDED`. If the generic destination refuses, fall back to `-destination 'platform=iOS Simulator,name=iPhone 17 Pro'` — the produced .app still installs on all three farm devices.

- [ ] **Step 3: Install + launch everywhere, screenshot-verify one device**

```bash
APP=$(find /private/tmp/claude-501/-Users-justin-dev-ios-Bakery/fa53a34b-62ab-4642-9725-d86f8acd339e/scratchpad/dd/Build/Products -name "NotiWindowExample.app" -maxdepth 3 | head -1)
cd /Users/justin/dev/ios/Bakery
bin/farm install "$APP"
bin/farm launch dev.justinf.NotiWindowExample
sleep 2
U=$(bin/farm udid small)
baguette screenshot --udid "$U" --device-set "$HOME/Library/Developer/BaguetteFarm" \
  -o /private/tmp/claude-501/-Users-justin-dev-ios-Bakery/fa53a34b-62ab-4642-9725-d86f8acd339e/scratchpad/farm-small-app.jpg
```

Then **Read the JPEG**. Expected: the NotiWindow demo screen on the 16e, not SpringBoard, not black.

- [ ] **Step 4: Verify role targeting and error paths**

```bash
cd /Users/justin/dev/ios/Bakery
bin/farm terminate dev.justinf.NotiWindowExample ipad
bin/farm launch dev.justinf.NotiWindowExample ipad
bin/farm install /nonexistent.app || echo "install-guard-ok"
bin/farm launch dev.justinf.NotiWindowExample watch || echo "role-guard-ok"
```

Expected: ipad-only terminate/launch succeed; both guards print their marker after a clear stderr message.

- [ ] **Step 5: Commit**

```bash
cd /Users/justin/dev/ios/Bakery && git add -A && git commit -m "feat: farm install/launch/terminate with role targeting"
```

---

### Task 4: `farm serve`

**Files:**
- Modify: `bin/farm` (add `cmd_serve`)

**Interfaces:**
- Produces: `farm serve` — prints the `/farm` URL to stderr, then `exec`s `baguette serve` (blocking; Ctrl-C to stop). Port from `FARM_PORT`, default 8421.

- [ ] **Step 1: Add command**

```bash
cmd_serve() {
  local port="${FARM_PORT:-8421}"
  echo "farm view: http://localhost:${port}/farm" >&2
  exec baguette serve --device-set "$FARM_SET" --port "$port"
}
```

Dispatch: `serve) cmd_serve ;;`.

- [ ] **Step 2: Verify the server sees exactly the farm devices**

```bash
cd /Users/justin/dev/ios/Bakery && bin/farm serve &>/private/tmp/claude-501/-Users-justin-dev-ios-Bakery/fa53a34b-62ab-4642-9725-d86f8acd339e/scratchpad/serve.log &
SERVE_PID=$!
sleep 3
curl -s http://localhost:8421/simulators.json | jq '[.. | objects | select(has("udid")) | .name] | sort' 
kill "$SERVE_PID"
```

Expected: exactly `farm-iphone`, `farm-ipad`, `farm-small` (shape of the JSON envelope may differ — the point is: all three farm devices, none of the default-set devices). If the jq path misses, inspect the raw JSON and adjust the check, then confirm the same three-device property.

- [ ] **Step 3: Human check (report, don't block)**

Note in the task report: the user can run `bin/farm serve` and open `http://localhost:8421/farm` to see all three tiles streaming. Not automatable here; the curl check above is the gate.

- [ ] **Step 4: Commit**

```bash
cd /Users/justin/dev/ios/Bakery && git add -A && git commit -m "feat: farm serve for single-window device view"
```

---

### Task 5: `farm reset`

**Files:**
- Modify: `bin/farm` (add `cmd_reset`)

**Interfaces:**
- Consumes: `cmd_up`'s create logic (extract shared `ensure_created`).
- Produces: `farm reset` — delete every farm-set device, recreate matrix (not booted).

- [ ] **Step 1: Extract `ensure_created` and add `cmd_reset`**

Refactor `cmd_up`'s create block into a helper used by both:

```bash
ensure_created() {   # $1 = role → echoes udid
  local u; u=$(udid_for "$1")
  if [ -z "$u" ]; then
    u=$(simctl create "$(name_for "$1")" "$(devicetype_for "$1")" "$RUNTIME")
    echo "created $1 → $u" >&2
  fi
  echo "$u"
}

cmd_reset() {
  simctl shutdown all 2>/dev/null || true
  simctl delete all
  echo "farm set emptied" >&2
  for role in "${ROLES[@]}"; do ensure_created "$role" >/dev/null; done
  echo "matrix recreated (not booted — run 'farm up')" >&2
}
```

In `cmd_up`, replace the create block with `u=$(ensure_created "$role")`.

- [ ] **Step 2: Verify in a TEMP set (leave the real farm alone)**

```bash
cd /Users/justin/dev/ios/Bakery
T=$(mktemp -d -t farmtest)
FARM_DEVICE_SET="$T" bin/farm reset
FARM_DEVICE_SET="$T" bin/farm status --json | jq -c '[.devices[].state]'
xcrun simctl --set "$T" delete all && rm -rf "$T"
```

Expected: reset on an empty temp set creates three devices, status shows `["Shutdown","Shutdown","Shutdown"]`; cleanup removes the temp set. Real farm and default set untouched (spot-check `bin/farm status` still shows Booted).

- [ ] **Step 3: Verify `cmd_up` still works after refactor**

```bash
cd /Users/justin/dev/ios/Bakery && bin/farm up
```

Expected: no-op (all booted), status table.

- [ ] **Step 4: Commit**

```bash
cd /Users/justin/dev/ios/Bakery && git add -A && git commit -m "feat: farm reset; share device-creation path with up"
```

---

### Task 6: Rotation smoke test (empirical gate for the skill's rotation claims)

**Files:**
- Create: `tests/rotation-smoke.sh` (executable)
- Create: `docs/findings/2026-08-02-headless-smoke.md` (rotation section)

**Interfaces:**
- Consumes: booted farm with demo app installed (Tasks 2–3).
- Produces: a written PASS/FAIL/PARTIAL verdict per device that Task 8's skill wording MUST honor.

- [ ] **Step 1: Write the smoke script**

```bash
#!/bin/bash
# rotation-smoke.sh <role> — rotate a farm device headlessly and check that
# observation (screenshot dims, describe-ui root frame) tracks the rotation.
set -euo pipefail
ROLE="${1:?usage: rotation-smoke.sh <role>}"
SET="${FARM_DEVICE_SET:-$HOME/Library/Developer/BaguetteFarm}"
FARM="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
U=$("$FARM" udid "$ROLE")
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
```

- [ ] **Step 2: Run on iphone and ipad**

```bash
cd /Users/justin/dev/ios/Bakery && chmod +x tests/rotation-smoke.sh
tests/rotation-smoke.sh iphone
tests/rotation-smoke.sh ipad
```

Expected if rotation is trustworthy headless: landscape screenshot dims are the portrait dims swapped; `describe-ui` root frame swaps to match (e.g. iPhone `402x874` → `874x402`); restored returns to portrait. **Read the landscape JPEG on each device** — content must actually be landscape, not portrait content letterboxed in a rotated canvas (the exact failure the grounding doc hit with Simulator.app).

- [ ] **Step 3: If landscape looks sane, tap-verify in landscape on iphone**

Launch the demo, describe-ui in landscape, pick the first demo row (`AXButton`/row whose label mentions tap), tap its frame center with the **landscape** root width/height, screenshot, Read it, confirm the row's state change.

```bash
SET="$HOME/Library/Developer/BaguetteFarm"; cd /Users/justin/dev/ios/Bakery
U=$(bin/farm udid iphone)
baguette orientation --udid "$U" --device-set "$SET" landscape-left; sleep 3
baguette describe-ui --udid "$U" --device-set "$SET" 2>/dev/null > /private/tmp/claude-501/-Users-justin-dev-ios-Bakery/fa53a34b-62ab-4642-9725-d86f8acd339e/scratchpad/ls-ui.json
jq '.frame' /private/tmp/claude-501/-Users-justin-dev-ios-Bakery/fa53a34b-62ab-4642-9725-d86f8acd339e/scratchpad/ls-ui.json   # pick a target from the tree, then:
# baguette tap --udid "$U" --device-set "$SET" --x <cx> --y <cy> --width <W> --height <H>
# screenshot + Read → confirm state change
baguette orientation --udid "$U" --device-set "$SET" portrait
```

- [ ] **Step 4: Record the verdict**

Write `docs/findings/2026-08-02-headless-smoke.md` with a `## Rotation` section: per-device table (screenshot dims swap? root frame swaps? content actually rotated? tap landed?), an explicit verdict line per device — `TRUSTWORTHY` / `UNTRUSTWORTHY` / `PARTIAL (<what works>)` — and the raw observed numbers. No optimistic rounding: if observation is inconsistent, the verdict is UNTRUSTWORTHY and the skill will say so.

- [ ] **Step 5: Commit**

```bash
cd /Users/justin/dev/ios/Bakery && git add -A && git commit -m "test: headless rotation smoke + findings"
```

---

### Task 7: Headless recording smoke test

**Files:**
- Modify: `docs/findings/2026-08-02-headless-smoke.md` (add `## Recording` section)

**Interfaces:**
- Consumes: booted farm + demo app; `extract-frames.swift` from `~/.claude/skills/inspecting-ios-simulator-animations/`.
- Produces: verdict on `simctl io recordVideo` against headless custom-set devices, honored by Task 8.

- [ ] **Step 1: Record a launch animation on iphone**

```bash
SET="$HOME/Library/Developer/BaguetteFarm"; cd /Users/justin/dev/ios/Bakery
U=$(bin/farm udid iphone); W=$(mktemp -d -t farmrec)
xcrun simctl --set "$SET" io "$U" recordVideo --force --codec h264 "$W/a.mov" & REC=$!
sleep 1
xcrun simctl --set "$SET" terminate "$U" dev.justinf.NotiWindowExample 2>/dev/null || true
xcrun simctl --set "$SET" launch "$U" dev.justinf.NotiWindowExample
sleep 3
kill -INT "$REC"; wait "$REC" 2>/dev/null || true
ls -la "$W/a.mov"
```

Expected: a non-trivial (>100 KB) .mov. Zero-byte or missing file = headless recording broken; that's the finding.

- [ ] **Step 2: Contact-sheet it and Read the frames**

```bash
swift /Users/justin/.claude/skills/inspecting-ios-simulator-animations/extract-frames.swift \
  "$W/a.mov" strip 0 3 0.3 8 150 "$W/sheet.png"
```

Read `sheet.png`. Expected: real frames showing the app appearing — not black, not frozen. Copy the sheet to the scratchpad before `$W` cleanup if needed as evidence.

- [ ] **Step 3: Write the `## Recording` verdict into the findings doc; commit**

```bash
cd /Users/justin/dev/ios/Bakery && git add -A && git commit -m "test: headless recordVideo smoke + findings"
```

---

### Task 8: Parallel-drive smoke (the farm's core promise)

**Files:**
- Create: `tests/parallel-smoke.sh` (executable)
- Modify: `docs/findings/2026-08-02-headless-smoke.md` (add `## Parallel drive` section)

**Interfaces:**
- Consumes: booted farm + demo app on all three devices.
- Produces: evidence that three devices accept concurrent gestures without cross-talk.

- [ ] **Step 1: Write the script — one concurrent tap sequence per device**

```bash
#!/bin/bash
# parallel-smoke.sh — drive all three farm devices concurrently; screenshot each
# before and after. Cross-talk (one device's gesture landing on another) would
# show as an unexpected state change on the wrong device.
set -euo pipefail
SET="${FARM_DEVICE_SET:-$HOME/Library/Developer/BaguetteFarm}"
FARM="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
BUNDLE="dev.justinf.NotiWindowExample"
OUT="${1:?usage: parallel-smoke.sh <output-dir>}"; mkdir -p "$OUT"

drive() {  # $1 role
  local u; u=$("$FARM" udid "$1")
  xcrun simctl --set "$SET" launch "$u" "$BUNDLE" >/dev/null 2>&1 || true
  sleep 2
  baguette screenshot --udid "$u" --device-set "$SET" -o "$OUT/$1-before.jpg" 2>/dev/null
  local rootw rooth
  read -r rootw rooth < <(baguette describe-ui --udid "$u" --device-set "$SET" 2>/dev/null \
    | jq -r '.frame | "\(.width) \(.height)"')
  # 20 center-screen taps, 0.2s apart — enough overlap to expose cross-talk
  for i in $(seq 1 20); do
    baguette tap --udid "$u" --device-set "$SET" \
      --x "$(echo "$rootw/2" | bc)" --y "$(echo "$rooth/4" | bc)" \
      --width "${rootw%.*}" --height "${rooth%.*}" 2>/dev/null
    sleep 0.2
  done
  baguette screenshot --udid "$u" --device-set "$SET" -o "$OUT/$1-after.jpg" 2>/dev/null
  echo "$1 done (root ${rootw}x${rooth})"
}

drive iphone & drive ipad & drive small &
wait
echo "screenshots in $OUT — Read before/after per device"
```

- [ ] **Step 2: Run it**

```bash
cd /Users/justin/dev/ios/Bakery && chmod +x tests/parallel-smoke.sh
tests/parallel-smoke.sh /private/tmp/claude-501/-Users-justin-dev-ios-Bakery/fa53a34b-62ab-4642-9725-d86f8acd339e/scratchpad/parallel
```

Expected: all three `done` lines; no baguette errors. **Read all six JPEGs.** Each device's before/after must show only its own expected change (taps at y=H/4 land in the demo's header/first rows — the point is per-device consistency, not a specific outcome). Any device showing an inexplicable state = possible cross-talk; investigate before writing the verdict.

- [ ] **Step 3: Write `## Parallel drive` verdict; commit**

```bash
cd /Users/justin/dev/ios/Bakery && git add -A && git commit -m "test: concurrent three-device drive smoke + findings"
```

---

### Task 9: The `simulator-farm` skill, contract template, symlink

**Files:**
- Create: `skills/simulator-farm/SKILL.md`
- Create: `skills/simulator-farm/references/agent-contract.md`
- Modify: `README.md` (usage section)
- Create: symlink `~/.claude/skills/simulator-farm` → `/Users/justin/dev/ios/Bakery/skills/simulator-farm`

**Interfaces:**
- Consumes: verdicts from `docs/findings/2026-08-02-headless-smoke.md` — **the skill's rotation/recording claims must match the findings verbatim** (adjust the marked paragraphs below if any verdict is not TRUSTWORTHY).
- Produces: globally-invocable skill.

- [ ] **Step 1: Write `SKILL.md`**

```markdown
---
name: simulator-farm
description: Use when validating iOS/iPadOS features, regression flows, or animations on simulators — drives the standing multi-device farm (iPhone/iPad/small-phone) headlessly via baguette, in parallel, without Simulator.app windows or focus hazards
---

# Simulator Farm

A standing farm of three headless simulators in a dedicated device set —
`iphone` (iPhone 17 Pro), `ipad` (iPad Pro 13" M5), `small` (iPhone 16e), all
iOS 26.5. Admin is one Bash call via `/Users/justin/dev/ios/Bakery/bin/farm`;
agents spend tokens driving and reading screens, not on device management.

## Session flow

1. `farm up` — idempotent; creates/boots whatever is missing. `farm status --json` for UDIDs.
2. Build ONCE with an absolute `cd` (one simulator build serves all idioms):
   `cd <project> && xcodebuild build -scheme <S> -destination 'generic/platform=iOS Simulator' -derivedDataPath <scratch>/dd 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)"`
3. `farm install <path/to/.app>` then `farm launch <bundle-id>`.
4. Dispatch ONE agent per role. Each prompt is built from
   `references/agent-contract.md` — fill every placeholder; do not trim the
   contract. Touch gestures, orientation changes, screenshots, and
   describe-ui are parallel-safe across distinct UDIDs.
5. Review evidence (below), then optionally `farm down`. The human can watch
   everything live: `farm serve` → http://localhost:8421/farm.

## Driving rules (hard-won; do not relearn these on the farm's time)

- Every command targets an explicit UDID. `--udid booted` does not exist here.
- Every baguette call takes `--device-set "$HOME/Library/Developer/BaguetteFarm"`.
- Launch the app, sleep 2, THEN `baguette describe-ui --udid $U --device-set … 2>/dev/null`
  — it dumps the FRONTMOST app, and stderr merged into stdout corrupts the JSON.
- The root node's frame is the gesture coordinate space, in points. Read it
  fresh; do not reuse cached sizes or bezel/chrome numbers.
- Verify EVERY tap: screenshot → Read → confirm the expected state change
  before the next step. A correct coordinate transform does not guarantee a
  correct landing; `{"ok":true}` proves delivery, not effect.
- Evidence is an unambiguous state change (a label flips, a toast disappears),
  never "the screenshot looks right".
- Token discipline: prefer `describe-ui` + jq filters over screenshots for
  reading state; use `baguette screenshot --scale 2` (or 3 on iPad) when you
  do need pixels; filter xcodebuild output always.

## Rotation

<!-- ADJUST THIS PARAGRAPH TO MATCH docs/findings/2026-08-02-headless-smoke.md -->
`baguette orientation --udid $U --device-set … <portrait|landscape-left|landscape-right|portrait-upside-down>`
is per-device and parallel-safe (no Device menu, no window focus). After
rotating: sleep 3, then confirm BOTH that screenshot pixel dims swapped AND
that the describe-ui root frame swapped, before deriving any coordinate. If
they disagree, report COULD-NOT-TEST — never tap blind.

## Animation checks

<!-- ADJUST THIS PARAGRAPH TO MATCH the Recording verdict in the findings doc -->
Record with `xcrun simctl --set "$HOME/Library/Developer/BaguetteFarm" io $U
recordVideo --force --codec h264 out.mov`, finalize with `kill -INT`, sleep
past the whole animation first. For frame extraction and animated-vs-snapped
reading, use the inspecting-ios-simulator-animations skill — coarse strips
cannot distinguish a snap from a smooth move; sample finer.
For timed gesture sequences use `baguette input` (newline-delimited JSON) —
separate CLI invocations add startup jitter that smears timing.

## Machine-wide state (the set boundary does NOT cover these)

- `baguette lifetime` — read before changing, restore after.
- `farm serve`'s port (8421) is shared; one server at a time.

## Reviewing agent reports

- COULD-NOT-TEST is a valid, welcome answer; an agent that always returns
  PASS is worthless.
- When two agents disagree, or one reports something surprising about app
  behavior: read the SOURCE. It is cheaper than another simulator run and it
  is definitive. Confidence and detail are not accuracy.
- Discount any finding whose preconditions were disturbed (e.g. the human was
  interacting with that device in the farm view mid-check).

## Admin reference

`farm up | status [--json] | udid <role> | install <.app> [role…] |
launch <bundle-id> [role…] | terminate <bundle-id> [role…] | serve | down | reset`
— see `/Users/justin/dev/ios/Bakery/bin/farm`.
```

- [ ] **Step 2: Write `references/agent-contract.md`**

```markdown
# Agent prompt contract — fill every {PLACEHOLDER}, trim nothing

You are validating {WHAT} on one simulator.

**Your device — the only one you may touch:**
- Role: {ROLE}; UDID: {UDID}
- Device set (required on every baguette call): `$HOME/Library/Developer/BaguetteFarm`
- App: {BUNDLE_ID} (already installed)

**Hard constraints:**
- Only ever target UDID {UDID}. Never target `booted`, never another device.
- No source edits, no xcodebuild, no git, no simctl create/delete/erase/shutdown.
- Do not change `baguette lifetime` or any machine-wide setting.

**Procedure:**
1. Launch: `xcrun simctl --set "$HOME/Library/Developer/BaguetteFarm" launch {UDID} {BUNDLE_ID}`; sleep 2.
2. Read the UI: `baguette describe-ui --udid {UDID} --device-set "$HOME/Library/Developer/BaguetteFarm" 2>/dev/null`
   (2>/dev/null is mandatory — stderr corrupts the JSON).
3. Your coordinate space is the ROOT NODE's frame, in points. Confirm it
   yourself; expected ≈ {EXPECTED_POINTS} but trust what you read, and re-read
   after any rotation or if a tap lands wrong.
4. Gestures: `baguette tap|swipe|… --udid {UDID} --device-set … --x … --y … --width <rootW> --height <rootH>`.
5. VERIFY EVERY TAP: screenshot (`baguette screenshot --udid {UDID} --device-set … --scale 2 -o f.jpg`),
   Read it, confirm the expected state change BEFORE continuing. `{"ok":true}`
   proves delivery, not effect. If a tap lands wrong: re-run describe-ui (the
   view may have scrolled) and recalibrate on a target with an unmistakable
   visual result.

**Checks to perform:**
{CHECKS — for each: the action, and the exact observable state change that counts as PASS}

**Reporting:**
- Per check: PASS / FAIL / COULD-NOT-TEST, with the evidence (what changed, which screenshot).
- COULD-NOT-TEST is explicitly permitted and preferred over guessing. If your
  observations are inconsistent (screenshot vs describe-ui disagree, dims that
  don't match any orientation), say so and stop that check.
- Report facts you observed, not inferences about app design intent.
```

- [ ] **Step 3: Symlink, update README usage, verify skill resolves**

```bash
ln -sfn /Users/justin/dev/ios/Bakery/skills/simulator-farm ~/.claude/skills/simulator-farm
ls -la ~/.claude/skills/simulator-farm/
```

Expected: symlink lists `SKILL.md` and `references/`. Add to README: a "Usage" section with the three-line session recipe (`farm up` → build+`farm install` → dispatch agents with the contract) and the `farm serve` URL.

- [ ] **Step 4: Reconcile skill text against findings**

Re-read `docs/findings/2026-08-02-headless-smoke.md`. If rotation or recording verdicts are UNTRUSTWORTHY/PARTIAL, rewrite the two marked SKILL.md paragraphs to state exactly what works and what must be reported as COULD-NOT-TEST. Delete the `<!-- ADJUST … -->` comments either way.

- [ ] **Step 5: Commit**

```bash
cd /Users/justin/dev/ios/Bakery && git add -A && git commit -m "feat: simulator-farm skill + agent contract; global symlink"
```

---

## Acceptance (maps to spec §Acceptance)

| Spec item | Covered by |
|---|---|
| 1. `farm up` from nothing, status sane | Task 2 steps 2–3 |
| 2. Default set untouched | Task 2 step 3 diff |
| 3. Install demo on all three, first-screenshot check | Task 3 step 3 |
| 4. Parallel tap-verify | Task 8 |
| 5. Rotation smoke | Task 6 |
| 6. `farm serve` renders three tiles | Task 4 step 2 (+ human check) |
| 7. `farm reset` isolation | Task 5 step 2 (temp set) |
| Headless recordVideo (spec risk 2) | Task 7 |
