# `farm tap --verify screenshot` false-confirm diagnosis

Branch: `farm/wait`. Investigation only — no changes to `lib/` or `bin/`.
Device under test: `small` role (iPhone 16e, 3x, native 1170x2532), driven
headlessly on a throwaway farm `diagfarm` (one ephemeral `small-2`), created
and torn down by this investigation. `reference` and `snap` were never
touched; confirmed intact (reference: both Shutdown; snap: all Booted) both
before and after this session.

## Reproduction

Recreated the smoke test's exact sequence against `diagfarm-small-2`:
navigate into Settings → Accessibility (a real nav-stack push, confirmed
`--verify screenshot` exit 0), sleep 1.5s, then tap dead space at `(5, 400)`
points with `--retries 0`, looped. Ran the dead-space loop **50 times**
across 10 full navigate-then-loop-5 rounds (an instrumented rebuild of
`cmd_tap`'s screenshot branch that preserves every intermediate JPEG instead
of deleting the tmpdir). 2 of 50 iterations produced a genuine pixel
difference outside the two masked bands — a ~4% observed rate, consistent
with "intermittent."

## Where the pixels actually differ

Both reproduced diffs sit in the **same region**, and it is **not** the home
indicator:

- **round10/loop5** (the clean repro, images preserved): diff bounding box
  **rows 187–235 native px** (thresholds 20–40), **columns 435–733 native
  px**. In points (3x): **rows ≈62–78 pt, columns ≈145–244 pt**.
- **round8/loop3**: diff at rows 56–94 native px — inside the existing top
  status-bar mask (0–108 px / 0–36 pt), so already covered; harmless.

Visually cropping rows 130–280 of round10/loop5's pre vs. post shows exactly
what's there: the **navigation-bar title "Accessibility"**, present in the
pre-image, **faded to fully transparent** in the post-image, with the back
chevron button unchanged and every other pixel on the page byte-identical
(list rows, icons, background — all untouched). This is the same nav-bar
region the project previously flagged (rows 187–235) during nav-push
settling — but here the cause is different (see below), not leftover push
animation.

**Mechanism**: `(5, 400)` was chosen as "dead space" because no a11y element
occupies it (the nearest row, "Hover Text", starts at x=16pt; x=5 is
genuinely outside every control's hit target). But x=5pt is inside iOS's
**leading-edge interactive-pop-gesture recognizer zone** (~20–44pt from the
left edge on stock UINavigationController), which is a system-level
recognizer, not part of the app's view hierarchy — a11y-empty space is not
gesture-empty space. A synthetic tap there can arm that recognizer's
begin-of-pan state, which drives the nav bar's interactive transition
(fading the current title) even without a completed swipe; on cancel it
snaps back, but the post-tap screenshot (fired at a fixed 0.4s) can land
mid-fade or mid-snap-back.

## Does the top/bottom band cover it?

**No, on either side.** For `small`: `status_band_px` = 36pt × 3 = 108px
(rows 0–108); `home_band_px` = 44px native (rows 2488–2532). The diff at
rows 187–235 sits entirely in the **gap between the two masks** — 79px below
the bottom of the status band and 2253px above the top of the home-indicator
band. Neither existing crop touches it.

## Home indicator: directly tested, never observed to move

Per the task's request, ran full-frame (uncropped) pre/tap/post diffs
targeting the bottom band specifically:

- All **50** dead-space-at-(5,400) pairs: bottom 60 native px (wider than
  the 44px mask) were **byte-identical** — max abs diff 0, in every single
  pair, including the two that showed nav-bar noise elsewhere.
- 5 additional pairs tapping **non-edge** dead space `(200, 340)` — a
  genuine gray background gap between the info card and the "Vision"
  header, clear of both the edge-gesture zone and any control: **zero diff
  anywhere in the frame**, top to bottom.

Conclusion: on this device, this OS build (iOS 26.5), and this capture
pipeline, **the home indicator does not brighten on touch** — 0 confirming
observations in 55 direct captures. The 44px mask is not wrong in the sense
of being too small (no noise was found that would need a bigger mask); it is
unconfirmed and, on this evidence, unnecessary — it blinds the diff to 44px
of real UI for a phenomenon that did not occur even once.

## Why loop 1 (in the original failing run) and not 2–5?

The quiescence gate only guards the **pre**-tap baseline (two consecutive
pre-captures byte-identical). It says nothing about whether the **tap
itself** starts a system-level transition — and that's exactly what
happened here: the gate passed cleanly (2 identical pre-crops, confirmed in
every one of my 50 iterations, including both noisy ones) and the **post**
image differed because the tap triggered the edge-gesture fade, not because
the gate was fooled by a mid-transition pair.

I could not pin the failure specifically to iteration index 1: my own two
reproductions landed at loop 3 (round 8) and loop 5 (round 10), not loop 1.
Best-supported reading: this is a **low-probability (~4% per tap) race**
between the synthetic touch's incidental timing/jitter and UIKit's edge-pan
recognizer state machine — not a property of "first iteration" specifically.
The original run's loop-1 hit is consistent with sampling variance from that
same rare race; a plausible (but unconfirmed) structural contributor is that
loop 1 fires soonest after the navigation push, when the *new* view
controller's own edge-pop recognizer may still be finishing its own
setup/re-arming, which is a distinct settling process from the visual
nav-bar-pixel settling the 1.5s sleep was designed to cover — but with only
2 direct hits, neither at loop 1, this is a hypothesis, not a confirmed
mechanism.

## Options (not implemented)

1. **Move the dead-space probe off the edge** (e.g. x≥60pt instead of x=5) —
   cheapest, fixes the observed cause directly by not arming the system
   gesture recognizer. Cost: near zero. Blind spot: any future dead-space
   check redone near an edge (of this or any nav-stacked screen) reintroduces
   the same failure mode; doesn't address the mask's unconfirmed home-band
   guess at all, so a real home-indicator artifact (if one exists on other
   hardware/pipelines) still ships unmasked-but-untriggered.
2. **Widen/relocate the top-side mask to also cover the nav-bar title band**
   (e.g. crop an app-bar region, not just the status bar) — fixes the actual
   observed noise source structurally, independent of where taps land. Cost:
   moderate — needs a per-role measured nav-bar band the same way
   `status_band_pt_for` was measured, and risks masking real content changes
   that legitimately live in that vertical range (any check whose signal is
   a title change, e.g. verifying a push navigation via title text, would be
   blinded there too — though screenshot mode already isn't used for that).
3. **Retry-on-mismatch inside screenshot mode**: before trusting a differing
   post-crop as exit 0, re-capture once or twice and require the diff to
   persist (mirrors the existing pre-tap quiescence gate, applied
   post-tap) — catches this whole class (edge-gesture fade, or any other
   transient) without knowing its geometry in advance. Cost: adds up to
   ~0.3–0.6s per verify call, plus code complexity (now two settling loops).
   Blinds nothing geometrically, but a genuinely transient real effect
   (a toast that appears and dismisses within the retry window) would now
   read as exit 1 as a false negative.
