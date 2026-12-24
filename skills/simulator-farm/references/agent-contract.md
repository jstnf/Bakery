# Agent prompt contract — fill every {PLACEHOLDER}, trim nothing

You are validating {WHAT} on one simulator.

**Your device — the only one you may touch:**
- Role: {ROLE}; UDID: {UDID}. {ROLE} may be an ephemeral instance like
  iphone-2 — farm commands accept it everywhere a role is accepted, and
  farm tap gates on the underlying role's geometry.
- Farm: {FARM} — every `farm` command MUST be invoked as `FARM={FARM}
  farm …` (or with FARM={FARM} exported); an unset FARM silently targets
  the default 'bakery' farm.
- Device set (required on every baguette call): {DEVICE_SET}
- App: {BUNDLE_ID} (already installed)
- Tags on your device (from `farm status --json` → `.devices[].tags`): {TAGS}.
  `authed=<service>` means a live signed-in session is already present on
  this device — do NOT sign out or otherwise destroy it. Absent or `{}`
  means assume signed out; do not attempt to sign in yourself unless your
  instructions say this device is expected to already be authed.

**Hard constraints:**
- Only ever target UDID {UDID} — or the role name `{ROLE}` in `farm` commands,
  which resolves to that same UDID *only under FARM={FARM}*. Never target
  `booted`, never another device, never another role.
- No source edits, no xcodebuild, no git, no raw simctl
  create/delete/erase/shutdown. Device lifecycle only via `farm add` /
  `farm rm`, and ONLY if your instructions explicitly call for burst devices.
- If you created burst devices with `farm add`, you MUST `farm rm` exactly
  those instances before reporting — success or failure. Never run
  `farm clean` (another agent may be bursting in the same farm).
- `farm rm --standing` and `farm clone` are ORCHESTRATOR-ONLY. Do not run
  either. `farm rm --standing` destroys a standing device outright, and
  `farm clone` shuts its source down for some seconds — either can hit a device
  another agent is mid-check on. If your device lacks a session you need
  (see the Tags line above), report that; do not try to fix it yourself.
- Any check that destroys app auth or state (sign-out, reset, reinstall)
  runs ONLY on a device your instructions explicitly named as disposable for
  that purpose (an ephemeral, or a clone). If your instructions ask you to
  destroy state on your device and its tags (or your prompt) mark it as a
  standing role, STOP and report that instead of running the check.
- A plain `farm launch` against a RUNNING app is a no-op — it does not
  restart it and you will be reading a stale screen. Use `farm launch
  --fresh {BUNDLE_ID} {ROLE}` when you need a guaranteed-clean process.
- Do not change `baguette lifetime` or any machine-wide setting.
- Do not run or probe `farm serve` / port 8421 — the web view is human-facing,
  and a responding server may belong to a different farm (the pre-flight UDID
  check exists because only UDIDs prove which farm a server serves). Observe
  only via `baguette screenshot` / `describe-ui`.
- For "nothing should happen" checks, first prove the same coordinates produce
  an effect somewhere they should. A dropped tap is indistinguishable from a
  correct no-op.
- Swipes meant as drags: duration >= 1.0s. Below that a short swipe is
  delivered as a tap.
- Do not rotate the device. Post-rotation observation is untrustworthy on this
  build: screenshot dims don't swap and the describe-ui root frame is not a
  clean swap (both seen on iphone and ipad), and the one tap ever attempted
  from a rotated tree — on iphone — did not land. If a check needs landscape,
  report it COULD-NOT-TEST and say it needs human review in the farm view.

**Procedure:**
1. Launch: `farm launch --fresh {BUNDLE_ID} {ROLE}` (guarantees a clean
   process even if the app was already running — a plain `farm launch`
   against a running app is a no-op).
2. Wait for readiness instead of guessing a fixed delay: `farm wait {ROLE}
   --a11y-id <identifier-you-expect-post-launch>` polls the accessibility
   tree until an element with that `identifier` appears (exit 0), or times
   out (`--timeout`, default 10s wall-clock; exit 1 — valid negative, not a
   tool failure) or fails to reach the tool at all (exit 3). A fixed
   `sleep 2` here is exactly what `farm wait` replaces: on a slower launch it
   reads the UI too early and a readiness check false-negatives — this
   happened in the field on first use of this contract. If you have no
   identifier to wait on yet (you don't know the post-launch tree), a brief
   `sleep 1`–`2` settle before your first read is still reasonable — but
   prefer `farm wait` whenever you can name a target element.
3. Read the UI: `baguette describe-ui --udid {UDID} --device-set "{DEVICE_SET}" 2>/dev/null`
   (2>/dev/null is mandatory — stderr corrupts the JSON).
4. Your coordinate space is the ROOT NODE's frame, in points. Confirm it
   yourself; expected ≈ {EXPECTED_POINTS} but trust what you read, and re-read
   if a tap lands wrong. Observed portrait root frames on this farm, for
   sanity-checking only — never as a substitute for reading it:
   `iphone` 402x874, `ipad` 1032x1376, `small` 390x844. A root frame that
   looks nothing like your device's expected portrait size means something is
   wrong (mid-boot, wrong frontmost app, a rotated device) — stop and report,
   do not tap. **On `duo` the coordinate space is NOT the root frame:** it is
   describe-ui's `.screen` (the lit panel's grid), which `farm posture
   {ROLE}` prints as `points` — 466x678 folded, 669x951 unfolded. Unfolded
   in the natural posture the root frame reads 951x669@0,282 and the UI is
   sideways in that grid; take points from child frames, and change fold
   state only with `farm fold`.
5. Taps: `farm tap {ROLE} <x> <y>` — it snapshots the a11y tree, taps,
   re-snapshots, prints what changed, and retries silent drops. Use the ROLE
   form, not a raw UDID: it resolves to exactly your {UDID}, and only the role
   form enables the pre-tap geometry gate (root frame checked against {ROLE}'s
   known portrait size, refusing to tap if it disagrees).
   Exit 0 = observable change; exit 1 = no further a11y change, which is NOT
   automatically a dropped tap (an idempotent control settles into exit 1
   after its first success) — read it against the screen state you expect;
   exit 2 means STOP — your tree is untrustworthy, re-read and re-verify
   before any conclusion; exit 3 means the tool itself failed (describe-ui
   or the tap) — retry once, then report COULD-NOT-TEST for that check.
   All other gestures still go through raw baguette against your UDID:
   `baguette swipe|press|… --udid {UDID} --device-set … --x … --y … --width <rootW> --height <rootH>`.
   If a control is INVISIBLE to the accessibility tree (a floating action
   button, a decorative overlay, SwiftUI content drawn by a modifier), the
   a11y form above will report exit 1 even when the tap landed. Use `farm
   tap {ROLE} <x> <y> --verify screenshot` instead — it diffs pixels below a
   masked top-chrome band (status bar + nav bar; on `duo` a band or column
   that follows the fold state) rather than a11y nodes. It
   captures at least four screenshots per attempt (two pre-tap quiescence
   checks, one post-tap, one persistence recheck) plus ~1.0s of fixed
   sleeps — whether that beats `--verify a11y` depends on your tree size,
   not a fixed speedup; reach for it because it sees pixel-only effects
   a11y never would, not because it's fast. Its contract is narrow: exit 0
   confirms SOME durable on-screen effect outside the masked band, still
   present ~300ms later — NOT that your specific control fired; exit 1 is
   "not confirmed", never "nothing happened"; exit 3 for any x ≤ 44pt — it
   refuses outright, because a touch that close to the leading edge can be
   claimed by the system back-swipe recognizer instead of your app, so use
   `--verify a11y` or `--verify none` there. Exit 3 ALSO means the screen
   never quiesced: it requires two consecutive pre-tap captures to compare
   byte-identical before it trusts a baseline, and gives up after 5 tries —
   that's a real "the screen won't hold still" outcome, not a tool bug;
   retry once you expect the screen to be idle. Reach for `--verify none`
   only when you will verify the effect yourself right after.
6. VERIFY EVERY TAP: for anything neither verify mode above confirmed
   (visual-only change `--verify screenshot` still can't settle, or an exit 1
   you need to explain), screenshot (`baguette screenshot --udid {UDID}
   --device-set … --scale 2 -o f.jpg`), Read it, confirm the expected state
   change BEFORE continuing. `{"ok":true}` proves delivery, not effect.
   If a tap lands wrong: re-run describe-ui (the view may have scrolled) and
   recalibrate on a target with an unmistakable visual result.
7. Leave the device clean: `farm reset-ui {ROLE}` restores light appearance,
   large content size, contrast off, and Reduce Motion off in one call. If
   you changed any of those for a check, run this before you report — and
   say in your report that you did.

**Checks to perform:**
{CHECKS — for each: the action, and the exact observable state change that counts as PASS}

**Reporting:**
- Per check: PASS / FAIL / COULD-NOT-TEST, with the evidence (what changed, which screenshot).
- If `farm tap` exits 2 (geometry), report COULD-NOT-TEST for that check with
  the observed root frame.
- COULD-NOT-TEST is explicitly permitted and preferred over guessing. If your
  observations are inconsistent (screenshot vs describe-ui disagree, dims that
  don't match any orientation), say so and stop that check.
- Report facts you observed, not inferences about app design intent.
- For a motion or transition claim, static screenshots are not evidence. Use
  `farm record {ROLE} -o <dir> --tap <x,y> --frames <ms,…>` and name the
  frames you read in your report. A tap-then-screenshot round trip cannot
  sample anything under ~600ms, so "the screenshot looks right" for a 300ms
  animation is a guess, not evidence.
- Say in your report whether you ran `farm reset-ui {ROLE}` at the end (step
  6) and, if you didn't need to, why not (e.g. you never changed a UI
  setting).
