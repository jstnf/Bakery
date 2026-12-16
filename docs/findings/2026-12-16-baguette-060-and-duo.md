# baguette 0.6.0 on the iPhone Duo, and the farm's `duo` role

2026-12-16. Xcode 27.2, runtime iOS 27.2 (24B91016s,
`com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4`). baguette 0.6.0
run from its Homebrew bottle, extracted into a scratch folder and put first
on `PATH`. The installed 0.1.85 was not touched. Requested by the iAniList
layout session (`ianilist-55`).

## Task 1: upstream's Duo claims, checked one by one

Throwaway Duo in a private scratch device set, then `bakeduo-duo` in a
farm of this session's own. Every row was observed. Taps were confirmed by
a state change (screen pushed, page changed), not by the `{"ok":true}` ack.

| Claim | Result | What was seen |
|---|---|---|
| `hinge --pose closed` | PASS | `angleDegrees 0.0`; outer panel lit (`litPanel primary`, screenId 1). The device boots folded. |
| `hinge --pose open` | PASS | Reads back ~129–130° (open = 130°); inner panel lit (`secondary`, screenId 3), UI `landscape-left`. |
| `hinge --pose flat` | PASS | 180.0°; same panel and geometry as open. |
| Tap on the outer display, folded | PASS | Tapping the Settings icon opened Settings. Tapping General pushed General. |
| Tap on the inner display | PASS | In the natural posture, a tap at the About row's centre (669x951 panel points) opened About. Held tall, the back button returned to General. |
| Swipe on the outer display | PASS | A 300 pt horizontal swipe on bare wallpaper paged the home screen. A swipe starting on the dock column did nothing, as expected. |
| Typing on the outer display | PASS | Spotlight's field read `bakery` after `type`. Typing on the inner display was not tested. |
| Screenshot, outer | PASS | 1398x2034, upright, not black. |
| Screenshot, inner | PASS* | 2007x2853. *It is the raw panel buffer: in the natural posture the UI is drawn sideways in it. `simctl io … --display=3` returns the same panel upright (dossier). |
| `describe-ui` on the outer display | PASS | Frames are true 466x678 pt. New `.screen` `{width, height, orientation, target:{litPanel, screenId, pixelSize}}`. |
| `describe-ui` on the inner display | PASS* | Child frames are in the panel's 669x951 grid and match screenshot px ÷ 3. The 0.1.85 ×0.6966 +7.8 distortion is gone. *The root `.frame` reads `951x669@0,282` in the natural posture, which is not tap space; use `.screen`. |
| `orientation` on the Duo | PASS, names offset | It rotates the inner panel's UI, but unfolded the names are one step off: `portrait` → landscape-left UI, `landscape-right` → portrait, `portrait-upside-down` → landscape-right, `landscape-left` → portrait-upside-down. Held tall = `landscape-right`: root 669x951@0,0, safe area at top, taps land. |

Geometry against the table measured on 27.2 with in-app probes:

| State | Expected window pt / capture px | baguette 0.6.0 |
|---|---|---|
| Outer, folded | 466x678 / 1398x2034 | `.screen` 466x678, screenshot 1398x2034 |
| Inner, natural | 951x669 / 2853x2007 | `.screen` 669x951 (panel grid), screenshot 2007x2853 (buffer, sideways) |
| Inner, held tall | 669x951 / 2007x2853 | `.screen` 669x951, root 669x951@0,0, screenshot 2007x2853 |

The natural-posture mismatch is orientation, not scale: baguette reports and
captures the panel's portrait grid, while the expected values were taken
from the app window and from `simctl io`'s upright capture.

## Task 1: no regressions on iOS 26.5 (`bakeduo` trio, 0.6.0)

- `boot`: `farm up` cold-booted the trio.
- `describe-ui`: root frames 402x874, 1032x1376 and 390x844 match
  `reference_points_for`. `.screen` agrees with them (`litPanel null`).
- `screenshot --scale 1`: 1206x2622, 2064x2752 and 1170x2532, matching
  `reference_pixels_for`. `--scale 2` gives 604x1312, 1032x1376 and 586x1266.
- `tap`: `farm tap iphone` on General exited 0 with a real a11y diff.
- `swipe`: an edge swipe from x=5 popped General back to the Settings root.
- `input`: one NDJSON tap pushed General.
- `lifetime`: output unchanged, so `farm up`'s grep still matches.

## Task 1: the farm's parsers

0.6.0's describe-ui root gains `affordances` (shell command strings) and
`screen`. Neither carries `role`, so `project` (lib/common.sh) and
`farm wait`'s identifier filter (lib/wait.sh) skip both. Every element
gains a `nodeId`, which `project` drops. The root still has `.frame`, so
`dims` keeps working on the trio. `dims` now prefers `.screen`, and falls
back to `.frame` for older baguette. Tests: `lib-smoke` (26),
`farm-args-smoke` (95) and `launch-console-filter-smoke` (5) all pass under
0.6.0. The device tests are listed at the end.

## Task 2: what was built

- `duo` role: `devicetype_for duo`, `runtime_for` (per role; replaces the
  single `RUNTIME`), opt-in standing (`OPTIONAL_STANDING`). `farm up duo`
  creates it. A plain `farm up` boots an existing one but never creates one.
- Geometry tables take a posture for foldables: `reference_points_for duo
  closed|open|tall`, `reference_pixels_for`, and `chrome_mask_pt_for` as
  top/left/right bands in panel points:
  - closed: right 84 pt. The status items and the back chevron are a column
    at x ≥ 399; there is no top nav bar.
  - open: top 84 + left 60. The UI's right edge is the buffer's top and its
    top edge is the buffer's left; the nav title ends at x 59.
  - tall: top 82. Back button bottom 72, safe area 82.

  Masks other than a top band are painted black with `magick` and compared
  as PPM. The trio's top-only crop path is unchanged.
- `farm tap` on a foldable reads the posture from its own pre-tap tree. It
  gates `.screen` against that panel's size, refuses with exit 2 when there
  is no known posture (any baguette < 0.6), and also refuses when the
  posture changes mid-verify (open ↔ tall keeps 669x951). In open, the
  screenshot mode's back-swipe refusal is y ≥ 907.
- `farm fold <t> closed|open|tall` (hinge + orientation, then polls
  describe-ui until that state shows) and `farm posture <t>`.
- `farm record --tap` resolves the tap space before the recorder starts.
- `tests/duo-smoke.sh`: fold to each state; check posture, points and
  pixels; a11y and screenshot taps in each; the edge refusal.

## Still needed from iAniList's hand-built tools

- `duofold`: **no longer needed.** `baguette hinge --pose` (wrapped as
  `farm fold`) folds and unfolds headlessly, ~5 s including the wait.
- `duotouch`: **no longer needed.** baguette routes taps, swipes and typing
  to the lit panel, so the outer display needs no digitizer target.

Homebrew was upgraded to 0.6.0 machine-wide on 2026-12-16, after this
verification, with the owner's go-ahead. Under any baguette < 0.6, a Duo
refuses farm taps rather than misrouting them.

## Not verified

- `farm record` on the Duo: which panel `simctl io recordVideo` captures.
- Typing on the inner display.
- iAniList `tools/snap verify` against 0.6.0. It builds and writes into the
  `layout-phase-0` worktree, which another session is editing, so it was
  not run. snap reads baguette only by grepping describe-ui for the string
  `snapshot-ready`. The tree's labels and identifiers carry through 0.6.0
  unchanged, so it should survive, but that was not checked against snap.
- Rotation on the trio at 0.6.0. The probe used Settings, which is
  portrait-only on iPhone, so it showed nothing. The skill's rotation
  warning stands.
