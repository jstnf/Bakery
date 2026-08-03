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
   contract. Taps, screenshots, and `describe-ui` run in parallel across
   distinct UDIDs without cross-talk (see below for the exact scope of that
   claim).
5. Review evidence (below), then optionally `farm down`. The human can watch
   everything live: `farm serve` → http://localhost:8421/farm.

## Driving rules (hard-won; do not relearn these on the farm's time)

- Every command targets an explicit UDID. `--udid booted` does not exist here.
- Every baguette call takes `--device-set "$HOME/Library/Developer/BaguetteFarm"`.
- After a COLD `farm up` (devices freshly created), simctl reports `Booted`
  well before SpringBoard is rendering — up to ~1–2 minutes early; the first
  screenshot can show the Apple logo and boot progress bar. Screenshot-verify
  readiness (you see SpringBoard or your app) before deriving any coordinate.
  `simctl bootstatus` returns "already booted" and does NOT catch this.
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

## Parallel safety — what is actually verified

Three devices were driven concurrently with 20 taps each (60 taps total),
plus per-device screenshots and `describe-ui`: **no cross-talk**. Every
device's end state was fully explained by its own gestures and its own root
frame; the one device whose result differed (ipad, taller root → same
relative y lands on a different row) reproduced identically when re-run solo.

Scope that result honestly: **touch gestures, screenshots, and `describe-ui`
in parallel across distinct UDIDs are verified at tap-scale workloads.** It
is a smoke-level result, not a proof for every gesture mix — long swipe
sequences, `baguette input` streams, and recording under concurrency are
untested. If you run a heavier mix in parallel and see anything anomalous,
suspect the concurrency and re-run the device solo before reporting.

## Rotation — DO NOT trust automated observation after rotating

`baguette orientation --udid $U --device-set … <portrait|landscape-left|landscape-right|portrait-upside-down>`
exists and is per-device (no Device menu, no window focus), and it visibly
does *something* on-device. But observing the result is **UNTRUSTWORTHY** on
this build. Mind what was actually verified where: the screenshot and
root-frame failures were seen on **both** `iphone` and `ipad` (identical
signature); the tap failure was only ever attempted on `iphone`; `small` was
not tested at all.

What was observed after `landscape-left`:

- **Both devices:** screenshot pixel dimensions do **not** swap. The canvas
  stays portrait (iphone 1206x2622, ipad 2064x2752) with the portrait layout
  rendered rotated 90° *inside* it — text reads sideways along the edges.
- **Both devices:** the `describe-ui` root frame is not a clean swap — iphone
  reported `402x184.9@0,344.5` instead of `874x402`, ipad `1032x774@0,301`
  instead of `1376x1032`. On iphone, the only device whose tree was examined
  element-by-element, the root also contradicts its own children, whose
  coordinates are still in portrait space.
- **`iphone` only:** a tap computed from that landscape tree produced **no
  state change at all** — those coordinates did not map to real screen
  positions. Tap-verify was never attempted on `ipad`, so ipad's tap path is
  untested; expecting it to fail the same way is inference from the identical
  screenshot/root-frame symptoms, not an observation.

This is structural to the rotation path, not an app orientation lock: the
app under test declares landscape support in its Info.plist.

Therefore, on the farm:

- Do **not** derive coordinates from a rotated device.
- Do **not** report PASS or FAIL for any post-rotation check. Rotation-
  dependent checks are COULD-NOT-TEST territory, pending an upstream fix in
  `baguette`.
- Flag anything rotation-based for **human review in the farm web view**
  (`farm serve` → http://localhost:8421/farm) instead of asserting a result.

Rotating back to `portrait` does restore a genuine portrait layout (confirmed
on both devices), so a stray rotation is recoverable — but portrait is the
only state the farm can be reliably observed in.

## Animation checks

Record with `xcrun simctl --set "$HOME/Library/Developer/BaguetteFarm" io $U
recordVideo --force --codec h264 out.mov`, finalize with `kill -INT`, sleep
past the whole animation first. Headless recording is verified to produce a
valid, non-trivial `.mov` whose frames genuinely reflect on-device state
changes in the correct temporal order.

Operational note: recording captures whatever is already on screen during its
~1s spin-up, so **start recording before your clean-state reset**
(`terminate` then `launch`) and expect those pre-reset lead-in frames at the
head of the file — they are the previous session, not a capture bug.

For frame extraction and animated-vs-snapped reading, use the
inspecting-ios-simulator-animations skill — coarse strips cannot distinguish
a snap from a smooth move; sample finer.
For timed gesture sequences use `baguette input` (newline-delimited JSON) —
separate CLI invocations add startup jitter that smears timing.

## Machine-wide state (the set boundary does NOT cover these)

- `baguette lifetime` — read before changing, restore after.
- `farm serve`'s port (8421) is shared; one server at a time. `farm serve` is
  HUMAN-facing: agents never start or probe it (agents observe via
  `screenshot`/`describe-ui`, which need no server). Device names collide
  across farms by design (`farm-iphone` exists in every farm), so a responding
  server is not proof it serves *your* farm — `farm serve`'s pre-flight does
  the UDID comparison; don't hand-roll port checks.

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
