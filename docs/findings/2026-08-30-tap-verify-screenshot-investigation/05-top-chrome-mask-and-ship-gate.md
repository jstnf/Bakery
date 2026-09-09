# Top-chrome mask — implementation report

Branch: `farm/wait`. Implements the 2026-08-30 ruling exactly: merged
top-chrome band (status bar + nav bar), re-documented (not changed) x<=44pt
refusal, updated contract text in `bin/farm` and `lib/tap.sh`, updated
`tests/tap-verify-smoke.sh`. `skills/` untouched.

## Per-role measured band (Settings > Accessibility, describe-ui)

Measured 2026-08-30 on a throwaway `chromeband` farm (deleted after use):
- **iphone**: BackButton frame `{y:62, height:44}` -> bottom **106pt** (even, no rounding)
- **small**: BackButton frame `{y:47, height:44}` -> bottom 91pt -> **92pt**
- **ipad**: no back button on this screen (Settings uses a permanent sidebar
  here, not push navigation) — only the title heading is chrome: `{y:43.5,
  height:21}` -> bottom 64.5pt -> **66pt**

`top_chrome_band_pt_for` in `lib/common.sh` replaces `status_band_pt_for`.

## Unplanned finding: `crop_bands` never actually cropped (pre-existing bug, fixed)

While running the ship gate, two "exit 0"s appeared in an early 90-tap pass.
Investigation (preserved captures, pixel diff) showed the diffs were the
**status-bar clock ticking**, sitting well inside the intended 0-92pt band —
meaning the crop wasn't excluding it. Root cause: `crop_bands`'s
`sips -c ... --cropOffset "$3" 0` passes an offset **exactly equal to the
total pixels being removed** (`$3 == h - (h - $3)`), which is an
undocumented sips-316 degenerate case — the crop silently no-ops and `--out`
writes an untouched copy at the *original* dimensions, exit 0, no error.
Confirmed both against real screenshots and a synthetic per-row-labeled test
image; every offset except exactly that value crops correctly. This line was
unchanged since the feature's introduction (`300876a`) — predates this
session entirely, and means the status-bar-only mask never worked either.
Fixed by passing `$3 + 1` (verified to still produce a full, correctly
top-only crop at all three roles' real band values). Comment in
`lib/tap.sh` records the discovery. This was fixed, not "tuned" — it's the
crop mechanism actually doing what its own argument says, not a band-value
adjustment.

## Ship gate

With the crop fix: **90 taps** via a harness built from the actual shipped
`crop_bands`/`top_chrome_band_pt_for` (small role, Settings > Accessibility,
(200,340)) — **0 exit-0s**. Plus **15 more taps via the real `farm tap`
CLI** directly — **0 exit-0s**. Total **105 taps, 0 exit-0s** (before the
fix: 2 exit-0s in 90, both traced to the clock-tick/no-crop bug, not to
insufficient band width).

**Mode ships.**

## Suites (foreground, no backgrounding)

- `farm-args-smoke.sh`: ALL OK
- `lib-smoke.sh`: ALL OK
- `launch-console-filter-smoke.sh`: ALL OK
- `tap-verify-smoke.sh`: 3 full runs, ALL OK every run; both canaries
  ((5,400)->exit 3, (200,340)->exit 1) clean 5/5 every run, all 3 runs.

## Simulator safety

`reference` (iphone/small Shutdown, ipad missing — unchanged) and `snap`
(all Booted — unchanged) confirmed intact before and after. Only throwaway
farms `chromeband` and `chromerepro` (both created and fully deleted by this
session) were touched.
