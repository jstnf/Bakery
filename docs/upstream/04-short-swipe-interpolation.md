# Short, fast swipes are recognized as taps by SwiftUI's gesture system

**Against:** baguette 0.1.85 (brew), macOS 26.5.2, Xcode 26.5 / iOS 26.5 runtime

## Summary

A ~20 pt swipe delivered at the CLI's default pacing (`duration` in the
0.15–0.3 s range) was recognized by the app under test as a **tap**
rather than a drag. On a view carrying both `.onTapGesture` and a
`DragGesture`, this fired the tap handler instead of the drag handler. It
only became reliable at `duration >= 1.0 s`.

## Observed

On an iPad Pro 13" M5 simulator: a ~20 pt swipe issued with the CLI's
default duration (0.15–0.3 s) landed as a tap. In the app under test, the
same view responds to both a tap gesture and a drag gesture; because the
swipe was interpreted as a tap, it triggered the tap handler's behavior
(dismissing a toast) instead of the drag handler's behavior (a
sub-threshold swipe that should spring back without dismissing). The
check under test — "a sub-threshold swipe should spring back, not
dismiss" — produced a false FAIL as a direct result: the harness's swipe
didn't register as a swipe at all from the receiving view's perspective.
Raising the swipe's `duration` to 1.0 s or above made it reliably
recognized as a drag.

## Repro steps

1. In a SwiftUI view that has both `.onTapGesture` and a `DragGesture`
   attached (a common pattern for "swipe to dismiss, tap for detail" or
   similar interactions), issue a short swipe (~20 pt) via the CLI at the
   default duration.
2. Observe which gesture recognizer fired — in our case, the tap handler,
   not the drag handler.
3. Repeat the identical swipe (same distance) with `duration >= 1.0 s`.
   Observe the drag handler firing reliably instead.

## Suggested direction

- Document a minimum recommended `duration` for swipes that are intended
  to register as drags rather than taps, since the current default
  pacing produces the opposite of the intended gesture for short
  distances.
- Consider raising the default duration, or emitting a warning when a
  short-distance swipe is requested with a duration low enough that it's
  likely to be misread as a tap.
- Consider adding more interpolation samples along short swipes, so the
  underlying gesture recognizer sees an actual trajectory (multiple
  intermediate touch points) rather than effectively two endpoints close
  together in both space and time.

## Impact

This produced a false FAIL for a check whose entire purpose was to
distinguish a swipe from a tap, which is the worst place for this failure
mode to land — it doesn't just fail to test the intended interaction, it
actively fires the wrong one and reports the resulting (correct, for a
tap) behavior as if it disproved the gesture-specific behavior under
test. It was caught only because the app's source was read to reason
about which recognizer could plausibly have fired; without that step this
would have read as a genuine product bug.
