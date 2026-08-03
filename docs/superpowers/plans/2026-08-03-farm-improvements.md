# Farm Improvements (Cycle 2) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Harden the simulator farm per the 2026-08-03 field report: verified taps with a geometry gate, detachable serve, two empirical concurrency tests, skill/contract updates, and six upstream issue drafts.

**Architecture:** Everything stays in the existing shapes — `bin/farm` gains two commands, `tests/` gains two smoke scripts whose verdicts append dated sections to the findings doc, the skill/contract absorb the new rules with verdict-gated wording, and `docs/upstream/` holds never-filed issue drafts.

**Tech Stack:** bash, `xcrun simctl`, `baguette` 0.1.85, `jq` (`/usr/bin/jq`), Xcode 26.5.

## Global Constraints

- Device set: `FARM_SET="${FARM_DEVICE_SET:-$HOME/Library/Developer/BaguetteFarm}"`; every simctl call via the set-scoped `simctl()` wrapper, every baguette call with `--device-set "$FARM_SET"`. Never touch the default device set.
- `describe-ui` always with `2>/dev/null`. Data → stdout, diagnostics → stderr. `set -euo pipefail`. In this codebase, command substitution swallows function exit codes under `set -e` — capture into a variable on a separate statement and guard the value (two prior bugs came from this).
- Portrait reference geometry (spec D1): iphone `402x874`, ipad `1032x1376`, small `390x844`.
- Findings doc `docs/findings/2026-08-02-headless-smoke.md` and the 08-03 field report are APPEND-ONLY source records: new dated sections only, never edits to existing ones.
- Demo app: `dev.justinf.NotiWindowExample`, already installed on all three farm devices; farm is up (verify with `bin/farm status`, run `bin/farm up` if needed).
- Commit from `/Users/justin/dev/ios/Bakery` with absolute `cd`; end every commit message with:
  `Co-Authored-By: Claude Fable 5 <noreply@anthropic.com>` and
  `Claude-Session: https://claude.ai/code/session_01FSPpfWDkYLNKyiG7kHTkiy`
- Upstream issues are DRAFTS ONLY — nothing is ever filed, no `gh` commands.

---

### Task 1: `farm tap` — verified tap with geometry gate

**Files:**
- Modify: `bin/farm` (add `reference_points_for`, `cmd_tap`; dispatch entry `tap) cmd_tap "$@" ;;` above `*)`; add `tap` line to `usage()`)

**Interfaces:**
- Consumes: `devicetype_for`, `udid_for`, `simctl`, `FARM_SET` (existing).
- Produces: `farm tap <role|udid> <x> <y> [--retries N] [--duration s]` — exit 0 (change, diff on stdout), 1 (no effect after retries), 2 (geometry refused/untrustworthy). Task 4 uses it in tap loops; Task 5 documents it.

- [ ] **Step 1: Check whether `baguette tap` supports `--duration`**

Run: `baguette tap --help 2>&1`
If a `--duration` option exists, pass it through; if not, accept-and-ignore the flag with a stderr note ("duration not supported by this baguette; ignored") and record the deviation in your report.

- [ ] **Step 2: Add `reference_points_for` next to the matrix helpers and `cmd_tap`**

```bash
# Portrait reference geometry per role. A matrix change MUST update this too —
# the farm tap geometry gate keys on it.
reference_points_for() {
  case "$1" in
    iphone) echo "402x874" ;;
    ipad)   echo "1032x1376" ;;
    small)  echo "390x844" ;;
    *)      return 1 ;;
  esac
}

cmd_tap() {
  [ $# -ge 3 ] || { echo "usage: farm tap <role|udid> <x> <y> [--retries N] [--duration s]" >&2; exit 1; }
  local target="$1" x="$2" y="$3"; shift 3
  local retries=2 duration=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --retries)  retries="$2"; shift 2 ;;
      --duration) duration="$2"; shift 2 ;;
      *) echo "farm: unknown tap option '$1'" >&2; exit 1 ;;
    esac
  done

  local udid role="" ref=""
  if devicetype_for "$target" >/dev/null 2>&1; then
    role="$target"; ref=$(reference_points_for "$target")
    local u; u=$(udid_for "$target")
    [ -n "$u" ] || { echo "farm: '$target' not created — run 'farm up'" >&2; exit 1; }
    udid="$u"
  else
    udid="$target"
  fi

  local w; w=$(mktemp -d -t farmtap)
  trap 'rm -rf "$w"' EXIT

  snapshot() { baguette describe-ui --udid "$udid" --device-set "$FARM_SET" 2>/dev/null; }
  project()  { jq -S '[.. | objects | select(has("role")) |
                       {role, label, value,
                        frame: {x: (.frame.x|round), y: (.frame.y|round),
                                w: (.frame.width|round), h: (.frame.height|round)}}]'; }
  dims() { jq -r '"\(.frame.width|round)x\(.frame.height|round)"'; }

  local pre; pre=$(snapshot)
  [ -n "$pre" ] || { echo "farm: describe-ui returned nothing for $udid" >&2; exit 1; }
  local predims; predims=$(printf '%s' "$pre" | dims)
  if [ -n "$ref" ] && [ "$predims" != "$ref" ]; then
    echo "farm: geometry sanity FAILED for $role: root $predims, expected $ref — refusing to tap" >&2
    exit 2
  fi
  local rootw="${predims%x*}" rooth="${predims#*x}"
  printf '%s' "$pre" | project > "$w/pre.json"

  local attempt=0 post postdims
  while :; do
    attempt=$((attempt + 1))
    local tapargs=(--udid "$udid" --device-set "$FARM_SET" --x "$x" --y "$y" --width "$rootw" --height "$rooth")
    [ -n "$duration" ] && tapargs+=(--duration "$duration")
    baguette tap "${tapargs[@]}" >/dev/null 2>&1 \
      || { echo "farm: baguette tap failed (attempt $attempt)" >&2; exit 1; }
    sleep 0.4
    post=$(snapshot)
    [ -n "$post" ] || { echo "farm: describe-ui returned nothing post-tap" >&2; exit 2; }
    postdims=$(printf '%s' "$post" | dims)
    if [ "$postdims" != "$predims" ]; then
      echo "farm: geometry changed mid-verify ($predims -> $postdims) — verification untrustworthy" >&2
      exit 2
    fi
    printf '%s' "$post" | project > "$w/post.json"
    if ! diff "$w/pre.json" "$w/post.json" > "$w/diff.txt"; then
      grep -E '^[<>]' "$w/diff.txt" | head -60
      exit 0
    fi
    [ "$attempt" -gt "$retries" ] && break
  done
  echo "farm: no observable a11y change after $attempt taps at ($x,$y) on ${role:-$udid}" >&2
  exit 1
}
```

Dispatch: `tap) cmd_tap "$@" ;;` above `*)`. Add to `usage()`:
`  tap <role|udid> <x> <y> [--retries N]  verified tap: a11y diff on stdout, exit 0=change 1=no-effect 2=geometry-refused`

- [ ] **Step 3: Verify the three exit paths on the real farm**

```bash
cd /Users/justin/dev/ios/Bakery && bash -n bin/farm
# Ensure demo app frontmost on iphone:
bin/farm launch dev.justinf.NotiWindowExample iphone; sleep 2
# (a) live coordinate → find a tappable row center from describe-ui, e.g. the first AXButton;
U=$(bin/farm udid iphone)
baguette describe-ui --udid "$U" --device-set "$HOME/Library/Developer/BaguetteFarm" 2>/dev/null \
  | jq -r '[.. | objects | select(.role=="AXButton" and .frame.y > 100)][0].frame | "\(.x + .width/2|round) \(.y + .height/2|round)"'
bin/farm tap iphone <cx> <cy>; echo "exit=$?"        # expect diff lines, exit 0
# (b) dead coordinate (empty area, e.g. mid-gap): expect exit 1 after 3 attempts
bin/farm tap iphone 200 60 --retries 1; echo "exit=$?"
# (c) geometry gate: point farm at a bogus role mapping by tapping ipad's udid AS a role? No —
# simulate: temporarily FARM_DEVICE_SET pointing at a set where farm-iphone doesn't exist is exit 1 (not 2).
# For exit 2, use the raw-udid post-swap path OR assert the role gate logic with an offline check:
bash -c 'source /dev/stdin <<EOF
$(sed -n "/^reference_points_for/,/^}/p" bin/farm)
[ "\$(reference_points_for iphone)" = "402x874" ] && echo ref-ok
EOF'
```

For (c), the honest end-to-end trigger for exit 2 needs a wrong-geometry tree, which cannot be forced on demand (that's the P0 bug). Verify the gate by temporarily testing with an intentionally wrong reference: run `farm tap` against `small` after editing NOTHING — instead add a one-off test invocation in your shell that calls the function with ref mismatch, e.g. copy `cmd_tap`'s gate lines into a scratch script with `ref="999x999"` and confirm it prints the refusal and exits 2. Show the output in your report. Do not commit scratch files.

- [ ] **Step 4: Verify tap loop compatibility (Task 4 consumes this)**

```bash
for i in 1 2 3; do bin/farm tap iphone <cx> <cy> >/dev/null; echo "tap$i exit=$?"; done
```
Expected: consistent exits (0 where state toggles each time; if the app reaches a terminal state and stops changing, exit 1 is correct behavior — note which occurred).

- [ ] **Step 5: Commit**

```bash
cd /Users/justin/dev/ios/Bakery && git add bin/farm && git commit -m "feat: farm tap — verified tap with geometry gate and a11y diff"
```

---

### Task 2: `farm serve --detach` / `--stop`

**Files:**
- Modify: `bin/farm` (`cmd_serve` gains modes; dispatch becomes `serve) cmd_serve "$@" ;;` — note current dispatch drops args, a known deferred minor; fix it here. Update `usage()` serve line.)

**Interfaces:**
- Consumes: existing pre-flight block in `cmd_serve` (UDID comparison; keep unchanged).
- Produces: `farm serve [--detach|--stop]`; pidfile `$FARM_SET/.serve.pid`.

- [ ] **Step 1: Restructure `cmd_serve`**

Keep the existing pre-flight exactly as-is for foreground and `--detach` modes; `--stop` runs before pre-flight. New shape:

```bash
cmd_serve() {
  local port="${FARM_PORT:-8421}" mode="fg" pidfile="$FARM_SET/.serve.pid"
  case "${1:-}" in
    --detach) mode="detach" ;;
    --stop)   mode="stop" ;;
    "")       ;;
    *) echo "usage: farm serve [--detach|--stop]" >&2; exit 1 ;;
  esac

  if [ "$mode" = "stop" ]; then
    if [ -f "$pidfile" ]; then
      local pid; pid=$(cat "$pidfile")
      if kill -0 "$pid" 2>/dev/null; then
        kill "$pid"; rm -f "$pidfile"
        echo "farm: serve (pid $pid) stopped" >&2; exit 0
      fi
      rm -f "$pidfile"
      echo "farm: removed stale pidfile (pid $pid not running)" >&2; exit 0
    fi
    if lsof -ti ":${port}" >/dev/null 2>&1; then
      echo "farm: no pidfile; port ${port} held by pid $(lsof -ti ":${port}" | head -1) (not started with --detach?)" >&2
    else
      echo "farm: no pidfile and port ${port} is free — nothing to stop" >&2
    fi
    exit 1
  fi

  # ---- existing pre-flight block, UNCHANGED, runs here ----

  if [ "$mode" = "detach" ]; then
    nohup baguette serve --device-set "$FARM_SET" --port "$port" >/dev/null 2>&1 &
    local pid=$!
    disown
    echo "$pid" > "$pidfile"
    local i
    for i in $(seq 1 20); do
      if curl -sf --max-time 1 "http://localhost:${port}/simulators.json" >/dev/null; then
        echo "farm view: http://localhost:${port}/farm (pid $pid, detached)" >&2
        exit 0
      fi
      sleep 0.5
    done
    kill "$pid" 2>/dev/null; rm -f "$pidfile"
    echo "farm: detached serve did not answer within 10s — killed" >&2
    exit 1
  fi

  echo "farm view: http://localhost:${port}/farm" >&2
  exec baguette serve --device-set "$FARM_SET" --port "$port"
}
```

Usage line: `  serve [--detach|--stop]         single-window live view; --detach survives the shell, --stop kills it`

- [ ] **Step 2: Verify detach survives the parent shell**

```bash
cd /Users/justin/dev/ios/Bakery && bash -n bin/farm
bash -c 'bin/farm serve --detach'        # parent shell exits immediately after
sleep 2
curl -sf http://localhost:8421/simulators.json >/dev/null && echo "SURVIVES-PARENT"
cat "$HOME/Library/Developer/BaguetteFarm/.serve.pid"
```
Expected: `farm view: … (pid N, detached)`, then `SURVIVES-PARENT`, pidfile matches.

- [ ] **Step 3: Verify stop, stale-pidfile, and pre-flight interplay**

```bash
bin/farm serve --detach 2>&1 | head -1        # while already running → pre-flight: "already serving this farm", exit 0
bin/farm serve --stop; echo "exit=$?"          # → stopped, exit 0
bin/farm serve --stop; echo "exit=$?"          # → nothing to stop, exit 1
echo 99999 > "$HOME/Library/Developer/BaguetteFarm/.serve.pid"
bin/farm serve --stop; echo "exit=$?"          # → stale pidfile removed, exit 0
lsof -ti :8421 >/dev/null 2>&1 || echo "port-free"
```

- [ ] **Step 4: Commit**

```bash
cd /Users/justin/dev/ios/Bakery && git add bin/farm && git commit -m "feat: farm serve --detach/--stop with pidfile in the device set"
```

---

### Task 3: describe-ui concurrency hammer (spec D4)

**Files:**
- Create: `tests/describe-concurrency-smoke.sh` (executable)
- Modify: `docs/findings/2026-08-02-headless-smoke.md` (append dated section — do not edit existing sections)

**Interfaces:**
- Consumes: booted farm; demo app launched on all three (deterministic frontmost tree).
- Produces: verdict `REPRODUCED (n/N)` / `NOT-REPRODUCED (N clean)` that Task 5 wording and Task 6 draft #1 must honor.

- [ ] **Step 1: Write the script**

```bash
#!/bin/bash
# describe-concurrency-smoke.sh [iterations] [outdir]
# Hammer describe-ui concurrently on all three farm devices; assert every
# returned root frame matches its device. Targets the field report's P0:
# a describe-ui call on one UDID returning another device's geometry.
set -euo pipefail
ITER="${1:-300}"
OUT="${2:-$(mktemp -d -t farmhammer)}"
SET="${FARM_DEVICE_SET:-$HOME/Library/Developer/BaguetteFarm}"
FARM="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
mkdir -p "$OUT"
: > "$OUT/mismatches.log"

hammer() {  # $1 role  $2 expected WxH
  local u; u=$("$FARM" udid "$1")
  local bad=0 i dims
  for i in $(seq 1 "$ITER"); do
    dims=$(baguette describe-ui --udid "$u" --device-set "$SET" 2>/dev/null \
             | jq -r '"\(.frame.width|round)x\(.frame.height|round)"' 2>/dev/null) || dims="CALL-FAILED"
    [ -n "$dims" ] || dims="EMPTY"
    if [ "$dims" != "$2" ]; then
      bad=$((bad + 1))
      echo "$1 iter $i: got $dims expected $2 (udid $u)" >> "$OUT/mismatches.log"
    fi
  done
  echo "$1: $bad/$ITER mismatches"
}

hammer iphone 402x874 &
hammer ipad   1032x1376 &
hammer small  390x844 &
wait
echo "---"
if [ -s "$OUT/mismatches.log" ]; then cat "$OUT/mismatches.log"; else echo "no mismatches in 3x$ITER iterations"; fi
echo "log: $OUT/mismatches.log"
```

- [ ] **Step 2: Launch the demo app on all three, then run**

```bash
cd /Users/justin/dev/ios/Bakery && chmod +x tests/describe-concurrency-smoke.sh
bin/farm launch dev.justinf.NotiWindowExample; sleep 2
tests/describe-concurrency-smoke.sh 300
```
Expect ~5–10 min (describe-ui ≈1 s/call; three loops concurrent). Use a 600000 ms tool timeout. Any `CALL-FAILED`/`EMPTY` lines count as mismatches but report them distinctly — a failed call is not the P0 signature (wrong-device geometry is).

- [ ] **Step 3: Append the findings section**

Append to `docs/findings/2026-08-02-headless-smoke.md`:

```markdown
## describe-ui under concurrency (2026-08-03)

Targeted repro of the field report's P0 (one observed wrong-device root frame).
Method: 3 concurrent per-device loops × N sequential describe-ui calls, every
root frame asserted against its device's portrait reference.

| role | iterations | mismatches | wrong-device frames | failed/empty calls |
|---|---|---|---|---|
| (fill from run) | | | | |

**Verdict: REPRODUCED (n/N — details)** or **NOT-REPRODUCED (N clean iterations)**.
(One-sentence implication either way: reproduced → concurrent describe-ui is
actively suspect at this rate; not reproduced → the field observation stands as
a rare event; the every-read dimension check remains mandatory.)
```

Fill the table and verdict from the actual run. No optimistic rounding.

- [ ] **Step 4: Commit**

```bash
cd /Users/justin/dev/ios/Bakery && git add tests/describe-concurrency-smoke.sh docs/findings/2026-08-02-headless-smoke.md
git commit -m "test: describe-ui concurrency hammer + findings verdict"
```

---

### Task 4: recording-under-concurrency test (spec D5)

**Files:**
- Create: `tests/recording-concurrency-smoke.sh` (executable)
- Modify: `docs/findings/2026-08-02-headless-smoke.md` (append dated section)

**Interfaces:**
- Consumes: `farm tap` (Task 1), booted farm with demo app.
- Produces: verdict SAFE / UNSAFE / PARTIAL that Task 5's parallel-safety wording must honor.

- [ ] **Step 1: Write the script**

```bash
#!/bin/bash
# recording-concurrency-smoke.sh [outdir]
# Record on iphone while ipad and small run tap loops. Verdict inputs:
# (a) is the movie valid and temporally correct, (b) did the tap loops stay
# responsive (acks + observable effects) while recording ran.
set -euo pipefail
OUT="${1:-$(mktemp -d -t farmrecc)}"
SET="${FARM_DEVICE_SET:-$HOME/Library/Developer/BaguetteFarm}"
FARM="$(cd "$(dirname "$0")/.." && pwd)/bin/farm"
BUNDLE="dev.justinf.NotiWindowExample"
mkdir -p "$OUT"

UIP=$("$FARM" udid iphone)

taploop() {  # $1 role  $2 x  $3 y  — 30 verified taps, log exits
  local i rc
  for i in $(seq 1 30); do
    rc=0; "$FARM" tap "$1" "$2" "$3" --retries 1 >/dev/null 2>&1 || rc=$?
    echo "$1 tap$i exit=$rc" >> "$OUT/taps-$1.log"
    sleep 0.3
  done
}

xcrun simctl --set "$SET" launch "$UIP" "$BUNDLE" >/dev/null 2>&1 || true
sleep 2
xcrun simctl --set "$SET" io "$UIP" recordVideo --force --codec h264 "$OUT/rec.mov" & REC=$!
sleep 1

# tap loops on the other two devices, concurrent with the recording;
# coordinates: center-x, upper-quarter (known-live from cycle-1 parallel smoke)
taploop ipad  516 344 &
taploop small 195 211 &
wait %2 %3

# relaunch on iphone mid-recording so the movie has a known state change to show
xcrun simctl --set "$SET" terminate "$UIP" "$BUNDLE" 2>/dev/null || true
xcrun simctl --set "$SET" launch "$UIP" "$BUNDLE"
sleep 2
kill -INT "$REC"; wait "$REC" 2>/dev/null || true

ls -la "$OUT/rec.mov"
swift /Users/justin/.claude/skills/inspecting-ios-simulator-animations/extract-frames.swift \
  "$OUT/rec.mov" strip 0 6 0.5 8 150 "$OUT/sheet.png" || echo "extract failed"
echo "tap exit summaries:"
for r in ipad small; do
  echo "$r: $(grep -c 'exit=0' "$OUT/taps-$r.log" || true)/30 changed, $(grep -c 'exit=2' "$OUT/taps-$r.log" || true) geometry-refused"
done
echo "artifacts: $OUT"
```

Note on `wait %2 %3`: job numbers refer to the two taploops (the recorder is job %1). If job-spec waits prove flaky, capture PIDs (`taploop ipad … & P1=$!`) and `wait "$P1" "$P2"` — either is acceptable; keep the recorder running until after the relaunch.

- [ ] **Step 2: Run it and inspect all evidence**

```bash
cd /Users/justin/dev/ios/Bakery && chmod +x tests/recording-concurrency-smoke.sh
tests/recording-concurrency-smoke.sh /private/tmp/claude-501/-Users-justin-dev-ios-Bakery/fa53a34b-62ab-4642-9725-d86f8acd339e/scratchpad/recc
```
Then: Read `sheet.png` (frames must show the iphone app → relaunch sequence in order); read both tap logs. Exit-1 taps are acceptable data (terminal app state); exit-2 or `CALL-FAILED`-style anomalies during recording are the red flags. If geometry-refused appears here, that is ALSO evidence for Task 3's verdict — cross-reference, don't discard.

- [ ] **Step 3: Append the findings section**

```markdown
## Recording under concurrency (2026-08-03)

Method: recordVideo on iphone while ipad+small each ran 30 verified taps
(farm tap, 0.3 s spacing) concurrently; iphone relaunched mid-recording.

- Movie: (size, frames-in-order yes/no from contact sheet)
- ipad taps: (n/30 effected, anomalies)
- small taps: (n/30 effected, anomalies)

**Verdict: SAFE / UNSAFE / PARTIAL (<detail>)** — one sentence on what this
licenses (e.g. animation passes may run concurrently with tap-driving agents).
```

- [ ] **Step 4: Commit**

```bash
cd /Users/justin/dev/ios/Bakery && git add tests/recording-concurrency-smoke.sh docs/findings/2026-08-02-headless-smoke.md
git commit -m "test: recording under concurrency + findings verdict"
```

---

### Task 5: skill + contract updates (spec D3; wording gated by Tasks 3–4)

**Files:**
- Modify: `skills/simulator-farm/SKILL.md`
- Modify: `skills/simulator-farm/references/agent-contract.md`
- Create: `skills/simulator-farm/references/pixel-diff-bounds.md`

**Interfaces:**
- Consumes: verdicts from the two new findings sections (read them first; wording below marked GATED must match them).
- Produces: the skill agents load; Task 6 drafts cross-reference these rules.

- [ ] **Step 1: Reorder Driving rules — rotation first**

In SKILL.md, move the rotation prohibition to be the FIRST bullet under `## Driving rules`, prefixed: `FIRST, before planning any check:`. (Field report: a full agent-pass was lost to discovering it late.) Keep the detailed `## Rotation` section where it is.

- [ ] **Step 2: Add the new driving rules (exact text)**

Add to SKILL.md Driving rules, after the existing verify-every-tap bullet:

```markdown
- Default tap procedure: `farm tap <role> <x> <y>` — it snapshots the a11y
  tree, taps, re-snapshots, prints the changed nodes, and retries silent
  drops (exit 0 change / 1 no-effect / 2 geometry-refused). Manual
  screenshot verification remains for visual-only changes the a11y tree
  cannot see.
- `{"ok":true}` means DELIVERED, not effected: taps drop silently
  (observed on small and ipad, success ack, no effect, retry succeeded).
  For checks whose PASS is "nothing happens" (passthrough, opt-out toast,
  sub-threshold swipe): prove the coordinates live FIRST — show the same
  point produces an effect where it should — then run the no-op check;
  otherwise a dropped tap is indistinguishable from a correct no-op.
- A swipe that must register as a drag needs `duration >= 1.0` seconds:
  at 0.15–0.3 s a ~20 pt swipe was recognized as a TAP (fired
  .onTapGesture instead of DragGesture on ipad → false FAIL).
- Dimension-check EVERY describe-ui read against the device's expected
  geometry, not just the first read. [GATED — append per Task 3 verdict:
  REPRODUCED → "Under concurrent load describe-ui returned another
  device's tree n times in N calls; treat concurrent describe-ui as
  suspect and re-read on any mismatch." / NOT-REPRODUCED → "A targeted
  3xN-call concurrency test could not reproduce the one field observation
  of a wrong-device tree; the check is cheap insurance, keep it."]
- Resize checks: raise the SOFTWARE KEYBOARD instead of rotating — a
  genuine, fully observable, reversible container-size change (measured:
  301 pt on iphone, 378 pt on ipad), unaffected by the rotation bug. Tap
  a text field to raise; dismiss to restore.
- SwiftUI content drawn by modifiers (e.g. .background(...material, in:
  Capsule())) exposes NO a11y frame for the visible shape — only inner
  text. To recover painted bounds, use the pixel-diff technique:
  references/pixel-diff-bounds.md.
```

- [ ] **Step 3: Update the Parallel safety section (GATED by Task 4)**

SAFE → add: "Recording on one device while others run tap-scale drives is verified safe (30-tap loops on two devices during a recording; movie and taps both intact) — animation passes need not be serialized." UNSAFE/PARTIAL → state exactly what failed and keep the serialize advice for that case.

- [ ] **Step 4: Write `references/pixel-diff-bounds.md`**

```markdown
# Recovering painted bounds for modifier-drawn SwiftUI content

When the visible shape (toast capsule, background chip) exposes no a11y
frame — only its inner Text does — recover the rendered extent by diffing
screenshots with and without the element against the background color.

Worked example (farm-small, NotiWindow toast capsule, 2026-08-03 field run):
1. `baguette screenshot --scale 2` with the toast visible, and again after
   it dismisses (or before it appears).
2. Diff rows/columns of the region around the inner Text's frame (which IS
   exposed) outward until pixels stop differing from the no-toast frame.
3. Result that run: capsule extent x≈120–270 pt at the Text's y-band —
   center-tap and beside-the-toast passthrough coordinates derived from it.

Caveats: theme/dark-mode changes the background delta; animations mid-fade
produce partial diffs (wait for settle); this is the sanctioned fallback,
not the default — prefer a11y frames whenever they exist. Cost: two
screenshots + local comparison, so batch the measurements you need from one
pair rather than re-shooting per question.
```

- [ ] **Step 5: Update the agent contract**

In `references/agent-contract.md`:
- Procedure step for taps becomes: `farm tap {UDID} <x> <y>` (works with raw UDIDs; exit 2 means STOP — your tree is untrustworthy, re-read and re-verify before any conclusion).
- Add to hard constraints: `- For "nothing should happen" checks, first prove the same coordinates produce an effect somewhere they should. A dropped tap is indistinguishable from a correct no-op.`
- Add: `- Swipes meant as drags: duration >= 1.0s.`
- Reporting: add `- If farm tap exits 2 (geometry), report COULD-NOT-TEST for that check with the observed root frame.`

- [ ] **Step 6: Cross-check and commit**

Re-read both GATED insertions against the findings sections verbatim — numbers must match. Then:
```bash
cd /Users/justin/dev/ios/Bakery && git add skills/simulator-farm && git commit -m "docs: skill/contract absorb field-report rules; verdict-gated wording"
```

---

### Task 6: upstream issue drafts (spec D6 — never filed)

**Files:**
- Create: `docs/upstream/README.md` (one paragraph: what these are, "drafts only — not filed, by decision 2026-08-03")
- Create: `docs/upstream/01-describe-ui-cross-device-geometry.md`
- Create: `docs/upstream/02-describe-ui-echo-udid.md`
- Create: `docs/upstream/03-tap-ack-vs-effect.md`
- Create: `docs/upstream/04-short-swipe-interpolation.md`
- Create: `docs/upstream/05-painted-bounds-for-modifier-content.md`
- Create: `docs/upstream/06-serve-daemon-mode.md`

**Interfaces:**
- Consumes: field report (`docs/findings/2026-08-03-notiwindow-field-report.md`), cycle-1 findings, Task 3/4 verdicts, baguette version (`baguette --version`).
- Produces: self-contained drafts, each filable as-is if the user ever chooses.

- [ ] **Step 1: Write the six drafts**

Each draft: title line; `**Against:** baguette <version> (brew), macOS <sw_vers -productVersion>, Xcode 26.5 / iOS 26.5 runtime`; Summary; Observed (the exact numbers below); Repro steps; Suggested direction; Impact.

Required content per draft (numbers from our records — copy exactly):
1. **01**: the P0 — `describe-ui` on UDID `29CABBE0-D1E8-4A01-8AA5-55B3D6B88929` (iPhone 17 Pro, expected `402x874`) returned `1032x1376` (the co-booted iPad Pro 13" M5) once under two-agent concurrency; next call correct. Include Task 3's hammer result either way (REPRODUCED n/N, or NOT-REPRODUCED across 3×N — one-shot field observation stands). Repro: the hammer script's method. Suggested: audit shared state in the describe path; short-term, echo the served UDID (cross-ref draft 02).
2. **02**: feature request — include the served device's UDID in describe-ui's JSON root so callers can assert `response.udid == requested`, closing the silent wrong-device window without dimension heuristics.
3. **03**: taps return `{"ok":true}` yet intermittently have no effect (observed repeatedly on iPhone 16e and iPad Pro M5; same session, same coordinates, retry succeeds). Ask: retry option or an effect-aware mode (snapshot/tap/re-snapshot); note ack semantics doc gap.
4. **04**: ~20 pt swipe at duration 0.15–0.3 s recognized as a tap by SwiftUI gesture system (fired `.onTapGesture` over `DragGesture`); reliable only at ≥1.0 s. Ask: more interpolation samples for short swipes so recognizers see a trajectory.
5. **05**: modifier-drawn SwiftUI visuals expose no a11y frame (only inner Text); request coarse painted-bounds per node; note the pixel-diff workaround and its cost.
6. **06**: `serve` foreground-only; died with the invoking shell in agent use; request `--daemon`/detach + PID output; note our wrapper's nohup+pidfile approach as prior art.

- [ ] **Step 2: Self-check and commit**

Each file must stand alone (no references to "our repo" paths without explanation; version string filled in from the actual `baguette --version`). Then:
```bash
cd /Users/justin/dev/ios/Bakery && git add docs/upstream && git commit -m "docs: six upstream issue drafts (never filed, by decision)"
```

---

## Acceptance (maps to spec §Acceptance)

| Spec item | Covered by |
|---|---|
| 1. farm tap three exit paths | Task 1 steps 3–4 |
| 2. serve --detach survives shell; --stop; pre-flight unchanged | Task 2 steps 2–3 |
| 3. Hammer ≥300 iter/device + verdict | Task 3 |
| 4. Recording-concurrency verdict + evidence | Task 4 |
| 5. Skill/contract reflect D3 with verdict-matched wording | Task 5 |
| 6. Six self-contained drafts | Task 6 |
| 7. Default set untouched | Every task uses set-scoped calls only; spot-check `xcrun simctl list devices | head` unchanged at end of Tasks 3–4 |
