# Gesture-zone refusal — implementation report

**Status:** Implemented and committed on `farm/wait`. Commit `4c40b84`.

## Changes
- `lib/tap.sh`: `--verify screenshot` now refuses any tap with x<=44pt
  (numeric-validated first), exiting 3, before any capture. Comment records
  the 44pt basis (UIKit's documented screen-edge-pan width, corroborated by
  the observed x=5pt trigger in the 2026-08-25 diagnosis) and the units
  (points, not native pixels). Persistence-gate comment cross-references the
  new upfront refusal.
- `bin/farm`: usage text for `tap` documents the x<=44pt / exit 3 refusal
  and points callers at `--verify a11y` or `--verify none`.
- `tests/tap-verify-smoke.sh`: the old (5,400) dead-space canary now asserts
  the refusal (exit 3, 5/5). A new canary at (200,340) — confirmed
  accessibility-empty on the Accessibility screen the test runs on (gap
  between the intro paragraph, ending y~326, and the "Vision" heading,
  starting y~359; no leaf a11y element overlaps the point) — takes over as
  the real no-effect check (exit 1, 5/5).

## Verification
Ran in the foreground, no backgrounding:
1. `./tests/farm-args-smoke.sh` — ALL OK
2. `./tests/lib-smoke.sh` — ALL OK
3. `./tests/launch-console-filter-smoke.sh` — ALL OK
4. `./tests/tap-verify-smoke.sh` — run **5 times** (exceeds the 3-run
   minimum, to characterize a flip):
   - Run 1: ALL OK. (5,400) exit 3 5/5; (200,340) exit 1 5/5.
   - Run 2: ALL OK. (5,400) exit 3 5/5; (200,340) exit 1 5/5.
   - Run 3: **FAIL.** (5,400) exit 3 5/5 (clean). (200,340): loop 4/5
     returned exit **0** instead of 1 — a false "change" on confirmed dead
     space, outside the gesture zone.
   - Run 4: ALL OK. (5,400) exit 3 5/5; (200,340) exit 1 5/5.
   - Run 5: ALL OK. (5,400) exit 3 5/5; (200,340) exit 1 5/5.

   Totals: gesture-zone refusal canary 25/25 exit 3 (rock solid). New
   no-effect canary 24/25 exit 1, one flip to exit 0.

## Concern — flag, not fixed
The (200,340) canary flipped once in 25 iterations (~4%). Per your
instruction I have NOT adjusted the test or added any recheck/mask/timing
to compensate. This means a noise source producing false exit-0 verdicts
exists OUTSIDE the 44pt leading-edge strip — a materially different finding
from the two prior investigations, which found noise "entirely tap-
triggered" and "provoked only by taps inside the gesture zone." This
implementation only had scope to refuse the gesture zone; it does not (and
per the ruling should not) address this. Rate is roughly consistent with
the previously-documented "~1-in-15" residual the persistence gate could
not eliminate, but this specific point is confirmed geometrically outside
the zone that gate/refusal target, so the residual noise's cause is not
fully explained by the gesture-zone hypothesis alone.

## Simulator safety
`reference` (both devices Shutdown) and `snap` (three devices Booted)
verified untouched/intact before and after. Only throwaway farms
(`tapsmoke`, `verifycheck44`) were created and fully torn down.
