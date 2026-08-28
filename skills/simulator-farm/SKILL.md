---
name: simulator-farm
description: Use when validating iOS/iPadOS features, regression flows, or animations on simulators — drives named simulator farms (standing iPhone/iPad/small-phone trio plus ephemeral burst devices for parallel passes) headlessly via baguette, without Simulator.app windows or focus hazards
---

# Simulator Farm

Named farms of headless simulators, each in a dedicated CoreSimulator device
set at `~/Library/Developer/Farms/<name>`. `FARM=<name>` selects the farm
(default `bakery`); device names carry the farm prefix (`bakery-iphone`).
Every farm has a standing trio — `iphone` (iPhone 17 Pro), `ipad` (iPad Pro
13" M5), `small` (iPhone 16e), all iOS 26.5 — plus optional ephemeral burst
devices (`bakery-iphone-2`, …) created with `farm add` for parallel passes
and deleted afterward. Admin is one Bash call via
`/Users/justin/dev/ios/Bakery/bin/farm`; agents spend tokens driving and
reading screens, not on device management.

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

## Session flow

1. `farm up` — idempotent; creates/boots whatever is missing. `farm status --json` for UDIDs.
2. Build ONCE with an absolute `cd` (one simulator build serves all idioms):
   `cd <project> && xcodebuild build -scheme <S> -destination 'generic/platform=iOS Simulator' -derivedDataPath <scratch>/dd 2>&1 | grep -E "error:|BUILD (SUCCEEDED|FAILED)"`
3. `farm install <path/to/.app>` then `farm launch <bundle-id>`.
4. Need more parallel devices? `farm add <role> [N] --json` boots ephemerals
   (`iphone-2`, `iphone-3`, …) that work with every farm command including the
   `farm tap` geometry gate. CLEANUP CONTRACT: whoever runs `add` must `farm
   rm` exactly those instances at pass end — success or failure. Agents use
   targeted `rm`, never `farm clean` (another agent may be bursting in the
   same farm); `farm clean` / `farm down --clean` is the orchestrator's
   session-end sweep for leaked ephemerals.
5. Dispatch ONE agent per role. Each prompt is built from
   `references/agent-contract.md` — fill every placeholder; do not trim the
   contract. Taps, screenshots, and `describe-ui` run in parallel across
   distinct UDIDs without cross-talk (see below for the exact scope of that
   claim).
6. Review evidence (below), then optionally `farm down`. The human can watch
   everything live: `farm serve` → http://localhost:8421/farm.

## Driving rules (hard-won; do not relearn these on the farm's time)

- **FIRST, before planning any check: do NOT rotate.** Post-rotation
  observation is untrustworthy on this build, so no rotation-dependent check
  can be reported PASS or FAIL — design the check around rotation from the
  start (see `## Rotation` below for the full signature and for the software-
  keyboard trigger to use instead). A full agent-pass was lost to discovering
  this late.
- Every command targets an explicit UDID. `--udid booted` does not exist here.
- Every baguette call takes `--device-set "$HOME/Library/Developer/Farms/<farm>"`
  (default farm: `.../Farms/bakery`). Get the exact path from
  `farm status --json` → `.deviceSet`.
- After a COLD `farm up` (devices freshly created), simctl reports `Booted`
  well before SpringBoard is rendering — up to ~1–2 minutes early; the first
  screenshot can show the Apple logo and boot progress bar. Screenshot-verify
  readiness (you see SpringBoard or your app) before deriving any coordinate.
  `simctl bootstatus` returns "already booted" and does NOT catch this.
- Launch the app, sleep 2, THEN `baguette describe-ui --udid $U --device-set … 2>/dev/null`
  — it dumps the FRONTMOST app, and stderr merged into stdout corrupts the JSON.
- The root node's frame is the gesture coordinate space, in points. Read it
  fresh; do not reuse cached sizes or bezel/chrome numbers.
- Verify EVERY tap: a correct coordinate transform does not guarantee a
  correct landing, and `{"ok":true}` proves delivery, not effect. `farm tap`
  (next bullet) does that verification for you; where it cannot see the change,
  fall back to screenshot → Read → confirm before the next step.
- Default tap procedure: `farm tap <role> <x> <y>` — it snapshots the a11y
  tree, taps, re-snapshots, prints the changed nodes, and retries silent drops
  (exit 0 change / 1 no-effect / 2 geometry-refused / 3 tool-failure —
  describe-ui or the tap itself failed: retry once, then COULD-NOT-TEST).
  Manual screenshot
  verification remains for visual-only changes the a11y tree cannot see.
  Exit 1 means "no further a11y change", NOT "dropped tap": idempotent
  controls settle into exit 1 after their first success, so interpret it
  against the screen state you expect rather than auto-classifying it as a
  drop. (Pass the ROLE, not a raw UDID, whenever you can — the pre-tap
  geometry gate that produces exit 2 only fires when `farm tap` knows which
  device reference to check against.)
- `{"ok":true}` means DELIVERED, not effected: a tap at a verified-correct
  coordinate on a plain `List` button was observed producing no effect at all
  with a success ack, then succeeding on retry in the same session (seen
  independently on both the small-phone and iPad farm devices). For checks
  whose PASS is "nothing happens" (passthrough, opt-out toast, sub-threshold
  swipe): prove the coordinates live FIRST — show the same point produces an
  effect where it should — then run the no-op check; otherwise a dropped tap
  is indistinguishable from a correct no-op.
- "The harness is flaky" is an attractive explanation that can absorb genuine
  product bugs, so when a no-effect tap repeats consistently at one target,
  suspect the app's hit-testing before the harness and read the source (field
  case: a full-width toast ignored taps on its empty area because SwiftUI does
  not hit-test empty stack area — filed as harness flakiness for about a day).
- A swipe that must register as a drag needs `duration >= 1.0` seconds: at
  0.15–0.3 s a ~20 pt swipe was recognized as a TAP (fired `.onTapGesture`
  instead of `DragGesture` on ipad → false FAIL).
- Dimension-check EVERY describe-ui read against the device's expected
  geometry, not just the first read. A targeted concurrency test (three
  concurrent per-device loops × 300 sequential `describe-ui` calls = 900 total,
  all three devices co-booted with the app frontmost) could not reproduce the
  one field observation of a wrong-device tree: 0 mismatches, 0 wrong-device
  frames, 0 failed calls. That does not exonerate the field observation — a
  single occurrence in production is not falsified by 900 clean iterations on
  a fresh, otherwise-idle farm — so keep the check; it is cheap insurance.
- Resize checks: raise the SOFTWARE KEYBOARD instead of rotating — a genuine,
  fully observable, reversible container-size change (measured: 301 pt on
  iphone, 378 pt on ipad), unaffected by the rotation bug. Tap a text field to
  raise; dismiss to restore.
- SwiftUI content drawn by modifiers (e.g. `.background(...material, in:
  Capsule())`) exposes NO a11y frame for the visible shape — only inner text.
  To recover painted bounds, use the pixel-diff technique:
  `references/pixel-diff-bounds.md`.
- Evidence is an unambiguous state change (a label flips, a toast disappears),
  never "the screenshot looks right".
- Token discipline: prefer `describe-ui` + jq filters over screenshots for
  reading state; use `baguette screenshot --scale 2` (or 3 on iPad) when you
  do need pixels; filter xcodebuild output always. This is a wall-clock rule,
  not just a token rule — measured across six verification-heavy agent runs,
  screenshot read-backs cost 3x describe-ui at equal per-call tool cost (the
  expense is image interpretation). Screenshots are for claims ABOUT pixels
  (color, gradient, composition); state changes get describe-ui assertions.
- Before your first interaction, read `references/recipes.md` — field-tested
  recipes and state-management traps (cfprefsd defaults caching, pixel-vs-
  point tap scaling, busy-main-thread drag-to-tap conversion, one-shot
  re-arm procedures, timing-window capture). Each was expensively
  rediscovered at least once; do not pay for them again.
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

## Parallel safety — what is actually verified

Three devices were driven concurrently with 20 taps each (60 taps total),
plus per-device screenshots and `describe-ui`: **no cross-talk**. Every
device's end state was fully explained by its own gestures and its own root
frame; the one device whose result differed (ipad, taller root → same
relative y lands on a different row) reproduced identically when re-run solo.

Scope that result honestly: **touch gestures, screenshots, and `describe-ui`
in parallel across distinct UDIDs are verified at tap-scale workloads.** It
is a smoke-level result, not a proof for every gesture mix — long swipe
sequences and `baguette input` streams are untested. If you run a heavier mix
in parallel and see anything anomalous, suspect the concurrency and re-run the
device solo before reporting.

Burst scale honesty: the verified claim is THREE devices at tap-scale
workloads. A burst farm of 6–8 devices is expected to work by the same
mechanism (distinct UDIDs, per-device commands) but is UNVERIFIED — first
anomaly on a bursted farm, re-run the device solo before reporting.

Recording under concurrency is **verified SAFE for exactly one shape: one
recording + two tap-scale drive loops.** `simctl io recordVideo` ran on
`farm-iphone` while `farm-ipad` and `farm-small` each took 30 verified `farm
tap`s: zero geometry-refused taps, zero anomalies, and both driven devices
kept producing real periodic effects for the full ~177 s the recorder was
active; the movie itself was valid and temporally correct (app → terminate →
Home Screen → relaunch → restored, in strict order). So an animation pass does
NOT need to be serialized behind tap-driving agents. Beyond that shape —
more than one simultaneous recording, or heavier gesture mixes under a
recording — is still unverified.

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

Record with `xcrun simctl --set "$HOME/Library/Developer/Farms/<farm>" io $U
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

Note: `baguette stream` looks like the right tool for single-frame capture and
is NOT — at 0.1.85 it emits its multipart header and then zero frames. See
`docs/upstream/07-stream-emits-no-frames.md`.

## Machine-wide state (the set boundary does NOT cover these)

- `baguette lifetime` — read before changing, restore after.
- `farm serve`'s port (8421) is shared; one server at a time. `farm serve` is
  HUMAN-facing: agents never start or probe it (agents observe via
  `screenshot`/`describe-ui`, which need no server). Device names are
  farm-prefixed (`bakery-iphone` vs `scratch-iphone`), so name collisions
  across farms are gone; `farm serve`'s pre-flight still compares UDIDs as
  defense in depth — don't hand-roll port checks.
- Accessibility UI settings are per-device, NOT machine-wide: appearance,
  content size, increase contrast, and Reduce Motion affect only the device you
  set them on, and all four propagate to a RUNNING app with no relaunch
  (verified: a Settings row went 28pt → 96pt on a content-size change, and the
  Reduce Motion toggle flipped live in the foregrounded app). If a setting
  appears not to have applied, suspect a stale screen from a no-op `launch`
  before suspecting preference caching.

## Reviewing agent reports

- COULD-NOT-TEST is a valid, welcome answer; an agent that always returns
  PASS is worthless.
- When two agents disagree, or one reports something surprising about app
  behavior: read the SOURCE. It is cheaper than another simulator run and it
  is definitive. Confidence and detail are not accuracy.
- Discount any finding whose preconditions were disturbed (e.g. the human was
  interacting with that device in the farm view mid-check).

## Admin reference

`FARM=<name>` env selects the farm (default `bakery`).
`up | status [--json] | farms | udid <target> | add <role> [N] [--json] |
rm <instance…> | clean | install <.app> [tgt…] | launch <bundle-id> [tgt…] |
terminate <bundle-id> [tgt…] |
tap <target> <x> <y> [--retries N] [--duration s] |
serve [--detach|--stop] | down [--clean] | reset`
— targets are role (`iphone`), instance (`iphone-2`), or full name (`tap`
also accepts a raw UDID, without the geometry gate); see
`/Users/justin/dev/ios/Bakery/bin/farm`.
