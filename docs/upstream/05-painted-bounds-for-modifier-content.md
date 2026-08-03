# `describe-ui` exposes no frame for SwiftUI content drawn by modifiers

**Against:** baguette 0.1.85 (brew), macOS 26.5.2, Xcode 26.5 / iOS 26.5 runtime

## Summary

When a visible SwiftUI shape is produced by a modifier — e.g.
`.background(.regularMaterial, in: Capsule())` — rather than a discrete
view, `describe-ui` exposes an accessibility frame for the inner content
(a `Text`, say) but not for the visible painted shape itself (the
capsule/background). Any check that needs the true rendered extent of the
visible element — to tap its center, or to prove that empty space beside
it correctly passes touches through — has no frame to read.

## Observed

A toast notification in the app under test is a `Text` with
`.background(.regularMaterial, in: Capsule())`. `describe-ui` returned a
frame for the inner `Text` node but no frame for the visible capsule,
which is visually wider than the text (it has padding). We needed the
capsule's true bounds for two purposes: tapping its center reliably, and
confirming that a tap in the empty space *beside* a narrow toast (but
still within its capsule) correctly passed through to content underneath
rather than being absorbed by the toast.

Our workaround: screenshot with the element visible and again without it
(before it appears / after it dismisses), then diff pixels outward from
the known inner-content frame until they stop differing from the
no-element background. This recovered the capsule's extent (measured
x≈120–270 pt at the text's y-band on one of our simulators) well enough
to compute correct tap and passthrough coordinates, but it costs two
screenshots plus a local pixel comparison per measurement, is sensitive
to theme/dark-mode background changes, and can't be used mid-animation
(a fading element produces a partial diff — you have to wait for it to
settle).

## Repro steps

1. In SwiftUI, draw a shape via a modifier rather than a discrete view,
   e.g.:
   ```swift
   Text("Saved")
     .padding()
     .background(.regularMaterial, in: Capsule())
   ```
2. Call `describe-ui` against a screen containing this view.
3. Observe that the returned tree includes a frame for the `Text` node,
   but no frame corresponding to the visible capsule's larger painted
   extent.

## Suggested direction

Expose rendered/painted geometry per node — even a coarse "painted
bounds" bounding box distinct from the node's own laid-out frame — so
that modifier-drawn visuals are queryable the same way discrete views
are. Short of that, documenting the pixel-diff technique above as the
sanctioned workaround, with a worked example, would at least make the
gap and its cost explicit rather than something every caller has to
discover independently. This will affect any SwiftUI app whose visuals
come primarily from modifiers rather than discrete views, which is a
common pattern (`.background(in:)`, `.overlay(in:)`, custom
`ShapeStyle`-based decorations), not an edge case specific to this app.

## Impact

Medium: there is a workaround, but it is slow (two screenshots plus
local comparison per measurement), token-hungry in an agent-driven
workflow, and fragile against theming — and it silently produces wrong
answers if run mid-animation rather than failing loudly. Any check that
needs a modifier-drawn element's true extent currently has to budget for
this.
