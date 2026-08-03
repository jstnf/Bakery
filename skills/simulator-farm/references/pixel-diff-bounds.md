# Recovering painted bounds for modifier-drawn SwiftUI content

When the visible shape (toast capsule, background chip) exposes no a11y
frame — only its inner Text does — recover the rendered extent by diffing
screenshots with and without the element against the background color.

Worked example (farm-small, NotiWindow toast capsule, 2026-08-03 field run):
1. `baguette screenshot --scale 2` with the toast visible, and again after
   it dismisses (or before it appears).
2. Diff rows/columns of the region around the inner Text's frame (which IS
   exposed) outward until pixels stop differing from the no-toast frame.
3. Result that run: capsule extent x≈120–270 pt at the Text's y-band —
   center-tap and beside-the-toast passthrough coordinates derived from it.

Caveats: theme/dark-mode changes the background delta; animations mid-fade
produce partial diffs (wait for settle); this is the sanctioned fallback,
not the default — prefer a11y frames whenever they exist. Cost: two
screenshots + local comparison, so batch the measurements you need from one
pair rather than re-shooting per question.
