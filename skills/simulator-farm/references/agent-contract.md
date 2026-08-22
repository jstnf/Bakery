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
1. Launch: `xcrun simctl --set "{DEVICE_SET}" launch {UDID} {BUNDLE_ID}`; sleep 2.
2. Read the UI: `baguette describe-ui --udid {UDID} --device-set "{DEVICE_SET}" 2>/dev/null`
   (2>/dev/null is mandatory — stderr corrupts the JSON).
3. Your coordinate space is the ROOT NODE's frame, in points. Confirm it
   yourself; expected ≈ {EXPECTED_POINTS} but trust what you read, and re-read
   if a tap lands wrong. Observed portrait root frames on this farm, for
   sanity-checking only — never as a substitute for reading it:
   `iphone` 402x874, `ipad` 1032x1376, `small` 390x844. A root frame that
   looks nothing like your device's expected portrait size means something is
   wrong (mid-boot, wrong frontmost app, a rotated device) — stop and report,
   do not tap.
4. Taps: `farm tap {ROLE} <x> <y>` — it snapshots the a11y tree, taps,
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
5. VERIFY EVERY TAP: for anything `farm tap` cannot see (visual-only change,
   or exit 1 you need to explain), screenshot (`baguette screenshot --udid
   {UDID} --device-set … --scale 2 -o f.jpg`), Read it, confirm the expected
   state change BEFORE continuing. `{"ok":true}` proves delivery, not effect.
   If a tap lands wrong: re-run describe-ui (the view may have scrolled) and
   recalibrate on a target with an unmistakable visual result.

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
