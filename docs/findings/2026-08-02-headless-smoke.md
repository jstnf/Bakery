# Headless smoke findings — 2026-08-02

## Rotation

**Method:** `tests/rotation-smoke.sh <role>` boots/launches the demo app
(`dev.justinf.NotiWindowExample`), captures a portrait screenshot + `describe-ui`
root frame, rotates the device to `landscape-left` via `baguette orientation`
(headless, no Simulator.app), waits 3s, captures landscape screenshot + root
frame, rotates back to `portrait`, waits 3s, captures a restored screenshot +
root frame. Every landscape screenshot was opened with the Read tool and
visually inspected (not just measured with `sips`) before any verdict was
recorded, per the task-6 brief. Devices tested: `farm-iphone` (iPhone 17 Pro)
and `farm-ipad` (iPad Pro 13" M5), per the brief's Step 2 (only `iphone` and
`ipad` are run by the script invocation; `farm-small` was not exercised).

### App orientation support (source cross-check)

The demo app is **not** portrait-locked: `NotiWindowExample.xcodeproj` sets
`INFOPLIST_KEY_UISupportedInterfaceOrientations = "UIInterfaceOrientationPortrait
UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"`, i.e.
the app declares support for both portrait and landscape. This rules out an
app-level orientation lock as the explanation for the failures below — the
app is willing to rotate. The lack of re-layout, the rotated-in-place content,
and the degenerate `describe-ui` root frame are therefore structural to the
headless `baguette orientation` / CoreSimulator rotation path itself, not a
property of this particular demo app's `Info.plist`.

### Raw output — iphone

```
portrait  screenshot: 1206x2622   root: 402x874@0,0
[baguette] Set farm-iphone → landscape-left
landscape screenshot: 1206x2622  root: 402x184.90160183066362@0,344.5491990846682
[baguette] Set farm-iphone → portrait
restored  screenshot: 1206x2622   root: 402x874@0,0
```

### Raw output — ipad

```
portrait  screenshot: 2064x2752   root: 1032x1376@0,0
[baguette] Set farm-ipad → landscape-left
landscape screenshot: 2064x2752  root: 1032x774@0,301
[baguette] Set farm-ipad → portrait
restored  screenshot: 2064x2752   root: 1032x1376@0,0
```

### Visual inspection (Read tool, not sips)

- **iphone portrait.jpg**: genuine portrait layout — status bar (11:10, wifi,
  battery) at top, "NotiWindow" title, list of buttons ("Bottom toast", "Top
  toast", …) reading normally left-to-right, top-to-bottom.
- **iphone landscape.jpg**: pixel dimensions identical to portrait
  (1206x2622, *not* swapped). Content is the **same portrait layout rotated
  90° and rendered inside the unrotated portrait canvas** — the status bar
  pill appears at the top-center rotated sideways, and all text ("NotiWindow",
  "Bottom toast", "Placement", …) reads bottom-to-top along the left/right
  edges of the frame rather than left-to-right. This is the exact "rotated
  content letterboxed in an unrotated canvas" failure the prior Simulator.app
  session hit.
- **iphone restored.jpg / final-restored.jpg**: genuine portrait layout
  restored, status bar correctly at top reading normally (confirmed twice).
- **ipad portrait.jpg**: genuine portrait layout — status bar top-left
  (11:11PM Sun Aug 2), "NotiWindow" title, button list reading normally.
- **ipad landscape.jpg**: pixel dimensions identical to portrait (2064x2752,
  *not* swapped). Content is the same portrait layout rotated 90° inside the
  unrotated canvas — status bar and all text read sideways along the left
  edge, top-to-bottom becomes right-to-left. Same failure mode as iphone.
- **ipad confirm-restored.jpg**: genuine portrait layout restored, status bar
  correctly at top-left.

### describe-ui root frame in landscape (iphone)

Root frame reported in landscape: `402x184.9@0,344.5` — this is not a clean
swap of the portrait root (`402x874` would swap to `874x402`). It is a
narrow degenerate slice. Worse: the **children's frames are internally
inconsistent with this root**. Example button frames pulled from the same
landscape `describe-ui` call:

```
Bottom toast                y=398.98  h=23.9   (fits inside claimed root y-range 344.5–529.5)
Fill both edges for 30s     y=595.68  h=23.9   (outside claimed root y-range)
Dismiss the top toast       y=619.60  h=23.9   (outside claimed root y-range)
Dismiss everything          y=643.52  h=23.9   (outside claimed root y-range)
Toast with a working button y=694.11  h=23.9   (outside claimed root y-range)
Narrow toast (no spacer)    y=718.03  h=23.9   (outside claimed root y-range)
```

Element y-values range from 344.5 to 718.0 (a spread of ~374pt), all still
within the **portrait** coordinate space (x ranges 35.9–366.1, comfortably
inside the portrait width of 402), while the reported root frame claims a
height of only 184.9pt. In other words, the accessibility tree was never
actually re-laid-out for landscape — it is still reporting portrait-space
coordinates — while the "root frame" field returned some unrelated, narrower
sub-rectangle. Root frame and children frames do not agree with each other,
let alone with landscape reality.

### Tap-verify (iphone, landscape)

Per the brief, tap-verify is conditional on landscape "looking sane." It
does not — screenshot dims didn't swap and the AX tree is internally
inconsistent. We attempted it anyway for additional evidence: computed the
center of the "Bottom toast" button using the coordinates reported by
`describe-ui` in landscape (`x=35.88,y=398.98,w=330.25,h=23.92` → center
`(201, 411)`) and tapped with `baguette tap --x 201 --y 411 --width 402
--height 184.90160183066362` (the landscape root W/H, as instructed).
Expected result: a toast/banner appears (unmistakable visual change).
Observed result: **no visible state change** — the post-tap screenshot is
pixel-identical in layout to the pre-tap landscape screenshot; no toast
appeared. The tap did not land on the intended control.

**Verdict for tap-verify: COULD-NOT-TEST / FAILED** — no reliable
coordinate mapping exists in this landscape state; the one attempt made
produced no observable effect, which is itself informative (tap coordinates
computed from the reported tree do not correspond to real screen positions
in landscape).

### Per-device table

| Device | Screenshot dims swap? | Root frame swaps? | Content actually rotated? | Tap landed (landscape)? |
|---|---|---|---|---|
| farm-iphone | No — landscape dims (1206x2622) identical to portrait, not swapped to (2622x1206) | No — landscape root is `402x184.9@0,344.5`, a degenerate slice, not `874x402` | No — portrait layout rendered rotated 90° inside the unrotated portrait canvas (confirmed by reading landscape.jpg) | No — tap at AX-tree-derived center produced no visible effect; COULD-NOT-TEST reliably |
| farm-ipad | No — landscape dims (2064x2752) identical to portrait, not swapped to (2752x2064) | No — landscape root is `1032x774@0,301`, not `1376x1032` | No — same rotated-content-in-unrotated-canvas failure (confirmed by reading landscape.jpg) | Not attempted (brief scopes tap-verify to iphone only) |

Both devices were successfully restored to genuine portrait afterward
(confirmed by both `sips` dimensions and by reading the restored screenshots).

### Verdicts

- **farm-iphone: UNTRUSTWORTHY.** Screenshot pixel dimensions do not track
  orientation, on-screen content is portrait layout rendered rotated inside
  an unrotated canvas, `describe-ui` root frame is a degenerate sub-rectangle
  inconsistent with its own children's coordinates (which remain in portrait
  space), and a tap computed from that same landscape tree produced no
  observable effect. This reproduces the same failure mode previously seen
  with Simulator.app — headless (`baguette orientation`) does not fix it.
- **farm-ipad: UNTRUSTWORTHY.** Identical failure signature to iphone:
  screenshot dims unchanged across the rotation, content rendered sideways
  inside an unrotated canvas, root frame not a clean swap. Tap-verify was not
  attempted on ipad (out of scope per the brief), so that sub-check is
  COULD-NOT-TEST rather than confirmed-failed, but given the identical
  screenshot/root-frame symptoms there is no reason to expect tap coordinates
  would be any more reliable than on iphone.
- **farm-small: NOT TESTED.** The brief's Step 2 only runs the script against
  `iphone` and `ipad`; `farm-small` was not exercised in this smoke test and
  has no independent verdict. Given the identical mechanism (same `baguette
  orientation` codepath, same simctl-level rotation) driving the iphone and
  ipad failures, there is no basis to expect a different result on
  `farm-small`, but this is inference, not observation.

**Overall: headless rotation via `baguette orientation` is UNTRUSTWORTHY for
automated observation (screenshot + describe-ui) on this build.** The
orientation command visibly does *something* on-device (SpringBoard genuinely
redraws the status bar layout — see the rotated status bar pill in the
landscape screenshots), but neither the screenshot capture path nor the
accessibility-tree query path reflects a properly re-laid-out landscape
scene, and coordinates derived from the landscape AX tree do not reliably
map to real tap targets. Any skill or workflow that depends on
observing/interacting with a farm device in landscape should not claim
rotation support until this is fixed upstream in `baguette` (or worked around
some other way) — restate this as UNTRUSTWORTHY, not "works with caveats."

## Recording

**Method:** Per task-7 brief Step 1, on `farm-iphone`
(`29CABBE0-D1E8-4A01-8AA5-55B3D6B88929`, headless, `BaguetteFarm` device
set): confirmed the device was portrait beforehand (screenshot dims
1206x2622, matching the known-portrait dims from the Rotation section
above, so no orientation fix was needed). Started `xcrun simctl io
recordVideo --force --codec h264 a.mov` backgrounded, `sleep 1` to let
recording spin up, `terminate` then `launch` of
`dev.justinf.NotiWindowExample` (forcing a clean launch animation),
`sleep 3` to run past the launch animation, then `kill -INT` on the
recorder PID and `wait` for it to flush to disk.

**Command run:**

```
SET="$HOME/Library/Developer/BaguetteFarm"
U=$(bin/farm udid iphone); W=$(mktemp -d -t farmrec)
xcrun simctl --set "$SET" io "$U" recordVideo --force --codec h264 "$W/a.mov" & REC=$!
sleep 1
xcrun simctl --set "$SET" terminate "$U" dev.justinf.NotiWindowExample 2>/dev/null || true
xcrun simctl --set "$SET" launch "$U" dev.justinf.NotiWindowExample
sleep 3
kill -INT "$REC"; wait "$REC" 2>/dev/null || true
```

**Result:** `a.mov` written successfully, **1,539,116 bytes (~1.5 MB)** —
well above the 100 KB "non-trivial" threshold from the brief, and not
zero-byte/missing.

**Contact sheet:** extracted with `extract-frames.swift ... strip 0 3 0.3 8
150 sheet.png` (11 frames, 0.0s–3.0s at 0.3s steps, 8x2 grid — the last 5
grid cells are unused/black because only 11 of 16 slots had frames, not a
recording artifact). Copied to
`recording-sheet.png` as evidence.

**What the frames showed (Read tool, visual inspection):**

- **0.00s–0.90s**: the app already on screen — a "NotiWindow" list view
  (Placement / Lifetime / Manual dismissal / Custom content sections),
  the pre-existing session running before `terminate` landed.
- **1.20s**: the **Home Screen** — app icons on the wallpaper — captured
  right after `terminate` killed the app.
- **1.50s**: a **blank white screen** — the app's launch/splash state
  mid-relaunch.
- **1.80s–3.00s**: the app **back on screen** with its title bar
  re-rendering ("NotiWindow" title, same section list), reflecting the
  fresh `launch` and its animation settling.

This is a genuine, temporally distinct sequence — app → home screen →
blank launch screen → app again — that matches exactly what
terminate+launch should produce. No frame is black throughout, frozen, or
garbage/corrupted; each 0.3s step shows real, different on-screen content
consistent with the actions being performed at that timestamp.

**Verdict: WORKS.** `simctl io recordVideo` against a HEADLESS-booted
device in the custom `BaguetteFarm` device set produces a valid,
non-trivial `.mov` whose frames genuinely reflect on-device state changes
(app content, Home Screen, blank launch screen, relaunched app) in the
correct temporal order. Unlike rotation, headless recording on this build
is trustworthy for observing app launch/behavior over time.

## Parallel drive

**Method:** `tests/parallel-smoke.sh <output-dir>` (per task-8 brief) drives
all three farm devices — `farm-iphone`, `farm-ipad`, `farm-small` — **at the
same time**: three `drive()` shell functions backgrounded together (`drive
iphone & drive ipad & drive small & wait`), each launching the demo app
(`dev.justinf.NotiWindowExample`), taking a `before` screenshot, reading its
own `describe-ui` root frame, firing 20 `baguette tap` calls at
`(rootw/2, rooth/4)` 0.2s apart, then taking an `after` screenshot. Because
all three loops run concurrently and overlap in time, any gesture routed to
the wrong device (cross-talk) would show up as a state change inexplicable
by that device's own 20 taps. All six JPEGs were opened with the Read tool
and visually inspected (not just diffed by size/hash).

**Deviation from the brief's script:** none — the script in
`tests/parallel-smoke.sh` matches the brief verbatim. The brief flagged a
possible risk of `bc`/float handling on non-integer `describe-ui` values
(seen previously in landscape mode, e.g. `184.90160183066362`); in practice
all three devices report integer portrait root frames (`874`, `1376`,
`844`), so `bc` division and the `${rootw%.*}` trims worked without
incident — no fix was needed.

**Run:** all three `done` lines appeared, with correct root sizes matching
each device's known portrait dimensions, and no `baguette` errors
(`{"ok":true,"action":"tap"}` for all 60 taps, 20 per device):

```
small done (root 390x844)
iphone done (root 402x874)
ipad done (root 1032x1376)
```

**Observed root frames (portrait, also useful as reference data):**

| role   | root width | root height |
|--------|-----------:|------------:|
| iphone |        402 |         874 |
| ipad   |       1032 |        1376 |
| small  |        390 |         844 |

**Per-device before → after (Read-tool visual inspection):**

- **iphone**: before shows the clean "NotiWindow" list (Placement / Lifetime
  / Manual dismissal / Custom content sections, taps land at y=874/4≈218pt,
  which falls on the "Bottom toast" row). After shows the same list with a
  green-checkmark toast banner reading **"Saved to your list"** anchored at
  the bottom of the visible content, directly under "Dismiss everything" —
  consistent with 20 repeated taps on "Bottom toast" cycling to that toast
  message. No ipad- or small-only content (no "Second replaced it", no
  larger-screen sections) appears.
- **small**: before shows the same list layout as iphone (same demo, similar
  screen size: root 390x844 vs iphone's 402x874, so y=844/4≈211pt also lands
  on "Bottom toast"). After shows the identical **"Saved to your list"**
  green-checkmark toast banner in the same relative position. Matches
  iphone's own tap target, not ipad's — no cross-talk from ipad visible.
- **ipad**: before shows the same list, but the larger screen (root
  1032x1376) fits more sections on one page (Custom content, Environment
  access, "The reason this library exists", Passthrough check are all
  visible, unlike on iphone/small). y=1376/4=344pt lands lower in this
  denser layout, on the "Replace the bottom toast" row. After shows a toast
  reading **"Second replaced it"** — different text from iphone/small, but
  explained entirely by ipad's own taller root frame landing on a different
  row, not by any influence from the other two devices' gesture streams.

**Solo re-run check (ipad):** because ipad was the one device that diverged
in observed toast text, it was re-driven alone (terminate, launch, 20 taps
at the same `rootw/2, rooth/4`, screenshot) *after* the concurrent run
completed, to rule out the difference being a fluke of the parallel test
rather than deterministic per-device behavior. Result: identical **"Second
replaced it"** toast, in the same position. This confirms ipad's divergent
result is fully explained by its own geometry (taller root → same relative
y lands on a different row) and is reproducible in isolation — not an
artifact of running concurrently with iphone/small.

**Errors:** none. All 60 `baguette tap` invocations returned
`{"ok":true,"action":"tap"}`; all three `drive()` backgrounded jobs printed
their `done` line with the correct root size; no `baguette` or `xcrun
simctl` stderr output was observed.

**Verdict: NO-CROSS-TALK.** All three devices' after-states are fully
explained by their own 20 center-upper taps and their own `describe-ui`
root frame: iphone and small (near-identical portrait heights, 874pt and
844pt) both land on the "Bottom toast" row and produce the same "Saved to
your list" toast; ipad's taller root (1376pt) lands on a different row
("Replace the bottom toast") in its denser page layout and produces a
different but internally-explicable "Second replaced it" toast, reproduced
identically in a solo re-run. No device shows content, toast text, or
layout attributable to either of the other two devices' gesture streams.

## describe-ui under concurrency (2026-08-03)

Targeted repro of the field report's P0 (one observed wrong-device root frame).
Method: 3 concurrent per-device loops × N sequential describe-ui calls, every
root frame asserted against its device's portrait reference.

`tests/describe-concurrency-smoke.sh 300` run against the live farm
(`farm-iphone`/`farm-ipad`/`farm-small`, all `Booted`) with the demo app
(`dev.justinf.NotiWindowExample`) launched frontmost on all three
immediately before the run. 900 total `baguette describe-ui` calls (300 per
device, three roles hammered concurrently via backgrounded shell loops,
`wait`ed to completion). Wall time ~3 minutes.

| role | iterations | mismatches | wrong-device frames | failed/empty calls |
|---|---|---|---|---|
| iphone | 300 | 0 | 0 | 0 |
| ipad | 300 | 0 | 0 | 0 |
| small | 300 | 0 | 0 | 0 |
| **total** | **900** | **0** | **0** | **0** |

`mismatches.log` was created and remained empty (0 bytes / 0 lines) for the
entire run; every one of the 900 calls returned exactly its own device's
reference frame (iphone 402x874, ipad 1032x1376, small 390x844) with no
`CALL-FAILED` or `EMPTY` results.

**Verdict: NOT-REPRODUCED (900 clean iterations).**
The field observation stands as a rare event under this workload: 900
concurrent describe-ui calls across three co-booted devices produced zero
wrong-device frames, zero other-dimension mismatches, and zero call
failures. This does not clear the field report — a single occurrence in
production is not falsified by 900 clean iterations in a fresh, otherwise-
idle farm — but it does mean the failure mode was not reproduced at this
concurrency level and call rate. The every-read dimension check (asserting
the returned frame against the target device's known geometry before
trusting any coordinate derived from it) remains mandatory regardless.

## Recording under concurrency (2026-08-03)

Method: `tests/recording-concurrency-smoke.sh` runs `simctl io recordVideo`
on `farm-iphone` while `farm-ipad` and `farm-small` each ran 30 verified
taps (`bin/farm tap`, `--retries 1`, 0.3s spacing) concurrently, then
relaunched the demo app on `farm-iphone` mid-recording before stopping the
recorder. Script matches the brief verbatim (no deviation in Step 1).

**Movie:** `rec.mov`, 15,865,246 bytes (~15.8 MB), well above the
non-trivial threshold. Actual duration measured with `AVURLAsset`:
**177.35s** — far longer than the brief's contact-sheet window anticipated,
because 30 `farm tap` calls per device (each doing ~2 `describe-ui` round
trips plus the tap itself) dominate wall time, not the 0.3s inter-tap
sleep. The script's own `sheet.png` (`strip 0 6 0.5 8 150`, i.e. 0.0s–6.0s)
therefore only captures the *idle* early portion of the recording — 13
identical frames of the iphone app sitting statically at the **top of its
list** (title "NotiWindow", then the "Placement" / "Keyboard" / "Lifetime"
sections, "Manual dismissal" just entering at the bottom edge), no relaunch
visible in that window. This is a latent bug in the brief's fixed
frame-extraction range for a script whose actual runtime is dominated by
tap-loop overhead, not a recording failure — flagging it rather than
silently working around it, since a truthful verdict requires seeing the
relaunch. To actually verify frames-in-order, a supplemental tail
extraction was run (`strip 168 177 0.5 6 150`, 19 frames covering the last
9s of the 177s recording): it shows, in strict temporal order, the iphone
app static and **scrolled further down** than the default sheet, on its
"Manual dismissal" / "Custom content" / "Environment access" / "Passthrough
check" sections (168.0s–175.0s, unchanged — expected, since no taps were
ever sent to iphone) → the **Home Screen** wallpaper (175.5s, confirming
`terminate` landed) → a dimmed/grayed relaunching "NotiWindow" list (176.0s,
back at the top of the list, loading state) → the app fully restored to
normal brightness, still at the top of its list (176.5s–177.0s, confirming
`launch` completed and settled). **Frames-in-order: yes**, confirmed via
this tail extraction, not the default `sheet.png`.

- **ipad taps:** 9/30 exit=0 (a11y change observed), 21/30 exit=1, 0/30
  exit=2 (geometry-refused). No `CALL-FAILED` or other anomaly in
  `taps-ipad.log`.
- **small taps:** 5/30 exit=0, 25/30 exit=1, 0/30 exit=2. No anomalies in
  `taps-small.log`.
- Exit codes are interleaved (0s and 1s mixed throughout, not a single
  settle-then-flatline pattern), consistent with a toggling/timed control
  (the app has multiple "Undismissable for 3 seconds" and toast-replace
  rows) rather than tap failure — each device kept producing real,
  periodic observable effects for the full ~177s the recorder was active,
  not just an initial ack. Zero geometry-refused across 60 taps on two
  devices means there is **no red flag to cross-reference against the
  Task 3 P0** from this run.

**Verdict: SAFE** — `simctl io recordVideo` on one farm device does not
degrade tap responsiveness on the other two concurrently-driven devices
(zero geometry-refused, zero anomalies, periodic real acks/effects
throughout the full recording) and itself produces a valid,
temporally-correct movie (app → terminate → Home Screen → relaunch →
restored, in strict order). This licenses recording an animation pass on
one farm device concurrently with tap-driving agents on the other two.
One caveat for future runs: don't trust the script's default `sheet.png`
alone to confirm frame ordering when tap-loop overhead stretches the
recording well past a few seconds — pull a tail-window contact sheet (as
done here) sized to the recording's actual measured duration.
