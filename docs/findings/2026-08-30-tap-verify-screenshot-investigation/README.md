# Why `farm tap --verify screenshot` looks the way it does

Five reports, in order, from the investigation that produced the mode's current
shape. They are archived verbatim rather than summarised because three of the
five reach conclusions that were later **falsified**, and the falsifications are
the useful part: the same superficial symptom had four different explanations,
and picking the wrong one produced a plausible fix each time.

The mode's job is narrow and its failure mode is asymmetric. It exits **0** when
pre/post screenshots differ, so any pixel noise on an unchanged screen is a
**false confirmation** — and exit 0 is the answer nobody re-checks. Everything
below is in service of making exit 0 mean something.

| # | Report | Conclusion | Held up? |
|---|---|---|---|
| 01 | First diagnosis | The noise is the nav-bar **title fading**, not the home indicator we had defensively masked. The probe point sits in iOS's leading-edge pop-gesture zone; the tap *arms* that gesture. Also: 55/55 captures showed the bottom band never changing — that mask defended against something never observed here. | Cause correct, **trigger wrong** (see 04) |
| 02 | Persistence gate | Re-capture ~300 ms later; chrome transients revert, real changes persist. Cut ~4% to ~1-in-15. | **Insufficient** — the transient has no bounded settle time |
| 03 | Gesture-zone refusal | Refuse taps at x ≤ 44 pt: a tap there is an ambiguous gesture, not a tap. | Code kept, **rationale falsified** (see 04) |
| 04 | Out-of-zone diagnosis | Same title fade, triggered 89 pt *inside* the edge — so never an edge effect. Does **not** decay: byte-identical 0.3 s → 2.0 s. Scroll-indicator hypothesis ruled out. `--verify a11y` unaffected. | Held |
| 05 | Top-chrome mask + ship gate | Mask status bar + nav bar as one per-role measured band — the **class**, not the observed bbox. Ship gate: ≥80 dead-space taps, zero exit 0. | Held — 105 taps, 0 false confirms |

## The finding that mattered most

Report 05 records it: while running the ship gate, `sips --cropOffset N 0` — where
N is exactly the pixel count being removed — turned out to be a silent degenerate
case. The crop **no-ops** and writes an uncropped, byte-identical copy at the
original dimensions, exit 0, no error.

So the masking had never cropped anything since the feature's first commit.
**Every masking claim made in reports 01–04 was made against code that was not
masking.** Offsets of N−1 and N+1 crop correctly; exactly N does not.

That is why 05's gate exists, and why it was set as a condition with a real
negative outcome rather than a formality.

## What survived into the code

- `top_chrome_band_pt_for` in `lib/common.sh` — per-role measured, with the
  measurement method recorded beside it.
- The `x ≤ 44 pt` refusal in `lib/tap.sh`, carrying its **corrected**
  justification (delivery ambiguity, not noise) *and* a note that the original
  noise rationale was disproven — so nobody removes a refusal they think is
  obsolete.
- The removed bottom mask, with its null result (55/55) recorded where the
  constant died, and what to re-measure before ever re-adding it.
- The quiescence gate, and the contract in `bin/farm`'s usage text.

## If you are changing any of this

Re-measure before you widen or shrink a band, and re-run the ship gate. The
constants here are measurements, not preferences, and this file exists because
four confident explanations preceded the one that held.
