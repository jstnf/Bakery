# Post-tap persistence gate — implementation report

Branch: `farm/wait`. Implements the ruling from the false-confirm diagnosis
exactly as specified: no probe move, no nav-bar mask, home-indicator mask
deleted, persistence gate added, contract narrowed in `bin/farm` usage text.

## Changes

- `lib/tap.sh`: `crop_bands` now takes only a top-band argument (the bottom
  band is gone). `cmd_tap`'s screenshot-mode post-tap loop: on a post-crop
  mismatch against the pre-tap baseline, sleep ~300ms, re-capture, re-crop,
  and compare the NEW crop to the ORIGINAL pre-tap baseline crop (not to the
  first post-image). Exit 0 only if it still differs from baseline; if it has
  reverted, fall through to the existing attempt/retry loop. Comment records
  the "chrome reverts, real effects persist" rationale and explicitly calls
  out why post-to-post comparison would false-negative a still-animating real
  change.
- `lib/common.sh`: deleted `home_band_px_for` entirely; its old spot now
  carries the measured null result (55/55 direct uncropped pre/post pairs on
  iPhone 16e/3x/1170x2532, including the 0.4s post-tap window, showed zero
  change in the bottom 44-60 native px) and states what a future investigator
  must re-measure (a real, gate-surviving bottom-band artifact, reproduced
  directly, extent measured the way the clock edge was) before ever re-adding
  a mask. `status_band_pt_for` — kept its name and value/unit unchanged per
  the ruling; only its stale cross-reference to the deleted function was
  removed from its comment.
- `bin/farm`: usage text for `tap --verify screenshot` narrowed to: exit 0
  means a change outside the status bar persisted across two captures ~300ms
  apart (a durable effect, not proof the intended control fired); exit 1
  covers both sub-300ms effects and status-bar-only changes.
- `tests/tap-verify-smoke.sh`: guarded the `set -- $row` step — if `$row` is
  empty, the script now fails cleanly with a diagnostic instead of dying to
  `set -u`'s "$1: unbound variable" and masking the real failure (no
  Accessibility row found).

## Verification

Foreground, no backgrounding:
1. `farm-args-smoke.sh` — ALL OK (69 checks)
2. `lib-smoke.sh` — ALL OK
3. `launch-console-filter-smoke.sh` — ALL OK
4. `tap-verify-smoke.sh` — run **3 times** (2 requested + 1 extra to
   characterize a flip):
   - Run 1: ALL OK, canary 5/5.
   - Run 2: **canary flipped** — loop 3/5 returned exit 0 (expected 1). All
     other checks passed.
   - Run 3: ALL OK, canary 5/5.

## The canary flip — investigated, not papered over

Per instructions, I did not treat the run-2 flip as noise. Built a throwaway
diagnostic farm (`diagprobe`, deleted after use; `reference`/`snap`
untouched, confirmed both before and after) and reproduced the underlying
tap-triggered transient directly, sampling captures at 0.4s/0.7s/1.0s/1.3s
after a dead-space tap at (5,400):

- 0/25 idle (no-tap) capture pairs 0.7s apart showed any status-bar-excluded
  diff — the noise is tap-triggered, not generic blur/dither drift.
- One reproduced case showed the crop matching baseline at t=0.4s (the
  gate's first post-capture) but DIFFERING at t=0.7s, 1.0s, and still at
  1.3s — localized (via PIL bbox diff) to a ~32x40px region at the trailing
  edge of the back-button highlight circle (native x≈176-207, y≈164-203),
  distinct from the previously-diagnosed title-fade region (rows 187-235,
  cols 435-733). Visually the two frames are indistinguishable to the eye at
  4x zoom; the diff is a real, localized, tap-triggered rendering change, not
  scattered JPEG noise.

**Conclusion**: the edge-gesture-recognizer transient's settle time is not
tightly bound to ~300ms — it can still be unsettled (or, per the case above,
not even have started yet) at the exact moment of a single recheck 300ms
later. The persistence gate as specified (one recheck at ~300ms, mirroring
the pre-tap quiescence gate's cadence but not its up-to-5-attempt loop)
substantially reduces the false-confirm rate but does not make it
deterministically zero: observed 1 false exit 0 in 15 dead-space taps across
this session's 3 canary runs, versus the pre-fix ~4% (2/50) baseline in the
original diagnosis. I implemented exactly what the ruling specified and did
not extend the retry count or wait time on my own judgment — flagging this
gap for a decision rather than re-litigating the ruling myself.

## Simulator safety

`reference` (both Shutdown) and `snap` (all Booted) confirmed unchanged
before and after this session. Only throwaway farms (`tapsmoke`, created and
torn down by the smoke test itself; `diagprobe`, created and torn down by
this investigation) were touched.
