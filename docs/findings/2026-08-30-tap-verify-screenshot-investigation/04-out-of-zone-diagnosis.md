# Out-of-zone (200,340) false-confirm — characterisation

Branch: `farm/wait`. Investigation only — no changes to `lib/` or `bin/`.
Device: `small` role (iPhone 16e, 3x, native 1170x2532), throwaway farm
`nzdiag` (standing trio only, no ephemerals), created and fully deleted by
this investigation. `reference` (iphone/small Shutdown, ipad missing — as at
session start) and `snap` (all Booted) confirmed unchanged before and after.

## Reproduction

Instrumented reproduction of `cmd_tap`'s screenshot path: navigate Settings →
Accessibility (`--verify screenshot`, real push, exit 0), sleep 1.5s, then
loop taps at dead space `(200,340)` — outside the x≤44pt gesture strip —
with `--retries 0`, preserving every screenshot at cumulative delays
0.3/0.6/1.0/1.5/2.0s after each tap (and 0.3/1.0/2.0/3.5/5.0s in a second,
extended run). 65 total dead-space taps on the Accessibility screen across
two runs, plus 30 on Settings root and 30 on the Home Screen for the
screen-generality check (125 taps total).

## 1. Where the pixels differ

One trial (of 65, on Accessibility) reproduced an **unmasked** diff, bbox
identical across all 5 sampled delays (0.3s through 2.0s):
**rows 187–235 native px, cols 436–733 native px** (4,967 px above
threshold-25). In points (3x): **rows ≈62–78 pt, cols ≈145–244 pt**.
Side-by-side crop confirms it visually: the **nav-bar title "Accessibility"**
present pre-tap, **fully faded to transparent** post-tap; the back chevron
button and every other pixel on the screen are unchanged. This is the exact
region and mechanism the original edge-gesture diagnosis found — but
triggered here by a tap **89pt inside the leading edge**, well outside the
refused x≤44pt strip.

A second class of diff — rows 57–91 native px / cols ~109–201 (pt ≈19–30,
≈36–67) — appeared 9 times across all three screens (masked-band). Visual
crop identifies it definitively: **the status-bar clock ticking a minute**
(6:05→6:06 etc.), caught because a multi-delay sampling run spans real wall
clock time. This sits entirely inside the existing `status_band_px` mask
(0–108px / 0–36pt) and is unrelated to tapping — it reproduced with equal
frequency on the Home Screen (SpringBoard, no tap at all needed to trigger
a clock tick) and is not part of this investigation's target defect.

## 2. Scroll-indicator hypothesis: RULED OUT

Checked the trailing 40 native px (cols 1130–1170) on every diffing trial,
at every threshold: **max diff = 0, zero pixels changed**, in all 4 unmasked-
or-masked diff cases inspected pixel-by-pixel. The observed diff region
(cols 436–733, i.e. pt 145–244 out of a 390pt-wide screen) is nowhere near
the trailing edge, and its shape (a title-sized blob at the horizontal
center) does not match a narrow vertical indicator strip. This is the same
nav-bar-title-fade mechanism as the edge-gesture case, not a scroll
indicator flash.

## 3. Rate and boundedness

- Unmasked title-fade at (200,340) on Accessibility: **1/65 ≈ 1.5%**.
- In the one full delay-profile captured (0.3/0.6/1.0/1.5/2.0s), the diff was
  **already present at 0.3s and identical (same bbox, same pixel count) at
  every later sample through 2.0s** — it did not revert or change at all
  within the 2s window. A follow-up 25-trial run sampling out to 5.0s caught
  no further unmasked hit (consistent with a ~1.5–2.5% rate at n=25), so
  whether it ever reverts beyond 2s is **not established** either way — the
  only profile obtained shows zero decay through 2s, which is longer than
  the persistence gate's ~300ms recheck window.
- This differs from the edge-gesture case (which showed onset at 0.4–1.3s,
  i.e. variable timing but eventual settling implied): here the transient (if
  it is one) is present from the earliest sample and static, not fading in
  or decaying — behavior more consistent with a state flip than an
  in-progress animation.

## 4. Screen-specific or general

- Accessibility (scrollable, nav bar + back button): 1/65 unmasked hits.
- Settings root (also scrollable, nav bar, large title "Settings", no back
  button): **0/30** unmasked hits.
- Home Screen (SpringBoard — no UIScrollView-backed list, no nav bar): **0/30**
  unmasked hits (structurally can't reproduce a nav-title fade with no nav
  bar present).
- Given the observed ~1.5% rate, 0/30 on Settings root is not strong evidence
  of screen-specificity (expected ~0.45 hits at that rate) — genuinely
  underpowered to distinguish "only Accessibility" from "any pushed
  detail-view nav bar, just not sampled enough." What IS established: this
  is not a property of tapping in iOS generally (Home Screen, which has no
  nav bar to fade, never produced anything outside the clock-tick band), and
  it is not tied to the leading-edge gesture strip specifically, since
  (200,340) is 89pt inside it.

## 5. `--verify a11y` exposure

**Not exposed.** 40 total `--verify a11y` dead-space taps at (200,340) (20 on
Settings root, 20 confirmed on the Accessibility screen itself) all returned
exit 1, zero exit 0 — consistent with the a11y tree carrying no node for
nav-bar chrome rendering. The pixel-only nature of this noise class means the
default (`a11y`) verify path is unaffected by everything found here.

## Options (not implemented)

1. **Widen the refused zone from a hard x≤44pt edge strip to "any tap while a
   nav bar with a title is on screen"** (i.e. refuse pixel-mode verification
   screen-wide whenever a title/back-button nav bar is present, not just near
   the edge) — directly addresses the observed mechanism (this is a nav-bar
   title-render effect, not an edge-gesture effect specifically). Cost:
   moderate, needs a11y-tree detection of "is there a nav bar with a title"
   before the pixel gate; blinds screenshot-mode entirely on any
   nav-bar-having screen, which given Settings/most apps is a lot of the
   surface it exists to check.
2. **Add a title-band geometric mask** (crop rows 145–260pt / a per-role
   measured nav-bar-title band, similar to the existing status-bar mask) —
   cheap, structural, doesn't depend on knowing where the tap landed. Cost:
   blinds screenshot-mode to any real content change that legitimately lives
   in that vertical band (e.g. a check whose actual signal is a title
   changing) — though as the earlier report noted, screenshot mode isn't
   used for that today.
3. **Extend the persistence gate's recheck window** (currently one recheck at
   ~300ms) — the single full profile captured here shows the transient
   already present at 0.3s and unchanged through 2.0s, so a longer wait
   alone will not resolve this case; a longer window only helps if the
   transient eventually reverts, which was not observed. Cost: this option is
   evidenced as **insufficient on its own** for this specific noise class
   (unlike the edge-gesture one, where later settling was plausible) — flag
   rather than pursue further without first establishing whether it reverts
   at all past 2s.
